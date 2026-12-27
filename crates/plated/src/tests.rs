// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

//! The whole server over HTTP, as an assistant and the app use it.

use axum::{
    Json, Router,
    body::Body,
    extract::{Path as UrlPath, Query},
    http::{Request, StatusCode, header},
    routing::get,
};
use http_body_util::BodyExt;
use serde_json::{Value, json};
use std::collections::HashMap;
use tower::ServiceExt;

use super::*;

fn server_with(mealie: Option<Mealie>) -> Router {
    api::router(Arc::new(App {
        db: Mutex::new(Db::in_memory()),
        token: "secret".into(),
        time_zone: TimeZone::get("America/New_York").unwrap(),
        mealie,
    }))
}

fn server() -> Router {
    server_with(None)
}

async fn send(server: &Router, method: &str, path: &str, body: Value) -> (StatusCode, Value) {
    let request = Request::builder()
        .method(method)
        .uri(path)
        .header(header::HOST, "plate.example.com")
        .header(header::AUTHORIZATION, "Bearer secret")
        .header(header::CONTENT_TYPE, "application/json")
        .header(header::ACCEPT, "application/json, text/event-stream")
        .body(Body::from(body.to_string()))
        .unwrap();
    let answer = server.clone().oneshot(request).await.unwrap();
    let status = answer.status();
    let bytes = answer.into_body().collect().await.unwrap().to_bytes();
    (
        status,
        serde_json::from_slice(&bytes).unwrap_or(Value::Null),
    )
}

/// Calls a tool: its JSON, or its error's words.
async fn call(server: &Router, tool: &str, arguments: Value) -> Result<Value, String> {
    let body = json!({
        "jsonrpc": "2.0", "id": 1, "method": "tools/call",
        "params": { "name": tool, "arguments": arguments },
    });
    let (status, answer) = send(server, "POST", "/mcp", body).await;
    assert_eq!(status, StatusCode::OK, "{answer}");
    if let Some(problem) = answer["error"]["message"].as_str() {
        return Err(problem.to_owned());
    }
    let text = answer["result"]["content"][0]["text"].as_str().unwrap();
    if answer["result"]["isError"] == true {
        Err(text.to_owned())
    } else {
        Ok(serde_json::from_str(text).unwrap())
    }
}

#[tokio::test]
async fn everything_but_health_needs_the_token() {
    let server = server();
    for (path, sent, expected) in [
        ("/health", "", StatusCode::OK),
        ("/mcp", "", StatusCode::UNAUTHORIZED),
        ("/api/v1/changes", "", StatusCode::UNAUTHORIZED),
        ("/api/v1/changes", "Bearer wrong", StatusCode::UNAUTHORIZED),
        ("/api/v1/changes", "Bearer ", StatusCode::UNAUTHORIZED),
        ("/api/v1/changes", "Basic secret", StatusCode::UNAUTHORIZED),
        ("/api/v1/changes", "bearer secret", StatusCode::OK),
    ] {
        let request = Request::get(path)
            .header(header::AUTHORIZATION, sent)
            .body(Body::empty())
            .unwrap();
        let answer = server.clone().oneshot(request).await.unwrap();
        assert_eq!(answer.status(), expected, "{path} {sent:?}");
    }
}

#[tokio::test]
async fn introduces_itself() {
    let server = server();
    let (_, answer) = send(
        &server,
        "POST",
        "/mcp",
        json!({
            "jsonrpc": "2.0", "id": 1, "method": "initialize",
            "params": {
                "protocolVersion": "2025-06-18", "capabilities": {},
                "clientInfo": { "name": "test", "version": "1" },
            },
        }),
    )
    .await;
    assert_eq!(answer["result"]["serverInfo"]["name"], "plated");

    let list = json!({ "jsonrpc": "2.0", "id": 2, "method": "tools/list" });
    let (_, answer) = send(&server, "POST", "/mcp", list).await;
    let tools = answer["result"]["tools"].as_array().unwrap();
    let mut names: Vec<_> = tools.iter().map(|t| t["name"].as_str().unwrap()).collect();
    names.sort_unstable();
    assert_eq!(
        names,
        [
            "delete_food",
            "delete_log_entry",
            "list_log",
            "log_food",
            "save_food",
            "search_foods",
            "search_recipes",
            "update_food",
            "update_log_entry",
        ]
    );
    let log = tools.iter().find(|t| t["name"] == "log_food").unwrap();
    let schema = log["inputSchema"].to_string();
    assert!(schema.contains("vitaminB12") && schema.contains("mL: water"));
}

