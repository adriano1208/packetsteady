use std::collections::{HashMap, VecDeque};
use std::net::IpAddr;
use std::sync::Arc;
use std::time::{Duration, Instant};

use chrono::Utc;
use tokio::sync::{broadcast, mpsc, RwLock};
use tokio::time::MissedTickBehavior;
use tokio_util::sync::CancellationToken;
use tracing::{error, info};
use uuid::Uuid;

use crate::anomalies::{analyze_samples, RunAnalysis};
use crate::bufferbloat::{run_bufferbloat_test, BufferbloatEvent};
use crate::error::CoreError;
use crate::models::{
    CompareRunsResponse, PingSample, ProbeMode, RunComparisonDeltas, StabilitySummary, TestConfig,
    TestEvent, TestRun, TestStatus,
};
use crate::probe::ProbeExecutor;
use crate::stats::StatisticsEngine;
use crate::storage::{downsample_preserving_anomalies, TestStore};
use crate::wifi::{BssidAlias, LinuxWifiProvider, WifiProvider, WifiSnapshot};

const MAX_LIVE_MEMORY_SAMPLES: usize = 5_000;

struct ActiveSession {
    run: TestRun,
    cancel: CancellationToken,
    tx: broadcast::Sender<TestEvent>,
    samples: VecDeque<PingSample>,
    evicted_to_disk: bool,
}

enum PersistOp {
    Samples {
        run_id: String,
        samples: Vec<PingSample>,
        run_snapshot: TestRun,
    },
    Finalize {
        run: TestRun,
    },
}

/// Coordinates active stability test sessions, live telemetry broadcasts, Wi-Fi monitoring,
/// dual-target mesh isolation, anomaly analysis, bufferbloat runs, and non-blocking SQLite writes.
pub struct TestSessionManager {
    prober: Arc<dyn ProbeExecutor>,
    store: Arc<dyn TestStore>,
    wifi_provider: Arc<dyn WifiProvider>,
    active: Arc<RwLock<HashMap<String, ActiveSession>>>,
    alias_cache: Arc<RwLock<Option<HashMap<String, String>>>>,
    persist_tx: mpsc::UnboundedSender<PersistOp>,
}

impl TestSessionManager {
    pub fn new(prober: Arc<dyn ProbeExecutor>, store: Arc<dyn TestStore>) -> Self {
        Self::with_wifi_provider(prober, store, Arc::new(LinuxWifiProvider))
    }

    pub fn with_wifi_provider(
        prober: Arc<dyn ProbeExecutor>,
        store: Arc<dyn TestStore>,
        wifi_provider: Arc<dyn WifiProvider>,
    ) -> Self {
        if let Err(e) = store.mark_stale_running_as_stopped() {
            error!("Failed to mark stale running tests as stopped: {e}");
        }

        let (persist_tx, mut persist_rx) = mpsc::unbounded_channel::<PersistOp>();
        let store_bg = Arc::clone(&store);

        // Background writer task ensures SQLite commits never add jitter to the ping loop.
        tokio::spawn(async move {
            while let Some(op) = persist_rx.recv().await {
                match op {
                    PersistOp::Samples {
                        run_id,
                        samples,
                        run_snapshot,
                    } => {
                        let s = Arc::clone(&store_bg);
                        let _ = tokio::task::spawn_blocking(move || {
                            if let Err(e) = s.insert_samples(&run_id, &samples) {
                                error!("Failed to persist samples for {run_id}: {e}");
                            }
                            if let Err(e) = s.update_run(&run_snapshot) {
                                error!("Failed to update run snapshot for {run_id}: {e}");
                            }
                        })
                        .await;
                    }
                    PersistOp::Finalize { run } => {
                        let s = Arc::clone(&store_bg);
                        let _ = tokio::task::spawn_blocking(move || {
                            if let Err(e) = s.update_run(&run) {
                                error!("Failed to finalize run {}: {e}", run.id);
                            }
                        })
                        .await;
                    }
                }
            }
        });

        Self {
            prober,
            store,
            wifi_provider,
            active: Arc::new(RwLock::new(HashMap::new())),
            alias_cache: Arc::new(RwLock::new(None)),
            persist_tx,
        }
    }

    pub fn probe_mode(&self) -> ProbeMode {
        self.prober.mode()
    }

