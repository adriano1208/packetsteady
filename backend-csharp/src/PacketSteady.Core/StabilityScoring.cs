using System.Globalization;

namespace PacketSteady.Core;

public readonly record struct RollingWindowSnapshot(
    double PacketLossPct,
    ulong MaxDropStreak,
    double? JitterMs,
    double? StdDevMs,
    double? P50RttMs,
    double? P99RttMs,
    ulong Received,
    ulong Sent);

/// <summary>
/// 5-factor weighted stability rating engine (35% Packet Delivery, 25% Jitter, 18% Consistency,
/// 12% Spike Resistance, 10% Baseline) blending 75% full-run + 25% recent 60-ping momentum.
/// </summary>
public static class StabilityScoring
{
    private const int WLoss = 35;
    private const int WJitter = 25;
    private const int WStdDev = 18;
    private const int WTail = 12;
    private const int WBaseline = 10;

    private readonly record struct ComponentScores(
        double Loss, double Jitter, double StdDev, double Tail, double Baseline)
    {
        public double Total =>
            (Loss * WLoss + Jitter * WJitter + StdDev * WStdDev + Tail * WTail + Baseline * WBaseline) / 100.0;
    }

    public static StabilityRating ComputeRating(StabilitySummary summary, RollingWindowSnapshot? recent)
    {
        if (summary.Sent == 0) return StabilityRating.Empty;

        var overallComp = ScoreComponents(
            summary.Received,
            summary.PacketLossPct,
            summary.MaxDropStreak,
            summary.JitterMs,
            summary.StdDevMs,
            summary.P50RttMs ?? summary.MeanRttMs,
            summary.P99RttMs ?? summary.MaxRttMs);
        var overallScore = overallComp.Total;

        double recentScore, headlineScore;
        ulong windowSize;
        ComponentScores active;

        if (recent is { Sent: >= 3 } win)
        {
            var recentComp = ScoreComponents(
                win.Received, win.PacketLossPct, win.MaxDropStreak,
                win.JitterMs, win.StdDevMs, win.P50RttMs, win.P99RttMs);
            recentScore = recentComp.Total;
            windowSize = win.Sent;
            headlineScore = overallScore * 0.75 + recentScore * 0.25;
            active = new ComponentScores(
                overallComp.Loss * 0.75 + recentComp.Loss * 0.25,
                overallComp.Jitter * 0.75 + recentComp.Jitter * 0.25,
                overallComp.StdDev * 0.75 + recentComp.StdDev * 0.25,
                overallComp.Tail * 0.75 + recentComp.Tail * 0.25,
                overallComp.Baseline * 0.75 + recentComp.Baseline * 0.25);
        }
        else
        {
            recentScore = overallScore;
            windowSize = summary.Sent;
            headlineScore = overallScore;
            active = overallComp;
        }

        var score = Round1(Math.Clamp(headlineScore, 0.0, 100.0));
        var overallRounded = Round1(Math.Clamp(overallScore, 0.0, 100.0));
        var recentRounded = Round1(Math.Clamp(recentScore, 0.0, 100.0));
        var trendDelta = Round1(recentRounded - overallRounded);
        var trend = trendDelta switch
        {
            >= 2.0 => RatingTrend.Improving,
            <= -2.0 => RatingTrend.Declining,
            _ => RatingTrend.Stable,
        };

        var p50 = summary.P50RttMs ?? summary.MeanRttMs;
        var p99 = summary.P99RttMs ?? summary.MaxRttMs;
        double? tailSpread = p99 is { } hi && p50 is { } lo ? Math.Max(0.0, hi - lo) : null;

        RatingFactor[] factors =
        [
            MakeFactor("loss", "Packet Delivery", WLoss, active.Loss,
                summary.Dropped == 0
                    ? "0% loss"
                    : string.Create(CultureInfo.InvariantCulture, $"{summary.PacketLossPct:F2}% ({summary.Dropped} lost)")),
            MakeFactor("jitter", "Jitter Stability", WJitter, active.Jitter, FormatMs(summary.JitterMs)),
            MakeFactor("stdDev", "Latency Consistency", WStdDev, active.StdDev, FormatMs(summary.StdDevMs)),
            MakeFactor("tail", "Spike Resistance", WTail, active.Tail,
                tailSpread is { } ts ? string.Create(CultureInfo.InvariantCulture, $"+{ts:F1} ms") : "—"),
            MakeFactor("baseline", "Baseline Latency", WBaseline, active.Baseline, FormatMs(p50)),
        ];

        var (tier, label) = ScoreToTier(score);
        var insight = BuildInsight(summary, factors, score);
        var readiness = ComputeReadiness(summary);

        return new StabilityRating(
            score, overallRounded, recentRounded,
            summary.Sent, windowSize,
            trendDelta, trend, tier, label, insight,
            factors, readiness);
    }

