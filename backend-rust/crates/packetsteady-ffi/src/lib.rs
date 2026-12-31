//! C-ABI asynchronous FFI bridge embedding `packetsteady-core` directly inside Flutter
//! via `dart:ffi` + `NativeCallable.listener`.
//!
//! Works across Linux, Android, Windows, macOS, and iOS with zero open network ports
//! and zero blocking on the Flutter UI isolate.

use std::collections::HashMap;
use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::path::PathBuf;
use std::sync::{Arc, Mutex as StdMutex, OnceLock, RwLock as StdRwLock};

use packetsteady_core::{
    detect_default_gateway, BufferbloatEvent, ExternalWifiProvider, HybridIcmpProber,
    LinuxWifiProvider, ProbeMode, SqliteTestStore, TestConfig, TestEvent, TestSessionManager,
    WifiProvider, WifiSnapshot,
};
use serde::{Deserialize, Serialize};
use tokio::runtime::Runtime;
use tokio::sync::Mutex;
use tokio_util::sync::CancellationToken;
use tracing::info;
use tracing_subscriber::EnvFilter;
use uuid::Uuid;

/// Callback invoked from Tokio worker threads onto Dart's `NativeCallable.listener`.
///
/// For `ps_invoke_async`:
/// - `status == 1`: success; `payload` is a UTF-8 JSON string (caller must free via `ps_free_string`).
/// - `status == 0`: error; `payload` is a UTF-8 error message string (caller must free via `ps_free_string`).
///
/// For streaming functions (`ps_subscribe_test`, `ps_stream_bufferbloat`):
/// - `status == 0`: event JSON payload (caller must free via `ps_free_string`).
/// - `status == 1`: stream closed cleanly (`payload` is null).
/// - `status == 2`: error message string (caller must free via `ps_free_string`).
pub type PsCallback = extern "C" fn(status: u8, payload: *mut c_char);

static LAST_ERROR: OnceLock<StdMutex<Option<String>>> = OnceLock::new();
static TRACING_INIT: OnceLock<()> = OnceLock::new();

fn set_last_error(msg: impl Into<String>) {
    let lock = LAST_ERROR.get_or_init(|| StdMutex::new(None));
    if let Ok(mut guard) = lock.lock() {
        *guard = Some(msg.into());
    }
}

fn into_c_string(s: String) -> *mut c_char {
    // Strip interior NUL bytes defensively so CString::new never fails.
    let clean = if s.as_bytes().contains(&0) {
        s.replace('\0', "")
    } else {
        s
    };
    CString::new(clean)
        .unwrap_or_else(|_| CString::new("").unwrap())
        .into_raw()
}

unsafe fn from_c_str_opt(ptr: *const c_char) -> Option<String> {
    if ptr.is_null() {
        return None;
    }
    CStr::from_ptr(ptr)
        .to_str()
        .ok()
        .map(|s| s.to_string())
}

