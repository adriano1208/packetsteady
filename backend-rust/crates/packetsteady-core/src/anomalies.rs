use std::collections::HashMap;

use serde::{Deserialize, Serialize};

use crate::models::{PingSample, SampleStatus};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "kebab-case")]
pub enum AnomalyKind {
    LatencySpike,
    ClientWifiSpike,
    MeshBackhaulSpike,
    MeshWifiSpike,
    IspWanSpike,
    PacketDrop,
    DropBurst,
    WifiRoam,
    BandSwitch,
    WeakSignal,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "lowercase")]
pub enum AnomalySeverity {
    Info,
    Warning,
    Critical,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "camelCase")]
pub struct AnomalyEvent {
    pub seq: u64,
    pub timestamp_ms: i64,
    pub kind: AnomalyKind,
    pub severity: AnomalySeverity,
    pub title: String,
    pub detail: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub rtt_ms: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub gateway_rtt_ms: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub mesh_node_rtt_ms: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub bssid: Option<String>,
}

/// Detection of rhythmic/periodic latency spikes (common signature of background Wi-Fi scans or mesh beacons).
#[derive(Debug, Clone, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "camelCase")]
pub struct PeriodicityReport {
    pub detected: bool,
    pub estimated_interval_secs: Option<f64>,
    pub spike_count: usize,
    pub confidence: f64,
    pub message: String,
}

/// Aggregate hop breakdown for local router + optional satellite mesh node.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "camelCase")]
pub struct GatewayAnalysis {
    pub sent: u64,
    pub received: u64,
    pub dropped: u64,
    pub packet_loss_pct: f64,
    pub mean_rtt_ms: Option<f64>,
    pub p95_rtt_ms: Option<f64>,
    pub max_rtt_ms: Option<f64>,
    pub pure_wan_mean_ms: Option<f64>,
    pub mesh_node_mean_rtt_ms: Option<f64>,
    pub mesh_node_p95_rtt_ms: Option<f64>,
    pub backhaul_delta_mean_ms: Option<f64>,
    pub mesh_attributed_spikes: usize,
    pub wan_attributed_spikes: usize,
}

/// 1-glance fault attribution summary showing where latency spikes originate across hops.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "camelCase")]
pub struct FaultAttribution {
    pub three_hop_active: bool,
    pub total_spikes: usize,
    /// Spikes present on Mesh Node + Main Router + Internet (Laptop <-> Mesh Node Wi-Fi).
    pub client_wifi_spikes: usize,
    /// Spikes where Mesh Node stayed fast while Main Router + Internet spiked (Node <-> Main Router backhaul).
    pub mesh_backhaul_spikes: usize,
    /// Combined Local Wi-Fi/Mesh spikes when running 2-hop mode (no separate Mesh Node IP).
    pub local_mesh_spikes: usize,
    /// Spikes where Main Router stayed steady while Internet spiked (Upstream ISP / WAN).
    pub isp_wan_spikes: usize,
    /// Unattributed spikes when running single-target mode only.
    pub unattributed_spikes: usize,
    pub primary_culprit: String,
    pub verdict: String,
}

/// Full diagnostic analysis of a test run's samples, Wi-Fi roams, anomalies, periodicity, and fault attribution.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "camelCase")]
pub struct RunAnalysis {
    pub anomalies: Vec<AnomalyEvent>,
    pub periodicity: PeriodicityReport,
    pub gateway: Option<GatewayAnalysis>,
    pub attribution: FaultAttribution,
    pub roam_count: usize,
    pub unique_bssids: Vec<String>,
    pub min_signal_dbm: Option<i32>,
    pub avg_signal_dbm: Option<f64>,
}

