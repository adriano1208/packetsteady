use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{mpsc, Arc};
use std::time::Duration;

use chrono::{DateTime, Local};
use eframe::egui::{self, Color32, CornerRadius, FontId, Frame, Margin, RichText, Stroke, Vec2};
use egui_plot::{Bar, BarChart, Legend, Line, LineStyle, MarkerShape, Plot, PlotPoints, Points};
use packetsteady_core::{
    detect_default_gateway, AnomalyKind, AnomalySeverity, BufferbloatEvent, BufferbloatPhase,
    BufferbloatPoint, BufferbloatResult, HybridIcmpProber, PingSample, ProbeExecutor, ProbeMode,
    ProbeProtocol, RatingTrend, RunAnalysis, SampleStatus, StabilityGrade, TestConfig, TestEvent,
    TestRun, TestSessionManager, TestStatus, WifiSnapshot, WorkloadStatus,
};
use tokio_util::sync::CancellationToken;
use tracing::info;
use tracing_subscriber::EnvFilter;

const MAX_LIVE_SAMPLES: usize = 5000;

enum UiMsg {
    Initialized {
        runs: Vec<TestRun>,
        wifi: Option<WifiSnapshot>,
        aliases: HashMap<String, String>,
    },
    WifiUpdated(Option<WifiSnapshot>),
    RunSelected {
        run: TestRun,
        samples: Vec<PingSample>,
        analysis: Option<RunAnalysis>,
    },
    RunStarted(TestRun),
    RunStopped(TestRun),
    RunDeleted(String),
    SampleEvent {
        run_id: String,
        sample: PingSample,
        summary: packetsteady_core::StabilitySummary,
        elapsed_ms: i64,
        remaining_ms: Option<i64>,
    },
    RunFinished(TestRun),
    AnalysisUpdated {
        run_id: String,
        analysis: RunAnalysis,
    },
    Bufferbloat(BufferbloatEvent),
    Error(String),
}

struct Palette {
    page_bg: Color32,
    card_bg: Color32,
    inset_bg: Color32,
    border: Color32,
    text: Color32,
    muted: Color32,
    cyan: Color32,
    sky: Color32,
    emerald: Color32,
    amber: Color32,
    violet: Color32,
    fuchsia: Color32,
    indigo: Color32,
    rose: Color32,
}

impl Palette {
    fn for_theme(dark: bool) -> Self {
        if dark {
            Self {
                page_bg: Color32::from_rgb(7, 13, 25),
                card_bg: Color32::from_rgb(14, 23, 41),
                inset_bg: Color32::from_rgb(9, 16, 30),
                border: Color32::from_rgb(30, 41, 59),
                text: Color32::from_rgb(226, 232, 240),
                muted: Color32::from_rgb(148, 163, 184),
                cyan: Color32::from_rgb(34, 211, 238),
                sky: Color32::from_rgb(56, 189, 248),
                emerald: Color32::from_rgb(52, 211, 153),
                amber: Color32::from_rgb(245, 158, 11),
                violet: Color32::from_rgb(167, 139, 250),
                fuchsia: Color32::from_rgb(232, 121, 249),
                indigo: Color32::from_rgb(129, 140, 248),
                rose: Color32::from_rgb(244, 63, 94),
            }
        } else {
            Self {
                page_bg: Color32::from_rgb(241, 245, 249),
                card_bg: Color32::from_rgb(255, 255, 255),
                inset_bg: Color32::from_rgb(248, 250, 252),
                border: Color32::from_rgb(226, 232, 240),
                text: Color32::from_rgb(15, 23, 42),
                muted: Color32::from_rgb(100, 116, 139),
                cyan: Color32::from_rgb(8, 145, 178),
                sky: Color32::from_rgb(2, 132, 199),
                emerald: Color32::from_rgb(5, 150, 105),
                amber: Color32::from_rgb(217, 119, 6),
                violet: Color32::from_rgb(124, 58, 237),
                fuchsia: Color32::from_rgb(192, 38, 211),
                indigo: Color32::from_rgb(79, 70, 229),
                rose: Color32::from_rgb(225, 29, 72),
            }
        }
    }
}

struct PacketSteadyEguiApp {
    rt: Arc<tokio::runtime::Runtime>,
    manager: Arc<TestSessionManager>,
    probe_mode: ProbeMode,
    default_gateway: Option<String>,
    tx: mpsc::Sender<UiMsg>,
    rx: mpsc::Receiver<UiMsg>,
    stream_cancel: Option<CancellationToken>,
    bufferbloat_cancel: Option<CancellationToken>,

    // Theme & UI state
    dark_mode: bool,
    theme_applied: bool,
    error: Option<String>,

    // Core data
    wifi: Option<WifiSnapshot>,
    aliases: HashMap<String, String>,
    runs: Vec<TestRun>,
    selected_run: Option<TestRun>,
    samples: Vec<PingSample>,
    analysis: Option<RunAnalysis>,
    elapsed_ms: i64,
    remaining_ms: Option<i64>,
    samples_since_analysis: usize,

    // Control bar inputs
    target_host: String,
    protocol: ProbeProtocol,
    tcp_port: u16,
    enable_multihop: bool,
    gateway_host: String,
    mesh_node_host: String,
    duration_secs: Option<u64>,
    interval_ms: u64,

    // Chart toggles
    show_rolling_avg: bool,
    show_gateway: bool,
    show_mesh_node: bool,
    show_pure_wan: bool,
    show_drops: bool,

    // Bufferbloat modal
    show_bufferbloat: bool,
    bb_target: String,
    bb_running: bool,
    bb_phase: Option<BufferbloatPhase>,
    bb_points: Vec<BufferbloatPoint>,
    bb_result: Option<BufferbloatResult>,
    bb_error: Option<String>,
}

impl PacketSteadyEguiApp {
    fn new(
        cc: &eframe::CreationContext<'_>,
        rt: Arc<tokio::runtime::Runtime>,
        manager: Arc<TestSessionManager>,
        probe_mode: ProbeMode,
        default_gateway: Option<String>,
    ) -> Self {
        let (tx, rx) = mpsc::channel();
        let egui_ctx = cc.egui_ctx.clone();

        // Initial data fetch (runs, wifi, aliases)
        {
            let manager = Arc::clone(&manager);
            let tx = tx.clone();
            let ctx = egui_ctx.clone();
            rt.spawn(async move {
                let runs = manager.list_runs(50).await.unwrap_or_default();
                let wifi = manager.current_wifi().await;
                let aliases = manager
                    .list_aliases()
                    .await
                    .unwrap_or_default()
                    .into_iter()
                    .map(|a| (a.bssid.to_uppercase(), a.alias))
                    .collect();
                let _ = tx.send(UiMsg::Initialized {
                    runs,
                    wifi,
                    aliases,
                });
                ctx.request_repaint();
            });
        }

        // Low-overhead idle Wi-Fi polling (every 5s, only repaints if changed)
        {
            let manager = Arc::clone(&manager);
            let tx = tx.clone();
            let ctx = egui_ctx;
            rt.spawn(async move {
                let mut prev_key: Option<(Option<String>, Option<i32>, Option<f64>, Option<f64>)> =
                    None;
                let mut interval = tokio::time::interval(Duration::from_secs(5));
                interval.tick().await; // skip immediate tick (covered by Initialized)
                loop {
                    interval.tick().await;
                    let wifi = manager.current_wifi().await;
                    let key = wifi.as_ref().map(|w| {
                        (
                            w.bssid.clone(),
                            w.signal_dbm,
                            w.rx_bitrate_mbps,
                            w.tx_bitrate_mbps,
                        )
                    });
                    if key != prev_key {
                        prev_key = key;
                        if tx.send(UiMsg::WifiUpdated(wifi)).is_err() {
                            break;
                        }
                        ctx.request_repaint();
                    }
                }
            });
        }

        let gw_init = default_gateway.clone().unwrap_or_default();

        Self {
            rt,
            manager,
            probe_mode,
            default_gateway,
            tx,
            rx,
            stream_cancel: None,
            bufferbloat_cancel: None,
            dark_mode: true,
            theme_applied: false,
            error: None,
            wifi: None,
            aliases: HashMap::new(),
            runs: Vec::new(),
            selected_run: None,
            samples: Vec::new(),
            analysis: None,
            elapsed_ms: 0,
            remaining_ms: None,
            samples_since_analysis: 0,
            target_host: "1.1.1.1".into(),
            protocol: ProbeProtocol::Icmp,
            tcp_port: 443,
            enable_multihop: true,
            gateway_host: gw_init,
            mesh_node_host: String::new(),
            duration_secs: Some(60),
            interval_ms: 1000,
            show_rolling_avg: true,
            show_gateway: true,
            show_mesh_node: true,
            show_pure_wan: false,
            show_drops: true,
            show_bufferbloat: false,
            bb_target: "1.1.1.1".into(),
            bb_running: false,
            bb_phase: None,
            bb_points: Vec::new(),
            bb_result: None,
            bb_error: None,
        }
    }

