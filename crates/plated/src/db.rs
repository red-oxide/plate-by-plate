// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

//! SQLite storage. A row is a food or an entry as JSON, its version, and `seq`:
//! a counter that goes up with every change, so the app can ask for what's new
//! since the last one it saw. A deleted row stays without its contents, so the
//! app hears about that too.

use std::path::Path;

use anyhow::{Context, Result, bail};
use rusqlite::{Connection, OptionalExtension, Transaction, params};
use serde::Serialize;
use uuid::Uuid;

use crate::model::{LogEntry, Record, SavedFood};

/// Schema changes, applied in order. `PRAGMA user_version` records how many
/// have run. Never edit one that has shipped; append a new one.
const MIGRATIONS: &[&str] = &[
    // 1: the original schema.
    r"
    CREATE TABLE foods (
        id      TEXT PRIMARY KEY,
        data    TEXT,
        eaten   INTEGER,
        version INTEGER NOT NULL,
        seq     INTEGER NOT NULL UNIQUE
    ) STRICT;
    CREATE TABLE entries (
        id      TEXT PRIMARY KEY,
        data    TEXT,
        eaten   INTEGER,
        version INTEGER NOT NULL,
        seq     INTEGER NOT NULL UNIQUE
    ) STRICT;
    CREATE INDEX entries_by_time ON entries (eaten) WHERE data IS NOT NULL;
    ",
];

pub struct Db(Connection);

/// What came of storing a copy the app sent.
#[derive(Debug, PartialEq)]
pub enum Put<T> {
    Stored(T),
    /// The server's copy is as new or newer.
    Conflict(T),
    Deleted,
}

/// What changed after a point, oldest first.
#[derive(Debug, Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Changes {
    pub foods: Vec<SavedFood>,
    pub entries: Vec<LogEntry>,
    pub deleted_foods: Vec<Uuid>,
    pub deleted_entries: Vec<Uuid>,
    /// Ask again with this.
    pub next: i64,
    /// Whether there's more to ask for right away.
    pub more: bool,
}

impl Db {
    pub fn open(path: &Path) -> Result<Db> {
        let connection =
            Connection::open(path).with_context(|| format!("opening {}", path.display()))?;
        Self::set_up(connection)
    }

    #[cfg(test)]
    pub fn in_memory() -> Db {
        Self::set_up(Connection::open_in_memory().unwrap()).unwrap()
    }

    fn set_up(mut connection: Connection) -> Result<Db> {
        connection.pragma_update(None, "journal_mode", "WAL")?;
        connection.pragma_update(None, "synchronous", "FULL")?;
        let done: i64 = connection.pragma_query_value(None, "user_version", |r| r.get(0))?;
        let done = usize::try_from(done)?;
        if done > MIGRATIONS.len() {
            bail!("the database is from a newer version of plated");
        }
        for (number, migration) in MIGRATIONS.iter().enumerate().skip(done) {
            let transaction = connection.transaction()?;
            transaction.execute_batch(migration)?;
            transaction.pragma_update(None, "user_version", i64::try_from(number + 1)?)?;
            transaction.commit()?;
        }
        Ok(Db(connection))
    }

    /// Whether the database answers.
    pub fn ping(&self) -> Result<()> {
        Ok(self.0.query_row("SELECT 1", [], |_| Ok(()))?)
    }

    pub fn foods(&self) -> Result<Vec<SavedFood>> {
        let mut query = self
            .0
            .prepare("SELECT data FROM foods WHERE data IS NOT NULL")?;
        let rows = query.query_map([], |r| r.get::<_, String>(0))?;
        let mut foods = parse_all::<SavedFood>(rows)?;
        foods.sort_by_key(|food| food.name.to_lowercase());
        Ok(foods)
    }

    /// Entries eaten from one second up to another, in order.
    pub fn eaten_between(&self, from: i64, to: i64) -> Result<Vec<LogEntry>> {
        let mut query = self.0.prepare(
            "SELECT data FROM entries WHERE data IS NOT NULL AND eaten >= ? AND eaten < ?
             ORDER BY eaten, seq",
        )?;
        let rows = query.query_map([from, to], |r| r.get::<_, String>(0))?;
        parse_all(rows)
    }