/// Analyze a run's samples to surface spikes, drop bursts, 2-hop & 3-hop fault attribution, Wi-Fi roaming, and periodicity.
pub fn analyze_samples(
    samples: &[PingSample],
    aliases: &HashMap<String, String>,
) -> RunAnalysis {
    let mut ok_rtts: Vec<f64> = samples
        .iter()
        .filter_map(|s| if s.status == SampleStatus::Ok { s.rtt_ms } else { None })
        .collect();
    ok_rtts.sort_by(|a, b| a.total_cmp(b));
    let median_rtt = median_of_sorted(&ok_rtts);

    let mut gw_rtts: Vec<f64> = samples
        .iter()
        .filter_map(|s| {
            if s.gateway_status == Some(SampleStatus::Ok) {
                s.gateway_rtt_ms
            } else {
                None
            }
        })
        .collect();
    gw_rtts.sort_by(|a, b| a.total_cmp(b));
    let median_gw = median_of_sorted(&gw_rtts);

    let mut node_rtts: Vec<f64> = samples
        .iter()
        .filter_map(|s| {
            if s.mesh_node_status == Some(SampleStatus::Ok) {
                s.mesh_node_rtt_ms
            } else {
                None
            }
        })
        .collect();
    node_rtts.sort_by(|a, b| a.total_cmp(b));
    let median_node = median_of_sorted(&node_rtts);

    let spike_threshold = median_rtt.map(|m| (m * 3.0).max(m + 25.0));
    let gw_spike_threshold = median_gw.map(|m| (m * 3.0).max(m + 15.0));
    let node_spike_threshold = median_node.map(|m| (m * 3.0).max(m + 12.0));

    let three_hop_active = !gw_rtts.is_empty() && !node_rtts.is_empty();

    let mut anomalies: Vec<AnomalyEvent> = Vec::new();
    let mut spike_timestamps: Vec<i64> = Vec::new();

    let mut prev_bssid: Option<String> = None;
    let mut prev_band: Option<String> = None;
    let mut unique_bssids: Vec<String> = Vec::new();
    let mut roam_count: usize = 0;

    let mut signal_sum: i64 = 0;
    let mut signal_cnt: i64 = 0;
    let mut min_signal: Option<i32> = None;
    let mut in_weak_signal = false;

    let mut drop_streak: u64 = 0;

    let mut client_wifi_spikes: usize = 0;
    let mut mesh_backhaul_spikes: usize = 0;
    let mut local_mesh_spikes: usize = 0;
    let mut isp_wan_spikes: usize = 0;
    let mut unattributed_spikes: usize = 0;

    for s in samples {
        // Track Wi-Fi radio telemetry & roaming
        if let Some(ref bssid) = s.wifi_bssid {
            if !unique_bssids.contains(bssid) {
                unique_bssids.push(bssid.clone());
            }
            if let Some(ref prev) = prev_bssid {
                if prev != bssid {
                    roam_count += 1;
                    let from_name = format_bssid(prev, aliases);
                    let to_name = format_bssid(bssid, aliases);
                    let band_note = s
                        .wifi_band
                        .as_deref()
                        .map(|b| format!(" ({b})"))
                        .unwrap_or_default();
                    anomalies.push(AnomalyEvent {
                        seq: s.seq,
                        timestamp_ms: s.timestamp_ms,
                        kind: AnomalyKind::WifiRoam,
                        severity: AnomalySeverity::Warning,
                        title: format!("Roamed to {to_name}{band_note}"),
                        detail: format!("Switched AP from {from_name} → {to_name}"),
                        rtt_ms: s.rtt_ms,
                        gateway_rtt_ms: s.gateway_rtt_ms,
                        mesh_node_rtt_ms: s.mesh_node_rtt_ms,
                        bssid: Some(bssid.clone()),
                    });
                }
            }
            prev_bssid = Some(bssid.clone());
        }

        if let Some(ref band) = s.wifi_band {
            if let Some(ref prev) = prev_band {
                if prev != band {
                    anomalies.push(AnomalyEvent {
                        seq: s.seq,
                        timestamp_ms: s.timestamp_ms,
                        kind: AnomalyKind::BandSwitch,
                        severity: AnomalySeverity::Info,
                        title: format!("Band switch: {prev} → {band}"),
                        detail: "Wi-Fi radio changed frequency band mid-test.".into(),
                        rtt_ms: s.rtt_ms,
                        gateway_rtt_ms: s.gateway_rtt_ms,
                        mesh_node_rtt_ms: s.mesh_node_rtt_ms,
                        bssid: s.wifi_bssid.clone(),
                    });
                }
            }
            prev_band = Some(band.clone());
        }

        if let Some(dbm) = s.wifi_signal_dbm {
            signal_sum += dbm as i64;
            signal_cnt += 1;
            min_signal = Some(min_signal.map_or(dbm, |m| m.min(dbm)));
            if dbm <= -74 && !in_weak_signal {
                in_weak_signal = true;
                anomalies.push(AnomalyEvent {
                    seq: s.seq,
                    timestamp_ms: s.timestamp_ms,
                    kind: AnomalyKind::WeakSignal,
                    severity: AnomalySeverity::Warning,
                    title: format!("Weak Wi-Fi signal ({dbm} dBm)"),
                    detail: "Possible sticky mesh client clinging to a distant node.".into(),
                    rtt_ms: s.rtt_ms,
                    gateway_rtt_ms: s.gateway_rtt_ms,
                    mesh_node_rtt_ms: s.mesh_node_rtt_ms,
                    bssid: s.wifi_bssid.clone(),
                });
            } else if dbm > -70 {
                in_weak_signal = false;
            }
        }

        // Track packet drops & drop bursts
        if s.status != SampleStatus::Ok || s.rtt_ms.is_none() {
            drop_streak += 1;
            if drop_streak == 1 {
                anomalies.push(AnomalyEvent {
                    seq: s.seq,
                    timestamp_ms: s.timestamp_ms,
                    kind: AnomalyKind::PacketDrop,
                    severity: AnomalySeverity::Warning,
                    title: format!("Packet dropped (seq #{})", s.seq),
                    detail: s
                        .error
                        .clone()
                        .unwrap_or_else(|| "Probe timed out".into()),
                    rtt_ms: None,
                    gateway_rtt_ms: s.gateway_rtt_ms,
                    mesh_node_rtt_ms: s.mesh_node_rtt_ms,
                    bssid: s.wifi_bssid.clone(),
                });
            } else if drop_streak == 3 {
                anomalies.push(AnomalyEvent {
                    seq: s.seq,
                    timestamp_ms: s.timestamp_ms,
                    kind: AnomalyKind::DropBurst,
                    severity: AnomalySeverity::Critical,
                    title: "Multi-packet dropout burst (3+ lost)".into(),
                    detail: "Consecutive losses indicate a link stall, mesh backhaul drop, or roam handoff.".into(),
                    rtt_ms: None,
                    gateway_rtt_ms: s.gateway_rtt_ms,
                    mesh_node_rtt_ms: s.mesh_node_rtt_ms,
                    bssid: s.wifi_bssid.clone(),
                });
            }
            continue;
        }
        drop_streak = 0;

        // Track latency spikes with 3-hop or 2-hop fault attribution
        if let (Some(rtt), Some(thresh), Some(med)) = (s.rtt_ms, spike_threshold, median_rtt) {
            if rtt >= thresh {
                spike_timestamps.push(s.timestamp_ms);
                let ratio = if med > 0.1 { rtt / med } else { 1.0 };

                let (kind, title, detail) =
                    if let (Some(gw_rtt), Some(gw_thresh)) = (s.gateway_rtt_ms, gw_spike_threshold)
                    {
                        if gw_rtt >= gw_thresh {
                            // Local side spiked — check if we also have the Mesh Node hop to isolate Client Wi-Fi vs Backhaul!
                            if let (Some(node_rtt), Some(node_thresh)) =
                                (s.mesh_node_rtt_ms, node_spike_threshold)
                            {
                                if node_rtt >= node_thresh {
                                    client_wifi_spikes += 1;
                                    (
                                        AnomalyKind::ClientWifiSpike,
                                        format!("Client Wi-Fi spike: {rtt:.1} ms"),
                                        format!(
                                            "Mesh node ({node_rtt:.1} ms) & router ({gw_rtt:.1} ms) both spiked — issue is between this device and the mesh node."
                                        ),
                                    )
                                } else {
                                    mesh_backhaul_spikes += 1;
                                    (
                                        AnomalyKind::MeshBackhaulSpike,
                                        format!("Mesh backhaul spike: {rtt:.1} ms"),
                                        format!(
                                            "Mesh node stayed steady ({node_rtt:.1} ms) while main router spiked to {gw_rtt:.1} ms — wireless mesh backhaul bottleneck."
                                        ),
                                    )
                                }
                            } else {
                                local_mesh_spikes += 1;
                                (
                                    AnomalyKind::MeshWifiSpike,
                                    format!("Mesh/Wi-Fi spike: {rtt:.1} ms"),
                                    format!(
                                        "Router also spiked to {gw_rtt:.1} ms ({ratio:.1}× median) — local Wi-Fi or mesh backhaul contention."
                                    ),
                                )
                            }
                        } else {
                            isp_wan_spikes += 1;
                            (
                                AnomalyKind::IspWanSpike,
                                format!("ISP/WAN spike: {rtt:.1} ms"),
                                format!(
                                    "Router stayed steady at {gw_rtt:.1} ms while external target spiked ({ratio:.1}× median) — upstream ISP jitter."
                                ),
                            )
                        }
                    } else {
                        unattributed_spikes += 1;
                        (
                            AnomalyKind::LatencySpike,
                            format!("Latency spike: {rtt:.1} ms"),
                            format!("{ratio:.1}× above median ({med:.1} ms)"),
                        )
                    };

                anomalies.push(AnomalyEvent {
                    seq: s.seq,
                    timestamp_ms: s.timestamp_ms,
                    kind,
                    severity: if rtt >= thresh * 2.0 {
                        AnomalySeverity::Critical
                    } else {
                        AnomalySeverity::Warning
                    },
                    title,
                    detail,
                    rtt_ms: Some(rtt),
                    gateway_rtt_ms: s.gateway_rtt_ms,
                    mesh_node_rtt_ms: s.mesh_node_rtt_ms,
                    bssid: s.wifi_bssid.clone(),
                });
            }
        }
    }

    let periodicity = detect_periodicity(&spike_timestamps);

    let gw_total: u64 = samples
        .iter()
        .filter(|s| s.gateway_status.is_some())
        .count() as u64;
    let gateway = if gw_total > 0 {
        let gw_recv = gw_rtts.len() as u64;
        let gw_drop = gw_total.saturating_sub(gw_recv);
        let gw_mean = mean_of(&gw_rtts);
        let gw_p95 = p95_of_sorted(&gw_rtts);
        let gw_max = gw_rtts.last().map(|v| round2(*v));

        let wan_deltas: Vec<f64> = samples
            .iter()
            .filter_map(|s| match (s.rtt_ms, s.gateway_rtt_ms) {
                (Some(ext), Some(gw)) => Some((ext - gw).max(0.0)),
                _ => None,
            })
            .collect();
        let pure_wan_mean_ms = mean_of(&wan_deltas);

        let mesh_node_mean_rtt_ms = mean_of(&node_rtts);
        let mesh_node_p95_rtt_ms = p95_of_sorted(&node_rtts);
        let backhaul_deltas: Vec<f64> = samples
            .iter()
            .filter_map(|s| match (s.gateway_rtt_ms, s.mesh_node_rtt_ms) {
                (Some(gw), Some(node)) => Some((gw - node).max(0.0)),
                _ => None,
            })
            .collect();
        let backhaul_delta_mean_ms = mean_of(&backhaul_deltas);

        Some(GatewayAnalysis {
            sent: gw_total,
            received: gw_recv,
            dropped: gw_drop,
            packet_loss_pct: round2((gw_drop as f64 / gw_total as f64) * 100.0),
            mean_rtt_ms: gw_mean,
            p95_rtt_ms: gw_p95,
            max_rtt_ms: gw_max,
            pure_wan_mean_ms,
            mesh_node_mean_rtt_ms,
            mesh_node_p95_rtt_ms,
            backhaul_delta_mean_ms,
            mesh_attributed_spikes: client_wifi_spikes + mesh_backhaul_spikes + local_mesh_spikes,
            wan_attributed_spikes: isp_wan_spikes,
        })
    } else {
        None
    };

    let attribution = build_fault_attribution(
        three_hop_active,
        client_wifi_spikes,
        mesh_backhaul_spikes,
        local_mesh_spikes,
        isp_wan_spikes,
        unattributed_spikes,
        gateway.as_ref(),
    );

    anomalies.reverse();
    anomalies.truncate(150);

    RunAnalysis {
        anomalies,
        periodicity,
        gateway,
        attribution,
        roam_count,
        unique_bssids,
        min_signal_dbm: min_signal,
        avg_signal_dbm: if signal_cnt > 0 {
            Some(round2(signal_sum as f64 / signal_cnt as f64))
        } else {
            None
        },
    }
}

