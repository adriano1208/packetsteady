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
use packetsteady_core::{
    AnomalyEvent, AnomalyKind, AnomalySeverity, BssidAlias, BufferbloatEvent, BufferbloatPhase,
    BufferbloatPoint, BufferbloatResult, CompareRunsResponse, CoreError, FaultAttribution,
    GatewayAnalysis, PeriodicityReport, PingSample, ProbeMode, ProbeProtocol, RatingFactor,
    RatingTrend, RunAnalysis, RunComparisonDeltas, SampleStatus, StabilityGrade, StabilityRating,
    StabilitySummary, TestConfig, TestEvent, TestRun, TestStatus, WifiSnapshot, WorkloadReadiness,
    WorkloadStatus,
};
use serde::{Deserialize, Serialize};
use tokio_stream::wrappers::{BroadcastStream, UnboundedReceiverStream};
use tokio_stream::StreamExt;
use utoipa::{IntoParams, OpenApi, ToSchema};
use utoipa_scalar::{Scalar, Servable};

use crate::AppState;

#[derive(OpenApi)]
#[openapi(
    info(
        title = "PacketSteady API",
        version = "0.1.0",
        description = "Real-time network stability, 3-hop mesh backhaul isolation, Wi-Fi roaming telemetry, and bufferbloat auditing API."
    ),
    tags(
        (name = "System", description = "Engine health and live host Wi-Fi radio telemetry"),
        (name = "Mesh Nodes", description = "Friendly aliases for detected Wi-Fi access point BSSIDs"),
        (name = "Stability Tests", description = "Start, stop, stream, analyze, export, and manage stability runs"),
        (name = "Diagnostics", description = "Side-by-side A/B run comparison and Bufferbloat load testing")
    ),
    paths(
        health,
        get_wifi,
        list_nodes,
        upsert_node,
        delete_node,
        list_tests,
        start_test,
        clear_all_tests,
        get_test,
        delete_test,
        stop_test,
        get_samples,
        get_analysis,
        stream_test,
        export_test,
        compare_runs,
        stream_bufferbloat,
    ),
    components(schemas(
        HealthResponse,
        AliasBody,
        ClearAllResponse,
        ErrorResponse,
        ProbeMode,
        ProbeProtocol,
        TestConfig,
        SampleStatus,
        TestStatus,
        StabilityGrade,
        PingSample,
        StabilitySummary,
        TestRun,
        RunComparisonDeltas,
        CompareRunsResponse,
        TestEvent,
        RatingTrend,
        WorkloadStatus,
        RatingFactor,
        WorkloadReadiness,
        StabilityRating,
        WifiSnapshot,
        BssidAlias,
        AnomalyKind,
        AnomalySeverity,
        AnomalyEvent,
        PeriodicityReport,
        GatewayAnalysis,
        FaultAttribution,
        RunAnalysis,
        BufferbloatPhase,
        BufferbloatPoint,
        BufferbloatResult,
        BufferbloatEvent,
    ))
)]
pub struct ApiDoc;

pub fn api_router(state: AppState) -> Router {
    let openapi = ApiDoc::openapi();

    Router::new()
        .route("/api-docs/openapi.json", get(openapi_json))
        .merge(Scalar::with_url("/docs", openapi))
        .route("/api/health", get(health))
        .route("/api/wifi", get(get_wifi))
        .route("/api/nodes", get(list_nodes))
        .route("/api/nodes/{bssid}", put(upsert_node).delete(delete_node))
        .route("/api/compare", get(compare_runs))
        .route("/api/bufferbloat/stream", get(stream_bufferbloat))
        .route(
            "/api/tests",
            get(list_tests).post(start_test).delete(clear_all_tests),
        )
        .route("/api/tests/{id}", get(get_test).delete(delete_test))
        .route("/api/tests/{id}/stop", post(stop_test))
        .route("/api/tests/{id}/samples", get(get_samples))
        .route("/api/tests/{id}/analysis", get(get_analysis))
        .route("/api/tests/{id}/stream", get(stream_test))
        .route("/api/tests/{id}/export", get(export_test))
        .with_state(state)
}

