// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

//! The MCP tools.

use std::{collections::BTreeMap, sync::Arc};

use jiff::{Timestamp, ToSpan, civil, tz::TimeZone};
use rmcp::{
    ServerHandler,
    handler::server::wrapper::Parameters,
    model::{Implementation, ServerCapabilities, ServerConfig},
    tool, tool_handler, tool_router,
};
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};
use serde_json::json;
use tracing::error;
use uuid::Uuid;

use crate::{
    App,
    model::{LogEntry, Record, SavedFood},
    nutrition::{Nutrient, Nutrition, NutritionEdit},
};

const MOST_DAYS: u8 = 31;
const MOST_FOODS: usize = 50;

#[derive(Clone)]
pub struct Tools(pub Arc<App>);

/// JSON for the assistant, or what went wrong, in words it can act on.
type Answer = Result<String, String>;

#[derive(Default, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
struct LogFood {
    /// A saved food: its id, or exactly its name or a nickname.
    food: Option<String>,
    /// A Mealie recipe's slug, from search_recipes.
    recipe: Option<String>,
    /// What it is, for something that's neither of those; it needs `nutrition`
    /// too. With `food` or `recipe`, replaces its name.
    name: Option<String>,
    // Documented by its own schema, which a comment here would replace.
    nutrition: Option<Nutrition>,
    /// How many servings were eaten; 1 unless given. Fractions are fine.
    servings: Option<f64>,
    /// When it was eaten: "2026-12-27T08:30" in the user's time zone,
    /// "2026-12-27" for noon that day, or a full timestamp with an offset. Now,
    /// unless given.
    eaten_at: Option<String>,
}

#[derive(Default, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
struct ListLog {
    /// The day, "2026-12-27", in the user's time zone. Today, unless given.
    date: Option<String>,
    /// How many days, ending with that one: 1 unless given, at most 31.
    days: Option<u8>,
}

#[derive(Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
struct UpdateLogEntry {
    id: Uuid,
    name: Option<String>,
    servings: Option<f64>,
    nutrition: Option<NutritionEdit>,
    /// As in log_food.
    eaten_at: Option<String>,
}

#[derive(Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
struct ById {
    id: Uuid,
}

#[derive(Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
struct SaveFood {
    name: String,
    brand: Option<String>,
    /// What one serving is: "1 cup (170 g)".
    serving: Option<String>,
    nutrition: Nutrition,
    /// Other names the user calls it, such as "usual yogurt".
    #[serde(default)]
    nicknames: Vec<String>,
}

#[derive(Default, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
struct Search {
    /// Words, or the starts of them. All of them have to match.
    #[serde(default)]
    query: String,
}

#[derive(Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
struct UpdateFood {
    id: Uuid,
    name: Option<String>,
    /// Empty to remove it.
    brand: Option<String>,
    /// Empty to remove it.
    serving: Option<String>,
    nutrition: Option<NutritionEdit>,
    /// Replaces all of them.
    nicknames: Option<Vec<String>>,
}

/// An entry as the assistant sees it: local time, and what was eaten in all.
#[derive(Serialize)]
struct EntryView {
    id: Uuid,
    eaten_at: String,
    name: String,
    servings: f64,
    total: Nutrition,
    #[serde(skip_serializing_if = "Option::is_none")]
    food: Option<Uuid>,
    #[serde(skip_serializing_if = "Option::is_none")]
    recipe: Option<String>,
}

#[derive(Serialize)]
struct Day {
    date: civil::Date,
    entries: Vec<EntryView>,
    #[serde(flatten)]
    totals: Totals,
}

#[derive(Serialize)]
struct Totals {
    total: Nutrition,
    /// Nutrients some of the entries don't list, so their totals may be short,
    /// and how many don't.
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    entries_missing: BTreeMap<Nutrient, usize>,
}

impl Totals {
    fn of(entries: &[LogEntry]) -> Totals {
        let mut total = Nutrition::default();
        for entry in entries {
            total.add(&entry.total());
        }
        let entries_missing = total
            .0
            .keys()
            .map(|nutrient| {
                let missing = |e: &&LogEntry| !e.nutrition.0.contains_key(nutrient);
                (*nutrient, entries.iter().filter(missing).count())
            })
            .filter(|(_, count)| *count > 0)
            .collect();
        Totals {
            total: total.rounded(),
            entries_missing,
        }
    }
}

