use serde::{Deserialize, Serialize};

use crate::models::StabilitySummary;

/// Trend direction comparing recent rolling window stability against overall run score.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "lowercase")]
pub enum RatingTrend {
    Improving,
    Stable,
    Declining,
}

/// Real-world workload suitability status.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "lowercase")]
pub enum WorkloadStatus {
    Excellent,
    Good,
    Fair,
    Poor,
}

/// One weighted factor contributing to the overall stability rating.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "camelCase")]
pub struct RatingFactor {
    pub key: String,
    pub label: String,
    /// Weight as a percentage (all factors sum to 100).
    pub weight_pct: u8,
    /// Factor score from 0.0 to 100.0.
    pub score: f64,
    /// Weighted contribution (`score * weight_pct / 100`).
    pub weighted_points: f64,
    /// Formatted raw value shown to the user (e.g., "0%", "13.1 ms").
    pub metric_display: String,
}

/// Practical workload readiness breakdown derived from live telemetry.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "camelCase")]
pub struct WorkloadReadiness {
    pub video_calls: WorkloadStatus,
    pub gaming: WorkloadStatus,
    pub streaming: WorkloadStatus,
}

/// Composite weighted stability rating that fluctuates dynamically during a test run.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "camelCase")]
pub struct StabilityRating {
    /// Headline composite score (0.0 to 100.0), blending 75% full-run + 25% recent rolling window.
    pub score: f64,
    /// Pure cumulative score across all samples in the entire run (0.0 to 100.0).
    pub overall_score: f64,
    /// Rolling recent window score (up to last 60 samples) showing live momentum.
    pub recent_score: f64,
    /// Total pings evaluated across the entire run.
    pub sample_count: u64,
    /// Number of recent pings currently in the rolling momentum window (up to 60).
    pub window_size: u64,
    /// Difference between recent window and overall score (`recent - overall`).
    pub trend_delta: f64,
    pub trend: RatingTrend,
    /// Letter grade: "A+", "A", "B+", "B", "C", "D", "F", or "—".
    pub tier: String,
    /// Short qualitative verdict ("Rock Solid", "Very Stable", "Good", "Fair", "Choppy", "Poor").
    pub label: String,
    /// Plain-language diagnostic summary of the primary strength or bottleneck.
    pub insight: String,
    pub factors: Vec<RatingFactor>,
    pub readiness: WorkloadReadiness,
}

impl Default for StabilityRating {
    fn default() -> Self {
        Self {
            score: 0.0,
            overall_score: 0.0,
            recent_score: 0.0,
            sample_count: 0,
            window_size: 0,
            trend_delta: 0.0,
            trend: RatingTrend::Stable,
            tier: "—".into(),
            label: "Waiting for samples".into(),
            insight: "Start a stability test to calculate a live weighted rating.".into(),
            factors: Vec::new(),
            readiness: WorkloadReadiness {
                video_calls: WorkloadStatus::Fair,
                gaming: WorkloadStatus::Fair,
                streaming: WorkloadStatus::Fair,
            },
        }
    }
}

/// Snapshot of recent rolling window metrics (e.g. last 20 samples) used to make the live rating
/// fluctuate responsively when network conditions degrade or recover mid-test.
#[derive(Debug, Clone, Copy)]
pub struct RollingWindowSnapshot {
    pub packet_loss_pct: f64,
    pub max_drop_streak: u64,
    pub jitter_ms: Option<f64>,
    pub std_dev_ms: Option<f64>,
    pub p50_rtt_ms: Option<f64>,
    pub p99_rtt_ms: Option<f64>,
    pub received: u64,
    pub sent: u64,
}

// Factor weights (sum = 100)
const W_LOSS: u8 = 35;
const W_JITTER: u8 = 25;
const W_STDDEV: u8 = 18;
const W_TAIL: u8 = 12;
const W_BASELINE: u8 = 10;