    fn is_running(&self) -> bool {
        self.selected_run
            .as_ref()
            .is_some_and(|r| r.status == TestStatus::Running)
    }

    fn apply_visuals(&mut self, ctx: &egui::Context) {
        let p = Palette::for_theme(self.dark_mode);
        let mut visuals = if self.dark_mode {
            egui::Visuals::dark()
        } else {
            egui::Visuals::light()
        };
        visuals.panel_fill = p.page_bg;
        visuals.window_fill = p.card_bg;
        visuals.extreme_bg_color = p.inset_bg;
        visuals.faint_bg_color = p.inset_bg;
        visuals.widgets.noninteractive.bg_fill = p.card_bg;
        visuals.widgets.noninteractive.bg_stroke = Stroke::new(1.0, p.border);
        visuals.widgets.noninteractive.fg_stroke = Stroke::new(1.0, p.text);
        visuals.widgets.inactive.bg_fill = p.inset_bg;
        visuals.widgets.inactive.bg_stroke = Stroke::new(1.0, p.border);
        visuals.widgets.hovered.bg_stroke = Stroke::new(1.0, p.cyan);
        visuals.selection.bg_fill = p.cyan.linear_multiply(0.28);
        visuals.selection.stroke = Stroke::new(1.0, p.cyan);
        ctx.set_visuals(visuals);
        self.theme_applied = true;
    }

    fn select_run(&mut self, id: String, ctx: &egui::Context) {
        self.detach_stream();
        let manager = Arc::clone(&self.manager);
        let tx = self.tx.clone();
        let ctx = ctx.clone();
        self.rt.spawn(async move {
            match manager.get_run(&id).await {
                Ok(Some(run)) => {
                    let samples = manager.get_samples(&id, Some(4000)).await.unwrap_or_default();
                    let analysis = manager.analyze_run(&id).await.ok();
                    let _ = tx.send(UiMsg::RunSelected {
                        run,
                        samples,
                        analysis,
                    });
                }
                Ok(None) => {
                    let _ = tx.send(UiMsg::Error(format!("Run '{id}' not found")));
                }
                Err(e) => {
                    let _ = tx.send(UiMsg::Error(e.to_string()));
                }
            }
            ctx.request_repaint();
        });
    }

    fn start_test(&mut self, ctx: &egui::Context) {
        self.error = None;
        self.detach_stream();

        let target = self.target_host.trim().to_string();
        let gw = if self.enable_multihop
            && !self.gateway_host.trim().is_empty()
            && self.gateway_host.trim() != target
        {
            Some(self.gateway_host.trim().to_string())
        } else {
            None
        };
        let node = if self.enable_multihop
            && !self.mesh_node_host.trim().is_empty()
            && self.mesh_node_host.trim() != target
            && gw.as_deref() != Some(self.mesh_node_host.trim())
        {
            Some(self.mesh_node_host.trim().to_string())
        } else {
            None
        };

        let config = TestConfig {
            target_host: target,
            duration_secs: self.duration_secs,
            interval_ms: self.interval_ms,
            timeout_ms: 1500,
            packet_size_bytes: 32,
            protocol: self.protocol,
            tcp_port: if self.protocol == ProbeProtocol::Tcp {
                Some(self.tcp_port)
            } else {
                None
            },
            gateway_host: gw,
            mesh_node_host: node,
        };

        let manager = Arc::clone(&self.manager);
        let tx = self.tx.clone();
        let ctx = ctx.clone();
        self.rt.spawn(async move {
            match manager.start_test(config).await {
                Ok(run) => {
                    let _ = tx.send(UiMsg::RunStarted(run));
                }
                Err(e) => {
                    let _ = tx.send(UiMsg::Error(e.to_string()));
                }
            }
            ctx.request_repaint();
        });
    }

    fn stop_test(&mut self, ctx: &egui::Context) {
        let Some(id) = self.selected_run.as_ref().map(|r| r.id.clone()) else {
            return;
        };
        let manager = Arc::clone(&self.manager);
        let tx = self.tx.clone();
        let ctx = ctx.clone();
        self.rt.spawn(async move {
            match manager.stop_test(&id).await {
                Ok(run) => {
                    let _ = tx.send(UiMsg::RunStopped(run));
                }
                Err(e) => {
                    let _ = tx.send(UiMsg::Error(e.to_string()));
                }
            }
            ctx.request_repaint();
        });
    }

    fn delete_run(&mut self, id: String, ctx: &egui::Context) {
        if self.selected_run.as_ref().is_some_and(|r| r.id == id) {
            self.detach_stream();
        }
        let manager = Arc::clone(&self.manager);
        let tx = self.tx.clone();
        let ctx = ctx.clone();
        self.rt.spawn(async move {
            match manager.delete_run(&id).await {
                Ok(_) => {
                    let _ = tx.send(UiMsg::RunDeleted(id));
                }
                Err(e) => {
                    let _ = tx.send(UiMsg::Error(e.to_string()));
                }
            }
            ctx.request_repaint();
        });
    }

    fn refresh_analysis(&self, run_id: String, ctx: &egui::Context) {
        let manager = Arc::clone(&self.manager);
        let tx = self.tx.clone();
        let ctx = ctx.clone();
        self.rt.spawn(async move {
            if let Ok(analysis) = manager.analyze_run(&run_id).await {
                let _ = tx.send(UiMsg::AnalysisUpdated { run_id, analysis });
                ctx.request_repaint();
            }
        });
    }

    fn attach_stream(&mut self, run_id: String, after_seq: u64, ctx: &egui::Context) {
        self.detach_stream();
        let cancel = CancellationToken::new();
        self.stream_cancel = Some(cancel.clone());

        let manager = Arc::clone(&self.manager);
        let tx = self.tx.clone();
        let ctx = ctx.clone();
        self.rt.spawn(async move {
            if let Ok(Some((backlog, snap, mut rx))) =
                manager.subscribe(&run_id, Some(after_seq)).await
            {
                let duration_ms = snap.config.duration_secs.map(|d| (d * 1000) as i64);
                for sample in backlog {
                    if cancel.is_cancelled() {
                        return;
                    }
                    let elapsed_ms = sample.timestamp_ms.saturating_sub(snap.started_at_ms).max(0);
                    let remaining_ms = duration_ms.map(|d| d.saturating_sub(elapsed_ms).max(0));
                    let _ = tx.send(UiMsg::SampleEvent {
                        run_id: snap.id.clone(),
                        sample,
                        summary: snap.summary.clone(),
                        elapsed_ms,
                        remaining_ms,
                    });
                }
                ctx.request_repaint();

                loop {
                    tokio::select! {
                        _ = cancel.cancelled() => break,
                        msg = rx.recv() => {
                            match msg {
                                Ok(TestEvent::Sample { run_id, sample, summary, elapsed_ms, remaining_ms }) => {
                                    let _ = tx.send(UiMsg::SampleEvent { run_id, sample, summary, elapsed_ms, remaining_ms });
                                    ctx.request_repaint();
                                }
                                Ok(TestEvent::Finished { run }) => {
                                    let _ = tx.send(UiMsg::RunFinished(run));
                                    ctx.request_repaint();
                                    break;
                                }
                                Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => continue,
                                Err(tokio::sync::broadcast::error::RecvError::Closed) => break,
                            }
                        }
                    }
                }
            }
        });
    }

    fn detach_stream(&mut self) {
        if let Some(cancel) = self.stream_cancel.take() {
            cancel.cancel();
        }
    }

