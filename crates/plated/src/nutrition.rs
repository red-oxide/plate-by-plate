// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

//! Nutrients and amounts of them. The app has the same list and reads text the
//! same way (Packages/PlateCore, Nutrition.swift); ../../../fixtures tests both.

use std::{borrow::Cow, collections::BTreeMap, sync::LazyLock};

use regex::Regex;
use schemars::{JsonSchema, Schema, SchemaGenerator, json_schema};
use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Unit {
    Kilocalories,
    Grams,
    Milligrams,
    Micrograms,
    Milliliters,
}

impl Unit {
    const ALL: [Unit; 5] = [
        Unit::Kilocalories,
        Unit::Grams,
        Unit::Milligrams,
        Unit::Micrograms,
        Unit::Milliliters,
    ];

    fn symbol(self) -> &'static str {
        match self {
            Unit::Kilocalories => "kcal",
            Unit::Grams => "g",
            Unit::Milligrams => "mg",
            Unit::Micrograms => "mcg",
            Unit::Milliliters => "mL",
        }
    }
}

macro_rules! nutrients {
    ($($variant:ident = $name:literal, $unit:ident;)*) => {
        /// Everything Apple Health keeps, plus trans fat and added sugar.
        #[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
        pub enum Nutrient {
            $(#[serde(rename = $name)] $variant,)*
        }

        impl Nutrient {
            pub const ALL: &[Nutrient] = &[$(Nutrient::$variant,)*];

            pub fn name(self) -> &'static str {
                match self { $(Nutrient::$variant => $name,)* }
            }

            pub fn unit(self) -> Unit {
                match self { $(Nutrient::$variant => Unit::$unit,)* }
            }
        }
    };
}

nutrients! {
    Calories = "calories", Kilocalories;
    Protein = "protein", Grams;
    Carbohydrates = "carbohydrates", Grams;
    Fiber = "fiber", Grams;
    Sugar = "sugar", Grams;
    AddedSugar = "addedSugar", Grams;
    Fat = "fat", Grams;
    SaturatedFat = "saturatedFat", Grams;
    TransFat = "transFat", Grams;
    MonounsaturatedFat = "monounsaturatedFat", Grams;
    PolyunsaturatedFat = "polyunsaturatedFat", Grams;
    Cholesterol = "cholesterol", Milligrams;
    Sodium = "sodium", Milligrams;
    Potassium = "potassium", Milligrams;
    Calcium = "calcium", Milligrams;
    Iron = "iron", Milligrams;
    Magnesium = "magnesium", Milligrams;
    Phosphorus = "phosphorus", Milligrams;
    Zinc = "zinc", Milligrams;
    Copper = "copper", Milligrams;
    Manganese = "manganese", Milligrams;
    Selenium = "selenium", Micrograms;
    Chromium = "chromium", Micrograms;
    Molybdenum = "molybdenum", Micrograms;
    Iodine = "iodine", Micrograms;
    Chloride = "chloride", Milligrams;
    VitaminA = "vitaminA", Micrograms;
    VitaminC = "vitaminC", Milligrams;
    VitaminD = "vitaminD", Micrograms;
    VitaminE = "vitaminE", Milligrams;
    VitaminK = "vitaminK", Micrograms;
    Thiamin = "thiamin", Milligrams;
    Riboflavin = "riboflavin", Milligrams;
    Niacin = "niacin", Milligrams;
    PantothenicAcid = "pantothenicAcid", Milligrams;
    VitaminB6 = "vitaminB6", Milligrams;
    Biotin = "biotin", Micrograms;
    Folate = "folate", Micrograms;
    VitaminB12 = "vitaminB12", Micrograms;
    Caffeine = "caffeine", Milligrams;
    Water = "water", Milliliters;
}

/// Amounts by nutrient. Ones nobody entered are missing, not zero.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(transparent)]
pub struct Nutrition(pub BTreeMap<Nutrient, f64>);

/// Changes to make to a nutrition: an amount sets it, null forgets it.
#[derive(Clone, Debug, Default, Deserialize)]
#[serde(transparent)]
pub struct NutritionEdit(pub BTreeMap<Nutrient, Option<f64>>);

/// The schema says which names exist and their units once, rather than spelling
/// out a property for each: every tool's schema takes up the assistant's context.
fn schema(kind: serde_json::Value, extra: &str) -> Schema {
    let units: Vec<String> = Unit::ALL
        .iter()
        .map(|unit| {
            let names: Vec<_> = Nutrient::ALL
                .iter()
                .filter(|n| n.unit() == *unit)
                .map(|n| n.name())
                .collect();
            format!("{}: {}", unit.symbol(), names.join(", "))
        })
        .collect();
    json_schema!({
        "type": "object",
        "description": format!(
            "Amounts per serving, as plain numbers in these units. {}. \
             Leave out what isn't known; don't enter 0 for it.{extra}",
            units.join("; ")
        ),
        "additionalProperties": { "type": kind },
    })
}

impl JsonSchema for Nutrition {
    fn schema_name() -> Cow<'static, str> {
        "Nutrition".into()
    }
    fn inline_schema() -> bool {
        true
    }
    fn json_schema(_: &mut SchemaGenerator) -> Schema {
        schema("number".into(), "")
    }
}