fn build_fault_attribution(
    three_hop_active: bool,
    client_wifi_spikes: usize,
    mesh_backhaul_spikes: usize,
    local_mesh_spikes: usize,
    isp_wan_spikes: usize,
    unattributed_spikes: usize,
    gateway: Option<&GatewayAnalysis>,
) -> FaultAttribution {
    let total_spikes =
        client_wifi_spikes + mesh_backhaul_spikes + local_mesh_spikes + isp_wan_spikes + unattributed_spikes;

    if total_spikes == 0 {
        let wan_note = gateway
            .and_then(|g| g.pure_wan_mean_ms)
            .map(|w| format!(" Pure WAN averages {w:.1} ms."))
            .unwrap_or_default();
        return FaultAttribution {
            three_hop_active,
            total_spikes: 0,
            client_wifi_spikes: 0,
            mesh_backhaul_spikes: 0,
            local_mesh_spikes: 0,
            isp_wan_spikes: 0,
            unattributed_spikes: 0,
            primary_culprit: "Healthy".into(),
            verdict: format!("No significant latency spikes detected across hops.{wan_note}"),
        };
    }

    if gateway.is_none() {
        return FaultAttribution {
            three_hop_active: false,
            total_spikes,
            client_wifi_spikes,
            mesh_backhaul_spikes,
            local_mesh_spikes,
            isp_wan_spikes,
            unattributed_spikes,
            primary_culprit: "Enable Multi-Hop".into(),
            verdict: format!(
                "{total_spikes} spike{} detected — enable Multi-Hop (Router + optional Mesh Node IP) to pinpoint Wi-Fi vs. Mesh Backhaul vs. ISP.",
                if total_spikes == 1 { "" } else { "s" }
            ),
        };
    }

    let buckets = [
        ("Client Wi-Fi", client_wifi_spikes),
        ("Mesh Backhaul", mesh_backhaul_spikes),
        ("Local Wi-Fi / Mesh", local_mesh_spikes),
        ("ISP / WAN", isp_wan_spikes),
    ];

    let (top_name, top_count) = buckets
        .into_iter()
        .max_by_key(|(_, c)| *c)
        .unwrap_or(("Mixed", 0));

    let pct = ((top_count as f64 / total_spikes as f64) * 100.0).round() as usize;

    let (primary_culprit, verdict) = if pct >= 60 {
        let msg = match top_name {
            "Client Wi-Fi" => format!(
                "{pct}% of spikes originate on your device-to-mesh-node Wi-Fi link (check client signal, band, or OS background scans)."
            ),
            "Mesh Backhaul" => format!(
                "{pct}% of spikes originate on the wireless backhaul between your mesh node and main router (try moving the node closer or using wired Ethernet backhaul)."
            ),
            "Local Wi-Fi / Mesh" => format!(
                "{pct}% of spikes are inside your local Wi-Fi/mesh rather than your ISP — add your Mesh Node IP to isolate client Wi-Fi vs. backhaul."
            ),
            _ => format!(
                "{pct}% of spikes are upstream on your ISP / WAN while your local router stays steady."
            ),
        };
        (top_name.to_string(), msg)
    } else {
        (
            "Mixed".into(),
            "Spikes are split across local Wi-Fi/mesh and upstream ISP hops.".into(),
        )
    };

    FaultAttribution {
        three_hop_active,
        total_spikes,
        client_wifi_spikes,
        mesh_backhaul_spikes,
        local_mesh_spikes,
        isp_wan_spikes,
        unattributed_spikes,
        primary_culprit,
        verdict,
    }
}