    fn start_bufferbloat(&mut self, ctx: &egui::Context) {
        if let Some(c) = self.bufferbloat_cancel.take() {
            c.cancel();
        }
        self.bb_running = true;
        self.bb_phase = Some(BufferbloatPhase::Idle);
        self.bb_points.clear();
        self.bb_result = None;
        self.bb_error = None;

        let cancel = CancellationToken::new();
        self.bufferbloat_cancel = Some(cancel.clone());
        let target = if self.bb_target.trim().is_empty() {
            "1.1.1.1".to_string()
        } else {
            self.bb_target.trim().to_string()
        };
        let mut rx = self.manager.spawn_bufferbloat(target);
        let tx = self.tx.clone();
        let ctx = ctx.clone();

        self.rt.spawn(async move {
            loop {
                tokio::select! {
                    _ = cancel.cancelled() => break,
                    evt = rx.recv() => {
                        match evt {
                            Some(e) => {
                                let done = matches!(e, BufferbloatEvent::Completed { .. } | BufferbloatEvent::Error { .. });
                                let _ = tx.send(UiMsg::Bufferbloat(e));
                                ctx.request_repaint();
                                if done {
                                    break;
                                }
                            }
                            None => break,
                        }
                    }
                }
            }
        });
    }

    fn update_run_in_list(&mut self, updated: &TestRun) {
        if let Some(existing) = self.runs.iter_mut().find(|r| r.id == updated.id) {
            *existing = updated.clone();
        } else {
            self.runs.insert(0, updated.clone());
        }
    }

    fn drain_messages(&mut self, ctx: &egui::Context) {
        while let Ok(msg) = self.rx.try_recv() {
            match msg {
                UiMsg::Initialized {
                    runs,
                    wifi,
                    aliases,
                } => {
                    self.runs = runs;
                    self.wifi = wifi;
                    self.aliases = aliases;
                    if let Some(first) = self
                        .runs
                        .iter()
                        .find(|r| r.status == TestStatus::Running)
                        .or_else(|| self.runs.first())
                        .map(|r| r.id.clone())
                    {
                        self.select_run(first, ctx);
                    }
                }
                UiMsg::WifiUpdated(wifi) => {
                    self.wifi = wifi;
                }
                UiMsg::RunSelected {
                    run,
                    samples,
                    analysis,
                } => {
                    let is_running = run.status == TestStatus::Running;
                    let run_id = run.id.clone();
                    let last_seq = samples.last().map(|s| s.seq).unwrap_or(0);
                    self.elapsed_ms = run
                        .ended_at_ms
                        .map(|end| (end - run.started_at_ms).max(0))
                        .unwrap_or(0);
                    self.remaining_ms = None;
                    self.selected_run = Some(run.clone());
                    self.samples = samples;
                    self.analysis = analysis;
                    self.update_run_in_list(&run);
                    if is_running {
                        self.attach_stream(run_id, last_seq, ctx);
                    }
                }
                UiMsg::RunStarted(run) => {
                    let run_id = run.id.clone();
                    self.remaining_ms = run.config.duration_secs.map(|d| (d * 1000) as i64);
                    self.elapsed_ms = 0;
                    self.samples.clear();
                    self.analysis = None;
                    self.samples_since_analysis = 0;
                    self.selected_run = Some(run.clone());
                    self.update_run_in_list(&run);
                    self.attach_stream(run_id, 0, ctx);
                }
                UiMsg::RunStopped(run) => {
                    let run_id = run.id.clone();
                    self.selected_run = Some(run.clone());
                    self.update_run_in_list(&run);
                    self.refresh_analysis(run_id, ctx);
                }
                UiMsg::RunDeleted(id) => {
                    self.runs.retain(|r| r.id != id);
                    if self.selected_run.as_ref().is_some_and(|r| r.id == id) {
                        if let Some(next_id) = self.runs.first().map(|r| r.id.clone()) {
                            self.select_run(next_id, ctx);
                        } else {
                            self.selected_run = None;
                            self.samples.clear();
                            self.analysis = None;
                        }
                    }
                }
                UiMsg::SampleEvent {
                    run_id,
                    sample,
                    summary,
                    elapsed_ms,
                    remaining_ms,
                } => {
                    if self.selected_run.as_ref().is_some_and(|r| r.id == run_id) {
                        let last_seq = self.samples.last().map(|s| s.seq).unwrap_or(0);
                        let is_drop = sample.status != SampleStatus::Ok;
                        if sample.seq > last_seq {
                            if self.samples.len() >= MAX_LIVE_SAMPLES {
                                self.samples.remove(0);
                            }
                            self.samples.push(sample);
                            self.samples_since_analysis += 1;
                        }
                        if let Some(ref mut run) = self.selected_run {
                            run.summary = summary;
                            let updated = run.clone();
                            self.update_run_in_list(&updated);
                        }
                        self.elapsed_ms = elapsed_ms;
                        self.remaining_ms = remaining_ms;
                        if self.samples_since_analysis >= 5 || is_drop {
                            self.samples_since_analysis = 0;
                            self.refresh_analysis(run_id, ctx);
                        }
                    }
                }
                UiMsg::RunFinished(run) => {
                    let run_id = run.id.clone();
                    if self.selected_run.as_ref().is_some_and(|r| r.id == run_id) {
                        self.elapsed_ms = run
                            .ended_at_ms
                            .map(|e| (e - run.started_at_ms).max(0))
                            .unwrap_or(self.elapsed_ms);
                        self.remaining_ms = Some(0);
                        self.selected_run = Some(run.clone());
                        self.refresh_analysis(run_id, ctx);
                    }
                    self.update_run_in_list(&run);
                    self.detach_stream();
                }
                UiMsg::AnalysisUpdated { run_id, analysis } => {
                    if self.selected_run.as_ref().is_some_and(|r| r.id == run_id) {
                        self.analysis = Some(analysis);
                    }
                }
                UiMsg::Bufferbloat(evt) => match evt {
                    BufferbloatEvent::Point { point } => {
                        self.bb_phase = Some(point.phase);
                        self.bb_points.push(point);
                    }
                    BufferbloatEvent::Completed { result } => {
                        self.bb_result = Some(result);
                        self.bb_running = false;
                        self.bb_phase = None;
                    }
                    BufferbloatEvent::Error { message } => {
                        self.bb_error = Some(message);
                        self.bb_running = false;
                        self.bb_phase = None;
                    }
                },
                UiMsg::Error(e) => {
                    self.error = Some(e);
                }
            }
        }
    }

    fn card_frame(p: &Palette) -> Frame {
        Frame::new()
            .fill(p.card_bg)
            .stroke(Stroke::new(1.0, p.border))
            .corner_radius(CornerRadius::same(10))
            .inner_margin(Margin::same(12))
    }

    fn inset_frame(p: &Palette) -> Frame {
        Frame::new()
            .fill(p.inset_bg)
            .stroke(Stroke::new(1.0, p.border))
            .corner_radius(CornerRadius::same(8))
            .inner_margin(Margin::symmetric(10, 7))
    }

