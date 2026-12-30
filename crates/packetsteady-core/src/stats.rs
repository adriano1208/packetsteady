use std::collections::VecDeque;

use crate::models::{PingSample, SampleStatus, StabilityGrade, StabilitySummary};
use crate::scoring::{compute_rating, RollingWindowSnapshot, StabilityRating};

/// Online, numerically stable statistics accumulator for a single stability test run.
///
/// Uses Welford's online algorithm for mean and standard deviation ($O(1)$ per sample)
/// and RFC 3550 smoothed interarrival jitter.
#[derive(Debug, Default)]
pub struct StatisticsEngine {
    sent: u64,
    received: u64,
    dropped: u64,
    last_rtt_ms: Option<f64>,
    min_rtt_ms: Option<f64>,
    max_rtt_ms: Option<f64>,
    // Welford accumulators
    mean: f64,
    m2: f64,
    // Jitter accumulators
    prev_success_rtt: Option<f64>,
    smoothed_jitter: Option<f64>,
    delta_sum: f64,
    delta_count: u64,
    // Drop streaks
    current_drop_streak: u64,
    max_drop_streak: u64,
    // Maintained sorted buffer for instant O(1) percentile reads (up to 60k samples = 16+ hrs @ 1Hz)
    sorted_rtts: Vec<f64>,
    // Rolling window of recent samples (60 pings = 1 full minute at 1Hz) for smooth live rating momentum
    recent_window: VecDeque<PingSample>,
}

const MAX_PERCENTILE_SAMPLES: usize = 60_000;
pub const RATING_WINDOW_SIZE: usize = 60;

impl StatisticsEngine {
    pub fn new() -> Self {
        Self::default()
    }

    /// Record a new ping sample and return the updated summary snapshot.
    pub fn record(&mut self, sample: &PingSample) -> StabilitySummary {
        self.sent += 1;

        match (sample.status, sample.rtt_ms) {
            (SampleStatus::Ok, Some(rtt)) => {
                self.received += 1;
                self.current_drop_streak = 0;
                self.last_rtt_ms = Some(rtt);

                self.min_rtt_ms = Some(match self.min_rtt_ms {
                    Some(cur) => cur.min(rtt),
                    None => rtt,
                });
                self.max_rtt_ms = Some(match self.max_rtt_ms {
                    Some(cur) => cur.max(rtt),
                    None => rtt,
                });

                // Welford's online algorithm for mean & variance
                let n = self.received as f64;
                let delta = rtt - self.mean;
                self.mean += delta / n;
                let delta2 = rtt - self.mean;
                self.m2 += delta * delta2;

                // RFC 3550 smoothed jitter + mean absolute consecutive delta
                if let Some(prev) = self.prev_success_rtt {
                    let abs_diff = (rtt - prev).abs();
                    self.delta_sum += abs_diff;
                    self.delta_count += 1;
                    self.smoothed_jitter = Some(match self.smoothed_jitter {
                        Some(j) => j + (abs_diff - j) / 16.0,
                        None => abs_diff,
                    });
                }
                self.prev_success_rtt = Some(rtt);

                // Keep RTTs sorted incrementally so percentile reads are O(1) with zero per-ping re-sorting
                if self.sorted_rtts.len() < MAX_PERCENTILE_SAMPLES {
                    let pos = self
                        .sorted_rtts
                        .binary_search_by(|v| v.total_cmp(&rtt))
                        .unwrap_or_else(|i| i);
                    self.sorted_rtts.insert(pos, rtt);
                } else if (self.received as usize) % 2 == 0 {
                    // Periodic bounded reservoir replacement past 60k samples
                    let drop_idx = (self.received as usize) % MAX_PERCENTILE_SAMPLES;
                    self.sorted_rtts.remove(drop_idx);
                    let pos = self
                        .sorted_rtts
                        .binary_search_by(|v| v.total_cmp(&rtt))
                        .unwrap_or_else(|i| i);
                    self.sorted_rtts.insert(pos, rtt);
                }
            }
            _ => {
                self.dropped += 1;
                self.current_drop_streak += 1;
                if self.current_drop_streak > self.max_drop_streak {
                    self.max_drop_streak = self.current_drop_streak;
                }
            }
        }

        // Maintain recent rolling window for smooth live stability rating momentum
        if self.recent_window.len() >= RATING_WINDOW_SIZE {
            self.recent_window.pop_front();
        }
        self.recent_window.push_back(sample.clone());

        self.summary()
    }