    /// Stores a new one.
    pub fn insert<T: Record>(&mut self, record: &T) -> Result<()> {
        let transaction = self.0.transaction()?;
        write(&transaction, record)?;
        Ok(transaction.commit()?)
    }

    /// Changes one, one version up. None when there's no such thing, or it was
    /// deleted; the inner error is the change's own.
    pub fn edit<T: Record>(
        &mut self,
        id: Uuid,
        change: impl FnOnce(&mut T) -> Result<(), String>,
    ) -> Result<Option<Result<T, String>>> {
        let transaction = self.0.transaction()?;
        let Some((version, Some(mut record))) = read::<T>(&transaction, id)? else {
            return Ok(None);
        };
        record.set_version(version + 1);
        if let Err(problem) = change(&mut record).and_then(|()| record.check()) {
            return Ok(Some(Err(problem)));
        }
        write(&transaction, &record)?;
        transaction.commit()?;
        Ok(Some(Ok(record)))
    }

    /// Stores the app's copy if it's newer. Sending the same one twice is fine.
    pub fn put<T: Record>(&mut self, record: T) -> Result<Put<T>> {
        let transaction = self.0.transaction()?;
        match read::<T>(&transaction, record.id())? {
            Some((_, None)) => return Ok(Put::Deleted),
            Some((_, Some(ours))) if ours == record => return Ok(Put::Stored(ours)),
            Some((version, Some(ours))) if version >= record.version() => {
                return Ok(Put::Conflict(ours));
            }
            _ => write(&transaction, &record)?,
        }
        transaction.commit()?;
        Ok(Put::Stored(record))
    }

    /// Deletes one, and returns it if it was there.
    pub fn delete<T: Record>(&mut self, id: Uuid) -> Result<Option<T>> {
        let transaction = self.0.transaction()?;
        let Some((version, Some(record))) = read::<T>(&transaction, id)? else {
            return Ok(None);
        };
        transaction.execute(
            &format!(
                "UPDATE {} SET data = NULL, eaten = NULL, version = ?, seq = ? WHERE id = ?",
                T::TABLE
            ),
            params![version + 1, latest(&transaction)? + 1, id.to_string()],
        )?;
        transaction.commit()?;
        Ok(Some(record))
    }

    pub fn changes(&self, since: i64, limit: u32) -> Result<Changes> {
        // A database restored from a backup is behind what the app has seen.
        let latest = latest(&self.0)?;
        let since = if since > latest { 0 } else { since };
        let mut query = self.0.prepare(
            "SELECT 0, id, data, seq FROM foods WHERE seq > ?1
             UNION ALL SELECT 1, id, data, seq FROM entries WHERE seq > ?1
             ORDER BY seq LIMIT ?2",
        )?;
        let mut changes = Changes {
            next: since,
            ..Changes::default()
        };
        let mut rows = query.query(params![since, limit])?;
        while let Some(row) = rows.next()? {
            let is_entry: bool = row.get(0)?;
            let id: Uuid = row.get::<_, String>(1)?.parse()?;
            let data: Option<String> = row.get(2)?;
            changes.next = row.get(3)?;
            match (is_entry, data) {
                (false, Some(data)) => changes.foods.push(serde_json::from_str(&data)?),
                (false, None) => changes.deleted_foods.push(id),
                (true, Some(data)) => changes.entries.push(serde_json::from_str(&data)?),
                (true, None) => changes.deleted_entries.push(id),
            }
        }
        changes.more = changes.next < latest;
        Ok(changes)
    }
}

fn parse_all<T: Record>(rows: impl Iterator<Item = rusqlite::Result<String>>) -> Result<Vec<T>> {
    rows.map(|data| Ok(serde_json::from_str(&data?)?)).collect()
}

