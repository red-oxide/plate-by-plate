// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

//! HTTP: the MCP endpoint, what the app syncs with, and the token both need.

use std::sync::Arc;

use axum::{
    Json, Router,
    extract::{DefaultBodyLimit, Path, Query, Request, State},
    http::{StatusCode, header},
    middleware::{self, Next},
    response::{IntoResponse, Response},
    routing::{get, put},
};
use rmcp::transport::streamable_http_server::{
    StreamableHttpServerConfig, StreamableHttpService, session::never::NeverSessionManager,
};
use serde::Deserialize;
use serde_json::json;
use subtle::ConstantTimeEq;
use tracing::error;
use uuid::Uuid;

use crate::{
    App,
    db::{Changes, Put},
    model::{LogEntry, Record, SavedFood},
    tools::Tools,
};

/// Changes in one answer.
const PAGE: u32 = 500;
const LARGEST_BODY: usize = 256 * 1024;

pub fn router(app: Arc<App>) -> Router {
    let tools = Tools(app.clone());
    let mcp = StreamableHttpService::new(
        move || Ok(tools.clone()),
        Arc::new(NeverSessionManager::default()),
        StreamableHttpServerConfig::default()
            .with_legacy_session_mode(false)
            .with_json_response(true)
            .with_max_request_body_bytes(LARGEST_BODY)
            // That check is for servers without a login, which a web page could
            // reach through the browser. This one wants a token every time.
            .disable_allowed_hosts(),
    );
    Router::new()
        .route("/api/v1/changes", get(changes))
        .route(
            "/api/v1/foods/{id}",
            put(store::<SavedFood>).delete(delete::<SavedFood>),
        )
        .route(
            "/api/v1/entries/{id}",
            put(store::<LogEntry>).delete(delete::<LogEntry>),
        )
        .route_service("/mcp", mcp)
        .layer(DefaultBodyLimit::max(LARGEST_BODY))
        .layer(middleware::from_fn_with_state(app.clone(), authorize))
        .route("/health", get(health))
        .with_state(app)
}

async fn authorize(State(app): State<Arc<App>>, request: Request, next: Next) -> Response {
    let sent = request
        .headers()
        .get(header::AUTHORIZATION)
        .and_then(|value| value.to_str().ok())
        .and_then(|value| value.split_once(' '))
        .filter(|(scheme, _)| scheme.eq_ignore_ascii_case("bearer"))
        .map_or("", |(_, token)| token);
    if bool::from(sent.as_bytes().ct_eq(app.token.as_bytes())) {
        next.run(request).await
    } else {
        let challenge = [(header::WWW_AUTHENTICATE, "Bearer")];
        (StatusCode::UNAUTHORIZED, challenge).into_response()
    }
}

/// The details go to the log.
struct Failed(anyhow::Error);

impl IntoResponse for Failed {
    fn into_response(self) -> Response {
        error!("{:#}", self.0);
        StatusCode::INTERNAL_SERVER_ERROR.into_response()
    }
}

impl<E: Into<anyhow::Error>> From<E> for Failed {
    fn from(problem: E) -> Failed {
        Failed(problem.into())
    }
}

async fn health(State(app): State<Arc<App>>) -> Result<&'static str, Failed> {
    app.db().ping()?;
    Ok("ok")
}

#[derive(Deserialize)]
struct Since {
    #[serde(default)]
    since: i64,
}

async fn changes(
    State(app): State<Arc<App>>,
    Query(Since { since }): Query<Since>,
) -> Result<Json<Changes>, Failed> {
    Ok(Json(app.db().changes(since, PAGE)?))
}

/// 200 with what's stored, 409 with the server's copy when that's as new, 410
/// when it was deleted, 422 when something's wrong with it.
async fn store<T: Record>(
    State(app): State<Arc<App>>,
    Path(id): Path<Uuid>,
    Json(mut record): Json<T>,
) -> Result<Response, Failed> {
    let problem = if record.id() == id {
        record.check().err()
    } else {
        Some("the id isn't the one in the address".into())
    };
    if let Some(problem) = problem {
        let body = Json(json!({ "error": problem }));
        return Ok((StatusCode::UNPROCESSABLE_ENTITY, body).into_response());
    }
    Ok(match app.db().put(record)? {
        Put::Stored(record) => Json(record).into_response(),
        Put::Conflict(ours) => (StatusCode::CONFLICT, Json(ours)).into_response(),
        Put::Deleted => StatusCode::GONE.into_response(),
    })
}

/// Fine to repeat, so 204 also when it was gone already.
async fn delete<T: Record>(
    State(app): State<Arc<App>>,
    Path(id): Path<Uuid>,
) -> Result<StatusCode, Failed> {
    app.db().delete::<T>(id)?;
    Ok(StatusCode::NO_CONTENT)
}
