//! `packetsteady-core` — UI-agnostic and HTTP-agnostic network stability engine.
//!
//! Designed as a standalone library crate so it can be embedded directly in:
//! - `packetsteady-api` (Axum web server today)
//! - a future Tauri v2 desktop app (tomorrow, with zero rewrite)

pub mod anomalies;
pub mod bufferbloat;
pub mod error;
pub mod models;
pub mod probe;
pub mod runner;
pub mod scoring;
pub mod stats;
pub mod storage;
pub mod wifi;

pub use anomalies::{
    analyze_samples, AnomalyEvent, AnomalyKind, AnomalySeverity, FaultAttribution, GatewayAnalysis,
    PeriodicityReport, RunAnalysis,
};
pub use bufferbloat::{
    run_bufferbloat_test, BufferbloatEvent, BufferbloatPhase, BufferbloatPoint, BufferbloatResult,
};
pub use error::CoreError;
pub use models::{
    CompareRunsResponse, PingSample, ProbeMode, ProbeProtocol, RunComparisonDeltas, SampleStatus,
    StabilityGrade, StabilitySummary, TestConfig, TestEvent, TestRun, TestStatus,
};
pub use probe::{detect_default_gateway, HybridIcmpProber, ProbeExecutor, ProbeResult};
pub use runner::TestSessionManager;
pub use scoring::{
    RatingFactor, RatingTrend, StabilityRating, WorkloadReadiness, WorkloadStatus,
};
pub use stats::StatisticsEngine;
pub use storage::{SqliteTestStore, TestStore};
pub use wifi::{
    detect_wifi_interface, poll_wifi_snapshot, BssidAlias, ExternalWifiProvider, LinuxWifiProvider,
    WifiProvider, WifiSnapshot,
};