    fn ui_header(&mut self, ctx: &egui::Context, p: &Palette) {
        egui::TopBottomPanel::top("header")
            .frame(
                Frame::new()
                    .fill(p.card_bg)
                    .stroke(Stroke::new(1.0, p.border))
                    .inner_margin(Margin::symmetric(16, 10)),
            )
            .show(ctx, |ui| {
                ui.horizontal(|ui| {
                    ui.label(
                        RichText::new("PacketSteady")
                            .size(17.0)
                            .strong()
                            .color(p.text),
                    );
                    ui.label(
                        RichText::new("Native Rust / egui Prototype")
                            .size(11.5)
                            .color(p.cyan),
                    );

                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        // Static status pill (0% idle CPU)
                        Self::inset_frame(p).show(ui, |ui| {
                            ui.horizontal(|ui| {
                                let (rect, _) =
                                    ui.allocate_exact_size(Vec2::splat(8.0), egui::Sense::hover());
                                ui.painter().circle_filled(rect.center(), 4.0, p.emerald);
                                let mode_str = match self.probe_mode {
                                    ProbeMode::NativeIcmp => "Native ICMP",
                                    ProbeMode::SystemPing => "System Ping",
                                };
                                ui.label(RichText::new(mode_str).monospace().size(11.5).color(p.text));
                            });
                        });

                        if ui
                            .button(if self.dark_mode { "Light" } else { "Dark" })
                            .clicked()
                        {
                            self.dark_mode = !self.dark_mode;
                            self.theme_applied = false;
                        }

                        if ui.button("Bufferbloat").clicked() {
                            self.show_bufferbloat = true;
                        }
                    });
                });
            });
    }

    fn ui_controls_and_wifi(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, p: &Palette) {
        let has_wifi = self.wifi.as_ref().is_some_and(|w| w.connected);
        let avail_w = ui.available_width();
        let wifi_w = if has_wifi && avail_w > 980.0 {
            300.0
        } else {
            0.0
        };
        let ctrl_w = if wifi_w > 0.0 {
            (avail_w - wifi_w - 10.0).max(400.0)
        } else {
            avail_w
        };

        ui.horizontal_top(|ui| {
            ui.allocate_ui_with_layout(
                Vec2::new(ctrl_w, 0.0),
                egui::Layout::top_down(egui::Align::Min),
                |ui| {
                    Self::card_frame(p).show(ui, |ui| {
                        let running = self.is_running();

                        // Row 1: Target, Duration, Start/Stop
                        ui.horizontal_wrapped(|ui| {
                            ui.label(RichText::new("Target:").size(12.0).color(p.muted));
                            ui.add_enabled(
                                !running,
                                egui::TextEdit::singleline(&mut self.target_host)
                                    .desired_width(140.0)
                                    .font(FontId::monospace(12.5)),
                            );

                            ui.separator();
                            ui.label(RichText::new("Run Time:").size(12.0).color(p.muted));
                            for (label, val) in [
                                ("30s", Some(30)),
                                ("1m", Some(60)),
                                ("5m", Some(300)),
                                ("15m", Some(900)),
                                ("1h", Some(3600)),
                                ("Continuous", None),
                            ] {
                                let selected = self.duration_secs == val;
                                if ui
                                    .add_enabled(!running, egui::Button::selectable(selected, label))
                                    .clicked()
                                {
                                    self.duration_secs = val;
                                }
                            }

                            ui.with_layout(
                                egui::Layout::right_to_left(egui::Align::Center),
                                |ui| {
                                    if running {
                                        let btn = egui::Button::new(
                                            RichText::new("■ Stop Test")
                                                .strong()
                                                .color(Color32::WHITE),
                                        )
                                        .fill(p.rose);
                                        if ui.add(btn).clicked() {
                                            self.stop_test(ctx);
                                        }
                                    } else {
                                        let btn = egui::Button::new(
                                            RichText::new("▶ Run Test")
                                                .strong()
                                                .color(Color32::from_rgb(7, 13, 25)),
                                        )
                                        .fill(p.cyan);
                                        if ui.add(btn).clicked() {
                                            self.start_test(ctx);
                                        }
                                    }
                                },
                            );
                        });

                        ui.add_space(6.0);

                        // Row 2: Presets, Protocol, Interval, Multi-Hop
                        ui.horizontal_wrapped(|ui| {
                            if let Some(gw) = self.default_gateway.clone() {
                                let label = format!("Router ({gw})");
                                if ui
                                    .add_enabled(
                                        !running,
                                        egui::Button::selectable(self.target_host == gw, label),
                                    )
                                    .clicked()
                                {
                                    self.target_host = gw;
                                }
                            }
                            for preset in ["1.1.1.1", "8.8.8.8", "9.9.9.9"] {
                                if ui
                                    .add_enabled(
                                        !running,
                                        egui::Button::selectable(
                                            self.target_host == preset,
                                            preset,
                                        ),
                                    )
                                    .clicked()
                                {
                                    self.target_host = preset.into();
                                }
                            }

                            ui.separator();
                            for (lbl, proto) in [
                                ("ICMP", ProbeProtocol::Icmp),
                                ("TCP", ProbeProtocol::Tcp),
                                ("DNS", ProbeProtocol::Dns),
                            ] {
                                if ui
                                    .add_enabled(
                                        !running,
                                        egui::Button::selectable(self.protocol == proto, lbl),
                                    )
                                    .clicked()
                                {
                                    self.protocol = proto;
                                }
                            }

                            ui.separator();
                            ui.label(RichText::new("Cadence:").size(11.5).color(p.muted));
                            for (lbl, ms) in
                                [("250ms", 250), ("500ms", 500), ("1s", 1000), ("2s", 2000)]
                            {
                                if ui
                                    .add_enabled(
                                        !running,
                                        egui::Button::selectable(self.interval_ms == ms, lbl),
                                    )
                                    .clicked()
                                {
                                    self.interval_ms = ms;
                                }
                            }

                            ui.separator();
                            ui.add_enabled(
                                !running,
                                egui::Checkbox::new(&mut self.enable_multihop, "Multi-Hop"),
                            );
                            if self.enable_multihop {
                                ui.add_enabled(
                                    !running,
                                    egui::TextEdit::singleline(&mut self.gateway_host)
                                        .hint_text("Router IP")
                                        .desired_width(95.0)
                                        .font(FontId::monospace(11.5)),
                                );
                                ui.add_enabled(
                                    !running,
                                    egui::TextEdit::singleline(&mut self.mesh_node_host)
                                        .hint_text("Mesh IP (opt)")
                                        .desired_width(95.0)
                                        .font(FontId::monospace(11.5)),
                                );
                            }
                        });

                        // Live Progress bar when running
                        if running {
                            ui.add_space(6.0);
                            if let Some(ref run) = self.selected_run {
                                ui.horizontal(|ui| {
                                    ui.label(
                                        RichText::new(format!(
                                            "LIVE · {} · {}",
                                            run.config.protocol.as_str().to_uppercase(),
                                            run.config.target_host
                                        ))
                                        .monospace()
                                        .size(11.0)
                                        .color(p.cyan),
                                    );
                                    ui.with_layout(
                                        egui::Layout::right_to_left(egui::Align::Center),
                                        |ui| {
                                            let txt = match self.remaining_ms {
                                                Some(rem) => format!(
                                                    "{} / -{}",
                                                    fmt_duration_ms(self.elapsed_ms),
                                                    fmt_duration_ms(rem)
                                                ),
                                                None => format!(
                                                    "{} · Continuous",
                                                    fmt_duration_ms(self.elapsed_ms)
                                                ),
                                            };
                                            ui.label(
                                                RichText::new(txt)
                                                    .monospace()
                                                    .size(11.0)
                                                    .color(p.muted),
                                            );
                                        },
                                    );
                                });
                                if let Some(dur) = run.config.duration_secs {
                                    let pct = (self.elapsed_ms as f32 / (dur as f32 * 1000.0))
                                        .clamp(0.0, 1.0);
                                    ui.add(
                                        egui::ProgressBar::new(pct)
                                            .desired_height(5.0)
                                            .fill(p.cyan),
                                    );
                                }
                            }
                        }
                    });
                },
            );

            if wifi_w > 0.0 {
                if let Some(ref w) = self.wifi {
                    ui.add_space(10.0);
                    ui.allocate_ui_with_layout(
                        Vec2::new(wifi_w, 0.0),
                        egui::Layout::top_down(egui::Align::Min),
                        |ui| {
                            Self::card_frame(p).show(ui, |ui| {
                                ui.horizontal(|ui| {
                                    ui.label(
                                        RichText::new(
                                            w.ssid.as_deref().unwrap_or(&w.interface),
                                        )
                                        .monospace()
                                        .strong()
                                        .color(p.text),
                                    );
                                    if let Some(ref band) = w.band {
                                        let ch = w
                                            .channel
                                            .map(|c| format!(" · Ch {c}"))
                                            .unwrap_or_default();
                                        ui.label(
                                            RichText::new(format!("{band}{ch}"))
                                                .monospace()
                                                .size(10.5)
                                                .color(p.cyan),
                                        );
                                    }
                                });

                                let node_name = w
                                    .bssid
                                    .as_ref()
                                    .and_then(|b| self.aliases.get(&b.to_uppercase()))
                                    .map(|s| s.as_str())
                                    .or(w.node_alias.as_deref())
                                    .unwrap_or("Unnamed Mesh Node");
                                ui.label(RichText::new(node_name).size(11.5).color(p.violet));
                                if let Some(ref bssid) = w.bssid {
                                    ui.label(
                                        RichText::new(bssid)
                                            .monospace()
                                            .size(10.0)
                                            .color(p.muted),
                                    );
                                }

                                ui.add_space(3.0);
                                let (sig_txt, sig_color, pct) = match w.signal_dbm {
                                    Some(dbm) => {
                                        let pct = (((dbm + 90) as f32) / 60.0).clamp(0.08, 1.0);
                                        let col = if dbm >= -55 {
                                            p.emerald
                                        } else if dbm >= -67 {
                                            p.cyan
                                        } else if dbm >= -74 {
                                            p.amber
                                        } else {
                                            p.rose
                                        };
                                        (format!("{dbm} dBm"), col, pct)
                                    }
                                    None => ("—".into(), p.muted, 0.0),
                                };
                                ui.horizontal(|ui| {
                                    ui.label(
                                        RichText::new(sig_txt)
                                            .monospace()
                                            .strong()
                                            .size(11.5)
                                            .color(sig_color),
                                    );
                                    ui.with_layout(
                                        egui::Layout::right_to_left(egui::Align::Center),
                                        |ui| {
                                            let rx = w
                                                .rx_bitrate_mbps
                                                .map(|v| format!("{v:.0}"))
                                                .unwrap_or_else(|| "—".into());
                                            let tx = w
                                                .tx_bitrate_mbps
                                                .map(|v| format!("{v:.0}"))
                                                .unwrap_or_else(|| "—".into());
                                            ui.label(
                                                RichText::new(format!("{rx}/{tx} Mbps"))
                                                    .monospace()
                                                    .size(11.0)
                                                    .color(p.muted),
                                            );
                                        },
                                    );
                                });
                                ui.add(
                                    egui::ProgressBar::new(pct)
                                        .desired_height(4.0)
                                        .fill(sig_color),
                                );
                            });
                        },
                    );
                }
            }
        });
    }

    fn ui_kpi_strip(&self, ui: &mut egui::Ui, p: &Palette) {
        let s = self.selected_run.as_ref().map(|r| &r.summary);
        let avail = ui.available_width();
        let cols = 6;
        let gap = 8.0;
        let card_w = ((avail - gap * (cols as f32 - 1.0)) / cols as f32).max(110.0);

        let grade_label = match s.map(|x| x.grade).unwrap_or(StabilityGrade::Pending) {
            StabilityGrade::Pending => ("Pending", p.muted),
            StabilityGrade::Steady => ("Steady", p.emerald),
            StabilityGrade::MinorJitter => ("Minor Jitter", p.cyan),
            StabilityGrade::Unstable => ("Unstable", p.amber),
            StabilityGrade::Degraded => ("Degraded", p.rose),
        };

        let cards: [(&str, String, Color32, String); 6] = [
            (
                "Live",
                format!("{} ms", fmt_opt_ms(s.and_then(|x| x.last_rtt_ms))),
                p.text,
                s.map(|x| format!("{}/{} ok · {}", x.received, x.sent, grade_label.0))
                    .unwrap_or_else(|| "Idle".into()),
            ),
            (
                "Average",
                format!("{} ms", fmt_opt_ms(s.and_then(|x| x.mean_rtt_ms))),
                p.sky,
                format!("Median {} ms", fmt_opt_ms(s.and_then(|x| x.p50_rtt_ms))),
            ),
            (
                "Min / Max",
                format!(
                    "{} / {}",
                    fmt_opt_ms(s.and_then(|x| x.min_rtt_ms)),
                    fmt_opt_ms(s.and_then(|x| x.max_rtt_ms))
                ),
                p.emerald,
                format!(
                    "P95 {} · P99 {}",
                    fmt_opt_ms(s.and_then(|x| x.p95_rtt_ms)),
                    fmt_opt_ms(s.and_then(|x| x.p99_rtt_ms))
                ),
            ),
            (
                "Std Dev",
                format!("{} ms", fmt_opt_ms(s.and_then(|x| x.std_dev_ms))),
                p.violet,
                "Swing around avg".into(),
            ),
            (
                "Jitter",
                format!("{} ms", fmt_opt_ms(s.and_then(|x| x.jitter_ms))),
                p.amber,
                format!(
                    "Avg jump {} ms",
                    fmt_opt_ms(s.and_then(|x| x.mean_abs_delta_ms))
                ),
            ),
            (
                "Loss",
                s.map(|x| format!("{:.2}%", x.packet_loss_pct))
                    .unwrap_or_else(|| "—".into()),
                if s.is_some_and(|x| x.dropped > 0) {
                    p.rose
                } else {
                    p.emerald
                },
                s.map(|x| format!("{} lost · streak {}", x.dropped, x.max_drop_streak))
                    .unwrap_or_else(|| "0 lost".into()),
            ),
        ];

        ui.horizontal(|ui| {
            for (idx, (title, val, color, sub)) in cards.iter().enumerate() {
                if idx > 0 {
                    ui.add_space(gap);
                }
                ui.allocate_ui_with_layout(
                    Vec2::new(card_w, 72.0),
                    egui::Layout::top_down(egui::Align::Min),
                    |ui| {
                        Self::card_frame(p).show(ui, |ui| {
                            ui.set_min_width(card_w - 26.0);
                            ui.label(RichText::new(*title).size(11.0).color(p.muted));
                            ui.label(
                                RichText::new(val)
                                    .monospace()
                                    .size(17.5)
                                    .strong()
                                    .color(*color),
                            );
                            ui.label(RichText::new(sub).monospace().size(10.0).color(p.muted));
                        });
                    },
                );
            }
        });
    }

    fn ui_timeline_chart(&mut self, ui: &mut egui::Ui, p: &Palette) {
        let has_gw = self.samples.iter().any(|s| s.gateway_rtt_ms.is_some());
        let has_node = self.samples.iter().any(|s| s.mesh_node_rtt_ms.is_some());

        Self::card_frame(p).show(ui, |ui| {
            ui.horizontal_wrapped(|ui| {
                ui.label(
                    RichText::new("Live Latency & Stability Timeline")
                        .size(13.5)
                        .strong()
                        .color(p.text),
                );
                if let Some(ref run) = self.selected_run {
                    ui.label(
                        RichText::new(format!(
                            "{} · {} samples",
                            run.config.target_host,
                            self.samples.len()
                        ))
                        .monospace()
                        .size(11.0)
                        .color(p.muted),
                    );
                }

                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    ui.toggle_value(&mut self.show_drops, "Drops");
                    if has_gw {
                        ui.toggle_value(&mut self.show_pure_wan, "Pure WAN");
                        ui.toggle_value(&mut self.show_gateway, "Router RTT");
                    }
                    if has_node {
                        ui.toggle_value(&mut self.show_mesh_node, "Mesh Node");
                    }
                    ui.toggle_value(&mut self.show_rolling_avg, "Rolling Avg");
                });
            });

            // 1-glance Fault Attribution bar
            if let Some(ref analysis) = self.analysis {
                let attr = &analysis.attribution;
                if analysis.gateway.is_some() || attr.total_spikes > 0 {
                    ui.add_space(4.0);
                    Self::inset_frame(p).show(ui, |ui| {
                        ui.horizontal_wrapped(|ui| {
                            let badge_col = match attr.primary_culprit.as_str() {
                                "Healthy" => p.emerald,
                                "ISP / WAN" => p.sky,
                                "Mesh Backhaul" => p.fuchsia,
                                _ => p.amber,
                            };
                            ui.label(
                                RichText::new(attr.primary_culprit.to_uppercase())
                                    .monospace()
                                    .strong()
                                    .size(10.5)
                                    .color(badge_col),
                            );
                            ui.label(RichText::new(&attr.verdict).size(11.5).color(p.text));
                        });
                    });
                }
            }

            ui.add_space(6.0);

            // Build series points
            let mut primary_pts: Vec<[f64; 2]> = Vec::with_capacity(self.samples.len());
            let mut avg_pts: Vec<[f64; 2]> = Vec::with_capacity(self.samples.len());
            let mut gw_pts: Vec<[f64; 2]> = Vec::new();
            let mut node_pts: Vec<[f64; 2]> = Vec::new();
            let mut wan_pts: Vec<[f64; 2]> = Vec::new();
            let mut drop_pts: Vec<[f64; 2]> = Vec::new();

            let mut win: Vec<f64> = Vec::with_capacity(16);
            let mut max_rtt = 10.0_f64;

            for s in &self.samples {
                let x = s.seq as f64;
                if s.status == SampleStatus::Ok {
                    if let Some(rtt) = s.rtt_ms {
                        primary_pts.push([x, rtt]);
                        max_rtt = max_rtt.max(rtt);
                        win.push(rtt);
                        if win.len() > 15 {
                            win.remove(0);
                        }
                        let mean = win.iter().sum::<f64>() / win.len() as f64;
                        avg_pts.push([x, mean]);
                    }
                } else {
                    drop_pts.push([x, 0.0]); // y updated after loop
                }

                if s.gateway_status == Some(SampleStatus::Ok) {
                    if let Some(gw) = s.gateway_rtt_ms {
                        gw_pts.push([x, gw]);
                        max_rtt = max_rtt.max(gw);
                        if let Some(rtt) = s.rtt_ms {
                            wan_pts.push([x, (rtt - gw).max(0.0)]);
                        }
                    }
                }
                if s.mesh_node_status == Some(SampleStatus::Ok) {
                    if let Some(node) = s.mesh_node_rtt_ms {
                        node_pts.push([x, node]);
                        max_rtt = max_rtt.max(node);
                    }
                }
            }

            let drop_y = max_rtt * 1.08;
            for pt in &mut drop_pts {
                pt[1] = drop_y;
            }

            Plot::new("stability_timeline")
                .height(265.0)
                .legend(Legend::default())
                .x_axis_label("Ping Sequence #")
                .y_axis_label("RTT (ms)")
                .include_y(0.0)
                .show(ui, |plot_ui| {
                    plot_ui.line(
                        Line::new(PlotPoints::from(primary_pts))
                            .name("Primary RTT")
                            .color(p.cyan)
                            .width(2.0),
                    );
                    if self.show_rolling_avg && !avg_pts.is_empty() {
                        plot_ui.line(
                            Line::new(PlotPoints::from(avg_pts))
                                .name("Rolling Avg")
                                .color(p.amber)
                                .style(LineStyle::dashed_dense())
                                .width(1.5),
                        );
                    }
                    if self.show_gateway && !gw_pts.is_empty() {
                        plot_ui.line(
                            Line::new(PlotPoints::from(gw_pts))
                                .name("Router RTT")
                                .color(p.emerald)
                                .width(1.8),
                        );
                    }
                    if self.show_mesh_node && !node_pts.is_empty() {
                        plot_ui.line(
                            Line::new(PlotPoints::from(node_pts))
                                .name("Mesh Node RTT")
                                .color(p.fuchsia)
                                .width(1.8),
                        );
                    }
                    if self.show_pure_wan && !wan_pts.is_empty() {
                        plot_ui.line(
                            Line::new(PlotPoints::from(wan_pts))
                                .name("Pure WAN Delta")
                                .color(p.indigo)
                                .style(LineStyle::dotted_dense())
                                .width(1.5),
                        );
                    }
                    if self.show_drops && !drop_pts.is_empty() {
                        plot_ui.points(
                            Points::new(PlotPoints::from(drop_pts))
                                .name("Dropped")
                                .color(p.rose)
                                .shape(MarkerShape::Diamond)
                                .radius(5.0),
                        );
                    }
                });
        });
    }

    fn ui_histogram_and_anomalies(&self, ui: &mut egui::Ui, p: &Palette) {
        let avail = ui.available_width();
        let half_w = ((avail - 10.0) / 2.0).max(240.0);

        ui.horizontal_top(|ui| {
            // Histogram
            ui.allocate_ui_with_layout(
                Vec2::new(half_w, 250.0),
                egui::Layout::top_down(egui::Align::Min),
                |ui| {
                    Self::card_frame(p).show(ui, |ui| {
                        ui.label(
                            RichText::new("Latency Distribution")
                                .size(13.0)
                                .strong()
                                .color(p.text),
                        );
                        ui.label(
                            RichText::new("Tight clustering = steady · right tail = spikes")
                                .size(11.0)
                                .color(p.muted),
                        );
                        ui.add_space(6.0);

                        let rtts: Vec<f64> = self
                            .samples
                            .iter()
                            .filter_map(|s| {
                                if s.status == SampleStatus::Ok {
                                    s.rtt_ms
                                } else {
                                    None
                                }
                            })
                            .collect();

                        let bars = build_histogram_bars(&rtts, p);
                        Plot::new("latency_histogram")
                            .height(185.0)
                            .x_axis_label("RTT (ms)")
                            .y_axis_label("Packets")
                            .include_y(0.0)
                            .show(ui, |plot_ui| {
                                if !bars.is_empty() {
                                    plot_ui.bar_chart(BarChart::new(bars).name("Packets"));
                                }
                            });
                    });
                },
            );

            ui.add_space(10.0);

            // Anomaly Feed
            ui.allocate_ui_with_layout(
                Vec2::new(half_w, 250.0),
                egui::Layout::top_down(egui::Align::Min),
                |ui| {
                    Self::card_frame(p).show(ui, |ui| {
                        let anomalies = self
                            .analysis
                            .as_ref()
                            .map(|a| a.anomalies.as_slice())
                            .unwrap_or(&[]);
                        ui.horizontal(|ui| {
                            ui.label(
                                RichText::new("Anomaly & Mesh Event Log")
                                    .size(13.0)
                                    .strong()
                                    .color(p.text),
                            );
                            ui.with_layout(
                                egui::Layout::right_to_left(egui::Align::Center),
                                |ui| {
                                    ui.label(
                                        RichText::new(format!("{} events", anomalies.len()))
                                            .monospace()
                                            .size(11.0)
                                            .color(p.muted),
                                    );
                                },
                            );
                        });
                        ui.add_space(6.0);

                        if anomalies.is_empty() {
                            ui.centered_and_justified(|ui| {
                                ui.label(
                                    RichText::new("No stability anomalies detected")
                                        .size(12.0)
                                        .color(p.emerald),
                                );
                            });
                        } else {
                            egui::ScrollArea::vertical()
                                .id_salt("anomaly_scroll")
                                .max_height(195.0)
                                .show(ui, |ui| {
                                    for evt in anomalies.iter().take(40) {
                                        let kind_col = match evt.kind {
                                            AnomalyKind::ClientWifiSpike
                                            | AnomalyKind::WeakSignal => p.amber,
                                            AnomalyKind::MeshBackhaulSpike => p.fuchsia,
                                            AnomalyKind::IspWanSpike => p.sky,
                                            AnomalyKind::WifiRoam | AnomalyKind::BandSwitch => {
                                                p.violet
                                            }
                                            AnomalyKind::PacketDrop | AnomalyKind::DropBurst => {
                                                p.rose
                                            }
                                            _ => p.amber,
                                        };
                                        let border = match evt.severity {
                                            AnomalySeverity::Critical => p.rose,
                                            AnomalySeverity::Warning => p.amber,
                                            AnomalySeverity::Info => p.border,
                                        };
                                        Frame::new()
                                            .fill(p.inset_bg)
                                            .stroke(Stroke::new(1.0, border))
                                            .corner_radius(CornerRadius::same(7))
                                            .inner_margin(Margin::symmetric(8, 5))
                                            .show(ui, |ui| {
                                                ui.horizontal(|ui| {
                                                    ui.label(
                                                        RichText::new(&evt.title)
                                                            .strong()
                                                            .size(11.5)
                                                            .color(kind_col),
                                                    );
                                                    ui.with_layout(
                                                        egui::Layout::right_to_left(
                                                            egui::Align::Center,
                                                        ),
                                                        |ui| {
                                                            ui.label(
                                                                RichText::new(format!(
                                                                    "#{} · {}",
                                                                    evt.seq,
                                                                    fmt_clock(evt.timestamp_ms)
                                                                ))
                                                                .monospace()
                                                                .size(10.0)
                                                                .color(p.muted),
                                                            );
                                                        },
                                                    );
                                                });
                                                ui.label(
                                                    RichText::new(&evt.detail)
                                                        .size(10.5)
                                                        .color(p.muted),
                                                );
                                            });
                                        ui.add_space(4.0);
                                    }
                                });
                        }
                    });
                },
            );
        });
    }

    fn ui_rating_card(&self, ui: &mut egui::Ui, p: &Palette) {
        Self::card_frame(p).show(ui, |ui| {
            ui.label(
                RichText::new("Stability Rating")
                    .size(13.5)
                    .strong()
                    .color(p.text),
            );
            ui.add_space(6.0);

            let Some(summary) = self.selected_run.as_ref().map(|r| &r.summary) else {
                ui.label(
                    RichText::new("Start a test to calculate a live stability rating.")
                        .size(11.5)
                        .color(p.muted),
                );
                return;
            };

            let r = &summary.rating;
            let score_col = if summary.sent == 0 {
                p.muted
            } else if r.score >= 88.0 {
                p.emerald
            } else if r.score >= 78.0 {
                p.cyan
            } else if r.score >= 60.0 {
                p.amber
            } else {
                p.rose
            };

            ui.horizontal(|ui| {
                ui.label(
                    RichText::new(if summary.sent > 0 {
                        format!("{:.0}", r.score)
                    } else {
                        "—".into()
                    })
                    .monospace()
                    .size(34.0)
                    .strong()
                    .color(score_col),
                );
                ui.vertical(|ui| {
                    ui.horizontal(|ui| {
                        ui.label(
                            RichText::new(&r.tier)
                                .monospace()
                                .strong()
                                .size(14.0)
                                .color(score_col),
                        );
                        ui.label(RichText::new(&r.label).strong().size(13.0).color(p.text));
                    });
                    let trend_txt = match r.trend {
                        RatingTrend::Improving => format!("▲ +{:.1}", r.trend_delta.abs()),
                        RatingTrend::Declining => format!("▼ -{:.1}", r.trend_delta.abs()),
                        RatingTrend::Stable => "— Steady".into(),
                    };
                    ui.label(
                        RichText::new(format!("{trend_txt} · {} pings", r.sample_count))
                            .monospace()
                            .size(10.5)
                            .color(p.muted),
                    );
                });
            });

            ui.add_space(8.0);
            for factor in &r.factors {
                ui.horizontal(|ui| {
                    ui.label(
                        RichText::new(format!("{} ({}%)", factor.label, factor.weight_pct))
                            .size(11.0)
                            .color(p.text),
                    );
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        ui.label(
                            RichText::new(format!(
                                "{} · {:.0}",
                                factor.metric_display, factor.score
                            ))
                            .monospace()
                            .size(10.5)
                            .color(p.muted),
                        );
                    });
                });
                let bar_col = if factor.score >= 88.0 {
                    p.emerald
                } else if factor.score >= 75.0 {
                    p.cyan
                } else if factor.score >= 55.0 {
                    p.amber
                } else {
                    p.rose
                };
                ui.add(
                    egui::ProgressBar::new((factor.score as f32 / 100.0).clamp(0.02, 1.0))
                        .desired_height(5.0)
                        .fill(bar_col),
                );
                ui.add_space(4.0);
            }

            if summary.sent > 0 {
                ui.add_space(4.0);
                ui.horizontal(|ui| {
                    for (name, st) in [
                        ("Calls", r.readiness.video_calls),
                        ("Gaming", r.readiness.gaming),
                        ("Stream", r.readiness.streaming),
                    ] {
                        let (lbl, col) = match st {
                            WorkloadStatus::Excellent => ("Great", p.emerald),
                            WorkloadStatus::Good => ("Good", p.cyan),
                            WorkloadStatus::Fair => ("Fair", p.amber),
                            WorkloadStatus::Poor => ("Poor", p.rose),
                        };
                        Self::inset_frame(p).show(ui, |ui| {
                            ui.vertical_centered(|ui| {
                                ui.label(RichText::new(name).size(10.0).color(p.muted));
                                ui.label(RichText::new(lbl).strong().size(11.0).color(col));
                            });
                        });
                    }
                });
            }

            ui.add_space(6.0);
            Self::inset_frame(p).show(ui, |ui| {
                ui.label(RichText::new(&r.insight).size(11.0).color(p.muted));
            });
        });
    }

    fn ui_run_history(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, p: &Palette) {
        let mut click_select: Option<String> = None;
        let mut click_delete: Option<String> = None;
        let selected_id = self.selected_run.as_ref().map(|r| r.id.clone());

        Self::card_frame(p).show(ui, |ui| {
            ui.horizontal(|ui| {
                ui.label(
                    RichText::new("Recent History")
                        .size(13.5)
                        .strong()
                        .color(p.text),
                );
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    ui.label(
                        RichText::new(format!("{} saved", self.runs.len()))
                            .monospace()
                            .size(11.0)
                            .color(p.muted),
                    );
                });
            });
            ui.add_space(6.0);

            if self.runs.is_empty() {
                ui.label(
                    RichText::new("No saved runs yet.")
                        .size(11.5)
                        .color(p.muted),
                );
                return;
            }

            egui::ScrollArea::vertical()
                .id_salt("history_scroll")
                .max_height(260.0)
                .show(ui, |ui| {
                    for run in self.runs.iter().take(15) {
                        let is_sel = selected_id.as_deref() == Some(run.id.as_str());
                        let frame = Frame::new()
                            .fill(if is_sel {
                                p.cyan.linear_multiply(0.14)
                            } else {
                                p.inset_bg
                            })
                            .stroke(Stroke::new(1.0, if is_sel { p.cyan } else { p.border }))
                            .corner_radius(CornerRadius::same(8))
                            .inner_margin(Margin::same(8));

                        frame.show(ui, |ui| {
                            ui.horizontal(|ui| {
                                if ui
                                    .link(
                                        RichText::new(&run.config.target_host)
                                            .monospace()
                                            .strong()
                                            .size(12.0)
                                            .color(p.text),
                                    )
                                    .clicked()
                                {
                                    click_select = Some(run.id.clone());
                                }
                                if run.summary.sent > 0 {
                                    ui.label(
                                        RichText::new(format!(
                                            "{} {:.0}",
                                            run.summary.rating.tier, run.summary.rating.score
                                        ))
                                        .monospace()
                                        .size(10.5)
                                        .color(p.cyan),
                                    );
                                }
                                ui.with_layout(
                                    egui::Layout::right_to_left(egui::Align::Center),
                                    |ui| {
                                        if ui
                                            .small_button(RichText::new("✕").color(p.rose))
                                            .on_hover_text("Delete run")
                                            .clicked()
                                        {
                                            click_delete = Some(run.id.clone());
                                        }
                                    },
                                );
                            });
                            ui.label(
                                RichText::new(format!(
                                    "{} · avg {}ms · loss {:.1}%",
                                    fmt_short_date(run.started_at_ms),
                                    fmt_opt_ms(run.summary.mean_rtt_ms),
                                    run.summary.packet_loss_pct
                                ))
                                .monospace()
                                .size(10.0)
                                .color(p.muted),
                            );
                        });
                        ui.add_space(5.0);
                    }
                });
        });

        if let Some(id) = click_select {
            self.select_run(id, ctx);
        }
        if let Some(id) = click_delete {
            self.delete_run(id, ctx);
        }
    }

    fn ui_bufferbloat_modal(&mut self, ctx: &egui::Context, p: &Palette) {
        if !self.show_bufferbloat {
            return;
        }
        let mut open = self.show_bufferbloat;
        egui::Window::new("Bufferbloat (Under-Load Latency) Test")
            .open(&mut open)
            .resizable(true)
            .default_width(560.0)
            .show(ctx, |ui| {
                ui.horizontal(|ui| {
                    ui.label("Target:");
                    ui.add_enabled(
                        !self.bb_running,
                        egui::TextEdit::singleline(&mut self.bb_target)
                            .desired_width(180.0)
                            .font(FontId::monospace(12.0)),
                    );
                    if ui
                        .add_enabled(!self.bb_running, egui::Button::new("Run ~11s Test"))
                        .clicked()
                    {
                        self.start_bufferbloat(ctx);
                    }
                    if self.bb_running {
                        ui.label(
                            RichText::new(format!("Running ({:?})…", self.bb_phase))
                                .monospace()
                                .color(p.amber),
                        );
                    }
                });

                if let Some(ref err) = self.bb_error {
                    ui.label(RichText::new(err).color(p.rose));
                }

                ui.add_space(6.0);
                let idle_pts: Vec<[f64; 2]> = self
                    .bb_points
                    .iter()
                    .filter(|pt| pt.phase == BufferbloatPhase::Idle)
                    .filter_map(|pt| pt.rtt_ms.map(|r| [pt.seq as f64, r]))
                    .collect();
                let load_pts: Vec<[f64; 2]> = self
                    .bb_points
                    .iter()
                    .filter(|pt| pt.phase == BufferbloatPhase::Loaded)
                    .filter_map(|pt| pt.rtt_ms.map(|r| [pt.seq as f64, r]))
                    .collect();
                let rec_pts: Vec<[f64; 2]> = self
                    .bb_points
                    .iter()
                    .filter(|pt| pt.phase == BufferbloatPhase::Recovery)
                    .filter_map(|pt| pt.rtt_ms.map(|r| [pt.seq as f64, r]))
                    .collect();

                Plot::new("bufferbloat_plot")
                    .height(180.0)
                    .legend(Legend::default())
                    .include_y(0.0)
                    .show(ui, |plot_ui| {
                        plot_ui.line(Line::new(PlotPoints::from(idle_pts)).name("Idle").color(p.cyan).width(2.0));
                        plot_ui.line(Line::new(PlotPoints::from(load_pts)).name("Loaded").color(p.amber).width(2.5));
                        plot_ui.line(Line::new(PlotPoints::from(rec_pts)).name("Recovery").color(p.emerald).width(2.0));
                    });

                if let Some(ref res) = self.bb_result {
                    ui.add_space(6.0);
                    Self::inset_frame(p).show(ui, |ui| {
                        ui.horizontal(|ui| {
                            ui.label(
                                RichText::new(format!("Grade {}", res.grade))
                                    .monospace()
                                    .size(18.0)
                                    .strong()
                                    .color(p.emerald),
                            );
                            ui.label(RichText::new(&res.verdict).size(11.5).color(p.text));
                        });
                        ui.label(
                            RichText::new(format!(
                                "Idle P50: {}ms · Loaded P50: {}ms · Inflation: +{}ms · Load: {:.1} Mbps",
                                fmt_opt_ms(res.idle_p50_ms),
                                fmt_opt_ms(res.loaded_p50_ms),
                                fmt_opt_ms(res.latency_increase_ms),
                                res.download_mbps
                            ))
                            .monospace()
                            .size(11.0)
                            .color(p.muted),
                        );
                    });
                }
            });
        self.show_bufferbloat = open;
    }
}

