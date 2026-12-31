use std::sync::Arc;

use packetsteady_core::{
    BssidAlias, BufferbloatEvent, CompareRunsResponse, PingSample, ProbeMode, RunAnalysis,
    TestConfig, TestEvent, TestRun, WifiSnapshot,
};
use serde::Serialize;
use tauri::ipc::Channel;
use tauri::{AppHandle, Manager, State};
use tauri_plugin_dialog::{DialogExt, FilePath};
use tokio::sync::oneshot;
use tokio_util::sync::CancellationToken;
use uuid::Uuid;

use crate::DesktopState;

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct HealthResponse {
    status: &'static str,
    version: &'static str,
    probe_mode: ProbeMode,
    default_gateway: Option<String>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ClearAllResponse {
    deleted_runs: usize,
}

#[tauri::command]
pub fn health(state: State<'_, DesktopState>) -> HealthResponse {
    HealthResponse {
        status: "ok",
        version: env!("CARGO_PKG_VERSION"),
        probe_mode: state.manager.probe_mode(),
        default_gateway: state.default_gateway.clone(),
    }
}

#[tauri::command]
pub async fn get_wifi(state: State<'_, DesktopState>) -> Result<Option<WifiSnapshot>, String> {
    Ok(state.manager.current_wifi().await)
}

#[tauri::command]
pub async fn list_aliases(state: State<'_, DesktopState>) -> Result<Vec<BssidAlias>, String> {
    state.manager.list_aliases().await.map_err(|e| e.to_string())
}

#[tauri::command]
pub async fn upsert_alias(
    state: State<'_, DesktopState>,
    bssid: String,
    alias: String,
) -> Result<BssidAlias, String> {
    state
        .manager
        .upsert_alias(bssid, alias)
        .await
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub async fn delete_alias(state: State<'_, DesktopState>, bssid: String) -> Result<(), String> {
    state
        .manager
        .delete_alias(bssid)
        .await
        .map(|_| ())
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub async fn list_runs(
    state: State<'_, DesktopState>,
    limit: Option<usize>,
) -> Result<Vec<TestRun>, String> {
    let lim = limit.unwrap_or(50).clamp(1, 200);
    state.manager.list_runs(lim).await.map_err(|e| e.to_string())
}

#[tauri::command]
pub async fn get_run(state: State<'_, DesktopState>, id: String) -> Result<TestRun, String> {
    state
        .manager
        .get_run(&id)
        .await
        .map_err(|e| e.to_string())?
        .ok_or_else(|| format!("Test run '{id}' not found"))
}

#[tauri::command]
pub async fn start_test(
    state: State<'_, DesktopState>,
    config: TestConfig,
) -> Result<TestRun, String> {
    state
        .manager
        .start_test(config)
        .await
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub async fn stop_test(state: State<'_, DesktopState>, id: String) -> Result<TestRun, String> {
    state
        .manager
        .stop_test(&id)
        .await
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub async fn delete_run(state: State<'_, DesktopState>, id: String) -> Result<(), String> {
    let removed = state
        .manager
        .delete_run(&id)
        .await
        .map_err(|e| e.to_string())?;
    if removed {
        Ok(())
    } else {
        Err(format!("Test run '{id}' not found"))
    }
}

#[tauri::command]
pub async fn clear_all_runs(
    state: State<'_, DesktopState>,
    clear_aliases: Option<bool>,
) -> Result<ClearAllResponse, String> {
    let deleted_runs = state
        .manager
        .clear_all_runs(clear_aliases.unwrap_or(false))
        .await
        .map_err(|e| e.to_string())?;
    Ok(ClearAllResponse { deleted_runs })
}

#[tauri::command]
pub async fn get_samples(
    state: State<'_, DesktopState>,
    id: String,
    max_points: Option<usize>,
) -> Result<Vec<PingSample>, String> {
    state
        .manager
        .get_samples(&id, max_points)
        .await
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub async fn get_analysis(
    state: State<'_, DesktopState>,
    id: String,
) -> Result<RunAnalysis, String> {
    state
        .manager
        .analyze_run(&id)
        .await
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub async fn compare_runs(
    state: State<'_, DesktopState>,
    id_a: String,
    id_b: String,
) -> Result<CompareRunsResponse, String> {
    state
        .manager
        .compare_runs(&id_a, &id_b)
        .await
        .map_err(|e| e.to_string())
}

/// Subscribe to a live test run using a Tauri v2 typed IPC Channel (replaces HTTP SSE in desktop mode).
#[tauri::command]
pub async fn subscribe_test(
    state: State<'_, DesktopState>,
    id: String,
    after_seq: Option<u64>,
    on_event: Channel<TestEvent>,
) -> Result<String, String> {
    let sub_id = Uuid::new_v4().to_string();
    let cancel = CancellationToken::new();

    match state
        .manager
        .subscribe(&id, after_seq)
        .await
        .map_err(|e| e.to_string())?
    {
        None => {
            if let Some(run) = state.manager.get_run(&id).await.map_err(|e| e.to_string())? {
                let _ = on_event.send(TestEvent::Finished { run });
            }
            Ok(sub_id)
        }
        Some((backlog, run_snapshot, mut rx)) => {
            state
                .streams
                .lock()
                .await
                .insert(sub_id.clone(), cancel.clone());

            let streams = Arc::clone(&state.streams);
            let sub_id_bg = sub_id.clone();

            tauri::async_runtime::spawn(async move {
                let duration_ms = run_snapshot.config.duration_secs.map(|d| (d * 1000) as i64);
                let started_ms = run_snapshot.started_at_ms;

                for sample in backlog {
                    if cancel.is_cancelled() {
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
                    if on_event.send(evt).is_err() {
                        break;
                    }
                }

                loop {
                    tokio::select! {
                        _ = cancel.cancelled() => break,
                        msg = rx.recv() => {
                            match msg {
                                Ok(evt) => {
                                    let done = matches!(evt, TestEvent::Finished { .. });
                                    if on_event.send(evt).is_err() || done {
                                        break;
                                    }
                                }
                                Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => continue,
                                Err(tokio::sync::broadcast::error::RecvError::Closed) => break,
                            }
                        }
                    }
                }

                streams.lock().await.remove(&sub_id_bg);
            });

            Ok(sub_id)
        }
    }
}

/// Stream a ~11s Bufferbloat (Idle -> Loaded -> Recovery) test over a Tauri v2 IPC Channel.
#[tauri::command]
pub async fn stream_bufferbloat(
    state: State<'_, DesktopState>,
    target: String,
    on_event: Channel<BufferbloatEvent>,
) -> Result<String, String> {
    let clean_target = if target.trim().is_empty() {
        "1.1.1.1".to_string()
    } else {
        target.trim().to_string()
    };

    let sub_id = Uuid::new_v4().to_string();
    let cancel = CancellationToken::new();
    state
        .streams
        .lock()
        .await
        .insert(sub_id.clone(), cancel.clone());

    let mut rx = state.manager.spawn_bufferbloat(clean_target);
    let streams = Arc::clone(&state.streams);
    let sub_id_bg = sub_id.clone();

    tauri::async_runtime::spawn(async move {
        loop {
            tokio::select! {
                _ = cancel.cancelled() => break,
                maybe_evt = rx.recv() => {
                    match maybe_evt {
                        Some(evt) => {
                            let done = matches!(
                                evt,
                                BufferbloatEvent::Completed { .. } | BufferbloatEvent::Error { .. }
                            );
                            if on_event.send(evt).is_err() || done {
                                break;
                            }
                        }
                        None => break,
                    }
                }
            }
        }
        streams.lock().await.remove(&sub_id_bg);
    });

    Ok(sub_id)
}

#[tauri::command]
pub async fn unsubscribe_stream(
    state: State<'_, DesktopState>,
    subscription_id: String,
) -> Result<(), String> {
    if let Some(token) = state.streams.lock().await.remove(&subscription_id) {
        token.cancel();
    }
    Ok(())
}

/// Export a run as CSV or JSON using the native OS Save dialog.
#[tauri::command]
pub async fn export_run(
    app: AppHandle,
    state: State<'_, DesktopState>,
    id: String,
    format: String,
) -> Result<bool, String> {
    let run = state
        .manager
        .get_run(&id)
        .await
        .map_err(|e| e.to_string())?
        .ok_or_else(|| format!("Test run '{id}' not found"))?;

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

    let is_json = format.eq_ignore_ascii_case("json");
    let (ext, filter_name, contents) = if is_json {
        let samples = state
            .manager
            .get_samples(&id, None)
            .await
            .map_err(|e| e.to_string())?;
        let body = serde_json::to_string_pretty(&serde_json::json!({
            "run": run,
            "samples": samples,
        }))
        .map_err(|e| e.to_string())?;
        ("json", "JSON", body)
    } else {
        let csv = state
            .manager
            .export_csv(&id)
            .await
            .map_err(|e| e.to_string())?;
        ("csv", "CSV", csv)
    };

    let default_name = format!("packetsteady-{safe_host}-{short_id}.{ext}");
    let (tx, rx) = oneshot::channel::<Option<FilePath>>();

    app.dialog()
        .file()
        .set_title(format!("Export PacketSteady {filter_name}"))
        .set_file_name(&default_name)
        .add_filter(filter_name, &[ext])
        .save_file(move |file_path| {
            let _ = tx.send(file_path);
        });

    let chosen = rx.await.map_err(|_| "Save dialog closed unexpectedly".to_string())?;
    let Some(file_path) = chosen else {
        return Ok(false);
    };

    let path = file_path
        .into_path()
        .map_err(|e| format!("Invalid destination path: {e}"))?;

    tokio::fs::write(&path, contents)
        .await
        .map_err(|e| format!("Failed to write {}: {e}", path.display()))?;

    Ok(true)
}

#[tauri::command]
pub fn show_main_window(app: AppHandle) {
    if let Some(window) = app.get_webview_window("main") {
        if !window.is_visible().unwrap_or(false) {
            let _ = window.show();
            let _ = window.set_focus();
        }
    }
}
