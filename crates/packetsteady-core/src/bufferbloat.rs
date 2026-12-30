use std::sync::Arc;
use std::time::{Duration, Instant};

use chrono::Utc;
use serde::{Deserialize, Serialize};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpStream;
use tokio::sync::mpsc;

use crate::error::CoreError;
use crate::models::SampleStatus;
use crate::probe::ProbeExecutor;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "lowercase")]
pub enum BufferbloatPhase {
    Idle,
    Loaded,
    Recovery,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "camelCase")]
pub struct BufferbloatPoint {
    pub seq: u64,
    pub timestamp_ms: i64,
    pub phase: BufferbloatPhase,
    pub rtt_ms: Option<f64>,
    pub download_mbps: Option<f64>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "camelCase")]
pub struct BufferbloatResult {
    pub target_host: String,
    pub idle_p50_ms: Option<f64>,
    pub loaded_p50_ms: Option<f64>,
    pub loaded_p95_ms: Option<f64>,
    pub latency_increase_ms: Option<f64>,
    pub download_mbps: f64,
    pub grade: String,
    pub verdict: String,
    pub points: Vec<BufferbloatPoint>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum BufferbloatEvent {
    Point {
        point: BufferbloatPoint,
    },
    Completed {
        result: BufferbloatResult,
    },
    Error {
        message: String,
    },
}

/// Runs a focused ~11-second Bufferbloat ("Idle vs. Under Load") probe:
/// - 3s Idle baseline pings (every 250ms)
/// - 6s Download load streams (concurrent HTTP streams to speed.cloudflare.com) + live pings
/// - 2s Recovery pings
pub async fn run_bufferbloat_test(
    prober: Arc<dyn ProbeExecutor>,
    target_host: String,
    tx: mpsc::UnboundedSender<BufferbloatEvent>,
) -> Result<BufferbloatResult, CoreError> {
    let ip = prober.resolve(&target_host).await?;
    let timeout = Duration::from_millis(1500);

    let mut points: Vec<BufferbloatPoint> = Vec::new();
    let mut seq: u64 = 0;

    // Helper closure-style loop for a timed phase
    let mut idle_rtts: Vec<f64> = Vec::new();
    let mut loaded_rtts: Vec<f64> = Vec::new();

    // 1. IDLE PHASE (3 seconds)
    let idle_end = Instant::now() + Duration::from_secs(3);
    while Instant::now() < idle_end {
        seq += 1;
        let res = prober.ping(ip, seq as u16, timeout, 32).await;
        if res.status == SampleStatus::Ok {
            if let Some(rtt) = res.rtt_ms {
                idle_rtts.push(rtt);
            }
        }
        let pt = BufferbloatPoint {
            seq,
            timestamp_ms: Utc::now().timestamp_millis(),
            phase: BufferbloatPhase::Idle,
            rtt_ms: res.rtt_ms.map(round2),
            download_mbps: Some(0.0),
        };
        points.push(pt.clone());
        let _ = tx.send(BufferbloatEvent::Point { point: pt });
        tokio::time::sleep(Duration::from_millis(250)).await;
    }

    // 2. LOADED PHASE (6 seconds) — spawn 3 concurrent lightweight HTTP download streams
    let bytes_downloaded = Arc::new(std::sync::atomic::AtomicU64::new(0));
    let load_start = Instant::now();
    let load_duration = Duration::from_secs(6);
    let mut load_handles = Vec::new();

    for _ in 0..3 {
        let counter = Arc::clone(&bytes_downloaded);
        load_handles.push(tokio::spawn(async move {
            let deadline = Instant::now() + load_duration;
            let _ = download_load_worker(counter, deadline).await;
        }));
    }

    let load_end = load_start + load_duration;
    let mut prev_bytes: u64 = 0;
    let mut prev_sample_at = load_start;

    while Instant::now() < load_end {
        seq += 1;
        let res = prober.ping(ip, seq as u16, timeout, 32).await;
        if res.status == SampleStatus::Ok {
            if let Some(rtt) = res.rtt_ms {
                loaded_rtts.push(rtt);
            }
        }
        let now = Instant::now();
        let cur_bytes = bytes_downloaded.load(std::sync::atomic::Ordering::Relaxed);
        let dt = now.duration_since(prev_sample_at).as_secs_f64().max(0.05);
        let inst_mbps = ((cur_bytes.saturating_sub(prev_bytes)) as f64 * 8.0) / (dt * 1_000_000.0);
        prev_bytes = cur_bytes;
        prev_sample_at = now;

        let pt = BufferbloatPoint {
            seq,
            timestamp_ms: Utc::now().timestamp_millis(),
            phase: BufferbloatPhase::Loaded,
            rtt_ms: res.rtt_ms.map(round2),
            download_mbps: Some(round2(inst_mbps)),
        };
        points.push(pt.clone());
        let _ = tx.send(BufferbloatEvent::Point { point: pt });
        tokio::time::sleep(Duration::from_millis(250)).await;
    }

    for h in load_handles {
        h.abort();
    }

    let total_bytes = bytes_downloaded.load(std::sync::atomic::Ordering::Relaxed);
    let download_mbps = round2((total_bytes as f64 * 8.0) / (load_duration.as_secs_f64() * 1_000_000.0));

    // 3. RECOVERY PHASE (2 seconds)
    let rec_end = Instant::now() + Duration::from_secs(2);
    while Instant::now() < rec_end {
        seq += 1;
        let res = prober.ping(ip, seq as u16, timeout, 32).await;
        let pt = BufferbloatPoint {
            seq,
            timestamp_ms: Utc::now().timestamp_millis(),
            phase: BufferbloatPhase::Recovery,
            rtt_ms: res.rtt_ms.map(round2),
            download_mbps: Some(0.0),
        };
        points.push(pt.clone());
        let _ = tx.send(BufferbloatEvent::Point { point: pt });
        tokio::time::sleep(Duration::from_millis(250)).await;
    }

    idle_rtts.sort_by(|a, b| a.total_cmp(b));
    loaded_rtts.sort_by(|a, b| a.total_cmp(b));

    let idle_p50_ms = pct(&idle_rtts, 50.0).map(round2);
    let loaded_p50_ms = pct(&loaded_rtts, 50.0).map(round2);
    let loaded_p95_ms = pct(&loaded_rtts, 95.0).map(round2);

    let latency_increase_ms = match (idle_p50_ms, loaded_p50_ms) {
        (Some(i), Some(l)) => Some(round2((l - i).max(0.0))),
        _ => None,
    };

    let (grade, verdict) = match latency_increase_ms {
        Some(inc) if inc < 5.0 => (
            "A+",
            "Minimal bufferbloat — latency stays rock solid even under heavy download load.",
        ),
        Some(inc) if inc < 30.0 => (
            "A",
            "Low bufferbloat — video calls and gaming remain smooth during active downloads.",
        ),
        Some(inc) if inc < 60.0 => (
            "B",
            "Moderate bufferbloat — slight latency rise under load; generally fine for calls.",
        ),
        Some(inc) if inc < 150.0 => (
            "C",
            "Noticeable bufferbloat — heavy downloads may cause lag spikes on real-time apps. Consider enabling QoS/SQM on your router.",
        ),
        Some(inc) if inc < 300.0 => (
            "D",
            "Heavy bufferbloat — router/mesh queues bloat significantly under load.",
        ),
        Some(_) => (
            "F",
            "Severe bufferbloat — downloads cause major latency spikes (>300ms).",
        ),
        None => ("—", "Could not measure latency inflation."),
    };

    let result = BufferbloatResult {
        target_host,
        idle_p50_ms,
        loaded_p50_ms,
        loaded_p95_ms,
        latency_increase_ms,
        download_mbps,
        grade: grade.into(),
        verdict: verdict.into(),
        points,
    };

    let _ = tx.send(BufferbloatEvent::Completed {
        result: result.clone(),
    });
    Ok(result)
}

/// Streams a plain HTTP download from Cloudflare's speed endpoint to generate realistic download load
/// with zero TLS crate overhead (falls back cleanly if offline).
async fn download_load_worker(
    counter: Arc<std::sync::atomic::AtomicU64>,
    deadline: Instant,
) -> std::io::Result<()> {
    while Instant::now() < deadline {
        let mut stream =
            tokio::time::timeout(Duration::from_secs(2), TcpStream::connect("speed.cloudflare.com:80"))
                .await
                .map_err(|_| std::io::Error::new(std::io::ErrorKind::TimedOut, "connect timeout"))??;

        let req = b"GET /__down?bytes=25000000 HTTP/1.1\r\nHost: speed.cloudflare.com\r\nConnection: close\r\nUser-Agent: PacketSteady/0.1\r\n\r\n";
        stream.write_all(req).await?;

        let mut buf = [0u8; 32 * 1024];
        while Instant::now() < deadline {
            match tokio::time::timeout(Duration::from_millis(800), stream.read(&mut buf)).await {
                Ok(Ok(0)) => break,
                Ok(Ok(n)) => {
                    counter.fetch_add(n as u64, std::sync::atomic::Ordering::Relaxed);
                }
                _ => break,
            }
        }
    }
    Ok(())
}

fn pct(sorted: &[f64], p: f64) -> Option<f64> {
    if sorted.is_empty() {
        return None;
    }
    if sorted.len() == 1 {
        return Some(sorted[0]);
    }
    let rank = (p / 100.0) * (sorted.len() - 1) as f64;
    let lo = rank.floor() as usize;
    let hi = rank.ceil() as usize;
    let frac = rank - lo as f64;
    Some(sorted[lo] + frac * (sorted[hi] - sorted[lo]))
}

fn round2(v: f64) -> f64 {
    (v * 100.0).round() / 100.0
}