async fn openapi_json() -> Json<utoipa::openapi::OpenApi> {
    Json(ApiDoc::openapi())
}

#[derive(Serialize, ToSchema)]
#[serde(rename_all = "camelCase")]
struct HealthResponse {
    status: &'static str,
    version: &'static str,
    probe_mode: ProbeMode,
    default_gateway: Option<String>,
}

#[derive(Serialize, ToSchema)]
struct ErrorResponse {
    error: String,
}

#[derive(Serialize, ToSchema)]
#[serde(rename_all = "camelCase")]
struct ClearAllResponse {
    deleted_runs: usize,
}

/// Engine health, active ICMP probe mode, and auto-detected default gateway.
#[utoipa::path(
    get,
    path = "/api/health",
    tag = "System",
    responses(
        (status = 200, description = "Backend engine is healthy", body = HealthResponse)
    )
)]
async fn health(State(state): State<AppState>) -> Json<HealthResponse> {
    Json(HealthResponse {
        status: "ok",
        version: env!("CARGO_PKG_VERSION"),
        probe_mode: state.manager.probe_mode(),
        default_gateway: state.default_gateway.clone(),
    })
}

/// Poll live Wi-Fi radio telemetry (SSID, BSSID, band/channel, RSSI dBm, RX/TX Mbps, node alias).
#[utoipa::path(
    get,
    path = "/api/wifi",
    tag = "System",
    responses(
        (status = 200, description = "Active Wi-Fi snapshot or null if on Ethernet", body = Option<WifiSnapshot>)
    )
)]
async fn get_wifi(State(state): State<AppState>) -> impl IntoResponse {
    let snap = state.manager.current_wifi().await;
    Json(snap)
}

/// List all saved friendly mesh node names mapped to BSSIDs.
#[utoipa::path(
    get,
    path = "/api/nodes",
    tag = "Mesh Nodes",
    responses(
        (status = 200, description = "Saved BSSID aliases", body = Vec<BssidAlias>)
    )
)]
async fn list_nodes(State(state): State<AppState>) -> Result<impl IntoResponse, ApiError> {
    let nodes = state.manager.list_aliases().await?;
    Ok(Json(nodes))
}

#[derive(Deserialize, ToSchema)]
struct AliasBody {
    /// Human-readable label for this mesh AP (e.g. "Guest bedroom").
    alias: String,
}

/// Assign or update a friendly name for a Wi-Fi AP BSSID.
#[utoipa::path(
    put,
    path = "/api/nodes/{bssid}",
    tag = "Mesh Nodes",
    params(
        ("bssid" = String, Path, description = "AP MAC address (e.g. 18:31:BF:36:EC:5C)")
    ),
    request_body = AliasBody,
    responses(
        (status = 200, description = "Saved alias", body = BssidAlias),
        (status = 400, description = "Invalid BSSID or alias", body = ErrorResponse)
    )
)]
async fn upsert_node(
    State(state): State<AppState>,
    Path(bssid): Path<String>,
    Json(body): Json<AliasBody>,
) -> Result<impl IntoResponse, ApiError> {
    let saved = state.manager.upsert_alias(bssid, body.alias).await?;
    Ok(Json(saved))
}

/// Remove a saved friendly name for a Wi-Fi AP BSSID.
#[utoipa::path(
    delete,
    path = "/api/nodes/{bssid}",
    tag = "Mesh Nodes",
    params(
        ("bssid" = String, Path, description = "AP MAC address to unname")
    ),
    responses(
        (status = 204, description = "Alias removed")
    )
)]
async fn delete_node(
    State(state): State<AppState>,
    Path(bssid): Path<String>,
) -> Result<impl IntoResponse, ApiError> {
    let _ = state.manager.delete_alias(bssid).await?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize, IntoParams)]
struct CompareQuery {
    /// Baseline run ID (Run A).
    a: String,
    /// Comparison run ID (Run B).
    b: String,
}