    async fn cached_alias_map(&self) -> Result<HashMap<String, String>, CoreError> {
        {
            let guard = self.alias_cache.read().await;
            if let Some(ref map) = *guard {
                return Ok(map.clone());
            }
        }
        let store = Arc::clone(&self.store);
        let map = tokio::task::spawn_blocking(move || store.alias_map())
            .await
            .map_err(|e| CoreError::Storage(e.to_string()))??;
        *self.alias_cache.write().await = Some(map.clone());
        Ok(map)
    }

    /// Poll live Wi-Fi radio telemetry and attach any user-configured mesh node alias.
    pub async fn current_wifi(&self) -> Option<WifiSnapshot> {
        let mut snap = self.wifi_provider.poll_snapshot(None).await?;
        if let Some(ref bssid) = snap.bssid {
            if let Ok(map) = self.cached_alias_map().await {
                snap.node_alias = map.get(bssid).cloned();
            }
        }
        Some(snap)
    }

    pub async fn list_aliases(&self) -> Result<Vec<BssidAlias>, CoreError> {
        let store = Arc::clone(&self.store);
        tokio::task::spawn_blocking(move || store.list_aliases())
            .await
            .map_err(|e| CoreError::Storage(e.to_string()))?
    }

    pub async fn upsert_alias(&self, bssid: String, alias: String) -> Result<BssidAlias, CoreError> {
        let store = Arc::clone(&self.store);
        let saved = tokio::task::spawn_blocking(move || store.upsert_alias(&bssid, &alias))
            .await
            .map_err(|e| CoreError::Storage(e.to_string()))??;
        *self.alias_cache.write().await = None;
        Ok(saved)
    }

    pub async fn delete_alias(&self, bssid: String) -> Result<bool, CoreError> {
        let store = Arc::clone(&self.store);
        let deleted = tokio::task::spawn_blocking(move || store.delete_alias(&bssid))
            .await
            .map_err(|e| CoreError::Storage(e.to_string()))??;
        *self.alias_cache.write().await = None;
        Ok(deleted)
    }

