use serde::{Deserialize, Serialize};

use crate::error::CoreError;
use crate::scoring::StabilityRating;

/// How the backend executes ICMP probes.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "kebab-case")]
pub enum ProbeMode {
    NativeIcmp,
    SystemPing,
}

/// Network probe protocol to measure latency with.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "lowercase")]
pub enum ProbeProtocol {
    #[default]
    Icmp,
    Tcp,
    Dns,
}

impl ProbeProtocol {
    pub fn as_str(&self) -> &'static str {
        match self {
            ProbeProtocol::Icmp => "icmp",
            ProbeProtocol::Tcp => "tcp",
            ProbeProtocol::Dns => "dns",
        }
    }

    pub fn from_db(value: &str) -> Self {
        match value {
            "tcp" => ProbeProtocol::Tcp,
            "dns" => ProbeProtocol::Dns,
            _ => ProbeProtocol::Icmp,
        }
    }
}

/// Configuration for a single network stability test run.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "camelCase")]
pub struct TestConfig {
    /// Target hostname or IP address (e.g. "1.1.1.1", "192.168.50.1", "cloudflare.com").
    pub target_host: String,
    /// Optional run duration in seconds. `None` runs continuously until manually stopped.
    #[serde(default)]
    pub duration_secs: Option<u64>,
    /// Delay between consecutive probes in milliseconds (100ms - 60,000ms).
    #[serde(default = "default_interval_ms")]
    pub interval_ms: u64,
    /// Per-probe timeout in milliseconds (100ms - 30,000ms).
    #[serde(default = "default_timeout_ms")]
    pub timeout_ms: u64,
    /// ICMP payload size in bytes (8 - 1472).
    #[serde(default = "default_packet_size_bytes")]
    pub packet_size_bytes: usize,
    /// Probe protocol (`icmp` default, `tcp`, or `dns`).
    #[serde(default)]
    pub protocol: ProbeProtocol,
    /// Target port when `protocol == Tcp` (default 443).
    #[serde(default)]
    pub tcp_port: Option<u16>,
    /// Optional local gateway / main router IP pinged simultaneously to isolate local Wi-Fi/Mesh vs ISP spikes.
    #[serde(default)]
    pub gateway_host: Option<String>,
    /// Optional satellite mesh node IP pinged simultaneously (3-hop mode: Client Wi-Fi vs Mesh Backhaul vs ISP).
    #[serde(default)]
    pub mesh_node_host: Option<String>,
}

fn default_interval_ms() -> u64 {
    1000
}

fn default_timeout_ms() -> u64 {
    1500
}

fn default_packet_size_bytes() -> usize {
    32
}

impl TestConfig {
    pub fn validate(&self) -> Result<(), CoreError> {
        let host = self.target_host.trim();
        if host.is_empty() {
            return Err(CoreError::InvalidConfig(
                "Target host cannot be empty".into(),
            ));
        }
        if host.len() > 253 || host.chars().any(|c| c.is_whitespace()) {
            return Err(CoreError::InvalidConfig(
                "Target host must be a valid hostname or IP address".into(),
            ));
        }
        if let Some(d) = self.duration_secs {
            if d == 0 || d > 86_400 * 7 {
                return Err(CoreError::InvalidConfig(
                    "Duration must be between 1 second and 7 days".into(),
                ));
            }
        }
        if !(100..=60_000).contains(&self.interval_ms) {
            return Err(CoreError::InvalidConfig(
                "Interval must be between 100ms and 60,000ms".into(),
            ));
        }
        if !(100..=30_000).contains(&self.timeout_ms) {
            return Err(CoreError::InvalidConfig(
                "Timeout must be between 100ms and 30,000ms".into(),
            ));
        }
        if !(8..=1472).contains(&self.packet_size_bytes) {
            return Err(CoreError::InvalidConfig(
                "Packet size must be between 8 and 1472 bytes".into(),
            ));
        }
        if let Some(port) = self.tcp_port {
            if port == 0 {
                return Err(CoreError::InvalidConfig(
                    "TCP port must be between 1 and 65535".into(),
                ));
            }
        }
        if let Some(ref gw) = self.gateway_host {
            let trimmed = gw.trim();
            if !trimmed.is_empty() && (trimmed.len() > 253 || trimmed.chars().any(|c| c.is_whitespace())) {
                return Err(CoreError::InvalidConfig(
                    "Gateway host must be a valid IP or hostname".into(),
                ));
            }
        }
        if let Some(ref node) = self.mesh_node_host {
            let trimmed = node.trim();
            if !trimmed.is_empty() && (trimmed.len() > 253 || trimmed.chars().any(|c| c.is_whitespace())) {
                return Err(CoreError::InvalidConfig(
                    "Mesh node host must be a valid IP or hostname".into(),
                ));
            }
        }
        Ok(())
    }
}

/// Outcome of a single ICMP probe.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "lowercase")]
pub enum SampleStatus {
    Ok,
    Timeout,
    Unreachable,
    Error,
}

impl SampleStatus {
    pub fn as_str(&self) -> &'static str {
        match self {
            SampleStatus::Ok => "ok",
            SampleStatus::Timeout => "timeout",
            SampleStatus::Unreachable => "unreachable",
            SampleStatus::Error => "error",
        }
    }

    pub fn from_db(value: &str) -> Self {
        match value {
            "ok" => SampleStatus::Ok,
            "timeout" => SampleStatus::Timeout,
            "unreachable" => SampleStatus::Unreachable,
            _ => SampleStatus::Error,
        }
    }
}