    private static ComponentScores ScoreComponents(
        ulong received, double lossPct, ulong maxStreak,
        double? jitterMs, double? stdDevMs, double? p50Ms, double? p99Ms)
    {
        if (received == 0) return new(0, 0, 0, 0, 0);

        var lossBase = 100.0 * Math.Exp(-0.28 * Math.Max(0.0, lossPct));
        var streakPenalty = maxStreak >= 2 ? Math.Min(30.0, (maxStreak - 1) * 7.5) : 0.0;
        var loss = Math.Clamp(lossBase - streakPenalty, 0.0, 100.0);

        var jitter = jitterMs is { } j ? Decay(j, 2.0, 0.036) : 100.0;
        var stdDev = stdDevMs is { } sd ? Decay(sd, 2.0, 0.035) : 100.0;
        var tail = p99Ms is { } hi && p50Ms is { } lo ? Decay(Math.Max(0.0, hi - lo), 5.0, 0.013) : 100.0;
        var baseline = p50Ms is { } b ? Decay(b, 20.0, 0.0055) : 100.0;

        return new(loss, jitter, stdDev, tail, baseline);
    }

    private static double Decay(double value, double ideal, double k) =>
        Math.Clamp(100.0 * Math.Exp(-k * Math.Max(0.0, value - ideal)), 0.0, 100.0);

    private static RatingFactor MakeFactor(string key, string label, int weightPct, double score, string metric)
    {
        var clamped = Round1(Math.Clamp(score, 0.0, 100.0));
        return new(key, label, weightPct, clamped, Round1(clamped * weightPct / 100.0), metric);
    }

    private static (string Tier, string Label) ScoreToTier(double score) => score switch
    {
        >= 95.0 => ("A+", "Rock Solid"),
        >= 88.0 => ("A", "Very Stable"),
        >= 80.0 => ("B+", "Good"),
        >= 70.0 => ("B", "Fairly Steady"),
        >= 58.0 => ("C", "Noticeable Jitter"),
        >= 40.0 => ("D", "Choppy"),
        _ => ("F", "Poor Stability"),
    };

    private static string BuildInsight(StabilitySummary summary, RatingFactor[] factors, double score)
    {
        if (summary.Received == 0)
            return "Target is unreachable — 100% packet loss so far.";
        if (score >= 92.0)
            return "Connection is rock solid across packet delivery, jitter, and latency variance.";

        var weakest = factors.MaxBy(f => f.WeightPct - f.WeightedPoints);
        return weakest?.Key switch
        {
            "loss" => $"Primary drag: Packet loss ({weakest.MetricDisplay}) with max drop streak of {summary.MaxDropStreak}.",
            "jitter" => $"Primary drag: Elevated jitter ({weakest.MetricDisplay}) — real-time voice or gaming may feel uneven.",
            "stdDev" => $"Primary drag: Latency spread (Std Dev {weakest.MetricDisplay}) indicates intermittent congestion or Wi-Fi contention.",
            "tail" => $"Clean baseline with zero/low loss, held back by occasional latency spikes ({weakest.MetricDisplay} above median).",
            not null => $"Primary drag: Higher baseline latency ({weakest.MetricDisplay}), though link variance is controlled.",
            _ => "Evaluating connection stability…",
        };
    }

    private static WorkloadReadiness ComputeReadiness(StabilitySummary s)
    {
        if (s.Received == 0)
            return new(WorkloadStatus.Poor, WorkloadStatus.Poor, WorkloadStatus.Poor);

        var loss = s.PacketLossPct;
        var jitter = s.JitterMs ?? 0.0;
        var p95 = s.P95RttMs ?? s.MeanRttMs ?? 0.0;
        var p99 = s.P99RttMs ?? s.MaxRttMs ?? 0.0;
        var mean = s.MeanRttMs ?? 0.0;

        var calls = (loss, jitter, p95) switch
        {
            ( <= 0.1, <= 8.0, <= 80.0) => WorkloadStatus.Excellent,
            ( <= 0.8, <= 18.0, <= 140.0) => WorkloadStatus.Good,
            ( <= 2.0, <= 30.0, <= 220.0) => WorkloadStatus.Fair,
            _ => WorkloadStatus.Poor,
        };

        var gaming = (loss, jitter, p99) switch
        {
            (0.0, <= 4.0, <= 45.0) => WorkloadStatus.Excellent,
            ( <= 0.2, <= 12.0, <= 85.0) => WorkloadStatus.Good,
            ( <= 1.0, <= 22.0, <= 140.0) => WorkloadStatus.Fair,
            _ => WorkloadStatus.Poor,
        };

        var streaming = (loss, mean) switch
        {
            ( <= 0.5, <= 80.0) => WorkloadStatus.Excellent,
            ( <= 1.5, <= 150.0) => WorkloadStatus.Good,
            ( <= 3.5, <= 250.0) => WorkloadStatus.Fair,
            _ => WorkloadStatus.Poor,
        };

        return new(calls, gaming, streaming);
    }

    private static string FormatMs(double? v) => v switch
    {
        null => "—",
        < 1.0 => string.Create(CultureInfo.InvariantCulture, $"{v.Value:F2} ms"),
        _ => string.Create(CultureInfo.InvariantCulture, $"{v.Value:F1} ms"),
    };

    private static double Round1(double v) => Math.Round(v, 1);
}
