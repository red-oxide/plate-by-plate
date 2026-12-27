// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

//! Recipes from a Mealie server.

use std::time::Duration;

use anyhow::{Context, Result, bail};
use reqwest::{StatusCode, header};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use url::Url;

use crate::nutrition::{Nutrient, Nutrition, parse};

pub struct Mealie {
    client: reqwest::Client,
    url: Url,
}

#[derive(Debug, Serialize, Deserialize)]
pub struct Summary {
    pub slug: String,
    pub name: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub description: Option<String>,
}

#[derive(Debug)]
pub struct Recipe {
    pub slug: String,
    pub name: String,
    /// Per serving, by Mealie's convention.
    pub nutrition: Nutrition,
}

#[derive(Deserialize)]
struct Page {
    items: Vec<Summary>,
}

#[derive(Deserialize)]
struct RawRecipe {
    slug: String,
    name: Option<String>,
    nutrition: Option<RawNutrition>,
}

/// Text, as whoever wrote the recipe entered it.
#[derive(Default, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct RawNutrition {
    calories: Option<String>,
    protein_content: Option<String>,
    carbohydrate_content: Option<String>,
    fiber_content: Option<String>,
    sugar_content: Option<String>,
    fat_content: Option<String>,
    saturated_fat_content: Option<String>,
    trans_fat_content: Option<String>,
    cholesterol_content: Option<String>,
    sodium_content: Option<String>,
}

impl From<RawRecipe> for Recipe {
    fn from(raw: RawRecipe) -> Recipe {
        let text = raw.nutrition.unwrap_or_default();
        let nutrition = [
            (Nutrient::Calories, text.calories),
            (Nutrient::Protein, text.protein_content),
            (Nutrient::Carbohydrates, text.carbohydrate_content),
            (Nutrient::Fiber, text.fiber_content),
            (Nutrient::Sugar, text.sugar_content),
            (Nutrient::Fat, text.fat_content),
            (Nutrient::SaturatedFat, text.saturated_fat_content),
            (Nutrient::TransFat, text.trans_fat_content),
            (Nutrient::Cholesterol, text.cholesterol_content),
            (Nutrient::Sodium, text.sodium_content),
        ]
        .into_iter()
        .filter_map(|(nutrient, text)| Some((nutrient, parse(&text?, nutrient)?)))
        .collect();
        Recipe {
            name: raw.name.unwrap_or_else(|| raw.slug.clone()),
            slug: raw.slug,
            nutrition: Nutrition(nutrition),
        }
    }
}

impl Mealie {
    pub fn new(url: Url, token: &str) -> Result<Mealie> {
        if url.cannot_be_a_base() {
            bail!("{url} isn't a web address");
        }
        let mut authorization = header::HeaderValue::try_from(format!("Bearer {token}"))
            .context("Mealie's token has characters a header can't carry")?;
        authorization.set_sensitive(true);
        let client = reqwest::Client::builder()
            .timeout(Duration::from_secs(15))
            // Or it would follow one elsewhere.
            .redirect(reqwest::redirect::Policy::none())
            .default_headers(
                [(header::AUTHORIZATION, authorization)]
                    .into_iter()
                    .collect(),
            )
            .build()?;
        Ok(Mealie { client, url })
    }

    fn address(&self, path: &[&str]) -> Url {
        let mut url = self.url.clone();
        url.path_segments_mut()
            .expect("checked in new")
            .pop_if_empty()
            .extend(path);
        url
    }

    /// None when there's no such thing.
    async fn get<T: DeserializeOwned>(&self, url: Url) -> Result<Option<T>> {
        let answer = self
            .client
            .get(url)
            .send()
            .await
            .context("Mealie can't be reached")?;
        match answer.status() {
            StatusCode::OK => Ok(Some(
                answer
                    .json()
                    .await
                    .context("Mealie's answer makes no sense")?,
            )),
            StatusCode::NOT_FOUND => Ok(None),
            StatusCode::UNAUTHORIZED => bail!("Mealie doesn't accept the token"),
            status => bail!("Mealie answered {status}"),
        }
    }

    pub async fn search(&self, search: &str) -> Result<Vec<Summary>> {
        let mut url = self.address(&["api", "recipes"]);
        url.query_pairs_mut()
            .append_pair("search", search)
            .append_pair("perPage", "20");
        Ok(self.get::<Page>(url).await?.map_or(vec![], |p| p.items))
    }

    pub async fn recipe(&self, slug: &str) -> Result<Option<Recipe>> {
        // These would be dropped from the path, and ask for the list.
        if matches!(slug, "" | "." | "..") {
            return Ok(None);
        }
        let url = self.address(&["api", "recipes", slug]);
        Ok(self.get::<RawRecipe>(url).await?.map(Recipe::from))
    }
}