impl eframe::App for PacketSteadyEguiApp {
    fn update(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        if !self.theme_applied {
            self.apply_visuals(ctx);
        }
        self.drain_messages(ctx);

        let p = Palette::for_theme(self.dark_mode);
        self.ui_header(ctx, &p);

        egui::CentralPanel::default()
            .frame(Frame::new().fill(p.page_bg).inner_margin(Margin::same(12)))
            .show(ctx, |ui| {
                egui::ScrollArea::vertical().show(ui, |ui| {
                    if let Some(err) = self.error.clone() {
                        Frame::new()
                            .fill(p.rose.linear_multiply(0.15))
                            .stroke(Stroke::new(1.0, p.rose))
                            .corner_radius(CornerRadius::same(8))
                            .inner_margin(Margin::same(8))
                            .show(ui, |ui| {
                                ui.horizontal(|ui| {
                                    ui.label(RichText::new(&err).color(p.rose));
                                    if ui.button("Dismiss").clicked() {
                                        self.error = None;
                                    }
                                });
                            });
                        ui.add_space(8.0);
                    }

                    self.ui_controls_and_wifi(ui, ctx, &p);
                    ui.add_space(10.0);

                    let avail = ui.available_width();
                    let right_w = if avail > 1050.0 { 310.0 } else { 0.0 };
                    let left_w = if right_w > 0.0 {
                        (avail - right_w - 10.0).max(600.0)
                    } else {
                        avail
                    };

                    ui.horizontal_top(|ui| {
                        ui.allocate_ui_with_layout(
                            Vec2::new(left_w, 0.0),
                            egui::Layout::top_down(egui::Align::Min),
                            |ui| {
                                self.ui_kpi_strip(ui, &p);
                                ui.add_space(10.0);
                                self.ui_timeline_chart(ui, &p);
                                ui.add_space(10.0);
                                self.ui_histogram_and_anomalies(ui, &p);
                            },
                        );

                        if right_w > 0.0 {
                            ui.add_space(10.0);
                            ui.allocate_ui_with_layout(
                                Vec2::new(right_w, 0.0),
                                egui::Layout::top_down(egui::Align::Min),
                                |ui| {
                                    self.ui_rating_card(ui, &p);
                                    ui.add_space(10.0);
                                    self.ui_run_history(ui, ctx, &p);
                                },
                            );
                        }
                    });

                    if right_w == 0.0 {
                        ui.add_space(10.0);
                        self.ui_rating_card(ui, &p);
                        ui.add_space(10.0);
                        self.ui_run_history(ui, ctx, &p);
                    }
                });
            });

        self.ui_bufferbloat_modal(ctx, &p);
    }
}