    /// Validate config, resolve target (and optional gateway), persist initial record, and launch ping loop.
    pub async fn start_test(&self, mut config: TestConfig) -> Result<TestRun, CoreError> {
        config.target_host = config.target_host.trim().to_string();
        config.gateway_host = config
            .gateway_host
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(|s| s.to_string());
        config.mesh_node_host = config
            .mesh_node_host
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(|s| s.to_string());

        // Avoid redundant hops if they match primary target or gateway
        if config.gateway_host.as_deref() == Some(config.target_host.as_str()) {
            config.gateway_host = None;
        }
        if config.mesh_node_host.as_deref() == Some(config.target_host.as_str())
            || (config.mesh_node_host.is_some() && config.mesh_node_host == config.gateway_host)
        {
            config.mesh_node_host = None;
        }

        config.validate()?;

        let resolved_ip = self.prober.resolve(&config.target_host).await?;
        let gateway_ip: Option<IpAddr> = match &config.gateway_host {
            Some(gw) => Some(self.prober.resolve(gw).await?),
            None => None,
        };
        let mesh_node_ip: Option<IpAddr> = match &config.mesh_node_host {
            Some(node) => Some(self.prober.resolve(node).await?),
            None => None,
        };

        let wifi_iface = self.wifi_provider.detect_interface().await;
        let initial_wifi = match wifi_iface.as_deref() {
            Some(iface) => self.wifi_provider.poll_snapshot(Some(iface)).await,
            None if self.wifi_provider.is_push_based() => self.wifi_provider.poll_snapshot(None).await,
            None => None,
        };

        let now_ms = Utc::now().timestamp_millis();
        let id = Uuid::new_v4().to_string();

        let run = TestRun {
            id: id.clone(),
            config: config.clone(),
            resolved_ip: Some(resolved_ip.to_string()),
            gateway_resolved_ip: gateway_ip.map(|ip| ip.to_string()),
            mesh_node_resolved_ip: mesh_node_ip.map(|ip| ip.to_string()),
            wifi_ssid: initial_wifi.as_ref().and_then(|w| w.ssid.clone()),
            status: TestStatus::Running,
            started_at_ms: now_ms,
            ended_at_ms: None,
            summary: StabilitySummary::default(),
        };

        {
            let store = Arc::clone(&self.store);
            let run_clone = run.clone();
            tokio::task::spawn_blocking(move || store.create_run(&run_clone))
                .await
                .map_err(|e| CoreError::Storage(e.to_string()))??;
        }

        let cancel = CancellationToken::new();
        let (tx, _) = broadcast::channel(128);

        {
            let mut active = self.active.write().await;
            active.insert(
                id.clone(),
                ActiveSession {
                    run: run.clone(),
                    cancel: cancel.clone(),
                    tx: tx.clone(),
                    samples: VecDeque::with_capacity(256),
                    evicted_to_disk: false,
                },
            );
        }

        info!(
            run_id = %id,
            target = %config.target_host,
            protocol = ?config.protocol,
            gateway = ?config.gateway_host,
            wifi_iface = ?wifi_iface,
            "Started network stability test"
        );

        let prober = Arc::clone(&self.prober);
        let wifi_provider = Arc::clone(&self.wifi_provider);
        let active_map = Arc::clone(&self.active);
        let persist_tx = self.persist_tx.clone();
        let run_id = id.clone();

        tokio::spawn(async move {
            let mut stats = StatisticsEngine::new();
            let mut interval = tokio::time::interval(Duration::from_millis(config.interval_ms));
            interval.set_missed_tick_behavior(MissedTickBehavior::Skip);

            let timeout = Duration::from_millis(config.timeout_ms);
            let duration_limit = config.duration_secs.map(Duration::from_secs);
            let tcp_port = config.tcp_port.unwrap_or(443);
            let start_instant = Instant::now();

            let mut seq: u64 = 0;
            let mut pending_batch: Vec<PingSample> = Vec::with_capacity(16);
            let mut last_flush = Instant::now();
            let mut last_wifi = initial_wifi;
            let mut last_wifi_poll = Instant::now();

            let final_status = loop {
                tokio::select! {
                    biased;
                    _ = cancel.cancelled() => {
                        break TestStatus::Stopped;
                    }
                    _ = interval.tick() => {
                        if let Some(limit) = duration_limit {
                            if start_instant.elapsed() >= limit {
                                break TestStatus::Completed;
                            }
                        }

                        seq += 1;
                        let seq16 = (seq & 0xFFFF) as u16;

                        // Refresh Wi-Fi radio telemetry roughly every 2 seconds alongside probes
                        let can_poll_wifi =
                            wifi_iface.is_some() || wifi_provider.is_push_based();
                        let should_poll_wifi = can_poll_wifi
                            && (seq == 1 || last_wifi_poll.elapsed() >= Duration::from_millis(1900));

                        let probe_future = async {
                            let primary_fut = prober.probe(
                                resolved_ip,
                                config.protocol,
                                tcp_port,
                                seq16,
                                timeout,
                                config.packet_size_bytes,
                            );
                            let gw_fut = async {
                                match gateway_ip {
                                    Some(gw_ip) => {
                                        Some(prober.ping(gw_ip, seq16, timeout, 32).await)
                                    }
                                    None => None,
                                }
                            };
                            let node_fut = async {
                                match mesh_node_ip {
                                    Some(n_ip) => {
                                        Some(prober.ping(n_ip, seq16, timeout, 32).await)
                                    }
                                    None => None,
                                }
                            };
                            let wifi_fut = async {
                                if should_poll_wifi {
                                    wifi_provider.poll_snapshot(wifi_iface.as_deref()).await
                                } else {
                                    None
                                }
                            };
                            tokio::join!(primary_fut, gw_fut, node_fut, wifi_fut)
                        };

                        let (probe_res, gw_res, node_res, maybe_wifi) = tokio::select! {
                            biased;
                            _ = cancel.cancelled() => {
                                break TestStatus::Stopped;
                            }
                            res = probe_future => res,
                        };

                        if let Some(w) = maybe_wifi {
                            last_wifi = Some(w);
                            last_wifi_poll = Instant::now();
                        }

                        let wifi_ref = last_wifi.as_ref().filter(|w| w.connected);

                        let sample = PingSample {
                            seq,
                            timestamp_ms: Utc::now().timestamp_millis(),
                            rtt_ms: probe_res.rtt_ms,
                            status: probe_res.status,
                            ttl: probe_res.ttl,
                            error: probe_res.error,
                            gateway_rtt_ms: gw_res.as_ref().and_then(|g| g.rtt_ms),
                            gateway_status: gw_res.as_ref().map(|g| g.status),
                            mesh_node_rtt_ms: node_res.as_ref().and_then(|n| n.rtt_ms),
                            mesh_node_status: node_res.as_ref().map(|n| n.status),
                            wifi_bssid: wifi_ref.and_then(|w| w.bssid.clone()),
                            wifi_signal_dbm: wifi_ref.and_then(|w| w.signal_dbm),
                            wifi_freq_mhz: wifi_ref.and_then(|w| w.freq_mhz),
                            wifi_band: wifi_ref.and_then(|w| w.band.clone()),
                            wifi_tx_mbps: wifi_ref.and_then(|w| w.tx_bitrate_mbps),
                            wifi_rx_mbps: wifi_ref.and_then(|w| w.rx_bitrate_mbps),
                        };

                        let summary = stats.record(&sample);
                        let elapsed = start_instant.elapsed();
                        let elapsed_ms = elapsed.as_millis() as i64;
                        let remaining_ms = duration_limit.map(|lim| {
                            lim.saturating_sub(elapsed).as_millis() as i64
                        });

                        let run_snapshot = {
                            let mut active = active_map.write().await;
                            if let Some(session) = active.get_mut(&run_id) {
                                session.run.summary = summary.clone();
                                if session.run.wifi_ssid.is_none() {
                                    session.run.wifi_ssid = wifi_ref.and_then(|w| w.ssid.clone());
                                }
                                if session.samples.len() >= MAX_LIVE_MEMORY_SAMPLES {
                                    session.samples.pop_front();
                                    session.evicted_to_disk = true;
                                }
                                session.samples.push_back(sample.clone());
                                Some(session.run.clone())
                            } else {
                                None
                            }
                        };

                        let _ = tx.send(TestEvent::Sample {
                            run_id: run_id.clone(),
                            sample: sample.clone(),
                            summary,
                            elapsed_ms,
                            remaining_ms,
                        });

                        pending_batch.push(sample);

                        if pending_batch.len() >= 5 || last_flush.elapsed() >= Duration::from_secs(2) {
                            if let Some(snapshot) = run_snapshot {
                                let batch = std::mem::take(&mut pending_batch);
                                let _ = persist_tx.send(PersistOp::Samples {
                                    run_id: run_id.clone(),
                                    samples: batch,
                                    run_snapshot: snapshot,
                                });
                                last_flush = Instant::now();
                            }
                        }

                        if let Some(limit) = duration_limit {
                            if start_instant.elapsed() >= limit {
                                break TestStatus::Completed;
                            }
                        }
                    }
                }
            };

            let ended_at_ms = Utc::now().timestamp_millis();
            let final_summary = stats.summary();

            let final_run = {
                let mut active = active_map.write().await;
                if let Some(mut session) = active.remove(&run_id) {
                    session.run.status = final_status;
                    session.run.ended_at_ms = Some(ended_at_ms);
                    session.run.summary = final_summary;
                    Some(session.run)
                } else {
                    None
                }
            };

            if let Some(run_done) = final_run {
                if !pending_batch.is_empty() {
                    let _ = persist_tx.send(PersistOp::Samples {
                        run_id: run_id.clone(),
                        samples: pending_batch,
                        run_snapshot: run_done.clone(),
                    });
                }
                let _ = persist_tx.send(PersistOp::Finalize {
                    run: run_done.clone(),
                });
                let _ = tx.send(TestEvent::Finished { run: run_done });
            }

            info!(run_id = %run_id, status = ?final_status, "Stability test finished");
        });

        Ok(run)
    }