fn answer(value: impl Serialize) -> Answer {
    serde_json::to_string(&value).map_err(|e| internal(e.into()))
}

/// The details go to the log, not the assistant.
fn internal(problem: anyhow::Error) -> String {
    error!("{problem:#}");
    "Something went wrong on the server; its log says what.".into()
}

/// A moment typed as in `LogFood::eaten_at`.
fn moment(text: &str, zone: &TimeZone) -> Result<Timestamp, String> {
    let text = text.trim();
    if let Ok(moment) = text.parse::<Timestamp>() {
        return Ok(moment);
    }
    let local = if text.len() == "2026-12-27".len() {
        text.parse::<civil::Date>().map(|day| day.at(12, 0, 0, 0))
    } else {
        text.parse::<civil::DateTime>()
    };
    local
        .and_then(|local| local.to_zoned_datetime(zone.clone()))
        .map(|zoned| zoned.timestamp())
        .map_err(|_| format!("{text:?} isn't a time like \"2026-12-27T08:30\""))
}

impl Tools {
    fn zone(&self) -> &TimeZone {
        &self.0.time_zone
    }

    fn view(&self, entry: &LogEntry) -> EntryView {
        let local = entry.date.to_zoned_datetime(self.zone().clone());
        EntryView {
            id: entry.id,
            eaten_at: local.strftime("%Y-%m-%dT%H:%M").to_string(),
            name: entry.name.clone(),
            servings: entry.servings,
            total: entry.total().rounded(),
            food: entry.food_id,
            recipe: entry.recipe_slug.clone(),
        }
    }

    fn eaten_on(&self, date: civil::Date) -> Result<Vec<LogEntry>, String> {
        let start = |date: civil::Date| {
            date.to_zoned_datetime(self.zone().clone())
                .map(|zoned| zoned.timestamp().as_second())
                .map_err(|_| format!("{date} is out of range"))
        };
        let next = date.tomorrow().map_err(|_| "that date is out of range")?;
        let entries = self.0.db().eaten_between(start(date)?, start(next)?);
        entries.map_err(internal)
    }

    /// An entry that was just logged or changed, and its day so far.
    fn logged(&self, entry: &LogEntry) -> Answer {
        let date = entry.date.to_zoned_datetime(self.zone().clone()).date();
        let entries = self.eaten_on(date)?;
        answer(json!({
            "entry": self.view(entry),
            "day": { "date": date, "totals": Totals::of(&entries) },
        }))
    }

    /// The saved food with this id, or called exactly this.
    fn find_food(&self, wanted: &str) -> Result<SavedFood, String> {
        let foods = self.0.db().foods().map_err(internal)?;
        let id = wanted.trim().parse::<Uuid>().ok();
        let mut found: Vec<_> = foods
            .iter()
            .filter(|food| id.map_or_else(|| food.is_called(wanted), |id| food.id == id))
            .collect();
        if let [food] = found[..] {
            return Ok(food.clone());
        }
        if found.is_empty() {
            found = foods.iter().filter(|food| food.matches(wanted)).collect();
        }
        if found.is_empty() {
            return Err(format!(
                "No saved food is called {wanted:?}. Look for it with search_foods, or give \
                 a name and nutrition instead."
            ));
        }
        let choices: Vec<_> = found
            .iter()
            .take(MOST_FOODS)
            .map(|food| json!({ "id": food.id, "name": food.name, "brand": food.brand }))
            .collect();
        Err(format!(
            "No single saved food is called {wanted:?}. Use the id of one of these, asking \
             the user if it isn't clear which: {}",
            json!(choices)
        ))
    }

    async fn find_recipe(&self, slug: &str) -> Result<crate::mealie::Recipe, String> {
        let mealie = self.0.mealie.as_ref().ok_or(NO_MEALIE)?;
        let recipe = mealie.recipe(slug).await.map_err(|e| format!("{e:#}"))?;
        recipe.ok_or_else(|| format!("Mealie has no recipe {slug:?}; see search_recipes."))
    }
}

const NO_MEALIE: &str = "This server isn't connected to Mealie.";