/// Lifecycle state of a stability test run.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "lowercase")]
pub enum TestStatus {
    Running,
    Completed,
    Stopped,
    Failed,
}

impl TestStatus {
    pub fn as_str(&self) -> &'static str {
        match self {
            TestStatus::Running => "running",
            TestStatus::Completed => "completed",
            TestStatus::Stopped => "stopped",
            TestStatus::Failed => "failed",
        }
    }

    pub fn from_db(value: &str) -> Self {
        match value {
            "running" => TestStatus::Running,
            "completed" => TestStatus::Completed,
            "stopped" => TestStatus::Stopped,
            _ => TestStatus::Failed,
        }
    }
}

/// Quick qualitative stability indicator derived from loss, jitter, and std deviation.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "kebab-case")]
pub enum StabilityGrade {
    Pending,
    Steady,
    MinorJitter,
    Unstable,
    Degraded,
}

/// One measured probe result (optionally enriched with simultaneous gateway RTT & Wi-Fi radio telemetry).
#[derive(Debug, Clone, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "camelCase")]
pub struct PingSample {
    pub seq: u64,
    pub timestamp_ms: i64,
    pub rtt_ms: Option<f64>,
    pub status: SampleStatus,
    pub ttl: Option<u8>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
    /// Simultaneous local gateway/router RTT when multi-hop mesh isolation is enabled.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub gateway_rtt_ms: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub gateway_status: Option<SampleStatus>,
    /// Simultaneous satellite mesh node RTT (3-hop mode: separates Client Wi-Fi from Mesh Backhaul).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mesh_node_rtt_ms: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mesh_node_status: Option<SampleStatus>,
    /// Active Wi-Fi AP BSSID / radio metrics at sample time (for mesh roaming & signal correlation).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wifi_bssid: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wifi_signal_dbm: Option<i32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wifi_freq_mhz: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wifi_band: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wifi_tx_mbps: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wifi_rx_mbps: Option<f64>,
}

/// Rolling / aggregate stability statistics for a test run.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "camelCase")]
pub struct StabilitySummary {
    pub sent: u64,
    pub received: u64,
    pub dropped: u64,
    pub packet_loss_pct: f64,
    pub last_rtt_ms: Option<f64>,
    pub min_rtt_ms: Option<f64>,
    pub max_rtt_ms: Option<f64>,
    pub mean_rtt_ms: Option<f64>,
    pub std_dev_ms: Option<f64>,
    /// RFC 3550 smoothed interarrival jitter.
    pub jitter_ms: Option<f64>,
    /// Mean absolute difference between consecutive successful pings.
    pub mean_abs_delta_ms: Option<f64>,
    pub p50_rtt_ms: Option<f64>,
    pub p95_rtt_ms: Option<f64>,
    pub p99_rtt_ms: Option<f64>,
    pub current_drop_streak: u64,
    pub max_drop_streak: u64,
    pub grade: StabilityGrade,
    pub rating: StabilityRating,
}

impl Default for StabilitySummary {
    fn default() -> Self {
        Self {
            sent: 0,
            received: 0,
            dropped: 0,
            packet_loss_pct: 0.0,
            last_rtt_ms: None,
            min_rtt_ms: None,
            max_rtt_ms: None,
            mean_rtt_ms: None,
            std_dev_ms: None,
            jitter_ms: None,
            mean_abs_delta_ms: None,
            p50_rtt_ms: None,
            p95_rtt_ms: None,
            p99_rtt_ms: None,
            current_drop_streak: 0,
            max_drop_streak: 0,
            grade: StabilityGrade::Pending,
            rating: StabilityRating::default(),
        }
    }
}

/// Metadata + summary snapshot of a stability test run.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "camelCase")]
pub struct TestRun {
    pub id: String,
    pub config: TestConfig,
    pub resolved_ip: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub gateway_resolved_ip: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mesh_node_resolved_ip: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wifi_ssid: Option<String>,
    pub status: TestStatus,
    pub started_at_ms: i64,
    pub ended_at_ms: Option<i64>,
    pub summary: StabilitySummary,
}

/// Side-by-side comparison payload for Before vs. After A/B run tuning.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "camelCase")]
pub struct RunComparisonDeltas {
    pub rating_delta: f64,
    pub mean_rtt_delta_ms: Option<f64>,
    pub p95_rtt_delta_ms: Option<f64>,
    pub p99_rtt_delta_ms: Option<f64>,
    pub jitter_delta_ms: Option<f64>,
    pub std_dev_delta_ms: Option<f64>,
    pub packet_loss_delta_pct: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "camelCase")]
pub struct CompareRunsResponse {
    pub run_a: TestRun,
    pub run_b: TestRun,
    pub samples_a: Vec<PingSample>,
    pub samples_b: Vec<PingSample>,
    pub deltas: RunComparisonDeltas,
}

/// Real-time telemetry events broadcast to subscribers (SSE in web mode, Tauri events in desktop mode).
#[derive(Debug, Clone, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum TestEvent {
    Sample {
        #[serde(rename = "runId")]
        run_id: String,
        sample: PingSample,
        summary: StabilitySummary,
        #[serde(rename = "elapsedMs")]
        elapsed_ms: i64,
        #[serde(rename = "remainingMs")]
        remaining_ms: Option<i64>,
    },
    Finished {
        run: TestRun,
    },
}