fn build_histogram_bars(rtts: &[f64], p: &Palette) -> Vec<Bar> {
    if rtts.is_empty() {
        return Vec::new();
    }
    let min = rtts.iter().copied().fold(f64::INFINITY, f64::min);
    let max = rtts.iter().copied().fold(f64::NEG_INFINITY, f64::max);
    if (max - min) < 0.05 {
        return vec![Bar::new(min, rtts.len() as f64).width(0.5).fill(p.cyan)];
    }

    let bins = ((rtts.len() as f64).sqrt().ceil() as usize).clamp(5, 14);
    let width = (max - min) / bins as f64;
    let mut counts = vec![0usize; bins];
    for &v in rtts {
        let idx = (((v - min) / width).floor() as usize).min(bins - 1);
        counts[idx] += 1;
    }

    counts
        .into_iter()
        .enumerate()
        .map(|(i, c)| {
            let center = min + (i as f64 + 0.5) * width;
            let ratio = i as f64 / bins as f64;
            let fill = if ratio > 0.78 {
                p.amber
            } else if ratio > 0.55 {
                p.sky
            } else {
                p.cyan
            };
            Bar::new(center, c as f64).width(width * 0.82).fill(fill)
        })
        .collect()
}

fn fmt_opt_ms(v: Option<f64>) -> String {
    match v {
        Some(ms) if ms < 1.0 => format!("{ms:.2}"),
        Some(ms) => format!("{ms:.1}"),
        None => "—".into(),
    }
}