#[tool_router]
impl Tools {
    /// Log something the user ate: a saved food, a Mealie recipe, or anything
    /// else by name and nutrition. Answers with the entry and its day's totals.
    #[tool(annotations(read_only_hint = false, destructive_hint = false))]
    async fn log_food(&self, Parameters(new): Parameters<LogFood>) -> Answer {
        let mut entry = LogEntry {
            id: Uuid::new_v4(),
            date: Timestamp::now(),
            name: String::new(),
            servings: new.servings.unwrap_or(1.0),
            nutrition: Nutrition::default(),
            food_id: None,
            recipe_slug: None,
            version: 1,
        };
        if let Some(text) = &new.eaten_at {
            entry.date = moment(text, self.zone())?;
        }
        match (new.food, new.recipe, new.nutrition) {
            (Some(food), None, None) => {
                let food = self.find_food(&food)?;
                entry.name = food.name;
                entry.nutrition = food.nutrition;
                entry.food_id = Some(food.id);
            }
            (None, Some(slug), None) => {
                let recipe = self.find_recipe(&slug).await?;
                if recipe.nutrition.0.is_empty() {
                    return Err(format!(
                        "{:?} has no nutrition in Mealie. Work it out and log it by name and \
                         nutrition, telling the user it's an estimate.",
                        recipe.name
                    ));
                }
                entry.name = recipe.name;
                entry.nutrition = recipe.nutrition;
                entry.recipe_slug = Some(recipe.slug);
            }
            (None, None, Some(nutrition)) => entry.nutrition = nutrition,
            _ => {
                return Err(
                    "Give exactly one of `food`, `recipe`, or `nutrition` (with a `name`).".into(),
                );
            }
        }
        if let Some(name) = new.name {
            entry.name = name;
        }
        entry.check()?;
        self.0.db().insert(&entry).map_err(internal)?;
        self.logged(&entry)
    }

    /// What the user ate on a day or several, with each day's totals. A nutrient
    /// that's missing isn't known, which isn't the same as zero;
    /// `entries_missing` counts the entries that don't list one the total has.
    #[tool(annotations(read_only_hint = true))]
    fn list_log(&self, Parameters(list): Parameters<ListLog>) -> Answer {
        let last = match &list.date {
            Some(text) => text
                .trim()
                .parse::<civil::Date>()
                .map_err(|_| format!("{text:?} isn't a date like \"2026-12-27\""))?,
            None => Timestamp::now()
                .to_zoned_datetime(self.zone().clone())
                .date(),
        };
        let count = list.days.unwrap_or(1);
        if !(1..=MOST_DAYS).contains(&count) {
            return Err(format!("days must be between 1 and {MOST_DAYS}"));
        }
        let mut days = vec![];
        for ago in (0..i64::from(count)).rev() {
            let date = last
                .checked_sub(ago.days())
                .map_err(|_| "that date is out of range")?;
            let entries = self.eaten_on(date)?;
            days.push(Day {
                date,
                totals: Totals::of(&entries),
                entries: entries.iter().map(|entry| self.view(entry)).collect(),
            });
        }
        answer(json!({ "days": days }))
    }

    /// Fix a log entry. Only what you give changes. `nutrition` is per serving,
    /// while the totals list_log shows are for all of them.
    #[tool(annotations(read_only_hint = false, destructive_hint = false))]
    fn update_log_entry(&self, Parameters(new): Parameters<UpdateLogEntry>) -> Answer {
        let date = match &new.eaten_at {
            Some(text) => Some(moment(text, self.zone())?),
            None => None,
        };
        let edited = self.0.db().edit::<LogEntry>(new.id, |entry| {
            entry.date = date.unwrap_or(entry.date);
            entry.servings = new.servings.unwrap_or(entry.servings);
            if let Some(name) = new.name {
                entry.name = name;
            }
            if let Some(nutrition) = &new.nutrition {
                entry.nutrition.apply(nutrition);
            }
            Ok(())
        });
        let entry = edited.map_err(internal)?.ok_or(NO_ENTRY)??;
        self.logged(&entry)
    }