impl JsonSchema for NutritionEdit {
    fn schema_name() -> Cow<'static, str> {
        "NutritionEdit".into()
    }
    fn inline_schema() -> bool {
        true
    }
    fn json_schema(_: &mut SchemaGenerator) -> Schema {
        schema(
            serde_json::json!(["number", "null"]),
            " Nutrients you leave out stay as they are; null removes one.",
        )
    }
}

impl Nutrition {
    pub fn check(&self) -> Result<(), String> {
        match self.0.iter().find(|(_, a)| !a.is_finite() || **a < 0.0) {
            Some((nutrient, _)) => Err(format!("{} can't be negative", nutrient.name())),
            None => Ok(()),
        }
    }

    pub fn scaled(&self, servings: f64) -> Nutrition {
        Nutrition(self.0.iter().map(|(n, a)| (*n, a * servings)).collect())
    }

    pub fn add(&mut self, other: &Nutrition) {
        for (nutrient, amount) in &other.0 {
            *self.0.entry(*nutrient).or_default() += amount;
        }
    }

    /// Without the noise adding up floating point leaves.
    pub fn rounded(&self) -> Nutrition {
        let round = |a: f64| (a * 1000.0).round() / 1000.0;
        Nutrition(self.0.iter().map(|(n, a)| (*n, round(*a))).collect())
    }

    pub fn apply(&mut self, edit: &NutritionEdit) {
        for (nutrient, amount) in &edit.0 {
            match amount {
                Some(amount) => self.0.insert(*nutrient, *amount),
                None => self.0.remove(nutrient),
            };
        }
    }
}

/// Reads an amount typed as text, as Mealie stores them: "300 kcal", "1,234 mg",
/// "1,5 g" or just "300". A unit in the text wins; without one it's the
/// nutrient's own. None when there's no number, a unit that doesn't fit, or a
/// range, fraction or percentage, where the first number alone would be wrong.
pub fn parse(text: &str, nutrient: Nutrient) -> Option<f64> {
    static AMOUNT: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"^[~≈<]?\s*([0-9][0-9.,]*)\s*([a-zµμ]*)(.?)").expect("a valid pattern")
    });
    let text = text.trim().to_lowercase();
    let found = AMOUNT.captures(&text)?;
    let value = number(&found[1])?;
    let unit = &found[2];
    if unit.is_empty() {
        let misleading = |c: char| "-–—/⁄%".contains(c) || c.is_numeric();
        return (!found[3].starts_with(misleading)).then_some(value);
    }
    let micrograms = || match unit {
        "g" | "gram" | "grams" => Some(value * 1_000_000.0),
        "mg" | "milligram" | "milligrams" => Some(value * 1000.0),
        // Micro has two code points that look the same.
        "mcg" | "ug" | "\u{b5}g" | "\u{3bc}g" => Some(value),
        _ => None,
    };
    match nutrient.unit() {
        Unit::Kilocalories => match unit {
            "kj" | "kilojoules" => Some(value / 4.184),
            "cal" | "cals" | "kcal" | "kcals" | "calories" | "calorie" | "kilocalories" => {
                Some(value)
            }
            _ => None,
        },
        Unit::Milliliters => match unit {
            "ml" | "milliliter" | "milliliters" => Some(value),
            "l" | "liter" | "liters" => Some(value * 1000.0),
            _ => None,
        },
        Unit::Grams => micrograms().map(|a| a / 1_000_000.0),
        Unit::Milligrams => micrograms().map(|a| a / 1000.0),
        Unit::Micrograms => micrograms(),
    }
}

/// "1,234" is a thousand and some; "1,5" is one and a half, and "0,125" an eighth.
fn number(text: &str) -> Option<f64> {
    static THOUSANDS: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"^[1-9][0-9]{0,2}(,[0-9]{3})+(\.[0-9]+)?$").expect("a valid pattern")
    });
    let digits = text.trim_end_matches(['.', ',']);
    if THOUSANDS.is_match(digits) {
        digits.replace(',', "").parse().ok()
    } else {
        digits.replace(',', ".").parse().ok()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nutrients_match_the_app() {
        let expected: BTreeMap<String, String> =
            serde_json::from_str(include_str!("../../../fixtures/nutrients.json")).unwrap();
        let ours = Nutrient::ALL
            .iter()
            .map(|n| (n.name().to_owned(), n.unit().symbol().to_owned()))
            .collect();
        assert_eq!(expected, ours);
    }

    #[test]
    fn reads_text_like_the_app() {
        #[derive(Deserialize)]
        struct Case {
            text: String,
            nutrient: Nutrient,
            amount: Option<f64>,
        }
        let cases: Vec<Case> =
            serde_json::from_str(include_str!("../../../fixtures/nutrition-text.json")).unwrap();
        for case in cases {
            let amount = parse(&case.text, case.nutrient);
            let same = match (amount, case.amount) {
                (Some(a), Some(b)) => (a - b).abs() < 0.0001,
                (a, b) => a == b,
            };
            assert!(same, "{:?}: {amount:?}, not {:?}", case.text, case.amount);
        }
    }

    #[test]
    fn edits_set_and_forget() {
        let mut nutrition = Nutrition([(Nutrient::Calories, 100.0), (Nutrient::Fat, 3.0)].into());
        let edit = serde_json::from_str(r#"{"calories": 120, "fat": null}"#).unwrap();
        nutrition.apply(&edit);
        assert_eq!(nutrition.0, [(Nutrient::Calories, 120.0)].into());
    }
}