/// Compute the full weighted stability rating from cumulative summary + optional rolling window.
pub fn compute_rating(
    summary: &StabilitySummary,
    recent: Option<RollingWindowSnapshot>,
) -> StabilityRating {
    if summary.sent == 0 {
        return StabilityRating::default();
    }

    let overall_components = score_components(
        summary.received,
        summary.packet_loss_pct,
        summary.max_drop_streak,
        summary.jitter_ms,
        summary.std_dev_ms,
        summary.p50_rtt_ms.or(summary.mean_rtt_ms),
        summary.p99_rtt_ms.or(summary.max_rtt_ms),
    );
    let overall_score = overall_components.total();

    // Blend 75% full-run score + 25% recent rolling window (up to 60 pings) so the rating
    // stays grounded in the full dataset while still flexing cleanly on real network shifts.
    let (recent_score, window_size, headline_score, active_components) = match recent {
        Some(win) if win.sent >= 3 => {
            let recent_comp = score_components(
                win.received,
                win.packet_loss_pct,
                win.max_drop_streak,
                win.jitter_ms,
                win.std_dev_ms,
                win.p50_rtt_ms,
                win.p99_rtt_ms,
            );
            let r_score = recent_comp.total();
            let blended = (overall_score * 0.75) + (r_score * 0.25);
            let blended_comp = ComponentScores {
                loss: overall_components.loss * 0.75 + recent_comp.loss * 0.25,
                jitter: overall_components.jitter * 0.75 + recent_comp.jitter * 0.25,
                std_dev: overall_components.std_dev * 0.75 + recent_comp.std_dev * 0.25,
                tail: overall_components.tail * 0.75 + recent_comp.tail * 0.25,
                baseline: overall_components.baseline * 0.75 + recent_comp.baseline * 0.25,
            };
            (r_score, win.sent, blended, blended_comp)
        }
        _ => (overall_score, summary.sent, overall_score, overall_components),
    };

    let score = round1(headline_score.clamp(0.0, 100.0));
    let overall_rounded = round1(overall_score.clamp(0.0, 100.0));
    let recent_rounded = round1(recent_score.clamp(0.0, 100.0));
    let trend_delta = round1(recent_rounded - overall_rounded);
    let trend = if trend_delta >= 2.0 {
        RatingTrend::Improving
    } else if trend_delta <= -2.0 {
        RatingTrend::Declining
    } else {
        RatingTrend::Stable
    };

    let tail_spread = match (
        summary.p99_rtt_ms.or(summary.max_rtt_ms),
        summary.p50_rtt_ms.or(summary.mean_rtt_ms),
    ) {
        (Some(p99), Some(p50)) => Some((p99 - p50).max(0.0)),
        _ => None,
    };

    let factors = vec![
        make_factor(
            "loss",
            "Packet Delivery",
            W_LOSS,
            active_components.loss,
            if summary.dropped == 0 {
                "0% loss".into()
            } else {
                format!("{:.2}% ({} lost)", summary.packet_loss_pct, summary.dropped)
            },
        ),
        make_factor(
            "jitter",
            "Jitter Stability",
            W_JITTER,
            active_components.jitter,
            fmt_opt_ms(summary.jitter_ms),
        ),
        make_factor(
            "stdDev",
            "Latency Consistency",
            W_STDDEV,
            active_components.std_dev,
            fmt_opt_ms(summary.std_dev_ms),
        ),
        make_factor(
            "tail",
            "Spike Resistance",
            W_TAIL,
            active_components.tail,
            tail_spread.map(|v| format!("+{v:.1} ms")).unwrap_or_else(|| "—".into()),
        ),
        make_factor(
            "baseline",
            "Baseline Latency",
            W_BASELINE,
            active_components.baseline,
            fmt_opt_ms(summary.p50_rtt_ms.or(summary.mean_rtt_ms)),
        ),
    ];

    let (tier, label) = score_to_tier(score);
    let insight = build_insight(summary, &factors, score);
    let readiness = compute_readiness(summary);

    StabilityRating {
        score,
        overall_score: overall_rounded,
        recent_score: recent_rounded,
        sample_count: summary.sent,
        window_size,
        trend_delta,
        trend,
        tier: tier.into(),
        label: label.into(),
        insight,
        factors,
        readiness,
    }
}

#[derive(Debug, Clone, Copy)]
struct ComponentScores {
    loss: f64,
    jitter: f64,
    std_dev: f64,
    tail: f64,
    baseline: f64,
}

impl ComponentScores {
    fn total(&self) -> f64 {
        (self.loss * W_LOSS as f64
            + self.jitter * W_JITTER as f64
            + self.std_dev * W_STDDEV as f64
            + self.tail * W_TAIL as f64
            + self.baseline * W_BASELINE as f64)
            / 100.0
    }
}

