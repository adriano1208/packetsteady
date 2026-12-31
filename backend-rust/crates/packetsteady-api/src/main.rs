mod routes;

use std::net::SocketAddr;
use std::path::PathBuf;
use std::sync::Arc;

use axum::http::Method;
use packetsteady_core::{
    detect_default_gateway, HybridIcmpProber, SqliteTestStore, TestSessionManager,
};
use tower_http::cors::{Any, CorsLayer};
use tower_http::services::{ServeDir, ServeFile};
use tracing::info;

#[derive(Clone)]
pub struct AppState {
    pub manager: Arc<TestSessionManager>,
    pub default_gateway: Option<String>,
}

#[tokio::main]
async fn main() {
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| "packetsteady_api=info,packetsteady_core=info".into()),
        )
        .init();

    let port: u16 = std::env::var("PACKETSTEADY_PORT")
        .ok()
        .and_then(|v| v.parse().ok())
        .unwrap_or(3001);

    let db_path = std::env::var("PACKETSTEADY_DB")
        .map(PathBuf::from)
        .unwrap_or_else(|_| {
            if PathBuf::from("../web-svelte").exists() {
                PathBuf::from("../data/packetsteady.db")
            } else {
                PathBuf::from("data/packetsteady.db")
            }
        });

    let store = Arc::new(
        SqliteTestStore::open(&db_path)
            .unwrap_or_else(|e| panic!("Failed to initialize SQLite at {}: {e}", db_path.display())),
    );
    let prober = Arc::new(HybridIcmpProber::new());
    let manager = Arc::new(TestSessionManager::new(prober, store));
    let default_gateway = detect_default_gateway();

    info!(
        db = %db_path.display(),
        probe_mode = ?manager.probe_mode(),
        default_gateway = ?default_gateway,
        "PacketSteady engine ready"
    );

    let state = AppState {
        manager,
        default_gateway,
    };

    let cors = CorsLayer::new()
        .allow_origin(Any)
        .allow_methods([Method::GET, Method::POST, Method::DELETE, Method::OPTIONS])
        .allow_headers(Any);

    let mut app = routes::api_router(state).layer(cors);

    // Serve built Svelte 5 SPA assets in production if present
    let static_dir = std::env::var("PACKETSTEADY_STATIC_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|_| {
            let parent_dist = PathBuf::from("../web-svelte/dist");
            if parent_dist.join("index.html").exists() {
                parent_dist
            } else {
                PathBuf::from("web-svelte/dist")
            }
        });

    if static_dir.join("index.html").exists() {
        info!(dir = %static_dir.display(), "Serving Svelte 5 production bundle");
        let serve = ServeDir::new(&static_dir)
            .not_found_service(ServeFile::new(static_dir.join("index.html")));
        app = app.fallback_service(serve);
    }

    let addr = SocketAddr::from(([127, 0, 0, 1], port));
    let listener = tokio::net::TcpListener::bind(addr)
        .await
        .expect("Failed to bind TCP listener");

    info!("PacketSteady API listening on http://{addr}");
    info!("Interactive Scalar API docs available at http://{addr}/docs");
    axum::serve(listener, app)
        .await
        .expect("Axum server exited unexpectedly");
}