fn median_of_sorted(sorted: &[f64]) -> Option<f64> {
    if sorted.is_empty() {
        None
    } else {
        Some(sorted[sorted.len() / 2])
    }
}

fn p95_of_sorted(sorted: &[f64]) -> Option<f64> {
    if sorted.is_empty() {
        None
    } else {
        let idx = ((sorted.len() - 1) as f64 * 0.95).round() as usize;
        Some(round2(sorted[idx]))
    }
}

fn mean_of(vals: &[f64]) -> Option<f64> {
    if vals.is_empty() {
        None
    } else {
        Some(round2(vals.iter().sum::<f64>() / vals.len() as f64))
    }
}

fn format_bssid(bssid: &str, aliases: &HashMap<String, String>) -> String {
    match aliases.get(bssid) {
        Some(alias) => alias.clone(),
        None => bssid.to_string(),
    }
}

fn detect_periodicity(timestamps_ms: &[i64]) -> PeriodicityReport {
    if timestamps_ms.len() < 3 {
        return PeriodicityReport {
            detected: false,
            estimated_interval_secs: None,
            spike_count: timestamps_ms.len(),
            confidence: 0.0,
            message: "No rhythmic spike pattern detected.".into(),
        };
    }

    let mut clusters: Vec<i64> = Vec::new();
    for &ts in timestamps_ms {
        if clusters.last().map_or(true, |&prev| ts - prev >= 4_000) {
            clusters.push(ts);
        }
    }

    if clusters.len() < 3 {
        return PeriodicityReport {
            detected: false,
            estimated_interval_secs: None,
            spike_count: clusters.len(),
            confidence: 0.0,
            message: "Too few distinct spike events to assess periodicity.".into(),
        };
    }

    let intervals: Vec<f64> = clusters
        .windows(2)
        .map(|w| (w[1] - w[0]) as f64 / 1000.0)
        .filter(|&dt| dt >= 5.0)
        .collect();

    if intervals.len() < 2 {
        return PeriodicityReport {
            detected: false,
            estimated_interval_secs: None,
            spike_count: clusters.len(),
            confidence: 0.0,
            message: "Spikes appear irregular rather than periodic.".into(),
        };
    }

    let mean = intervals.iter().sum::<f64>() / intervals.len() as f64;
    let var = intervals.iter().map(|v| (v - mean).powi(2)).sum::<f64>() / intervals.len() as f64;
    let cv = if mean > 0.0 { var.sqrt() / mean } else { 1.0 };

    if cv <= 0.25 && mean >= 8.0 {
        let confidence = ((1.0 - cv / 0.25) * 0.6 + 0.4).clamp(0.0, 1.0);
        PeriodicityReport {
            detected: true,
            estimated_interval_secs: Some(round2(mean)),
            spike_count: clusters.len(),
            confidence: round2(confidence),
            message: format!(
                "Periodic spikes detected roughly every {:.0}s ({} clusters) — common signature of Linux background Wi-Fi scanning or mesh topology beacons.",
                mean,
                clusters.len()
            ),
        }
    } else {
        PeriodicityReport {
            detected: false,
            estimated_interval_secs: None,
            spike_count: clusters.len(),
            confidence: 0.0,
            message: "Spikes do not follow a fixed periodic schedule.".into(),
        }
    }
}