    pub async fn stop_test(&self, id: &str) -> Result<TestRun, CoreError> {
        let maybe_cancel = {
            let active = self.active.read().await;
            active.get(id).map(|s| (s.cancel.clone(), s.run.clone()))
        };

        if let Some((cancel, mut run_snapshot)) = maybe_cancel {
            cancel.cancel();
            run_snapshot.status = TestStatus::Stopped;
            run_snapshot.ended_at_ms = Some(Utc::now().timestamp_millis());
            Ok(run_snapshot)
        } else if let Some(run) = self.get_run(id).await? {
            Ok(run)
        } else {
            Err(CoreError::NotFound(id.to_string()))
        }
    }

    pub async fn subscribe(
        &self,
        id: &str,
        after_seq: Option<u64>,
    ) -> Result<Option<(Vec<PingSample>, TestRun, broadcast::Receiver<TestEvent>)>, CoreError> {
        let active = self.active.read().await;
        if let Some(session) = active.get(id) {
            let backlog = match after_seq {
                Some(min_seq) => session
                    .samples
                    .iter()
                    .filter(|s| s.seq > min_seq)
                    .cloned()
                    .collect(),
                None => Vec::new(),
            };
            return Ok(Some((backlog, session.run.clone(), session.tx.subscribe())));
        }
        drop(active);

        if self.get_run(id).await?.is_some() {
            Ok(None)
        } else {
            Err(CoreError::NotFound(id.to_string()))
        }
    }