fn score_components(
    received: u64,
    packet_loss_pct: f64,
    max_drop_streak: u64,
    jitter_ms: Option<f64>,
    std_dev_ms: Option<f64>,
    p50_ms: Option<f64>,
    p99_ms: Option<f64>,
) -> ComponentScores {
    if received == 0 {
        return ComponentScores {
            loss: 0.0,
            jitter: 0.0,
            std_dev: 0.0,
            tail: 0.0,
            baseline: 0.0,
        };
    }

    // 1. Packet Loss & Drop Streaks (35%)
    // Exponential curve: 0% -> 100, 0.5% -> 87, 1% -> 76, 2% -> 57, 5% -> 25, 10% -> 6
    let loss_base = 100.0 * (-0.28 * packet_loss_pct.max(0.0)).exp();
    let streak_penalty = if max_drop_streak >= 2 {
        ((max_drop_streak - 1) as f64 * 7.5).min(30.0)
    } else {
        0.0
    };
    let loss = (loss_base - streak_penalty).clamp(0.0, 100.0);

    // 2. Jitter (25%) — <= 2ms is ideal (100), smooth decay above 2ms
    let jitter = match jitter_ms {
        Some(j) => decay_curve(j, 2.0, 0.036),
        None => 100.0, // single sample so far
    };

    // 3. Std Deviation (18%) — <= 2ms is ideal (100)
    let std_dev = match std_dev_ms {
        Some(sd) => decay_curve(sd, 2.0, 0.035),
        None => 100.0,
    };

    // 4. Tail Spikes (P99 - P50) (12%) — <= 5ms is ideal (100)
    let tail = match (p99_ms, p50_ms) {
        (Some(p99), Some(p50)) => decay_curve((p99 - p50).max(0.0), 5.0, 0.013),
        _ => 100.0,
    };

    // 5. Baseline Latency (P50) (10%) — <= 20ms is ideal (100)
    let baseline = match p50_ms {
        Some(p50) => decay_curve(p50, 20.0, 0.0055),
        None => 100.0,
    };

    ComponentScores {
        loss,
        jitter,
        std_dev,
        tail,
        baseline,
    }
}

/// Smooth exponential decay starting after a "perfect" threshold `ideal`.
fn decay_curve(value: f64, ideal: f64, k: f64) -> f64 {
    let excess = (value - ideal).max(0.0);
    (100.0 * (-k * excess).exp()).clamp(0.0, 100.0)
}

fn make_factor(
    key: &str,
    label: &str,
    weight_pct: u8,
    score: f64,
    metric_display: String,
) -> RatingFactor {
    let clamped = round1(score.clamp(0.0, 100.0));
    RatingFactor {
        key: key.into(),
        label: label.into(),
        weight_pct,
        score: clamped,
        weighted_points: round1(clamped * (weight_pct as f64) / 100.0),
        metric_display,
    }
}

fn score_to_tier(score: f64) -> (&'static str, &'static str) {
    if score >= 95.0 {
        ("A+", "Rock Solid")
    } else if score >= 88.0 {
        ("A", "Very Stable")
    } else if score >= 80.0 {
        ("B+", "Good")
    } else if score >= 70.0 {
        ("B", "Fairly Steady")
    } else if score >= 58.0 {
        ("C", "Noticeable Jitter")
    } else if score >= 40.0 {
        ("D", "Choppy")
    } else {
        ("F", "Poor Stability")
    }
}

fn build_insight(summary: &StabilitySummary, factors: &[RatingFactor], score: f64) -> String {
    if summary.received == 0 {
        return "Target is unreachable — 100% packet loss so far.".into();
    }
    if score >= 92.0 {
        return "Connection is rock solid across packet delivery, jitter, and latency variance."
            .into();
    }

    // Identify the factor losing the most weighted points from its ceiling
    let weakest = factors.iter().max_by(|a, b| {
        let loss_a = a.weight_pct as f64 - a.weighted_points;
        let loss_b = b.weight_pct as f64 - b.weighted_points;
        loss_a.total_cmp(&loss_b)
    });

    match weakest {
        Some(f) if f.key == "loss" => format!(
            "Primary drag: Packet loss ({}) with max drop streak of {}.",
            f.metric_display, summary.max_drop_streak
        ),
        Some(f) if f.key == "jitter" => format!(
            "Primary drag: Elevated jitter ({}) — real-time voice or gaming may feel uneven.",
            f.metric_display
        ),
        Some(f) if f.key == "stdDev" => format!(
            "Primary drag: Latency spread (Std Dev {}) indicates intermittent congestion or Wi-Fi contention.",
            f.metric_display
        ),
        Some(f) if f.key == "tail" => format!(
            "Clean baseline with zero/low loss, held back by occasional latency spikes ({} above median).",
            f.metric_display
        ),
        Some(f) => format!(
            "Primary drag: Higher baseline latency ({}), though link variance is controlled.",
            f.metric_display
        ),
        None => "Evaluating connection stability…".into(),
    }
}