/// The version and contents; no contents when it was deleted.
fn read<T: Record>(connection: &Connection, id: Uuid) -> Result<Option<(u32, Option<T>)>> {
    let row: Option<(u32, Option<String>)> = connection
        .query_row(
            &format!("SELECT version, data FROM {} WHERE id = ?", T::TABLE),
            [id.to_string()],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()?;
    row.map(|(version, data)| {
        let record = data.map(|d| serde_json::from_str(&d)).transpose()?;
        Ok((version, record))
    })
    .transpose()
}

fn write<T: Record>(transaction: &Transaction, record: &T) -> Result<()> {
    transaction.execute(
        &format!(
            "REPLACE INTO {} (id, data, eaten, version, seq) VALUES (?, ?, ?, ?, ?)",
            T::TABLE
        ),
        params![
            record.id().to_string(),
            serde_json::to_string(record)?,
            record.eaten(),
            record.version(),
            latest(transaction)? + 1,
        ],
    )?;
    Ok(())
}

/// The last change's number, over both tables.
fn latest(connection: &Connection) -> Result<i64> {
    Ok(connection.query_row(
        "SELECT max(coalesce((SELECT max(seq) FROM foods), 0),
                    coalesce((SELECT max(seq) FROM entries), 0))",
        [],
        |r| r.get(0),
    )?)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn food(name: &str) -> SavedFood {
        SavedFood {
            id: Uuid::new_v4(),
            name: name.into(),
            brand: None,
            serving: None,
            nutrition: Default::default(),
            nicknames: vec![],
            version: 1,
        }
    }

    #[test]
    fn keeps_data_across_restarts() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("plated.db");
        let toast = food("Toast");
        Db::open(&path).unwrap().insert(&toast).unwrap();
        let db = Db::open(&path).unwrap();
        assert_eq!(db.foods().unwrap(), [toast]);
        db.0.pragma_update(None, "user_version", 99).unwrap();
        drop(db);
        assert!(Db::open(&path).is_err());
    }

    #[test]
    fn the_newer_copy_wins() {
        let mut db = Db::in_memory();
        let first = food("Toast");
        assert_eq!(db.put(first.clone()).unwrap(), Put::Stored(first.clone()));
        // Sent again, after an answer that got lost.
        assert_eq!(db.put(first.clone()).unwrap(), Put::Stored(first.clone()));
        assert_eq!(db.changes(0, 10).unwrap().next, 1);

        let ours = db
            .edit::<SavedFood>(first.id, |f| {
                f.name = "Rye toast".into();
                Ok(())
            })
            .unwrap()
            .unwrap()
            .unwrap();
        assert_eq!(ours.version, 2);
        let mut theirs = first.clone();
        theirs.version = 2;
        assert_eq!(db.put(theirs.clone()).unwrap(), Put::Conflict(ours.clone()));
        theirs.version = 3;
        assert_eq!(db.put(theirs.clone()).unwrap(), Put::Stored(theirs.clone()));

        assert_eq!(db.delete(first.id).unwrap(), Some(theirs.clone()));
        assert_eq!(db.delete::<SavedFood>(first.id).unwrap(), None);
        theirs.version = 9;
        assert_eq!(db.put(theirs).unwrap(), Put::Deleted);
    }

    #[test]
    fn a_refused_edit_changes_nothing() {
        let mut db = Db::in_memory();
        let toast = food("Toast");
        db.insert(&toast).unwrap();
        let refused = db.edit::<SavedFood>(toast.id, |f| {
            f.name.clear();
            Ok(())
        });
        assert!(refused.unwrap().unwrap().is_err());
        assert_eq!(db.foods().unwrap(), [toast]);
    }

    #[test]
    fn changes_come_in_pages() {
        let mut db = Db::in_memory();
        let (a, b, c) = (food("A"), food("B"), food("C"));
        for food in [&a, &b, &c] {
            db.insert(food).unwrap();
        }
        db.delete::<SavedFood>(a.id).unwrap();

        let page = db.changes(0, 2).unwrap();
        assert_eq!(page.foods, [b, c]);
        assert!(page.more);
        let page = db.changes(page.next, 2).unwrap();
        assert_eq!(page.deleted_foods, [a.id]);
        assert!(!page.more);
        let rest = db.changes(page.next, 2).unwrap();
        assert_eq!((rest.next, rest.more), (page.next, false));

        // After restoring an older database, everything is sent again.
        assert_eq!(db.changes(500, 10).unwrap().foods.len(), 2);
    }
}