    /// Delete a log entry. It can't be undone.
    #[tool(annotations(read_only_hint = false, destructive_hint = true))]
    fn delete_log_entry(&self, Parameters(ById { id }): Parameters<ById>) -> Answer {
        let deleted = self.0.db().delete::<LogEntry>(id).map_err(internal)?;
        answer(json!({ "deleted": self.view(&deleted.ok_or(NO_ENTRY)?) }))
    }

    /// Save a food the user eats often, so logging it again uses the same
    /// numbers. This doesn't log it.
    #[tool(annotations(read_only_hint = false, destructive_hint = false))]
    fn save_food(&self, Parameters(new): Parameters<SaveFood>) -> Answer {
        let mut food = SavedFood {
            id: Uuid::new_v4(),
            name: new.name,
            brand: new.brand,
            serving: new.serving,
            nutrition: new.nutrition,
            nicknames: new.nicknames,
            version: 1,
        };
        food.check()?;
        let mut db = self.0.db();
        let same = |old: &&SavedFood| {
            old.name.to_lowercase() == food.name.to_lowercase()
                && old.brand.as_ref().map(|b| b.to_lowercase())
                    == food.brand.as_ref().map(|b| b.to_lowercase())
        };
        if let Some(old) = db.foods().map_err(internal)?.iter().find(same) {
            return Err(format!(
                "That's already saved, with id {}. Change it with update_food, or give this \
                 one another name.",
                old.id
            ));
        }
        db.insert(&food).map_err(internal)?;
        answer(food)
    }

    /// Find saved foods by name, brand or nickname; all of them without a query.
    /// Their nutrition is per serving.
    #[tool(annotations(read_only_hint = true))]
    fn search_foods(&self, Parameters(search): Parameters<Search>) -> Answer {
        let mut foods = self.0.db().foods().map_err(internal)?;
        foods.retain(|food| food.matches(&search.query));
        let found = foods.len();
        foods.truncate(MOST_FOODS);
        answer(json!({ "found": found, "foods": foods }))
    }

    /// Fix a saved food. Only what you give changes, and what's already logged
    /// keeps the numbers it had.
    #[tool(annotations(read_only_hint = false, destructive_hint = false))]
    fn update_food(&self, Parameters(new): Parameters<UpdateFood>) -> Answer {
        let edited = self.0.db().edit::<SavedFood>(new.id, |food| {
            if let Some(name) = new.name {
                food.name = name;
            }
            // Checking it turns empty into none.
            food.brand = new.brand.or(food.brand.take());
            food.serving = new.serving.or(food.serving.take());
            if let Some(nutrition) = &new.nutrition {
                food.nutrition.apply(nutrition);
            }
            if let Some(nicknames) = new.nicknames {
                food.nicknames = nicknames;
            }
            Ok(())
        });
        answer(edited.map_err(internal)?.ok_or(NO_FOOD)??)
    }

    /// Delete a saved food. What's already logged stays. It can't be undone.
    #[tool(annotations(read_only_hint = false, destructive_hint = true))]
    fn delete_food(&self, Parameters(ById { id }): Parameters<ById>) -> Answer {
        let deleted = self.0.db().delete::<SavedFood>(id).map_err(internal)?;
        answer(json!({ "deleted": deleted.ok_or(NO_FOOD)? }))
    }

    /// Find recipes in the user's Mealie, to log one by its slug.
    #[tool(annotations(read_only_hint = true))]
    async fn search_recipes(&self, Parameters(search): Parameters<Search>) -> Answer {
        let mealie = self.0.mealie.as_ref().ok_or(NO_MEALIE)?;
        let found = mealie.search(&search.query).await;
        answer(json!({ "recipes": found.map_err(|e| format!("{e:#}"))? }))
    }
}

const NO_ENTRY: &str = "There's no log entry with that id; list_log has them.";
const NO_FOOD: &str = "There's no saved food with that id; search_foods has them.";

#[tool_handler]
impl ServerHandler for Tools {
    fn get_info(&self) -> ServerConfig {
        ServerConfig::new(ServerCapabilities::builder().enable_tools().build())
            .with_server_info(Implementation::new("plated", env!("CARGO_PKG_VERSION")))
            .with_instructions(
                "The user's food log. Look for a saved food or a recipe before estimating \
                 nutrition yourself, and say so when numbers are an estimate. Offer to save \
                 a food the user logs often.",
            )
    }
}
