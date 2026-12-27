// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

//! The Plate by Plate server: a food log that AI assistants write to over MCP
//! and the iPhone app syncs with.

mod api;
mod db;
mod mealie;
mod model;
mod nutrition;
#[cfg(test)]
mod tests;
mod tools;

use std::{
    env, fs,
    io::IsTerminal,
    net::SocketAddr,
    path::{Path, PathBuf},
    sync::{Arc, Mutex, MutexGuard, PoisonError},
};

use anyhow::{Context, Result, bail};
use clap::Parser;
use jiff::tz::TimeZone;
use sd_notify::NotifyState;
use tokio::{
    net::TcpListener,
    signal::unix::{SignalKind, signal},
};
use tracing::{info, warn};
use tracing_subscriber::EnvFilter;
use url::Url;

use crate::{db::Db, mealie::Mealie};

#[derive(Parser)]
#[command(version, about)]
struct Args {
    /// Address and port to listen on.
    #[arg(long, env = "PLATED_LISTEN", default_value = "127.0.0.1:8480")]
    listen: SocketAddr,

    /// The database. By default plated.db in systemd's state directory, or here.
    #[arg(long, env = "PLATED_DATABASE")]
    database: Option<PathBuf>,

    /// File with the token clients have to send. By default systemd's `token`
    /// credential.
    #[arg(long, env = "PLATED_TOKEN_FILE")]
    token_file: Option<PathBuf>,

    /// Your time zone, such as America/New_York: it decides when a day starts.
    /// By default the system's.
    #[arg(long, env = "PLATED_TIME_ZONE")]
    time_zone: Option<String>,

    /// Address of a Mealie server to log recipes from.
    #[arg(long, env = "PLATED_MEALIE_URL")]
    mealie_url: Option<Url>,

    /// File with a Mealie API token. By default systemd's `mealie-token`
    /// credential.
    #[arg(long, env = "PLATED_MEALIE_TOKEN_FILE")]
    mealie_token_file: Option<PathBuf>,
}

pub struct App {
    db: Mutex<Db>,
    token: String,
    time_zone: TimeZone,
    mealie: Option<Mealie>,
}

impl App {
    /// The database. Its queries are quick, so they run where they're asked.
    fn db(&self) -> MutexGuard<'_, Db> {
        // A panic leaves no half-done change: SQLite rolls the transaction back.
        self.db.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

/// A token from its file, or from a credential systemd passes the service.
fn secret(file: Option<&Path>, credential: &str) -> Result<String> {
    let path = match (file, env::var_os("CREDENTIALS_DIRECTORY")) {
        (Some(file), _) => file.to_owned(),
        (None, Some(directory)) => Path::new(&directory).join(credential),
        (None, None) => bail!("no {credential} file was given"),
    };
    let text = fs::read_to_string(&path).with_context(|| format!("reading {}", path.display()))?;
    let token = text.trim();
    if token.is_empty() {
        bail!("{} is empty", path.display());
    }
    Ok(token.to_owned())
}

fn app(args: &Args) -> Result<App> {
    let database = args.database.clone().unwrap_or_else(|| {
        let directory = env::var_os("STATE_DIRECTORY").unwrap_or_default();
        Path::new(&directory).join("plated.db")
    });
    let time_zone = match &args.time_zone {
        Some(name) => TimeZone::get(name).with_context(|| format!("time zone {name}"))?,
        None => TimeZone::try_system().context("finding the system's time zone")?,
    };
    let mealie = match &args.mealie_url {
        Some(url) => {
            let token = secret(args.mealie_token_file.as_deref(), "mealie-token")?;
            Some(Mealie::new(url.clone(), &token)?)
        }
        None => None,
    };
    Ok(App {
        token: secret(args.token_file.as_deref(), "token")?,
        db: Mutex::new(Db::open(&database)?),
        time_zone,
        mealie,
    })
}

/// Tells systemd, when it started this.
fn notify(state: NotifyState) {
    if let Err(problem) = sd_notify::notify(&[state]) {
        warn!("sd_notify: {problem}");
    }
}

async fn stopped() {
    let mut terminate = signal(SignalKind::terminate()).expect("signals can be handled");
    tokio::select! {
        _ = terminate.recv() => {}
        _ = tokio::signal::ctrl_c() => {}
    }
    notify(NotifyState::Stopping);
}

#[tokio::main]
async fn main() -> Result<()> {
    let filter = EnvFilter::try_from_default_env().unwrap_or_else(|_| "info,rmcp=warn".into());
    tracing_subscriber::fmt()
        .with_env_filter(filter)
        .without_time()
        .with_ansi(std::io::stderr().is_terminal())
        .with_writer(std::io::stderr)
        .init();

    let args = Args::parse();
    let router = api::router(Arc::new(app(&args)?));
    let listener = TcpListener::bind(args.listen)
        .await
        .with_context(|| format!("listening on {}", args.listen))?;
    info!("listening on {}", listener.local_addr()?);
    notify(NotifyState::Ready);
    axum::serve(listener, router)
        .with_graceful_shutdown(stopped())
        .await?;
    Ok(())
}
