use std::{env, time::Duration};

use axum::{
    Json, Router,
    extract::State,
    http::StatusCode,
    response::{IntoResponse, Response},
    routing::get,
};
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use serde_json::json;
use sqlx::{
    PgPool,
    postgres::{PgConnectOptions, PgPoolOptions},
};
use tokio::signal::unix::{SignalKind, signal};

/// Runs each new file in migrations/, in name order, once.
static MIGRATIONS: sqlx::migrate::Migrator = sqlx::migrate!();

#[derive(Serialize, Deserialize, sqlx::FromRow)]
struct Note {
    id: i64,
    text: String,
    created_at: DateTime<Utc>,
}

#[derive(Deserialize)]
struct NewNote {
    text: String,
}

/// Any failure: logged here, and a plain 500 to the caller.
struct Failure(sqlx::Error);

impl From<sqlx::Error> for Failure {
    fn from(error: sqlx::Error) -> Self {
        Self(error)
    }
}

impl IntoResponse for Failure {
    fn into_response(self) -> Response {
        eprintln!("request failed: {}", self.0);
        refuse(StatusCode::INTERNAL_SERVER_ERROR, "internal error")
    }
}

fn refuse(status: StatusCode, error: &str) -> Response {
    (status, Json(json!({ "error": error }))).into_response()
}

/// Encryption follows PGSSLMODE: off in .env.example, checked in the Dockerfile.
async fn connect() -> Result<PgPool, Box<dyn std::error::Error>> {
    let options = PgConnectOptions::new()
        .host(&env::var("DB_HOST")?)
        .port(env::var("DB_PORT")?.parse()?)
        .database(&env::var("DB_NAME")?)
        .username(&env::var("DB_USER")?)
        .password(&env::var("DB_PASSWORD")?);
    Ok(PgPoolOptions::new()
        .acquire_timeout(Duration::from_secs(10))
        .connect_with(options)
        .await?)
}

fn routes(db: PgPool) -> Router {
    Router::new()
        // The load balancer's check. It doesn't touch the database, so a
        // database problem doesn't make AWS replace every running copy.
        .route("/healthz", get(async || Json(json!({ "status": "ok" }))))
        .route("/notes", get(list_notes).post(add_note))
        .with_state(db)
}

async fn list_notes(State(db): State<PgPool>) -> Result<Json<Vec<Note>>, Failure> {
    let notes = sqlx::query_as("SELECT id, text, created_at FROM notes ORDER BY id")
        .fetch_all(&db)
        .await?;
    Ok(Json(notes))
}

async fn add_note(State(db): State<PgPool>, Json(new): Json<NewNote>) -> Result<Response, Failure> {
    if new.text.is_empty() {
        return Ok(refuse(StatusCode::BAD_REQUEST, "text is required"));
    }
    let note: Note =
        sqlx::query_as("INSERT INTO notes (text) VALUES ($1) RETURNING id, text, created_at")
            .bind(new.text)
            .fetch_one(&db)
            .await?;
    Ok((StatusCode::CREATED, Json(note)).into_response())
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let db = connect().await?;
    MIGRATIONS.run(&db).await?;
    let listener = tokio::net::TcpListener::bind("0.0.0.0:8080").await?;
    println!("listening on {}", listener.local_addr()?);

    // ECS sends SIGTERM before it stops a task: finish open requests first.
    let mut stop = signal(SignalKind::terminate())?;
    axum::serve(listener, routes(db))
        .with_graceful_shutdown(async move {
            tokio::select! {
                _ = stop.recv() => {}
                _ = tokio::signal::ctrl_c() => {}
            }
        })
        .await?;
    Ok(())
}

#[cfg(test)]
mod tests;