fn fmt_duration_ms(ms: i64) -> String {
    let total_secs = (ms.max(0) / 1000) as u64;
    let h = total_secs / 3600;
    let m = (total_secs % 3600) / 60;
    let s = total_secs % 60;
    if h > 0 {
        format!("{h}:{m:02}:{s:02}")
    } else {
        format!("{m}:{s:02}")
    }
}

fn fmt_clock(ts_ms: i64) -> String {
    DateTime::from_timestamp_millis(ts_ms)
        .map(|dt| dt.with_timezone(&Local).format("%H:%M:%S").to_string())
        .unwrap_or_else(|| "—".into())
}

fn fmt_short_date(ts_ms: i64) -> String {
    DateTime::from_timestamp_millis(ts_ms)
        .map(|dt| dt.with_timezone(&Local).format("%b %d %H:%M").to_string())
        .unwrap_or_else(|| "—".into())
}

fn resolve_db_path() -> PathBuf {
    if let Ok(env_path) = std::env::var("PACKETSTEADY_DB") {
        if !env_path.trim().is_empty() {
            return PathBuf::from(env_path);
        }
    }
    let repo_db = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("..")
        .join("data")
        .join("packetsteady.db");
    if repo_db.parent().is_some_and(|p| p.exists()) {
        return repo_db;
    }
    PathBuf::from("packetsteady.db")
}

