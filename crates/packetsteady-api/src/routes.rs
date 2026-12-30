use std::convert::Infallible;
use std::pin::Pin;
use std::time::Duration;

use axum::extract::{Path, Query, State};
use axum::http::{header, HeaderMap, HeaderValue, StatusCode};
use axum::response::sse::{Event, KeepAlive, Sse};
use axum::response::{IntoResponse, Response};
use axum::routing::{get, post, put};
use axum::{Json, Router};
use futures::stream::{self, Stream};
use packetsteady_core::{BufferbloatEvent, CoreError, ProbeMode, TestConfig, TestEvent};
use serde::{Deserialize, Serialize};
use tokio_stream::wrappers::{BroadcastStream, UnboundedReceiverStream};
use tokio_stream::StreamExt;

use crate::AppState;

pub fn api_router(state: AppState) -> Router {
    Router::new()
        .route("/api/health", get(health))
        .route("/api/wifi", get(get_wifi))
        .route("/api/nodes", get(list_nodes))
        .route("/api/nodes/{bssid}", put(upsert_node).delete(delete_node))
        .route("/api/compare", get(compare_runs))
        .route("/api/bufferbloat/stream", get(stream_bufferbloat))
        .route("/api/tests", get(list_tests).post(start_test).delete(clear_all_tests))
        .route("/api/tests/{id}", get(get_test).delete(delete_test))
        .route("/api/tests/{id}/stop", post(stop_test))
        .route("/api/tests/{id}/samples", get(get_samples))
        .route("/api/tests/{id}/analysis", get(get_analysis))
        .route("/api/tests/{id}/stream", get(stream_test))
        .route("/api/tests/{id}/export", get(export_test))
        .with_state(state)
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct HealthResponse {
    status: &'static str,
    version: &'static str,
    probe_mode: ProbeMode,
    default_gateway: Option<String>,
}

async fn health(State(state): State<AppState>) -> Json<HealthResponse> {
    Json(HealthResponse {
        status: "ok",
        version: env!("CARGO_PKG_VERSION"),
        probe_mode: state.manager.probe_mode(),
        default_gateway: state.default_gateway.clone(),
    })
}

async fn get_wifi(State(state): State<AppState>) -> impl IntoResponse {
    let snap = state.manager.current_wifi().await;
    Json(snap)
}

async fn list_nodes(State(state): State<AppState>) -> Result<impl IntoResponse, ApiError> {
    let nodes = state.manager.list_aliases().await?;
    Ok(Json(nodes))
}

#[derive(Deserialize)]
struct AliasBody {
    alias: String,
}

async fn upsert_node(
    State(state): State<AppState>,
    Path(bssid): Path<String>,
    Json(body): Json<AliasBody>,
) -> Result<impl IntoResponse, ApiError> {
    let saved = state.manager.upsert_alias(bssid, body.alias).await?;
    Ok(Json(saved))
}

async fn delete_node(
    State(state): State<AppState>,
    Path(bssid): Path<String>,
) -> Result<impl IntoResponse, ApiError> {
    let _ = state.manager.delete_alias(bssid).await?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
struct CompareQuery {
    a: String,
    b: String,
}

async fn compare_runs(
    State(state): State<AppState>,
    Query(q): Query<CompareQuery>,
) -> Result<impl IntoResponse, ApiError> {
    let cmp = state.manager.compare_runs(&q.a, &q.b).await?;
    Ok(Json(cmp))
}

#[derive(Deserialize)]
struct BufferbloatQuery {
    target: Option<String>,
}

async fn stream_bufferbloat(
    State(state): State<AppState>,
    Query(q): Query<BufferbloatQuery>,
) -> Sse<impl Stream<Item = Result<Event, Infallible>>> {
    let target = q
        .target
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| "1.1.1.1".to_string());

    let rx = state.manager.spawn_bufferbloat(target);
    let s = UnboundedReceiverStream::new(rx).map(|evt| {
        let name = match &evt {
            BufferbloatEvent::Point { .. } => "point",
            BufferbloatEvent::Completed { .. } => "completed",
            BufferbloatEvent::Error { .. } => "error",
        };
        let data = serde_json::to_string(&evt).unwrap_or_default();
        Ok(Event::default().event(name).data(data))
    });

    Sse::new(s).keep_alive(
        KeepAlive::new()
            .interval(Duration::from_secs(10))
            .text("keep-alive"),
    )
}

async fn start_test(
    State(state): State<AppState>,
    Json(config): Json<TestConfig>,
) -> Result<impl IntoResponse, ApiError> {
    let run = state.manager.start_test(config).await?;
    Ok((StatusCode::CREATED, Json(run)))
}

#[derive(Deserialize)]
struct ListQuery {
    limit: Option<usize>,
}

async fn list_tests(
    State(state): State<AppState>,
    Query(q): Query<ListQuery>,
) -> Result<impl IntoResponse, ApiError> {
    let limit = q.limit.unwrap_or(50).clamp(1, 200);
    let runs = state.manager.list_runs(limit).await?;
    Ok(Json(runs))
}

async fn get_test(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<impl IntoResponse, ApiError> {
    let run = state
        .manager
        .get_run(&id)
        .await?
        .ok_or_else(|| CoreError::NotFound(id))?;
    Ok(Json(run))
}

async fn stop_test(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<impl IntoResponse, ApiError> {
    let run = state.manager.stop_test(&id).await?;
    Ok(Json(run))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ClearAllQuery {
    clear_aliases: Option<bool>,
}

async fn clear_all_tests(
    State(state): State<AppState>,
    Query(q): Query<ClearAllQuery>,
) -> Result<impl IntoResponse, ApiError> {
    let deleted = state
        .manager
        .clear_all_runs(q.clear_aliases.unwrap_or(false))
        .await?;
    Ok(Json(serde_json::json!({ "deletedRuns": deleted })))
}

async fn delete_test(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<impl IntoResponse, ApiError> {
    let deleted = state.manager.delete_run(&id).await?;
    if !deleted {
        return Err(CoreError::NotFound(id).into());
    }
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct SamplesQuery {
    max_points: Option<usize>,
}

async fn get_samples(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Query(q): Query<SamplesQuery>,
) -> Result<impl IntoResponse, ApiError> {
    state
        .manager
        .get_run(&id)
        .await?
        .ok_or_else(|| CoreError::NotFound(id.clone()))?;
    let samples = state.manager.get_samples(&id, q.max_points).await?;
    Ok(Json(samples))
}

async fn get_analysis(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<impl IntoResponse, ApiError> {
    let analysis = state.manager.analyze_run(&id).await?;
    Ok(Json(analysis))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct StreamQuery {
    after_seq: Option<u64>,
}

async fn stream_test(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Query(q): Query<StreamQuery>,
) -> Result<Sse<impl Stream<Item = Result<Event, Infallible>>>, ApiError> {
    let maybe_sub = state.manager.subscribe(&id, q.after_seq).await?;

    let stream: Pin<Box<dyn Stream<Item = Result<Event, Infallible>> + Send>> = match maybe_sub {
        Some((backlog, run_snapshot, rx)) => {
            let duration_ms = run_snapshot.config.duration_secs.map(|d| (d * 1000) as i64);
            let backlog_events: Vec<Result<Event, Infallible>> = backlog
                .into_iter()
                .map(|sample| {
                    let elapsed_ms = (sample.timestamp_ms - run_snapshot.started_at_ms).max(0);
                    let remaining_ms = duration_ms.map(|d| (d - elapsed_ms).max(0));
                    let evt = TestEvent::Sample {
                        run_id: run_snapshot.id.clone(),
                        sample,
                        summary: run_snapshot.summary.clone(),
                        elapsed_ms,
                        remaining_ms,
                    };
                    let data = serde_json::to_string(&evt).unwrap_or_default();
                    Ok(Event::default().event("sample").data(data))
                })
                .collect();

            let live = BroadcastStream::new(rx).filter_map(|item| match item {
                Ok(evt) => {
                    let event_name = match &evt {
                        TestEvent::Sample { .. } => "sample",
                        TestEvent::Finished { .. } => "finished",
                    };
                    let data = serde_json::to_string(&evt).unwrap_or_default();
                    Some(Ok(Event::default().event(event_name).data(data)))
                }
                Err(_) => None,
            });
            Box::pin(stream::iter(backlog_events).chain(live))
        }
        None => {
            let run = state
                .manager
                .get_run(&id)
                .await?
                .ok_or_else(|| CoreError::NotFound(id))?;
            let evt = TestEvent::Finished { run };
            let data = serde_json::to_string(&evt).unwrap_or_default();
            Box::pin(stream::once(async move {
                Ok(Event::default().event("finished").data(data))
            }))
        }
    };

    Ok(Sse::new(stream).keep_alive(
        KeepAlive::new()
            .interval(Duration::from_secs(15))
            .text("keep-alive"),
    ))
}

#[derive(Deserialize)]
struct ExportQuery {
    format: Option<String>,
}

async fn export_test(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Query(q): Query<ExportQuery>,
) -> Result<Response, ApiError> {
    let format = q.format.as_deref().unwrap_or("csv").to_lowercase();
    let run = state
        .manager
        .get_run(&id)
        .await?
        .ok_or_else(|| CoreError::NotFound(id.clone()))?;

    let safe_host: String = run
        .config
        .target_host
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '.' || c == '-' {
                c
            } else {
                '_'
            }
        })
        .collect();
    let short_id: String = run.id.chars().take(8).collect();

    let mut headers = HeaderMap::new();

    if format == "json" {
        let samples = state.manager.get_samples(&id, None).await?;
        let payload = serde_json::json!({
            "run": run,
            "samples": samples,
        });
        let body = serde_json::to_string_pretty(&payload).unwrap_or_default();
        headers.insert(
            header::CONTENT_TYPE,
            HeaderValue::from_static("application/json; charset=utf-8"),
        );
        if let Ok(val) = HeaderValue::from_str(&format!(
            "attachment; filename=\"packetsteady-{safe_host}-{short_id}.json\""
        )) {
            headers.insert(header::CONTENT_DISPOSITION, val);
        }
        Ok((headers, body).into_response())
    } else {
        let csv = state.manager.export_csv(&id).await?;
        headers.insert(
            header::CONTENT_TYPE,
            HeaderValue::from_static("text/csv; charset=utf-8"),
        );
        if let Ok(val) = HeaderValue::from_str(&format!(
            "attachment; filename=\"packetsteady-{safe_host}-{short_id}.csv\""
        )) {
            headers.insert(header::CONTENT_DISPOSITION, val);
        }
        Ok((headers, csv).into_response())
    }
}

struct ApiError(CoreError);

impl From<CoreError> for ApiError {
    fn from(err: CoreError) -> Self {
        Self(err)
    }
}

impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        let status = match &self.0 {
            CoreError::InvalidConfig(_) => StatusCode::BAD_REQUEST,
            CoreError::DnsResolution { .. } => StatusCode::BAD_REQUEST,
            CoreError::NotFound(_) => StatusCode::NOT_FOUND,
            CoreError::NotRunning(_) => StatusCode::CONFLICT,
            CoreError::Storage(_) | CoreError::Probe(_) => StatusCode::INTERNAL_SERVER_ERROR,
        };
        let body = serde_json::json!({ "error": self.0.to_string() });
        (status, Json(body)).into_response()
    }
}