/// Compare two saved stability test runs side-by-side with latency, jitter, and rating deltas.
#[utoipa::path(
    get,
    path = "/api/compare",
    tag = "Diagnostics",
    params(CompareQuery),
    responses(
        (status = 200, description = "Side-by-side run comparison", body = CompareRunsResponse),
        (status = 404, description = "One or both runs not found", body = ErrorResponse)
    )
)]
async fn compare_runs(
    State(state): State<AppState>,
    Query(q): Query<CompareQuery>,
) -> Result<impl IntoResponse, ApiError> {
    let cmp = state.manager.compare_runs(&q.a, &q.b).await?;
    Ok(Json(cmp))
}

#[derive(Deserialize, IntoParams)]
struct BufferbloatQuery {
    /// Target host or IP to ping during the Idle -> Download Load -> Recovery phases (default: 1.1.1.1).
    target: Option<String>,
}

/// Stream a ~11s Bufferbloat (Idle vs. Download Load vs. Recovery) diagnostic over Server-Sent Events (SSE).
#[utoipa::path(
    get,
    path = "/api/bufferbloat/stream",
    tag = "Diagnostics",
    params(BufferbloatQuery),
    responses(
        (status = 200, description = "SSE stream emitting `point`, `completed`, and `error` events", content_type = "text/event-stream", body = BufferbloatEvent)
    )
)]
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

/// Start a new network stability test run (supports ICMP/TCP/DNS and optional 2-hop / 3-hop mesh isolation).
#[utoipa::path(
    post,
    path = "/api/tests",
    tag = "Stability Tests",
    request_body = TestConfig,
    responses(
        (status = 201, description = "Test run started", body = TestRun),
        (status = 400, description = "Invalid configuration or DNS resolution failed", body = ErrorResponse)
    )
)]
async fn start_test(
    State(state): State<AppState>,
    Json(config): Json<TestConfig>,
) -> Result<impl IntoResponse, ApiError> {
    let run = state.manager.start_test(config).await?;
    Ok((StatusCode::CREATED, Json(run)))
}

#[derive(Deserialize, IntoParams)]
struct ListQuery {
    /// Maximum number of recent runs to return (1..=200, default 50).
    limit: Option<usize>,
}

/// List recent stability test runs (newest first), overlaying live stats for any active run.
#[utoipa::path(
    get,
    path = "/api/tests",
    tag = "Stability Tests",
    params(ListQuery),
    responses(
        (status = 200, description = "Recent test runs", body = Vec<TestRun>)
    )
)]
async fn list_tests(
    State(state): State<AppState>,
    Query(q): Query<ListQuery>,
) -> Result<impl IntoResponse, ApiError> {
    let limit = q.limit.unwrap_or(50).clamp(1, 200);
    let runs = state.manager.list_runs(limit).await?;
    Ok(Json(runs))
}

/// Fetch metadata, aggregate stats, and weighted stability rating for a single test run.
#[utoipa::path(
    get,
    path = "/api/tests/{id}",
    tag = "Stability Tests",
    params(
        ("id" = String, Path, description = "Test run UUID")
    ),
    responses(
        (status = 200, description = "Test run details", body = TestRun),
        (status = 404, description = "Test run not found", body = ErrorResponse)
    )
)]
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

/// Gracefully stop an active test run early and finalize its summary in SQLite.
#[utoipa::path(
    post,
    path = "/api/tests/{id}/stop",
    tag = "Stability Tests",
    params(
        ("id" = String, Path, description = "Test run UUID")
    ),
    responses(
        (status = 200, description = "Stopped test run snapshot", body = TestRun),
        (status = 404, description = "Test run not found", body = ErrorResponse)
    )
)]
async fn stop_test(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<impl IntoResponse, ApiError> {
    let run = state.manager.stop_test(&id).await?;
    Ok(Json(run))
}

#[derive(Deserialize, IntoParams)]
#[serde(rename_all = "camelCase")]
struct ClearAllQuery {
    /// Also delete saved BSSID mesh node names if true (default: false).
    clear_aliases: Option<bool>,
}

/// Stop any active test and permanently delete all saved runs and ping samples.
#[utoipa::path(
    delete,
    path = "/api/tests",
    tag = "Stability Tests",
    params(ClearAllQuery),
    responses(
        (status = 200, description = "All history cleared", body = ClearAllResponse)
    )
)]
async fn clear_all_tests(
    State(state): State<AppState>,
    Query(q): Query<ClearAllQuery>,
) -> Result<impl IntoResponse, ApiError> {
    let deleted = state
        .manager
        .clear_all_runs(q.clear_aliases.unwrap_or(false))
        .await?;
    Ok(Json(ClearAllResponse {
        deleted_runs: deleted,
    }))
}

