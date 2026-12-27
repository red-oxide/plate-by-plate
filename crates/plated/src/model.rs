// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

//! Saved foods and log entries, as the app codes them (SavedFood.swift,
//! LogEntry.swift).

use jiff::Timestamp;
use serde::{Deserialize, Serialize};
use unicode_normalization::{UnicodeNormalization, char::is_combining_mark};
use uuid::Uuid;

use crate::nutrition::Nutrition;

const LONGEST_TEXT: usize = 200;
const MOST_NICKNAMES: usize = 20;
const MOST_SERVINGS: f64 = 1000.0;
/// Leaves room for edits: a version is only ever raised by one.
const HIGHEST_VERSION: u32 = 1_000_000_000;

/// A food eaten often enough to keep.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct SavedFood {
    pub id: Uuid,
    pub name: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub brand: Option<String>,
    /// What one serving is, as text.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub serving: Option<String>,
    /// Per serving.
    pub nutrition: Nutrition,
    pub nicknames: Vec<String>,
    /// Goes up by one with every edit; the higher one is newer.
    pub version: u32,
}

/// Something eaten, with its own copy of the name and nutrition.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct LogEntry {
    pub id: Uuid,
    /// When it was eaten, to the second.
    pub date: Timestamp,
    pub name: String,
    pub servings: f64,
    /// Per serving, as it was when logged.
    pub nutrition: Nutrition,
    #[serde(rename = "foodID", default, skip_serializing_if = "Option::is_none")]
    pub food_id: Option<Uuid>,
    #[serde(
        rename = "recipeSlug",
        default,
        skip_serializing_if = "Option::is_none"
    )]
    pub recipe_slug: Option<String>,
    pub version: u32,
}

/// What foods and entries have in common, for storing them.
pub trait Record: Serialize + for<'a> Deserialize<'a> + Clone + PartialEq {
    const TABLE: &'static str;
    fn id(&self) -> Uuid;
    fn version(&self) -> u32;
    fn set_version(&mut self, version: u32);
    /// Seconds since 1970 for entries, to find a day's.
    fn eaten(&self) -> Option<i64>;
    /// Tidies it up, or says what's wrong with it.
    fn check(&mut self) -> Result<(), String>;
}

fn check_version(version: u32) -> Result<(), String> {
    if (1..=HIGHEST_VERSION).contains(&version) {
        Ok(())
    } else {
        Err(format!("version must be between 1 and {HIGHEST_VERSION}"))
    }
}

fn check_text(what: &str, text: &mut String) -> Result<(), String> {
    *text = text.trim().to_owned();
    if text.is_empty() {
        Err(format!("{what} can't be empty"))
    } else if text.chars().count() > LONGEST_TEXT {
        Err(format!("{what} is longer than {LONGEST_TEXT} characters"))
    } else {
        Ok(())
    }
}

/// The same for text that may be missing: empty is missing.
fn check_optional(what: &str, text: &mut Option<String>) -> Result<(), String> {
    if text.as_ref().is_some_and(|t| t.trim().is_empty()) {
        *text = None;
    }
    text.as_mut().map_or(Ok(()), |t| check_text(what, t))
}

impl Record for SavedFood {
    const TABLE: &'static str = "foods";

    fn id(&self) -> Uuid {
        self.id
    }
    fn version(&self) -> u32 {
        self.version
    }
    fn set_version(&mut self, version: u32) {
        self.version = version;
    }
    fn eaten(&self) -> Option<i64> {
        None
    }
    fn check(&mut self) -> Result<(), String> {
        check_version(self.version)?;
        check_text("name", &mut self.name)?;
        check_optional("brand", &mut self.brand)?;
        check_optional("serving", &mut self.serving)?;
        if self.nicknames.len() > MOST_NICKNAMES {
            return Err(format!("more than {MOST_NICKNAMES} nicknames"));
        }
        for nickname in &mut self.nicknames {
            check_text("nickname", nickname)?;
        }
        self.nutrition.check()
    }
}

impl Record for LogEntry {
    const TABLE: &'static str = "entries";

    fn id(&self) -> Uuid {
        self.id
    }
    fn version(&self) -> u32 {
        self.version
    }
    fn set_version(&mut self, version: u32) {
        self.version = version;
    }
    fn eaten(&self) -> Option<i64> {
        Some(self.date.as_second())
    }
    fn check(&mut self) -> Result<(), String> {
        check_version(self.version)?;
        check_text("name", &mut self.name)?;
        // The app reads dates to the second only.
        self.date = Timestamp::from_second(self.date.as_second()).map_err(|e| e.to_string())?;
        if !(self.servings > 0.0 && self.servings <= MOST_SERVINGS) {
            return Err(format!(
                "servings must be more than 0 and at most {MOST_SERVINGS}"
            ));
        }
        self.nutrition.check()
    }
}

impl LogEntry {
    /// What was eaten in all.
    pub fn total(&self) -> Nutrition {
        self.nutrition.scaled(self.servings)
    }
}

impl SavedFood {
    /// Whether every word of the search starts a word of the name, brand or a
    /// nickname, whatever the case and accents. An empty search matches all.
    pub fn matches(&self, search: &str) -> bool {
        let ours: Vec<String> = [&self.name]
            .into_iter()
            .chain(&self.brand)
            .chain(&self.nicknames)
            .flat_map(|text| words(text))
            .collect();
        words(search)
            .iter()
            .all(|wanted| ours.iter().any(|word| word.starts_with(wanted)))
    }

    /// Whether it goes by exactly this: its name, brand and name, or a nickname.
    pub fn is_called(&self, name: &str) -> bool {
        let wanted = words(name);
        let branded = format!("{} {}", self.brand.as_deref().unwrap_or(""), self.name);
        !wanted.is_empty()
            && [&self.name, &branded]
                .into_iter()
                .chain(&self.nicknames)
                .any(|text| words(text) == wanted)
    }
}

fn words(text: &str) -> Vec<String> {
    text.nfd()
        .filter(|c| !is_combining_mark(*c))
        .collect::<String>()
        .to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .filter(|word| !word.is_empty())
        .map(str::to_owned)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn yogurt() -> SavedFood {
        serde_json::from_value(serde_json::json!({
            "id": Uuid::nil(), "name": "Skyr, Vanilla", "brand": "Café Dairy",
            "nutrition": {}, "nicknames": ["usual yogurt"], "version": 1,
        }))
        .unwrap()
    }

    #[test]
    fn searches_like_the_app() {
        for search in [
            "",
            "skyr",
            "VANILLA sk",
            "cafe",
            "usual yog",
            "yogurt vanilla",
        ] {
            assert!(yogurt().matches(search), "{search}");
        }
        for search in ["ogurt", "skyr strawberry", "170"] {
            assert!(!yogurt().matches(search), "{search}");
        }
    }

    #[test]
    fn exact_names() {
        for name in ["skyr vanilla", "Cafe Dairy skyr, vanilla", "Usual Yogurt"] {
            assert!(yogurt().is_called(name), "{name}");
        }
        for name in ["", "skyr", "yogurt", "cafe dairy"] {
            assert!(!yogurt().is_called(name), "{name}");
        }
    }

    #[test]
    fn checks_and_tidies() {
        let mut food = yogurt();
        food.name = "  Skyr ".into();
        food.brand = Some(" ".into());
        food.check().unwrap();
        assert_eq!((food.name.as_str(), food.brand.clone()), ("Skyr", None));
        food.name = " ".into();
        assert!(food.check().is_err());
        let mut food = yogurt();
        food.version = 0;
        assert!(food.check().is_err());
    }
}