#[tokio::test]
async fn saves_a_food_and_logs_it() {
    let server = server();
    let food = call(
        &server,
        "save_food",
        json!({
            "name": "Skyr", "brand": "Café Dairy", "serving": "1 cup",
            "nutrition": { "calories": 120, "protein": 17, "calcium": 190 },
            "nicknames": ["usual yogurt"],
        }),
    )
    .await
    .unwrap();

    let logged = call(
        &server,
        "log_food",
        json!({ "food": "my usual yogurt", "servings": 1.5 }),
    );
    let problem = logged.await.unwrap_err();
    assert!(problem.contains("search_foods"), "{problem}");

    let logged = call(
        &server,
        "log_food",
        json!({ "food": "usual yogurt", "servings": 1.5, "eaten_at": "2026-12-27T08:00" }),
    )
    .await
    .unwrap();
    assert_eq!(logged["entry"]["total"]["calories"], 180.0);
    assert_eq!(logged["entry"]["eaten_at"], "2026-12-27T08:00");
    assert_eq!(logged["entry"]["food"], food["id"]);

    // Late that evening, already the next day in UTC.
    let logged = call(
        &server,
        "log_food",
        json!({
            "name": "Crackers", "nutrition": { "calories": 100, "sodium": 200.1 },
            "eaten_at": "2026-12-27T23:30",
        }),
    )
    .await
    .unwrap();
    let totals = &logged["day"]["totals"];
    assert_eq!(totals["total"]["calories"], 280.0);
    assert_eq!(
        totals["entries_missing"],
        json!({ "protein": 1, "calcium": 1, "sodium": 1 })
    );

    // Correcting the food leaves the log alone.
    let edit = json!({ "id": food["id"], "nutrition": { "calories": 150, "calcium": null } });
    let edited = call(&server, "update_food", edit).await.unwrap();
    assert_eq!(
        edited["nutrition"],
        json!({ "calories": 150.0, "protein": 17.0 })
    );
    let list = json!({ "date": "2026-12-28", "days": 2 });
    let log = call(&server, "list_log", list).await.unwrap();
    assert_eq!(log["days"][0]["date"], "2026-12-27");
    assert_eq!(log["days"][0]["entries"].as_array().unwrap().len(), 2);
    assert_eq!(log["days"][0]["total"]["calories"], 280.0);
    assert_eq!(log["days"][1]["entries"], json!([]));
}

#[tokio::test]
async fn fixes_and_deletes_entries() {
    let server = server();
    let logged = call(
        &server,
        "log_food",
        json!({ "name": "Toast", "nutrition": { "calories": 80 } }),
    )
    .await
    .unwrap();
    let id = &logged["entry"]["id"];
    let edit = json!({ "id": id, "servings": 2, "nutrition": { "iron": 1.2 } });
    let edited = call(&server, "update_log_entry", edit).await.unwrap();
    assert_eq!(
        edited["entry"]["total"],
        json!({ "calories": 160.0, "iron": 2.4 })
    );
    let bad = json!({ "id": id, "servings": 0 });
    assert!(call(&server, "update_log_entry", bad).await.is_err());

    let deleted = call(&server, "delete_log_entry", json!({ "id": id })).await;
    assert_eq!(deleted.unwrap()["deleted"]["name"], "Toast");
    let again = call(&server, "delete_log_entry", json!({ "id": id })).await;
    assert!(again.unwrap_err().contains("list_log"));
}

#[tokio::test]
async fn says_what_is_wrong() {
    let server = server();
    let save = json!({ "name": "Toast", "nutrition": { "calories": 80 } });
    call(&server, "save_food", save.clone()).await.unwrap();
    for (tool, arguments, expected) in [
        ("log_food", json!({ "name": "Air" }), "exactly one"),
        (
            "log_food",
            json!({ "nutrition": { "calories": 1 } }),
            "name",
        ),
        (
            "log_food",
            json!({ "name": "Air", "nutrition": { "calories": -1 } }),
            "negative",
        ),
        (
            "log_food",
            json!({ "name": "Air", "nutrition": { "vitaminQ": 1 } }),
            "vitaminQ",
        ),
        (
            "log_food",
            json!({ "food": "Toast", "eaten_at": "yesterday" }),
            "2026-12-27T08:30",
        ),
        ("log_food", json!({ "recipe": "toast" }), "Mealie"),
        ("list_log", json!({ "days": 32 }), "31"),
        ("list_log", json!({ "date": "soon" }), "date"),
        ("save_food", save, "already saved"),
    ] {
        let problem = call(&server, tool, arguments.clone()).await.unwrap_err();
        assert!(problem.contains(expected), "{tool} {arguments}: {problem}");
    }
}