    /// Compute the current aggregate stability summary.
    pub fn summary(&self) -> StabilitySummary {
        let packet_loss_pct = if self.sent > 0 {
            round3((self.dropped as f64 / self.sent as f64) * 100.0)
        } else {
            0.0
        };

        let mean_rtt_ms = if self.received > 0 {
            Some(round3(self.mean))
        } else {
            None
        };

        // Sample standard deviation when >= 2 samples; 0.0 when exactly 1 sample.
        let std_dev_ms = if self.received >= 2 {
            Some(round3((self.m2 / (self.received - 1) as f64).max(0.0).sqrt()))
        } else if self.received == 1 {
            Some(0.0)
        } else {
            None
        };

        let jitter_ms = self.smoothed_jitter.map(round3);
        let mean_abs_delta_ms = if self.delta_count > 0 {
            Some(round3(self.delta_sum / self.delta_count as f64))
        } else {
            None
        };

        let (p50, p95, p99) = self.percentiles();

        let grade = compute_grade(
            self.sent,
            self.received,
            packet_loss_pct,
            jitter_ms,
            std_dev_ms,
            self.max_drop_streak,
        );

        let mut summary = StabilitySummary {
            sent: self.sent,
            received: self.received,
            dropped: self.dropped,
            packet_loss_pct,
            last_rtt_ms: self.last_rtt_ms.map(round3),
            min_rtt_ms: self.min_rtt_ms.map(round3),
            max_rtt_ms: self.max_rtt_ms.map(round3),
            mean_rtt_ms,
            std_dev_ms,
            jitter_ms,
            mean_abs_delta_ms,
            p50_rtt_ms: p50.map(round3),
            p95_rtt_ms: p95.map(round3),
            p99_rtt_ms: p99.map(round3),
            current_drop_streak: self.current_drop_streak,
            max_drop_streak: self.max_drop_streak,
            grade,
            rating: StabilityRating::default(),
        };

        let recent_snapshot = self.rolling_window_snapshot();
        summary.rating = compute_rating(&summary, recent_snapshot);
        summary
    }

    fn rolling_window_snapshot(&self) -> Option<RollingWindowSnapshot> {
        let sent = self.recent_window.len() as u64;
        if sent == 0 {
            return None;
        }

        let mut rtts: Vec<f64> = Vec::with_capacity(self.recent_window.len());
        let mut dropped: u64 = 0;
        let mut cur_streak: u64 = 0;
        let mut max_streak: u64 = 0;
        let mut prev_rtt: Option<f64> = None;
        let mut jitter: Option<f64> = None;

        for s in &self.recent_window {
            match (s.status, s.rtt_ms) {
                (SampleStatus::Ok, Some(rtt)) => {
                    rtts.push(rtt);
                    cur_streak = 0;
                    if let Some(prev) = prev_rtt {
                        let diff = (rtt - prev).abs();
                        jitter = Some(match jitter {
                            Some(j) => j + (diff - j) / 8.0, // slightly faster response in rolling window
                            None => diff,
                        });
                    }
                    prev_rtt = Some(rtt);
                }
                _ => {
                    dropped += 1;
                    cur_streak += 1;
                    if cur_streak > max_streak {
                        max_streak = cur_streak;
                    }
                }
            }
        }

        let received = rtts.len() as u64;
        let packet_loss_pct = (dropped as f64 / sent as f64) * 100.0;

        let std_dev_ms = if rtts.len() >= 2 {
            let mean = rtts.iter().sum::<f64>() / rtts.len() as f64;
            let var = rtts
                .iter()
                .map(|v| (v - mean).powi(2))
                .sum::<f64>()
                / (rtts.len() - 1) as f64;
            Some(var.max(0.0).sqrt())
        } else if rtts.len() == 1 {
            Some(0.0)
        } else {
            None
        };

        let (p50_rtt_ms, p99_rtt_ms) = if !rtts.is_empty() {
            rtts.sort_by(|a, b| a.total_cmp(b));
            (
                Some(percentile(&rtts, 50.0)),
                Some(percentile(&rtts, 99.0)),
            )
        } else {
            (None, None)
        };

        Some(RollingWindowSnapshot {
            packet_loss_pct,
            max_drop_streak: max_streak,
            jitter_ms: jitter,
            std_dev_ms,
            p50_rtt_ms,
            p99_rtt_ms,
            received,
            sent,
        })
    }

    fn percentiles(&self) -> (Option<f64>, Option<f64>, Option<f64>) {
        if self.sorted_rtts.is_empty() {
            return (None, None, None);
        }
        (
            Some(percentile(&self.sorted_rtts, 50.0)),
            Some(percentile(&self.sorted_rtts, 95.0)),
            Some(percentile(&self.sorted_rtts, 99.0)),
        )
    }
}

fn percentile(sorted: &[f64], p: f64) -> f64 {
    if sorted.len() == 1 {
        return sorted[0];
    }
    let rank = (p / 100.0) * (sorted.len() - 1) as f64;
    let lo = rank.floor() as usize;
    let hi = rank.ceil() as usize;
    let frac = rank - lo as f64;
    sorted[lo] + frac * (sorted[hi] - sorted[lo])
}