    pub async fn get_run(&self, id: &str) -> Result<Option<TestRun>, CoreError> {
        {
            let active = self.active.read().await;
            if let Some(session) = active.get(id) {
                return Ok(Some(session.run.clone()));
            }
        }
        let store = Arc::clone(&self.store);
        let id = id.to_string();
        tokio::task::spawn_blocking(move || store.get_run(&id))
            .await
            .map_err(|e| CoreError::Storage(e.to_string()))?
    }

    pub async fn list_runs(&self, limit: usize) -> Result<Vec<TestRun>, CoreError> {
        let store = Arc::clone(&self.store);
        let mut runs = tokio::task::spawn_blocking(move || store.list_runs(limit))
            .await
            .map_err(|e| CoreError::Storage(e.to_string()))??;

        let active = self.active.read().await;
        for run in &mut runs {
            if let Some(session) = active.get(&run.id) {
                *run = session.run.clone();
            }
        }
        Ok(runs)
    }

    pub async fn get_samples(
        &self,
        id: &str,
        max_points: Option<usize>,
    ) -> Result<Vec<PingSample>, CoreError> {
        {
            let active = self.active.read().await;
            if let Some(session) = active.get(id) {
                if !session.evicted_to_disk {
                    let (front, back) = session.samples.as_slices();
                    return Ok(match max_points {
                        Some(limit) if limit > 0 && session.samples.len() > limit => {
                            if back.is_empty() {
                                downsample_preserving_anomalies(front, limit)
                            } else {
                                let all: Vec<PingSample> =
                                    session.samples.iter().cloned().collect();
                                downsample_preserving_anomalies(&all, limit)
                            }
                        }
                        _ => session.samples.iter().cloned().collect(),
                    });
                }
            }
        }

        let store = Arc::clone(&self.store);
        let id = id.to_string();
        tokio::task::spawn_blocking(move || store.get_samples(&id, max_points))
            .await
            .map_err(|e| CoreError::Storage(e.to_string()))?
    }

    /// Run anomaly, Mesh-vs-WAN spike attribution, Wi-Fi roaming, and periodicity analysis on a run.
    pub async fn analyze_run(&self, id: &str) -> Result<RunAnalysis, CoreError> {
        let aliases = self.cached_alias_map().await?;

        // Fast zero-clone path when analyzing an active in-memory run
        {
            let active = self.active.read().await;
            if let Some(session) = active.get(id) {
                if !session.evicted_to_disk {
                    let (front, back) = session.samples.as_slices();
                    if back.is_empty() {
                        return Ok(analyze_samples(front, &aliases));
                    }
                }
            }
        }

        self.get_run(id)
            .await?
            .ok_or_else(|| CoreError::NotFound(id.to_string()))?;

        let samples = self.get_samples(id, None).await?;
        Ok(analyze_samples(&samples, &aliases))
    }

    /// Side-by-side comparison of two runs (Run B relative to Run A: negative latency/jitter deltas = improvement).
    pub async fn compare_runs(
        &self,
        id_a: &str,
        id_b: &str,
    ) -> Result<CompareRunsResponse, CoreError> {
        let run_a = self
            .get_run(id_a)
            .await?
            .ok_or_else(|| CoreError::NotFound(id_a.to_string()))?;
        let run_b = self
            .get_run(id_b)
            .await?
            .ok_or_else(|| CoreError::NotFound(id_b.to_string()))?;

        let samples_a = self.get_samples(id_a, Some(1500)).await?;
        let samples_b = self.get_samples(id_b, Some(1500)).await?;

        let diff_opt = |a: Option<f64>, b: Option<f64>| match (a, b) {
            (Some(va), Some(vb)) => Some(((vb - va) * 100.0).round() / 100.0),
            _ => None,
        };

        let deltas = RunComparisonDeltas {
            rating_delta: ((run_b.summary.rating.score - run_a.summary.rating.score) * 10.0)
                .round()
                / 10.0,
            mean_rtt_delta_ms: diff_opt(run_a.summary.mean_rtt_ms, run_b.summary.mean_rtt_ms),
            p95_rtt_delta_ms: diff_opt(run_a.summary.p95_rtt_ms, run_b.summary.p95_rtt_ms),
            p99_rtt_delta_ms: diff_opt(run_a.summary.p99_rtt_ms, run_b.summary.p99_rtt_ms),
            jitter_delta_ms: diff_opt(run_a.summary.jitter_ms, run_b.summary.jitter_ms),
            std_dev_delta_ms: diff_opt(run_a.summary.std_dev_ms, run_b.summary.std_dev_ms),
            packet_loss_delta_pct: ((run_b.summary.packet_loss_pct
                - run_a.summary.packet_loss_pct)
                * 100.0)
                .round()
                / 100.0,
        };

        Ok(CompareRunsResponse {
            run_a,
            run_b,
            samples_a,
            samples_b,
            deltas,
        })
    }

