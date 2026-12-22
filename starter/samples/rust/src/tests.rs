use axum::{
    body::{Body, to_bytes},
    http::Request,
};
use tower::ServiceExt;

use super::*;

async fn call(api: &Router, method: &str, path: &str, body: &str) -> (StatusCode, Vec<u8>) {
    let request = Request::builder()
        .method(method)
        .uri(path)
        .header("content-type", "application/json")
        .body(Body::from(body.to_owned()))
        .unwrap();
    let response = api.clone().oneshot(request).await.unwrap();
    let status = response.status();
    let bytes = to_bytes(response.into_body(), usize::MAX).await.unwrap();
    (status, bytes.to_vec())
}

#[tokio::test]
async fn the_api_works() {
    let db = connect().await.unwrap();
    MIGRATIONS.run(&db).await.unwrap();
    sqlx::query("TRUNCATE notes").execute(&db).await.unwrap();
    let api = routes(db);

    let (status, _) = call(&api, "GET", "/healthz", "").await;
    assert_eq!(status, StatusCode::OK);

    let (status, _) = call(&api, "POST", "/notes", r#"{"text":"hello"}"#).await;
    assert_eq!(status, StatusCode::CREATED);
    let (_, body) = call(&api, "GET", "/notes", "").await;
    let notes: Vec<Note> = serde_json::from_slice(&body).unwrap();
    assert_eq!(notes.len(), 1);
    assert_eq!(notes[0].text, "hello");

    let (status, _) = call(&api, "POST", "/notes", r#"{"text":""}"#).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
}