fn compute_readiness(summary: &StabilitySummary) -> WorkloadReadiness {
    if summary.received == 0 {
        return WorkloadReadiness {
            video_calls: WorkloadStatus::Poor,
            gaming: WorkloadStatus::Poor,
            streaming: WorkloadStatus::Poor,
        };
    }

    let loss = summary.packet_loss_pct;
    let jitter = summary.jitter_ms.unwrap_or(0.0);
    let p95 = summary.p95_rtt_ms.or(summary.mean_rtt_ms).unwrap_or(0.0);
    let p99 = summary.p99_rtt_ms.or(summary.max_rtt_ms).unwrap_or(0.0);
    let mean = summary.mean_rtt_ms.unwrap_or(0.0);

    let video_calls = if loss <= 0.1 && jitter <= 8.0 && p95 <= 80.0 {
        WorkloadStatus::Excellent
    } else if loss <= 0.8 && jitter <= 18.0 && p95 <= 140.0 {
        WorkloadStatus::Good
    } else if loss <= 2.0 && jitter <= 30.0 && p95 <= 220.0 {
        WorkloadStatus::Fair
    } else {
        WorkloadStatus::Poor
    };

    let gaming = if loss == 0.0 && jitter <= 4.0 && p99 <= 45.0 {
        WorkloadStatus::Excellent
    } else if loss <= 0.2 && jitter <= 12.0 && p99 <= 85.0 {
        WorkloadStatus::Good
    } else if loss <= 1.0 && jitter <= 22.0 && p99 <= 140.0 {
        WorkloadStatus::Fair
    } else {
        WorkloadStatus::Poor
    };

    let streaming = if loss <= 0.5 && mean <= 80.0 {
        WorkloadStatus::Excellent
    } else if loss <= 1.5 && mean <= 150.0 {
        WorkloadStatus::Good
    } else if loss <= 3.5 && mean <= 250.0 {
        WorkloadStatus::Fair
    } else {
        WorkloadStatus::Poor
    };

    WorkloadReadiness {
        video_calls,
        gaming,
        streaming,
    }
}

fn fmt_opt_ms(v: Option<f64>) -> String {
    match v {
        Some(ms) if ms < 1.0 => format!("{ms:.2} ms"),
        Some(ms) => format!("{ms:.1} ms"),
        None => "—".into(),
    }
}

fn round1(v: f64) -> f64 {
    (v * 10.0).round() / 10.0
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::models::StabilityGrade;

    #[test]
    fn scores_rock_solid_connection_as_a_plus() {
        let summary = StabilitySummary {
            sent: 100,
            received: 100,
            dropped: 0,
            packet_loss_pct: 0.0,
            last_rtt_ms: Some(4.2),
            min_rtt_ms: Some(3.8),
            max_rtt_ms: Some(6.1),
            mean_rtt_ms: Some(4.5),
            std_dev_ms: Some(0.6),
            jitter_ms: Some(0.5),
            mean_abs_delta_ms: Some(0.4),
            p50_rtt_ms: Some(4.4),
            p95_rtt_ms: Some(5.5),
            p99_rtt_ms: Some(6.0),
            current_drop_streak: 0,
            max_drop_streak: 0,
            grade: StabilityGrade::Steady,
            rating: StabilityRating::default(),
        };
        let r = compute_rating(&summary, None);
        assert!(r.score >= 98.0, "expected >= 98, got {}", r.score);
        assert_eq!(r.tier, "A+");
        assert_eq!(r.readiness.gaming, WorkloadStatus::Excellent);
    }

    #[test]
    fn fluctuates_downward_when_recent_window_degrades() {
        let summary = StabilitySummary {
            sent: 100,
            received: 100,
            dropped: 0,
            packet_loss_pct: 0.0,
            last_rtt_ms: Some(80.0),
            min_rtt_ms: Some(4.0),
            max_rtt_ms: Some(80.0),
            mean_rtt_ms: Some(8.0),
            std_dev_ms: Some(6.0),
            jitter_ms: Some(5.0),
            mean_abs_delta_ms: Some(4.0),
            p50_rtt_ms: Some(5.0),
            p95_rtt_ms: Some(25.0),
            p99_rtt_ms: Some(70.0),
            current_drop_streak: 0,
            max_drop_streak: 0,
            grade: StabilityGrade::MinorJitter,
            rating: StabilityRating::default(),
        };
        let bad_window = RollingWindowSnapshot {
            packet_loss_pct: 10.0,
            max_drop_streak: 2,
            jitter_ms: Some(30.0),
            std_dev_ms: Some(35.0),
            p50_rtt_ms: Some(20.0),
            p99_rtt_ms: Some(120.0),
            received: 18,
            sent: 20,
        };
        let r = compute_rating(&summary, Some(bad_window));
        assert!(r.recent_score < r.overall_score);
        assert!(r.score < r.overall_score);
        assert_eq!(r.trend, RatingTrend::Declining);
    }
}
