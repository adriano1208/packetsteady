namespace PacketSteady.Core;

/// <summary>
/// Online, numerically stable statistics accumulator matching the Rust `StatisticsEngine`:
/// Welford's O(1) mean/std-dev, RFC 3550 smoothed jitter, O(log N) maintained sorted percentiles,
/// and a 60-ping rolling window for smooth live rating momentum.
/// </summary>
public sealed class StatisticsEngine
{
    public const int MaxPercentileSamples = 60_000;
    public const int RatingWindowSize = 60;

    private ulong _sent;
    private ulong _received;
    private ulong _dropped;
    private double? _lastRttMs;
    private double? _minRttMs;
    private double? _maxRttMs;
    private double _mean;
    private double _m2;
    private double? _prevSuccessRtt;
    private double? _smoothedJitter;
    private double _deltaSum;
    private ulong _deltaCount;
    private ulong _currentDropStreak;
    private ulong _maxDropStreak;

    private readonly List<double> _sortedRtts = [];
    private readonly Queue<PingSample> _recentWindow = new(RatingWindowSize + 1);

    public StabilitySummary Record(PingSample sample)
    {
        _sent++;

        if (sample is { Status: SampleStatus.Ok, RttMs: { } rtt })
        {
            _received++;
            _currentDropStreak = 0;
            _lastRttMs = rtt;
            _minRttMs = _minRttMs is { } curMin ? Math.Min(curMin, rtt) : rtt;
            _maxRttMs = _maxRttMs is { } curMax ? Math.Max(curMax, rtt) : rtt;

            // Welford's online algorithm
            var delta = rtt - _mean;
            _mean += delta / _received;
            var delta2 = rtt - _mean;
            _m2 += delta * delta2;

            // RFC 3550 smoothed jitter + mean absolute consecutive diff
            if (_prevSuccessRtt is { } prev)
            {
                var absDiff = Math.Abs(rtt - prev);
                _deltaSum += absDiff;
                _deltaCount++;
                _smoothedJitter = _smoothedJitter is { } j
                    ? j + (absDiff - j) / 16.0
                    : absDiff;
            }
            _prevSuccessRtt = rtt;

            // Incrementally sorted buffer for O(1) percentile reads
            if (_sortedRtts.Count < MaxPercentileSamples)
            {
                InsertSorted(_sortedRtts, rtt);
            }
            else if (_received % 2 == 0)
            {
                var dropIdx = (int)(_received % (ulong)MaxPercentileSamples);
                _sortedRtts.RemoveAt(dropIdx);
                InsertSorted(_sortedRtts, rtt);
            }
        }
        else
        {
            _dropped++;
            _currentDropStreak++;
            if (_currentDropStreak > _maxDropStreak)
                _maxDropStreak = _currentDropStreak;
        }

        if (_recentWindow.Count >= RatingWindowSize)
            _recentWindow.Dequeue();
        _recentWindow.Enqueue(sample);

        return GetSummary();
    }

    public StabilitySummary GetSummary()
    {
        var lossPct = _sent > 0 ? Round3((double)_dropped / _sent * 100.0) : 0.0;
        double? meanMs = _received > 0 ? Round3(_mean) : null;
        double? stdDevMs = _received >= 2
            ? Round3(Math.Sqrt(Math.Max(0.0, _m2 / (_received - 1))))
            : _received == 1 ? 0.0 : null;
        double? jitterMs = _smoothedJitter is { } j ? Round3(j) : null;
        double? meanAbsDelta = _deltaCount > 0 ? Round3(_deltaSum / _deltaCount) : null;

        double? p50 = _sortedRtts.Count > 0 ? Round3(Percentile(_sortedRtts, 50.0)) : null;
        double? p95 = _sortedRtts.Count > 0 ? Round3(Percentile(_sortedRtts, 95.0)) : null;
        double? p99 = _sortedRtts.Count > 0 ? Round3(Percentile(_sortedRtts, 99.0)) : null;

        var grade = ComputeGrade(_sent, _received, lossPct, jitterMs, stdDevMs, _maxDropStreak);

        var summary = new StabilitySummary(
            _sent, _received, _dropped, lossPct,
            _lastRttMs is { } last ? Round3(last) : null,
            _minRttMs is { } min ? Round3(min) : null,
            _maxRttMs is { } max ? Round3(max) : null,
            meanMs, stdDevMs, jitterMs, meanAbsDelta,
            p50, p95, p99,
            _currentDropStreak, _maxDropStreak,
            grade, StabilityRating.Empty);

        var recent = BuildRollingSnapshot();
        return summary with { Rating = StabilityScoring.ComputeRating(summary, recent) };
    }