#[tokio::test]
async fn logs_mealie_recipes() {
    let recipes = Router::new()
        .route(
            "/mealie/api/recipes",
            get(|Query(query): Query<HashMap<String, String>>| async move {
                assert_eq!(query["search"], "bean & rice");
                Json(json!({ "items": [{ "slug": "burritos", "name": "Burritos", "id": "1" }] }))
            }),
        )
        .route(
            "/mealie/api/recipes/{slug}",
            get(
                |UrlPath(slug): UrlPath<String>, headers: header::HeaderMap| async move {
                    assert_eq!(headers[header::AUTHORIZATION], "Bearer mealie");
                    match slug.as_str() {
                        "burritos" => Ok(Json(json!({
                            "slug": "burritos", "name": "Burritos",
                            "nutrition": { "calories": "300 kcal", "sodiumContent": "0.63 g",
                                           "fatContent": null, "proteinContent": "some" },
                        }))),
                        "plain" => Ok(Json(json!({ "slug": "plain", "name": null }))),
                        _ => Err(StatusCode::NOT_FOUND),
                    }
                },
            ),
        );
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}/mealie/", listener.local_addr().unwrap());
    tokio::spawn(async move { axum::serve(listener, recipes).await.unwrap() });
    let server = server_with(Some(Mealie::new(url.parse().unwrap(), "mealie").unwrap()));

    let query = json!({ "query": "bean & rice" });
    let found = call(&server, "search_recipes", query).await.unwrap();
    assert_eq!(found["recipes"][0]["slug"], "burritos");
    let logged = call(
        &server,
        "log_food",
        json!({ "recipe": "burritos", "servings": 2 }),
    )
    .await
    .unwrap();
    assert_eq!(
        logged["entry"]["total"],
        json!({ "calories": 600.0, "sodium": 1260.0 })
    );
    for (slug, expected) in [
        ("plain", "no nutrition"),
        ("nope", "no recipe"),
        ("..", "no recipe"),
    ] {
        let problem = call(&server, "log_food", json!({ "recipe": slug })).await;
        let problem = problem.unwrap_err();
        assert!(problem.contains(expected), "{slug}: {problem}");
    }
}

#[tokio::test]
async fn syncs_with_the_app() {
    let server = server();
    let sample: Value =
        serde_json::from_str(include_str!("../../../fixtures/changes.json")).unwrap();
    let path =
        |kind: &str, record: &Value| format!("/api/v1/{kind}/{}", record["id"].as_str().unwrap());
    for kind in ["foods", "entries"] {
        for record in sample[kind].as_array().unwrap() {
            let (status, stored) = send(&server, "PUT", &path(kind, record), record.clone()).await;
            assert_eq!(status, StatusCode::OK, "{stored}");
        }
    }
    let (_, changes) = send(&server, "GET", "/api/v1/changes", Value::Null).await;
    assert_eq!(changes["next"], 3);
    // Numbers compare as written, so 120 and 120.0 have to be made the same.
    let floats =
        |value: &Value| -> Vec<LogOrFood> { serde_json::from_value(value.clone()).unwrap() };
    assert_eq!(floats(&changes["foods"]), floats(&sample["foods"]));
    assert_eq!(floats(&changes["entries"]), floats(&sample["entries"]));

    // An assistant changes one, and the app hears of it.
    let entry = &sample["entries"][0];
    let edit = json!({ "id": entry["id"], "servings": 1 });
    call(&server, "update_log_entry", edit).await.unwrap();
    let (_, changes) = send(&server, "GET", "/api/v1/changes?since=3", Value::Null).await;
    assert_eq!(changes["entries"][0]["version"], 2);
    assert_eq!(changes["entries"].as_array().unwrap().len(), 1);

    // The app's own edit of the old copy loses, and it gets the new one.
    let mut old = entry.clone();
    old["version"] = 2.into();
    let (status, ours) = send(&server, "PUT", &path("entries", entry), old).await;
    assert_eq!(
        (status, &ours["servings"]),
        (StatusCode::CONFLICT, &json!(1.0))
    );

    for _ in 0..2 {
        let (status, _) = send(&server, "DELETE", &path("entries", entry), Value::Null).await;
        assert_eq!(status, StatusCode::NO_CONTENT);
    }
    let (status, _) = send(&server, "PUT", &path("entries", entry), entry.clone()).await;
    assert_eq!(status, StatusCode::GONE);
    let (_, changes) = send(&server, "GET", "/api/v1/changes?since=4", Value::Null).await;
    assert_eq!(changes["deletedEntries"], json!([entry["id"]]));

    let mut bad = sample["foods"][0].clone();
    bad["name"] = "".into();
    let (status, _) = send(&server, "PUT", &path("foods", &bad), bad.clone()).await;
    assert_eq!(status, StatusCode::UNPROCESSABLE_ENTITY);
    let (status, _) = send(&server, "PUT", &path("foods", entry), bad).await;
    assert_eq!(status, StatusCode::UNPROCESSABLE_ENTITY);
}

#[derive(Debug, PartialEq, serde::Deserialize)]
#[serde(untagged)]
enum LogOrFood {
    Entry(model::LogEntry),
    Food(model::SavedFood),
}

#[test]
fn reads_secrets_from_files() {
    let directory = tempfile::tempdir().unwrap();
    let file = directory.path().join("token");
    fs::write(&file, "hunter2\n").unwrap();
    assert_eq!(secret(Some(&file), "token").unwrap(), "hunter2");
    fs::write(&file, "\n").unwrap();
    assert!(secret(Some(&file), "token").is_err());
}