fn main() -> eframe::Result<()> {
    let filter = EnvFilter::try_from_default_env()
        .unwrap_or_else(|_| EnvFilter::new("info,packetsteady_core=info,packetsteady_egui=info"));
    let _ = tracing_subscriber::fmt().with_env_filter(filter).try_init();

    let db_path = resolve_db_path();
    let store = Arc::new(
        packetsteady_core::SqliteTestStore::open(&db_path)
            .expect("Failed to open PacketSteady SQLite DB"),
    );
    let default_gateway = detect_default_gateway();

    let rt = Arc::new(
        tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .build()
            .expect("Failed to create Tokio runtime"),
    );

    let (probe_mode, manager) = rt.block_on(async {
        let prober = Arc::new(HybridIcmpProber::new());
        let mode = prober.mode();
        let manager = Arc::new(TestSessionManager::new(prober, store));
        (mode, manager)
    });

    info!(
        db = %db_path.display(),
        probe_mode = ?probe_mode,
        gateway = ?default_gateway,
        "PacketSteady egui prototype initialized"
    );

    let options = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default()
            .with_title("PacketSteady — Native Rust (egui) Prototype")
            .with_inner_size([1440.0, 920.0])
            .with_min_inner_size([1024.0, 700.0]),
        ..Default::default()
    };

    eframe::run_native(
        "PacketSteady (egui)",
        options,
        Box::new(move |cc| {
            Ok(Box::new(PacketSteadyEguiApp::new(
                cc,
                rt,
                manager,
                probe_mode,
                default_gateway,
            )))
        }),
    )
}