/// Delete a single test run and its cascaded ping samples.
#[utoipa::path(
    delete,
    path = "/api/tests/{id}",
    tag = "Stability Tests",
    params(
        ("id" = String, Path, description = "Test run UUID")
    ),
    responses(
        (status = 204, description = "Run deleted"),
        (status = 404, description = "Test run not found", body = ErrorResponse)
    )
)]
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

#[derive(Deserialize, IntoParams)]
#[serde(rename_all = "camelCase")]
struct SamplesQuery {
    /// Optional downsampling target point count (preserves drops, roams, and local min/max spikes).
    max_points: Option<usize>,
}

/// Retrieve recorded ping samples for a run (with optional anomaly-preserving downsampling).
#[utoipa::path(
    get,
    path = "/api/tests/{id}/samples",
    tag = "Stability Tests",
    params(
        ("id" = String, Path, description = "Test run UUID"),
        SamplesQuery
    ),
    responses(
        (status = 200, description = "Ordered ping samples", body = Vec<PingSample>),
        (status = 404, description = "Test run not found", body = ErrorResponse)
    )
)]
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

/// Analyze a run for anomalies, 2-hop/3-hop fault attribution (Client Wi-Fi vs. Mesh Backhaul vs. ISP), roams, and periodicity.
#[utoipa::path(
    get,
    path = "/api/tests/{id}/analysis",
    tag = "Stability Tests",
    params(
        ("id" = String, Path, description = "Test run UUID")
    ),
    responses(
        (status = 200, description = "Diagnostic run analysis", body = RunAnalysis),
        (status = 404, description = "Test run not found", body = ErrorResponse)
    )
)]
async fn get_analysis(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<impl IntoResponse, ApiError> {
    let analysis = state.manager.analyze_run(&id).await?;
    Ok(Json(analysis))
}

#[derive(Deserialize, IntoParams)]
#[serde(rename_all = "camelCase")]
struct StreamQuery {
    /// Replay any samples with `seq > afterSeq` before live events to guarantee zero missed pings.
    after_seq: Option<u64>,
}

/// Subscribe to live telemetry (`sample` and `finished` events) for a test run via Server-Sent Events (SSE).
#[utoipa::path(
    get,
    path = "/api/tests/{id}/stream",
    tag = "Stability Tests",
    params(
        ("id" = String, Path, description = "Test run UUID"),
        StreamQuery
    ),
    responses(
        (status = 200, description = "SSE telemetry stream", content_type = "text/event-stream", body = TestEvent),
        (status = 404, description = "Test run not found", body = ErrorResponse)
    )
)]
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

#[derive(Deserialize, IntoParams)]
struct ExportQuery {
    /// Output format: `csv` (default) or `json`.
    format: Option<String>,
}

/// Download raw test run telemetry as CSV or JSON.
#[utoipa::path(
    get,
    path = "/api/tests/{id}/export",
    tag = "Stability Tests",
    params(
        ("id" = String, Path, description = "Test run UUID"),
        ExportQuery
    ),
    responses(
        (status = 200, description = "Downloadable CSV or JSON export", body = String),
        (status = 404, description = "Test run not found", body = ErrorResponse)
    )
)]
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
        let body = ErrorResponse {
            error: self.0.to_string(),
        };
        (status, Json(body)).into_response()
    }
}