    /// Launch an on-demand ~11s Bufferbloat (Idle vs. Loaded) test streaming events over an mpsc channel.
    pub fn spawn_bufferbloat(&self, target_host: String) -> mpsc::UnboundedReceiver<BufferbloatEvent> {
        let (tx, rx) = mpsc::unbounded_channel();
        let prober = Arc::clone(&self.prober);
        tokio::spawn(async move {
            if let Err(e) = run_bufferbloat_test(prober, target_host, tx.clone()).await {
                let _ = tx.send(BufferbloatEvent::Error {
                    message: e.to_string(),
                });
            }
        });
        rx
    }

    pub async fn delete_run(&self, id: &str) -> Result<bool, CoreError> {
        {
            let active = self.active.read().await;
            if let Some(session) = active.get(id) {
                session.cancel.cancel();
            }
        }
        tokio::time::sleep(Duration::from_millis(25)).await;

        let store = Arc::clone(&self.store);
        let id = id.to_string();
        tokio::task::spawn_blocking(move || store.delete_run(&id))
            .await
            .map_err(|e| CoreError::Storage(e.to_string()))?
    }

    /// Stop any running tests and wipe all saved runs (and optionally saved mesh node aliases).
    pub async fn clear_all_runs(&self, clear_aliases: bool) -> Result<usize, CoreError> {
        {
            let active = self.active.read().await;
            for session in active.values() {
                session.cancel.cancel();
            }
        }
        tokio::time::sleep(Duration::from_millis(40)).await;

        let store = Arc::clone(&self.store);
        let deleted = tokio::task::spawn_blocking(move || store.clear_all_runs(clear_aliases))
            .await
            .map_err(|e| CoreError::Storage(e.to_string()))??;
        if clear_aliases {
            *self.alias_cache.write().await = None;
        }
        Ok(deleted)
    }

    pub async fn export_csv(&self, id: &str) -> Result<String, CoreError> {
        let run = self
            .get_run(id)
            .await?
            .ok_or_else(|| CoreError::NotFound(id.to_string()))?;
        let samples = self.get_samples(id, None).await?;

        let mut csv = String::with_capacity(samples.len() * 80 + 160);
        csv.push_str(&format!(
            "# PacketSteady Export | run_id={} | target={} | protocol={} | gateway={} | mesh_node={} | ssid={}\n",
            run.id,
            run.config.target_host,
            run.config.protocol.as_str(),
            run.config.gateway_host.as_deref().unwrap_or(""),
            run.config.mesh_node_host.as_deref().unwrap_or(""),
            run.wifi_ssid.as_deref().unwrap_or(""),
        ));
        csv.push_str("seq,timestamp_ms,status,rtt_ms,ttl,gateway_status,gateway_rtt_ms,mesh_node_status,mesh_node_rtt_ms,wifi_bssid,wifi_band,wifi_signal_dbm,wifi_tx_mbps,error\n");
        for s in samples {
            let rtt = s.rtt_ms.map(|v| format!("{v:.3}")).unwrap_or_default();
            let ttl = s.ttl.map(|v| v.to_string()).unwrap_or_default();
            let gw_st = s.gateway_status.map(|v| v.as_str()).unwrap_or_default();
            let gw_rtt = s
                .gateway_rtt_ms
                .map(|v| format!("{v:.3}"))
                .unwrap_or_default();
            let node_st = s.mesh_node_status.map(|v| v.as_str()).unwrap_or_default();
            let node_rtt = s
                .mesh_node_rtt_ms
                .map(|v| format!("{v:.3}"))
                .unwrap_or_default();
            let bssid = s.wifi_bssid.as_deref().unwrap_or_default();
            let band = s.wifi_band.as_deref().unwrap_or_default();
            let sig = s
                .wifi_signal_dbm
                .map(|v| v.to_string())
                .unwrap_or_default();
            let tx = s
                .wifi_tx_mbps
                .map(|v| format!("{v:.1}"))
                .unwrap_or_default();
            let err = s.error.unwrap_or_default().replace('"', "\"\"");
            csv.push_str(&format!(
                "{},{},{},{},{},{},{},{},{},{},{},{},{},\"{}\"\n",
                s.seq,
                s.timestamp_ms,
                s.status.as_str(),
                rtt,
                ttl,
                gw_st,
                gw_rtt,
                node_st,
                node_rtt,
                bssid,
                band,
                sig,
                tx,
                err
            ));
        }
        Ok(csv)
    }
}