fn round2(v: f64) -> f64 {
    (v * 100.0).round() / 100.0
}

#[cfg(test)]
mod tests {
    use super::*;

    fn mk_sample(
        seq: u64,
        ts_sec: i64,
        rtt: f64,
        gw_rtt: Option<f64>,
        node_rtt: Option<f64>,
        bssid: Option<&str>,
    ) -> PingSample {
        PingSample {
            seq,
            timestamp_ms: ts_sec * 1000,
            rtt_ms: Some(rtt),
            status: SampleStatus::Ok,
            ttl: Some(64),
            error: None,
            gateway_rtt_ms: gw_rtt,
            gateway_status: gw_rtt.map(|_| SampleStatus::Ok),
            mesh_node_rtt_ms: node_rtt,
            mesh_node_status: node_rtt.map(|_| SampleStatus::Ok),
            wifi_bssid: bssid.map(|s| s.to_string()),
            wifi_signal_dbm: Some(-45),
            wifi_freq_mhz: Some(5180),
            wifi_band: Some("5 GHz".into()),
            wifi_tx_mbps: Some(200.0),
            wifi_rx_mbps: Some(200.0),
        }
    }

    #[test]
    fn attributes_three_hop_client_backhaul_and_isp_spikes() {
        let mut samples = Vec::new();
        for sec in 1..=180 {
            let bssid = if sec >= 90 { "AA:BB:CC:00:00:02" } else { "AA:BB:CC:00:00:01" };
            let (rtt, gw, node) = match sec {
                // Client Wi-Fi spike: all 3 jump together
                60 => (72.0, 68.0, 65.0),
                // Mesh Backhaul spike: node stays 2ms, router & internet jump
                120 => (75.0, 71.0, 2.0),
                // ISP spike: node & router stay low, internet jumps
                180 => (85.0, 4.0, 2.0),
                _ => (6.0, 4.0, 2.0),
            };
            samples.push(mk_sample(sec as u64, sec, rtt, Some(gw), Some(node), Some(bssid)));
        }

        let mut aliases = HashMap::new();
        aliases.insert("AA:BB:CC:00:00:02".into(), "Office Node".into());

        let report = analyze_samples(&samples, &aliases);
        assert_eq!(report.roam_count, 1);
        assert!(report.periodicity.detected);
        assert!(report.attribution.three_hop_active);
        assert_eq!(report.attribution.client_wifi_spikes, 1);
        assert_eq!(report.attribution.mesh_backhaul_spikes, 1);
        assert_eq!(report.attribution.isp_wan_spikes, 1);
        let gw = report.gateway.unwrap();
        assert!(gw.backhaul_delta_mean_ms.unwrap() >= 2.0);
    }
}
