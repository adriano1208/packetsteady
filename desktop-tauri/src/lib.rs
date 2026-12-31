mod commands;

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::Arc;

use packetsteady_core::{
    detect_default_gateway, HybridIcmpProber, ProbeExecutor, SqliteTestStore, TestSessionManager,
};
use tauri::Manager;
use tokio::sync::Mutex;
use tokio_util::sync::CancellationToken;
use tracing::info;
use tracing_subscriber::EnvFilter;

pub struct DesktopState {
    pub manager: Arc<TestSessionManager>,
    pub default_gateway: Option<String>,
    pub streams: Arc<Mutex<HashMap<String, CancellationToken>>>,
}

fn resolve_db_path(app: &tauri::AppHandle) -> PathBuf {
    if let Ok(env_path) = std::env::var("PACKETSTEADY_DB") {
        if !env_path.trim().is_empty() {
            return PathBuf::from(env_path);
        }
    }

    // In dev mode, reuse the shared repo `data/packetsteady.db` so web & desktop share history seamlessly
    #[cfg(debug_assertions)]
    {
        let repo_db = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("..")
            .join("data")
            .join("packetsteady.db");
        if repo_db.parent().is_some_and(|p| p.exists()) {
            return repo_db;
        }
    }

    // In release builds, store cleanly in the OS user app data directory (~/.local/share/com.packetsteady.app/)
    app.path()
        .app_data_dir()
        .unwrap_or_else(|_| PathBuf::from("."))
        .join("packetsteady.db")
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let filter = EnvFilter::try_from_default_env()
        .unwrap_or_else(|_| EnvFilter::new("info,packetsteady_core=info,packetsteady_desktop=info"));
    let _ = tracing_subscriber::fmt().with_env_filter(filter).try_init();

    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .setup(|app| {
            let db_path = resolve_db_path(app.handle());
            if let Some(parent) = db_path.parent() {
                let _ = std::fs::create_dir_all(parent);
            }

            let store = Arc::new(
                SqliteTestStore::open(&db_path)
                    .map_err(|e| format!("Failed to open SQLite DB {}: {e}", db_path.display()))?,
            );

            let default_gateway = detect_default_gateway();

            // Both `HybridIcmpProber::new` (surge-ping Tokio reactor) and `TestSessionManager::new`
            // (background SQLite writer task) must be initialized inside Tauri's Tokio runtime.
            let (probe_mode, manager) = tauri::async_runtime::block_on(async {
                let prober = Arc::new(HybridIcmpProber::new());
                let mode = prober.mode();
                let manager = Arc::new(TestSessionManager::new(prober, store));
                (mode, manager)
            });

            info!(
                db = %db_path.display(),
                probe_mode = ?probe_mode,
                gateway = ?default_gateway,
                "PacketSteady Desktop initialized"
            );

            app.manage(DesktopState {
                manager,
                default_gateway,
                streams: Arc::new(Mutex::new(HashMap::new())),
            });

            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            commands::health,
            commands::get_wifi,
            commands::list_aliases,
            commands::upsert_alias,
            commands::delete_alias,
            commands::list_runs,
            commands::get_run,
            commands::start_test,
            commands::stop_test,
            commands::delete_run,
            commands::clear_all_runs,
            commands::get_samples,
            commands::get_analysis,
            commands::compare_runs,
            commands::subscribe_test,
            commands::stream_bufferbloat,
            commands::unsubscribe_stream,
            commands::export_run,
            commands::show_main_window,
        ])
        .run(tauri::generate_context!())
        .expect("error while running PacketSteady desktop application");
}