fn round3(v: f64) -> f64 {
    (v * 1000.0).round() / 1000.0
}

pub fn compute_grade(
    sent: u64,
    received: u64,
    packet_loss_pct: f64,
    jitter_ms: Option<f64>,
    std_dev_ms: Option<f64>,
    max_drop_streak: u64,
) -> StabilityGrade {
    if sent == 0 {
        return StabilityGrade::Pending;
    }
    if received == 0 || packet_loss_pct >= 5.0 || max_drop_streak >= 3 {
        return StabilityGrade::Degraded;
    }
    let jitter = jitter_ms.unwrap_or(0.0);
    let std_dev = std_dev_ms.unwrap_or(0.0);

    if packet_loss_pct >= 1.0 || jitter >= 15.0 || std_dev >= 25.0 {
        return StabilityGrade::Unstable;
    }
    if packet_loss_pct > 0.0 || jitter >= 5.0 || std_dev >= 10.0 {
        return StabilityGrade::MinorJitter;
    }
    StabilityGrade::Steady
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ok_sample(seq: u64, rtt_ms: f64) -> PingSample {
        PingSample {
            seq,
            timestamp_ms: seq as i64 * 1000,
            rtt_ms: Some(rtt_ms),
            status: SampleStatus::Ok,
            ttl: Some(64),
            error: None,
            gateway_rtt_ms: None,
            gateway_status: None,
            mesh_node_rtt_ms: None,
            mesh_node_status: None,
            wifi_bssid: None,
            wifi_signal_dbm: None,
            wifi_freq_mhz: None,
            wifi_band: None,
            wifi_tx_mbps: None,
            wifi_rx_mbps: None,
        }
    }

    fn drop_sample(seq: u64) -> PingSample {
        PingSample {
            seq,
            timestamp_ms: seq as i64 * 1000,
            rtt_ms: None,
            status: SampleStatus::Timeout,
            ttl: None,
            error: Some("Request timed out".into()),
            gateway_rtt_ms: None,
            gateway_status: None,
            mesh_node_rtt_ms: None,
            mesh_node_status: None,
            wifi_bssid: None,
            wifi_signal_dbm: None,
            wifi_freq_mhz: None,
            wifi_band: None,
            wifi_tx_mbps: None,
            wifi_rx_mbps: None,
        }
    }

    #[test]
    fn computes_welford_mean_std_dev_and_bounds() {
        let mut engine = StatisticsEngine::new();
        // Values: 10, 12, 23, 23, 16, 23, 21, 16
        // Mean = 18.0, Sample Variance = 27.42857..., Sample StdDev = 5.237229...
        for (i, v) in [10.0, 12.0, 23.0, 23.0, 16.0, 23.0, 21.0, 16.0]
            .into_iter()
            .enumerate()
        {
            engine.record(&ok_sample(i as u64 + 1, v));
        }

        let s = engine.summary();
        assert_eq!(s.sent, 8);
        assert_eq!(s.received, 8);
        assert_eq!(s.dropped, 0);
        assert_eq!(s.min_rtt_ms, Some(10.0));
        assert_eq!(s.max_rtt_ms, Some(23.0));
        assert_eq!(s.mean_rtt_ms, Some(18.0));
        assert!((s.std_dev_ms.unwrap() - 5.237).abs() < 0.01);
        assert!(s.jitter_ms.unwrap() > 0.0);
        assert_eq!(s.grade, StabilityGrade::Steady);
    }

    #[test]
    fn tracks_drops_and_streaks_and_degrades_grade() {
        let mut engine = StatisticsEngine::new();
        engine.record(&ok_sample(1, 12.0));
        engine.record(&drop_sample(2));
        engine.record(&drop_sample(3));
        engine.record(&drop_sample(4));
        engine.record(&ok_sample(5, 14.0));

        let s = engine.summary();
        assert_eq!(s.sent, 5);
        assert_eq!(s.received, 2);
        assert_eq!(s.dropped, 3);
        assert_eq!(s.packet_loss_pct, 60.0);
        assert_eq!(s.current_drop_streak, 0);
        assert_eq!(s.max_drop_streak, 3);
        assert_eq!(s.grade, StabilityGrade::Degraded);
    }

    #[test]
    fn handles_all_dropped_gracefully() {
        let mut engine = StatisticsEngine::new();
        engine.record(&drop_sample(1));
        engine.record(&drop_sample(2));
        let s = engine.summary();
        assert_eq!(s.received, 0);
        assert_eq!(s.packet_loss_pct, 100.0);
        assert_eq!(s.mean_rtt_ms, None);
        assert_eq!(s.std_dev_ms, None);
        assert_eq!(s.grade, StabilityGrade::Degraded);
    }
}