pub struct PsHandle {
    runtime: Runtime,
    manager: Arc<TestSessionManager>,
    external_wifi: Option<Arc<ExternalWifiProvider>>,
    default_gateway: Arc<StdRwLock<Option<String>>>,
    streams: Arc<Mutex<HashMap<String, CancellationToken>>>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct HealthResponse {
    status: &'static str,
    version: &'static str,
    probe_mode: ProbeMode,
    default_gateway: Option<String>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ClearAllResponse {
    deleted_runs: usize,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ExportDataResponse {
    filename: String,
    mime_type: &'static str,
    content: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct IdPayload {
    id: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ListRunsPayload {
    #[serde(default)]
    limit: Option<usize>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct GetSamplesPayload {
    id: String,
    #[serde(default)]
    max_points: Option<usize>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ComparePayload {
    id_a: String,
    id_b: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct UpsertAliasPayload {
    bssid: String,
    alias: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct DeleteAliasPayload {
    bssid: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ClearAllPayload {
    #[serde(default)]
    clear_aliases: bool,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ExportPayload {
    id: String,
    #[serde(default = "default_csv_format")]
    format: String,
}

fn default_csv_format() -> String {
    "csv".to_string()
}

/// Initializes an embedded `packetsteady-core` engine with its own Tokio runtime and WAL SQLite store.
///
/// - `db_path`: UTF-8 path to the SQLite database file (parent directories are created automatically).
/// - `use_external_wifi`: non-zero on platforms (Android/iOS/Windows/macOS) that push Wi-Fi snapshots
///   via `ps_set_wifi_snapshot`, or `0` on Linux to use `LinuxWifiProvider` (`iw` + `/proc/net/wireless`).
/// - `default_gateway_override`: optional UTF-8 IP string; if null/empty, falls back to OS detection.
///
/// Returns null on failure (call `ps_last_error()` for details).
#[no_mangle]
pub unsafe extern "C" fn ps_init(
    db_path: *const c_char,
    use_external_wifi: u8,
    default_gateway_override: *const c_char,
) -> *mut PsHandle {
    TRACING_INIT.get_or_init(|| {
        let filter = EnvFilter::try_from_default_env()
            .unwrap_or_else(|_| EnvFilter::new("info,packetsteady_core=info,packetsteady_ffi=info"));
        let _ = tracing_subscriber::fmt().with_env_filter(filter).try_init();
    });

    let Some(db_str) = from_c_str_opt(db_path).filter(|s| !s.trim().is_empty()) else {
        set_last_error("db_path must be a non-empty UTF-8 string");
        return std::ptr::null_mut();
    };

    let path = PathBuf::from(&db_str);
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            if let Err(e) = std::fs::create_dir_all(parent) {
                set_last_error(format!("Failed to create DB directory {}: {e}", parent.display()));
                return std::ptr::null_mut();
            }
        }
    }

    let store = match SqliteTestStore::open(&path) {
        Ok(s) => Arc::new(s),
        Err(e) => {
            set_last_error(format!("Failed to open SQLite DB {}: {e}", path.display()));
            return std::ptr::null_mut();
        }
    };

    let runtime = match tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .worker_threads(2)
        .thread_name("packetsteady-core")
        .build()
    {
        Ok(rt) => rt,
        Err(e) => {
            set_last_error(format!("Failed to create Tokio runtime: {e}"));
            return std::ptr::null_mut();
        }
    };

    let (wifi_provider, external_wifi): (Arc<dyn WifiProvider>, Option<Arc<ExternalWifiProvider>>) =
        if use_external_wifi != 0 {
            let ext = Arc::new(ExternalWifiProvider::new());
            (ext.clone() as Arc<dyn WifiProvider>, Some(ext))
        } else {
            (Arc::new(LinuxWifiProvider), None)
        };

    let gw_override = from_c_str_opt(default_gateway_override)
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());
    let detected_gw = gw_override.or_else(detect_default_gateway);

    let manager = runtime.block_on(async {
        let prober = Arc::new(HybridIcmpProber::new());
        Arc::new(TestSessionManager::with_wifi_provider(
            prober,
            store,
            wifi_provider,
        ))
    });

    info!(
        db = %path.display(),
        probe_mode = ?manager.probe_mode(),
        external_wifi = use_external_wifi != 0,
        gateway = ?detected_gw,
        "PacketSteady FFI engine initialized"
    );

    Box::into_raw(Box::new(PsHandle {
        runtime,
        manager,
        external_wifi,
        default_gateway: Arc::new(StdRwLock::new(detected_gw)),
        streams: Arc::new(Mutex::new(HashMap::new())),
    }))
}

/// Destroys a `PsHandle`, cancels active streams, and shuts down the embedded Tokio runtime.
#[no_mangle]
pub unsafe extern "C" fn ps_destroy(handle: *mut PsHandle) {
    if handle.is_null() {
        return;
    }
    let boxed = Box::from_raw(handle);
    let streams = Arc::clone(&boxed.streams);
    boxed.runtime.block_on(async move {
        let mut guard = streams.lock().await;
        for (_, token) in guard.drain() {
            token.cancel();
        }
    });
    drop(boxed);
}

/// Returns the last initialization error as a heap-allocated C string (or null if none).
/// Caller must free non-null return values via `ps_free_string`.
#[no_mangle]
pub extern "C" fn ps_last_error() -> *mut c_char {
    let lock = LAST_ERROR.get_or_init(|| StdMutex::new(None));
    let maybe = lock.lock().ok().and_then(|g| g.clone());
    match maybe {
        Some(msg) => into_c_string(msg),
        None => std::ptr::null_mut(),
    }
}

/// Frees a C string previously allocated by `packetsteady-ffi`.
#[no_mangle]
pub unsafe extern "C" fn ps_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        let _ = CString::from_raw(ptr);
    }
}

/// Feeds a platform-polled `WifiSnapshot` JSON object into the embedded `ExternalWifiProvider`.
/// Pass null or empty string to clear the Wi-Fi snapshot (e.g., when disconnected).
#[no_mangle]
pub unsafe extern "C" fn ps_set_wifi_snapshot(handle: *mut PsHandle, wifi_json: *const c_char) {
    if handle.is_null() {
        return;
    }
    let h = &*handle;
    let Some(ref ext) = h.external_wifi else {
        return;
    };

    match from_c_str_opt(wifi_json).filter(|s| !s.trim().is_empty()) {
        Some(json) => {
            if let Ok(snap) = serde_json::from_str::<WifiSnapshot>(&json) {
                ext.update(Some(snap));
            }
        }
        None => ext.update(None),
    }
}

/// Updates the detected default gateway IP (useful on Android/iOS when switching networks).
#[no_mangle]
pub unsafe extern "C" fn ps_set_default_gateway(handle: *mut PsHandle, gateway: *const c_char) {
    if handle.is_null() {
        return;
    }
    let h = &*handle;
    let next = from_c_str_opt(gateway)
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());
    if let Ok(mut guard) = h.default_gateway.write() {
        *guard = next;
    }
}

/// Executes any PacketSteady RPC command asynchronously on the embedded Tokio runtime.
/// Never blocks the calling thread; delivers `(1, result_json)` or `(0, error_msg)` via `callback`.
#[no_mangle]
pub unsafe extern "C" fn ps_invoke_async(
    handle: *mut PsHandle,
    cmd: *const c_char,
    payload_json: *const c_char,
    callback: PsCallback,
) {
    if handle.is_null() {
        callback(0, into_c_string("PacketSteady FFI handle is null".into()));
        return;
    }
    let Some(cmd_name) = from_c_str_opt(cmd) else {
        callback(0, into_c_string("Command name must be valid UTF-8".into()));
        return;
    };
    let payload_str = from_c_str_opt(payload_json).unwrap_or_else(|| "{}".to_string());

    let h = &*handle;
    let manager = Arc::clone(&h.manager);
    let default_gateway = Arc::clone(&h.default_gateway);

    h.runtime.spawn(async move {
        let res = dispatch_command(&manager, &default_gateway, &cmd_name, &payload_str).await;
        match res {
            Ok(json) => callback(1, into_c_string(json)),
            Err(err) => callback(0, into_c_string(err)),
        }
    });
}

async fn dispatch_command(
    manager: &Arc<TestSessionManager>,
    default_gateway: &Arc<StdRwLock<Option<String>>>,
    cmd: &str,
    payload: &str,
) -> Result<String, String> {
    match cmd {
        "health" => {
            let gw = default_gateway.read().ok().and_then(|g| g.clone());
            let resp = HealthResponse {
                status: "ok",
                version: env!("CARGO_PKG_VERSION"),
                probe_mode: manager.probe_mode(),
                default_gateway: gw,
            };
            serde_json::to_string(&resp).map_err(|e| e.to_string())
        }
        "get_wifi" => {
            let snap = manager.current_wifi().await;
            serde_json::to_string(&snap).map_err(|e| e.to_string())
        }
        "list_aliases" => {
            let list = manager.list_aliases().await.map_err(|e| e.to_string())?;
            serde_json::to_string(&list).map_err(|e| e.to_string())
        }
        "upsert_alias" => {
            let req: UpsertAliasPayload =
                serde_json::from_str(payload).map_err(|e| format!("Invalid payload: {e}"))?;
            let saved = manager
                .upsert_alias(req.bssid, req.alias)
                .await
                .map_err(|e| e.to_string())?;
            serde_json::to_string(&saved).map_err(|e| e.to_string())
        }
        "delete_alias" => {
            let req: DeleteAliasPayload =
                serde_json::from_str(payload).map_err(|e| format!("Invalid payload: {e}"))?;
            manager
                .delete_alias(req.bssid)
                .await
                .map_err(|e| e.to_string())?;
            Ok("null".to_string())
        }
        "list_runs" => {
            let req: ListRunsPayload = serde_json::from_str(payload).unwrap_or(ListRunsPayload {
                limit: Some(50),
            });
            let lim = req.limit.unwrap_or(50).clamp(1, 200);
            let runs = manager.list_runs(lim).await.map_err(|e| e.to_string())?;
            serde_json::to_string(&runs).map_err(|e| e.to_string())
        }
        "get_run" => {
            let req: IdPayload =
                serde_json::from_str(payload).map_err(|e| format!("Invalid payload: {e}"))?;
            let run = manager
                .get_run(&req.id)
                .await
                .map_err(|e| e.to_string())?
                .ok_or_else(|| format!("Test run '{}' not found", req.id))?;
            serde_json::to_string(&run).map_err(|e| e.to_string())
        }
        "start_test" => {
            let cfg: TestConfig =
                serde_json::from_str(payload).map_err(|e| format!("Invalid TestConfig: {e}"))?;
            let run = manager.start_test(cfg).await.map_err(|e| e.to_string())?;
            serde_json::to_string(&run).map_err(|e| e.to_string())
        }
        "stop_test" => {
            let req: IdPayload =
                serde_json::from_str(payload).map_err(|e| format!("Invalid payload: {e}"))?;
            let run = manager.stop_test(&req.id).await.map_err(|e| e.to_string())?;
            serde_json::to_string(&run).map_err(|e| e.to_string())
        }
        "delete_run" => {
            let req: IdPayload =
                serde_json::from_str(payload).map_err(|e| format!("Invalid payload: {e}"))?;
            let removed = manager
                .delete_run(&req.id)
                .await
                .map_err(|e| e.to_string())?;
            if removed {
                Ok("null".to_string())
            } else {
                Err(format!("Test run '{}' not found", req.id))
            }
        }
        "clear_all_runs" => {
            let req: ClearAllPayload = serde_json::from_str(payload).unwrap_or(ClearAllPayload {
                clear_aliases: false,
            });
            let deleted_runs = manager
                .clear_all_runs(req.clear_aliases)
                .await
                .map_err(|e| e.to_string())?;
            serde_json::to_string(&ClearAllResponse { deleted_runs }).map_err(|e| e.to_string())
        }
        "get_samples" => {
            let req: GetSamplesPayload =
                serde_json::from_str(payload).map_err(|e| format!("Invalid payload: {e}"))?;
            let samples = manager
                .get_samples(&req.id, req.max_points)
                .await
                .map_err(|e| e.to_string())?;
            serde_json::to_string(&samples).map_err(|e| e.to_string())
        }
        "get_analysis" => {
            let req: IdPayload =
                serde_json::from_str(payload).map_err(|e| format!("Invalid payload: {e}"))?;
            let analysis = manager
                .analyze_run(&req.id)
                .await
                .map_err(|e| e.to_string())?;
            serde_json::to_string(&analysis).map_err(|e| e.to_string())
        }
        "compare_runs" => {
            let req: ComparePayload =
                serde_json::from_str(payload).map_err(|e| format!("Invalid payload: {e}"))?;
            let cmp = manager
                .compare_runs(&req.id_a, &req.id_b)
                .await
                .map_err(|e| e.to_string())?;
            serde_json::to_string(&cmp).map_err(|e| e.to_string())
        }
        "export_run_data" => {
            let req: ExportPayload =
                serde_json::from_str(payload).map_err(|e| format!("Invalid payload: {e}"))?;
            let run = manager
                .get_run(&req.id)
                .await
                .map_err(|e| e.to_string())?
                .ok_or_else(|| format!("Test run '{}' not found", req.id))?;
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
            let short_id = &run.id[..8.min(run.id.len())];
            let is_json = req.format.eq_ignore_ascii_case("json");

            let resp = if is_json {
                let samples = manager
                    .get_samples(&req.id, None)
                    .await
                    .map_err(|e| e.to_string())?;
                let content = serde_json::to_string_pretty(&serde_json::json!({
                    "run": run,
                    "samples": samples,
                }))
                .map_err(|e| e.to_string())?;
                ExportDataResponse {
                    filename: format!("packetsteady-{safe_host}-{short_id}.json"),
                    mime_type: "application/json",
                    content,
                }
            } else {
                let content = manager
                    .export_csv(&req.id)
                    .await
                    .map_err(|e| e.to_string())?;
                ExportDataResponse {
                    filename: format!("packetsteady-{safe_host}-{short_id}.csv"),
                    mime_type: "text/csv",
                    content,
                }
            };
            serde_json::to_string(&resp).map_err(|e| e.to_string())
        }
        other => Err(format!("Unknown PacketSteady FFI command: '{other}'")),
    }
}

/// Subscribes to live `TestEvent` telemetry for an active run.
/// Returns a heap-allocated subscription ID (free via `ps_free_string`), which can be passed
/// to `ps_unsubscribe` to cancel early.
#[no_mangle]
pub unsafe extern "C" fn ps_subscribe_test(
    handle: *mut PsHandle,
    run_id: *const c_char,
    after_seq: u64,
    callback: PsCallback,
) -> *mut c_char {
    if handle.is_null() {
        callback(2, into_c_string("PacketSteady FFI handle is null".into()));
        return std::ptr::null_mut();
    }
    let Some(id) = from_c_str_opt(run_id) else {
        callback(2, into_c_string("run_id must be valid UTF-8".into()));
        return std::ptr::null_mut();
    };

    let h = &*handle;
    let sub_id = Uuid::new_v4().to_string();
    let cancel = CancellationToken::new();

    let manager = Arc::clone(&h.manager);
    let streams = Arc::clone(&h.streams);
    let sub_id_bg = sub_id.clone();
    let cancel_bg = cancel.clone();

    h.runtime.spawn(async move {
        streams
            .lock()
            .await
            .insert(sub_id_bg.clone(), cancel_bg.clone());

        let after = if after_seq == 0 {
            None
        } else {
            Some(after_seq)
        };

        match manager.subscribe(&id, after).await {
            Err(e) => {
                callback(2, into_c_string(e.to_string()));
            }
            Ok(None) => {
                if let Ok(Some(run)) = manager.get_run(&id).await {
                    if let Ok(json) = serde_json::to_string(&TestEvent::Finished { run }) {
                        callback(0, into_c_string(json));
                    }
                }
                callback(1, std::ptr::null_mut());
            }
            Ok(Some((backlog, run_snapshot, mut rx))) => {
                let duration_ms = run_snapshot
                    .config
                    .duration_secs
                    .map(|d| (d * 1000) as i64);
                let started_ms = run_snapshot.started_at_ms;

                for sample in backlog {
                    if cancel_bg.is_cancelled() {
                        break;
                    }
                    let elapsed_ms = sample.timestamp_ms.saturating_sub(started_ms).max(0);
                    let remaining_ms = duration_ms.map(|d| d.saturating_sub(elapsed_ms).max(0));
                    let evt = TestEvent::Sample {
                        run_id: run_snapshot.id.clone(),
                        sample,
                        summary: run_snapshot.summary.clone(),
                        elapsed_ms,
                        remaining_ms,
                    };
                    if let Ok(json) = serde_json::to_string(&evt) {
                        callback(0, into_c_string(json));
                    }
                }

                loop {
                    tokio::select! {
                        _ = cancel_bg.cancelled() => break,
                        msg = rx.recv() => {
                            match msg {
                                Ok(evt) => {
                                    let done = matches!(evt, TestEvent::Finished { .. });
                                    if let Ok(json) = serde_json::to_string(&evt) {
                                        callback(0, into_c_string(json));
                                    }
                                    if done {
                                        break;
                                    }
                                }
                                Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => continue,
                                Err(tokio::sync::broadcast::error::RecvError::Closed) => break,
                            }
                        }
                    }
                }

                callback(1, std::ptr::null_mut());
            }
        }

        streams.lock().await.remove(&sub_id_bg);
    });

    into_c_string(sub_id)
}

/// Streams a ~11s Bufferbloat (Idle -> Loaded -> Recovery) test.
/// Returns a heap-allocated subscription ID (free via `ps_free_string`).
#[no_mangle]
pub unsafe extern "C" fn ps_stream_bufferbloat(
    handle: *mut PsHandle,
    target: *const c_char,
    callback: PsCallback,
) -> *mut c_char {
    if handle.is_null() {
        callback(2, into_c_string("PacketSteady FFI handle is null".into()));
        return std::ptr::null_mut();
    }

    let clean_target = from_c_str_opt(target)
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "1.1.1.1".to_string());

    let h = &*handle;
    let sub_id = Uuid::new_v4().to_string();
    let cancel = CancellationToken::new();

    let manager = Arc::clone(&h.manager);
    let streams = Arc::clone(&h.streams);
    let sub_id_bg = sub_id.clone();
    let cancel_bg = cancel.clone();

    h.runtime.spawn(async move {
        streams
            .lock()
            .await
            .insert(sub_id_bg.clone(), cancel_bg.clone());

        let mut rx = manager.spawn_bufferbloat(clean_target);
        loop {
            tokio::select! {
                _ = cancel_bg.cancelled() => break,
                maybe_evt = rx.recv() => {
                    match maybe_evt {
                        Some(evt) => {
                            let done = matches!(
                                evt,
                                BufferbloatEvent::Completed { .. } | BufferbloatEvent::Error { .. }
                            );
                            if let Ok(json) = serde_json::to_string(&evt) {
                                callback(0, into_c_string(json));
                            }
                            if done {
                                break;
                            }
                        }
                        None => break,
                    }
                }
            }
        }

        callback(1, std::ptr::null_mut());
        streams.lock().await.remove(&sub_id_bg);
    });

    into_c_string(sub_id)
}

/// Cancels an active test or bufferbloat stream subscription.
#[no_mangle]
pub unsafe extern "C" fn ps_unsubscribe(handle: *mut PsHandle, sub_id: *const c_char) {
    if handle.is_null() {
        return;
    }
    let Some(id) = from_c_str_opt(sub_id) else {
        return;
    };
    let h = &*handle;
    let streams = Arc::clone(&h.streams);
    h.runtime.spawn(async move {
        if let Some(token) = streams.lock().await.remove(&id) {
            token.cancel();
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::mpsc;
    use std::time::Duration;

    static TEST_TX: OnceLock<StdMutex<Option<mpsc::Sender<(u8, String)>>>> = OnceLock::new();

    extern "C" fn test_callback(status: u8, payload: *mut c_char) {
        let text = if payload.is_null() {
            String::new()
        } else {
            unsafe {
                let s = CStr::from_ptr(payload).to_string_lossy().into_owned();
                ps_free_string(payload);
                s
            }
        };
        if let Some(lock) = TEST_TX.get() {
            if let Ok(guard) = lock.lock() {
                if let Some(ref tx) = *guard {
                    let _ = tx.send((status, text));
                }
            }
        }
    }

    fn invoke_sync(handle: *mut PsHandle, cmd: &str, payload: &str) -> (u8, String) {
        let (tx, rx) = mpsc::channel();
        let lock = TEST_TX.get_or_init(|| StdMutex::new(None));
        *lock.lock().unwrap() = Some(tx);

        let c_cmd = CString::new(cmd).unwrap();
        let c_payload = CString::new(payload).unwrap();
        unsafe {
            ps_invoke_async(handle, c_cmd.as_ptr(), c_payload.as_ptr(), test_callback);
        }
        rx.recv_timeout(Duration::from_secs(5))
            .expect("FFI callback timed out")
    }

    #[test]
    fn ffi_lifecycle_health_aliases_and_external_wifi() {
        let db_path = std::env::temp_dir().join(format!(
            "packetsteady-ffi-test-{}.db",
            Uuid::new_v4()
        ));
        let c_db = CString::new(db_path.to_string_lossy().as_ref()).unwrap();
        let c_gw = CString::new("192.168.1.1").unwrap();

        let handle = unsafe { ps_init(c_db.as_ptr(), 1, c_gw.as_ptr()) };
        assert!(!handle.is_null(), "ps_init failed");

        // 1. Health check reflects injected gateway
        let (ok, body) = invoke_sync(handle, "health", "{}");
        assert_eq!(ok, 1, "health failed: {body}");
        let health: serde_json::Value = serde_json::from_str(&body).unwrap();
        assert_eq!(health["status"], "ok");
        assert_eq!(health["defaultGateway"], "192.168.1.1");

        // 2. Push external Wi-Fi snapshot (simulating Android WifiManager)
        let wifi_json = CString::new(
            r#"{"interface":"wlan0","connected":true,"bssid":"aa:bb:cc:dd:ee:ff","ssid":"MeshHome","freqMhz":5180,"signalDbm":-52,"rxBitrateMbps":866.0,"txBitrateMbps":780.0}"#,
        )
        .unwrap();
        unsafe { ps_set_wifi_snapshot(handle, wifi_json.as_ptr()) };

        // 3. Upsert alias and verify get_wifi attaches alias + auto-derived band/channel
        let (ok, _) = invoke_sync(
            handle,
            "upsert_alias",
            r#"{"bssid":"aa:bb:cc:dd:ee:ff","alias":"Living Room Node"}"#,
        );
        assert_eq!(ok, 1);

        let (ok, wifi_body) = invoke_sync(handle, "get_wifi", "{}");
        assert_eq!(ok, 1);
        let wifi_val: serde_json::Value = serde_json::from_str(&wifi_body).unwrap();
        assert_eq!(wifi_val["bssid"], "AA:BB:CC:DD:EE:FF");
        assert_eq!(wifi_val["band"], "5 GHz");
        assert_eq!(wifi_val["channel"], 36);
        assert_eq!(wifi_val["nodeAlias"], "Living Room Node");

        // 4. List runs on fresh DB
        let (ok, runs_body) = invoke_sync(handle, "list_runs", r#"{"limit":10}"#);
        assert_eq!(ok, 1);
        let runs: Vec<serde_json::Value> = serde_json::from_str(&runs_body).unwrap();
        assert!(runs.is_empty());

        unsafe { ps_destroy(handle) };
        let _ = std::fs::remove_file(&db_path);
        let _ = std::fs::remove_file(format!("{}-wal", db_path.display()));
        let _ = std::fs::remove_file(format!("{}-shm", db_path.display()));
    }
}