    private RollingWindowSnapshot? BuildRollingSnapshot()
    {
        if (_recentWindow.Count == 0) return null;

        List<double> rtts = [];
        ulong dropped = 0, curStreak = 0, maxStreak = 0;
        double? prev = null, jitter = null;

        foreach (var s in _recentWindow)
        {
            if (s is { Status: SampleStatus.Ok, RttMs: { } rtt })
            {
                rtts.Add(rtt);
                curStreak = 0;
                if (prev is { } p)
                {
                    var diff = Math.Abs(rtt - p);
                    jitter = jitter is { } j ? j + (diff - j) / 8.0 : diff;
                }
                prev = rtt;
            }
            else
            {
                dropped++;
                curStreak++;
                if (curStreak > maxStreak) maxStreak = curStreak;
            }
        }

        var sent = (ulong)_recentWindow.Count;
        var lossPct = (double)dropped / sent * 100.0;

        double? stdDev = null;
        if (rtts.Count >= 2)
        {
            var avg = rtts.Average();
            var variance = rtts.Sum(v => (v - avg) * (v - avg)) / (rtts.Count - 1);
            stdDev = Math.Sqrt(Math.Max(0.0, variance));
        }
        else if (rtts.Count == 1)
        {
            stdDev = 0.0;
        }

        double? p50 = null, p99 = null;
        if (rtts.Count > 0)
        {
            rtts.Sort();
            p50 = Percentile(rtts, 50.0);
            p99 = Percentile(rtts, 99.0);
        }

        return new RollingWindowSnapshot(lossPct, maxStreak, jitter, stdDev, p50, p99, (ulong)rtts.Count, sent);
    }

    public static StabilityGrade ComputeGrade(
        ulong sent, ulong received, double packetLossPct,
        double? jitterMs, double? stdDevMs, ulong maxDropStreak)
    {
        if (sent == 0) return StabilityGrade.Pending;
        if (received == 0 || packetLossPct >= 5.0 || maxDropStreak >= 3) return StabilityGrade.Degraded;

        var jitter = jitterMs ?? 0.0;
        var stdDev = stdDevMs ?? 0.0;
        if (packetLossPct >= 1.0 || jitter >= 15.0 || stdDev >= 25.0) return StabilityGrade.Unstable;
        if (packetLossPct > 0.0 || jitter >= 5.0 || stdDev >= 10.0) return StabilityGrade.MinorJitter;
        return StabilityGrade.Steady;
    }

    internal static double Percentile(IReadOnlyList<double> sorted, double p)
    {
        if (sorted.Count == 1) return sorted[0];
        var rank = (p / 100.0) * (sorted.Count - 1);
        var lo = (int)Math.Floor(rank);
        var hi = (int)Math.Ceiling(rank);
        var frac = rank - lo;
        return sorted[lo] + frac * (sorted[hi] - sorted[lo]);
    }

    private static void InsertSorted(List<double> list, double value)
    {
        var idx = list.BinarySearch(value);
        if (idx < 0) idx = ~idx;
        list.Insert(idx, value);
    }

    private static double Round3(double v) => Math.Round(v, 3);
}