#[cfg(test)]
mod tests {
    use std::net::IpAddr;
    use std::sync::atomic::{AtomicU64, Ordering};

    use async_trait::async_trait;

    use super::*;
    use crate::models::{ProbeProtocol, SampleStatus};
    use crate::probe::ProbeResult;
    use crate::storage::SqliteTestStore;

    struct FakeProber {
        counter: AtomicU64,
    }

    #[async_trait]
    impl ProbeExecutor for FakeProber {
        async fn resolve(&self, host: &str) -> Result<IpAddr, CoreError> {
            Ok(host.parse().unwrap_or_else(|_| "1.1.1.1".parse().unwrap()))
        }

        async fn ping(
            &self,
            ip: IpAddr,
            _seq: u16,
            _timeout: Duration,
            _payload_size: usize,
        ) -> ProbeResult {
            if ip.to_string() == "192.168.50.1" {
                return ProbeResult {
                    rtt_ms: Some(2.5),
                    status: SampleStatus::Ok,
                    ttl: Some(64),
                    error: None,
                };
            }
            let n = self.counter.fetch_add(1, Ordering::Relaxed) + 1;
            if n == 3 {
                ProbeResult {
                    rtt_ms: None,
                    status: SampleStatus::Timeout,
                    ttl: None,
                    error: Some("Timed out".into()),
                }
            } else {
                ProbeResult {
                    rtt_ms: Some(10.0 + n as f64),
                    status: SampleStatus::Ok,
                    ttl: Some(64),
                    error: None,
                }
            }
        }

        fn mode(&self) -> ProbeMode {
            ProbeMode::NativeIcmp
        }
    }

    #[tokio::test]
    async fn runs_dual_target_session_streams_events_and_analyzes() {
        let store = Arc::new(SqliteTestStore::in_memory().unwrap());
        let prober = Arc::new(FakeProber {
            counter: AtomicU64::new(0),
        });
        let manager = TestSessionManager::new(prober, store);

        let run = manager
            .start_test(TestConfig {
                target_host: "1.1.1.1".into(),
                duration_secs: Some(1),
                interval_ms: 150,
                timeout_ms: 500,
                packet_size_bytes: 32,
                protocol: ProbeProtocol::Icmp,
                tcp_port: None,
                gateway_host: Some("192.168.50.1".into()),
                mesh_node_host: None,
            })
            .await
            .unwrap();

        let (_, _, mut rx) = manager.subscribe(&run.id, None).await.unwrap().unwrap();
        let mut saw_samples = 0;
        let mut saw_finished = false;

        while let Ok(evt) = rx.recv().await {
            match evt {
                TestEvent::Sample { sample, .. } => {
                    assert_eq!(sample.gateway_rtt_ms, Some(2.5));
                    saw_samples += 1;
                }
                TestEvent::Finished { run: done } => {
                    saw_finished = true;
                    assert_eq!(done.status, TestStatus::Completed);
                    assert!(done.summary.sent >= 3);
                    assert!(done.summary.dropped >= 1);
                    break;
                }
            }
        }

        assert!(saw_samples >= 3);
        assert!(saw_finished);

        tokio::time::sleep(Duration::from_millis(120)).await;
        let analysis = manager.analyze_run(&run.id).await.unwrap();
        assert!(analysis.gateway.is_some());
        assert_eq!(analysis.gateway.unwrap().mean_rtt_ms, Some(2.5));
    }
}
