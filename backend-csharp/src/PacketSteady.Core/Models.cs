using System.Text.Json;
using System.Text.Json.Serialization;

namespace PacketSteady.Core;

/// <summary>
/// Shared JSON serializer configuration guaranteeing exact 1:1 camelCase + kebab-case enum parity with the Rust backend.
/// </summary>
public static class PacketSteadyJson
{
    public static JsonSerializerOptions Options { get; } = CreateOptions();

    public static JsonSerializerOptions CreateOptions()
    {
        var opts = new JsonSerializerOptions(JsonSerializerDefaults.Web)
        {
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        };
        opts.Converters.Add(new JsonStringEnumConverter(JsonNamingPolicy.KebabCaseLower));
        return opts;
    }
}

public enum ProbeMode { NativeIcmp, SystemPing }
public enum ProbeProtocol { Icmp, Tcp, Dns }
public enum SampleStatus { Ok, Timeout, Unreachable, Error }
public enum TestStatus { Running, Completed, Stopped, Failed }
public enum StabilityGrade { Pending, Steady, MinorJitter, Unstable, Degraded }
public enum RatingTrend { Improving, Stable, Declining }
public enum WorkloadStatus { Excellent, Good, Fair, Poor }
public enum BufferbloatPhase { Idle, Loaded, Recovery }
public enum AnomalySeverity { Info, Warning, Critical }

public enum AnomalyKind
{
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

public static class EnumDbExtensions
{
    public static string ToDb(this ProbeProtocol p) => p switch
    {
        ProbeProtocol.Tcp => "tcp",
        ProbeProtocol.Dns => "dns",
        _ => "icmp",
    };

    public static ProbeProtocol ParseProtocol(string? s) => s switch
    {
        "tcp" => ProbeProtocol.Tcp,
        "dns" => ProbeProtocol.Dns,
        _ => ProbeProtocol.Icmp,
    };

    public static string ToDb(this SampleStatus s) => s switch
    {
        SampleStatus.Ok => "ok",
        SampleStatus.Timeout => "timeout",
        SampleStatus.Unreachable => "unreachable",
        _ => "error",
    };

    public static SampleStatus ParseSampleStatus(string? s) => s switch
    {
        "ok" => SampleStatus.Ok,
        "timeout" => SampleStatus.Timeout,
        "unreachable" => SampleStatus.Unreachable,
        _ => SampleStatus.Error,
    };

    public static string ToDb(this TestStatus s) => s switch
    {
        TestStatus.Running => "running",
        TestStatus.Completed => "completed",
        TestStatus.Stopped => "stopped",
        _ => "failed",
    };

    public static TestStatus ParseTestStatus(string? s) => s switch
    {
        "running" => TestStatus.Running,
        "completed" => TestStatus.Completed,
        "stopped" => TestStatus.Stopped,
        _ => TestStatus.Failed,
    };
}

/// <summary>Domain exception mapped cleanly to HTTP status codes in the Minimal API layer.</summary>
public sealed class CoreException(CoreErrorKind kind, string message) : Exception(message)
{
    public CoreErrorKind Kind { get; } = kind;
}

public enum CoreErrorKind { InvalidConfig, DnsResolution, NotFound, Conflict, Storage, Probe }

public sealed record TestConfig
{
    public required string TargetHost { get; init; }
    public ulong? DurationSecs { get; init; }
    public ulong IntervalMs { get; init; } = 1000;
    public ulong TimeoutMs { get; init; } = 1500;
    public int PacketSizeBytes { get; init; } = 32;
    public ProbeProtocol Protocol { get; init; } = ProbeProtocol.Icmp;
    public int? TcpPort { get; init; }
    public string? GatewayHost { get; init; }
    public string? MeshNodeHost { get; init; }

    public void Validate()
    {
        var host = (TargetHost ?? string.Empty).Trim();
        if (string.IsNullOrEmpty(host) || host.Length > 253 || host.Any(char.IsWhiteSpace))
            throw new CoreException(CoreErrorKind.InvalidConfig, "Target host must be a valid hostname or IP address");

        if (DurationSecs is { } d && (d == 0 || d > 86_400 * 7))
            throw new CoreException(CoreErrorKind.InvalidConfig, "Duration must be between 1 second and 7 days");

        if (IntervalMs is < 100 or > 60_000)
            throw new CoreException(CoreErrorKind.InvalidConfig, "Interval must be between 100ms and 60,000ms");

        if (TimeoutMs is < 100 or > 30_000)
            throw new CoreException(CoreErrorKind.InvalidConfig, "Timeout must be between 100ms and 30,000ms");

        if (PacketSizeBytes is < 8 or > 1472)
            throw new CoreException(CoreErrorKind.InvalidConfig, "Packet size must be between 8 and 1472 bytes");

        if (TcpPort is <= 0 or > 65535)
            throw new CoreException(CoreErrorKind.InvalidConfig, "TCP port must be between 1 and 65535");

        ValidateOptionalHost(GatewayHost, "Gateway host");
        ValidateOptionalHost(MeshNodeHost, "Mesh node host");
    }

    private static void ValidateOptionalHost(string? value, string label)
    {
        var trimmed = value?.Trim();
        if (!string.IsNullOrEmpty(trimmed) && (trimmed.Length > 253 || trimmed.Any(char.IsWhiteSpace)))
            throw new CoreException(CoreErrorKind.InvalidConfig, $"{label} must be a valid IP or hostname");
    }
}

public sealed record PingSample(
    ulong Seq,
    long TimestampMs,
    double? RttMs,
    SampleStatus Status,
    int? Ttl,
    string? Error = null,
    double? GatewayRttMs = null,
    SampleStatus? GatewayStatus = null,
    double? MeshNodeRttMs = null,
    SampleStatus? MeshNodeStatus = null,
    string? WifiBssid = null,
    int? WifiSignalDbm = null,
    int? WifiFreqMhz = null,
    string? WifiBand = null,
    double? WifiTxMbps = null,
    double? WifiRxMbps = null);

public sealed record RatingFactor(
    string Key,
    string Label,
    int WeightPct,
    double Score,
    double WeightedPoints,
    string MetricDisplay);

public sealed record WorkloadReadiness(
    WorkloadStatus VideoCalls,
    WorkloadStatus Gaming,
    WorkloadStatus Streaming);

public sealed record StabilityRating(
    double Score,
    double OverallScore,
    double RecentScore,
    ulong SampleCount,
    ulong WindowSize,
    double TrendDelta,
    RatingTrend Trend,
    string Tier,
    string Label,
    string Insight,
    IReadOnlyList<RatingFactor> Factors,
    WorkloadReadiness Readiness)
{
    public static StabilityRating Empty { get; } = new(
        0, 0, 0, 0, 0, 0,
        RatingTrend.Stable, "—", "Waiting for samples",
        "Start a stability test to calculate a live weighted rating.",
        [],
        new WorkloadReadiness(WorkloadStatus.Fair, WorkloadStatus.Fair, WorkloadStatus.Fair));
}

public sealed record StabilitySummary(
    ulong Sent,
    ulong Received,
    ulong Dropped,
    double PacketLossPct,
    double? LastRttMs,
    double? MinRttMs,
    double? MaxRttMs,
    double? MeanRttMs,
    double? StdDevMs,
    double? JitterMs,
    double? MeanAbsDeltaMs,
    double? P50RttMs,
    double? P95RttMs,
    double? P99RttMs,
    ulong CurrentDropStreak,
    ulong MaxDropStreak,
    StabilityGrade Grade,
    StabilityRating Rating)
{
    public static StabilitySummary Empty { get; } = new(
        0, 0, 0, 0.0, null, null, null, null, null, null, null, null, null, null, 0, 0,
        StabilityGrade.Pending, StabilityRating.Empty);
}

public sealed record TestRun(
    string Id,
    TestConfig Config,
    string? ResolvedIp,
    string? GatewayResolvedIp,
    string? MeshNodeResolvedIp,
    string? WifiSsid,
    TestStatus Status,
    long StartedAtMs,
    long? EndedAtMs,
    StabilitySummary Summary);

public sealed record WifiSnapshot(
    string Interface,
    bool Connected,
    string? Bssid,
    string? Ssid,
    int? FreqMhz,
    string? Band,
    int? Channel,
    int? SignalDbm,
    double? RxBitrateMbps,
    double? TxBitrateMbps,
    string? NodeAlias = null);

public sealed record BssidAlias(string Bssid, string Alias, long UpdatedAtMs);

public sealed record AnomalyEvent(
    ulong Seq,
    long TimestampMs,
    AnomalyKind Kind,
    AnomalySeverity Severity,
    string Title,
    string Detail,
    double? RttMs = null,
    double? GatewayRttMs = null,
    double? MeshNodeRttMs = null,
    string? Bssid = null);

public sealed record PeriodicityReport(
    bool Detected,
    double? EstimatedIntervalSecs,
    int SpikeCount,
    double Confidence,
    string Message);

public sealed record GatewayAnalysis(
    ulong Sent,
    ulong Received,
    ulong Dropped,
    double PacketLossPct,
    double? MeanRttMs,
    double? P95RttMs,
    double? MaxRttMs,
    double? PureWanMeanMs,
    double? MeshNodeMeanRttMs,
    double? MeshNodeP95RttMs,
    double? BackhaulDeltaMeanMs,
    int MeshAttributedSpikes,
    int WanAttributedSpikes);

public sealed record FaultAttribution(
    bool ThreeHopActive,
    int TotalSpikes,
    int ClientWifiSpikes,
    int MeshBackhaulSpikes,
    int LocalMeshSpikes,
    int IspWanSpikes,
    int UnattributedSpikes,
    string PrimaryCulprit,
    string Verdict);

public sealed record RunAnalysis(
    IReadOnlyList<AnomalyEvent> Anomalies,
    PeriodicityReport Periodicity,
    GatewayAnalysis? Gateway,
    FaultAttribution Attribution,
    int RoamCount,
    IReadOnlyList<string> UniqueBssids,
    int? MinSignalDbm,
    double? AvgSignalDbm);

public sealed record RunComparisonDeltas(
    double RatingDelta,
    double? MeanRttDeltaMs,
    double? P95RttDeltaMs,
    double? P99RttDeltaMs,
    double? JitterDeltaMs,
    double? StdDevDeltaMs,
    double PacketLossDeltaPct);

public sealed record CompareRunsResponse(
    TestRun RunA,
    TestRun RunB,
    IReadOnlyList<PingSample> SamplesA,
    IReadOnlyList<PingSample> SamplesB,
    RunComparisonDeltas Deltas);

public sealed record BufferbloatPoint(
    ulong Seq,
    long TimestampMs,
    BufferbloatPhase Phase,
    double? RttMs,
    double? DownloadMbps);

public sealed record BufferbloatResult(
    string TargetHost,
    double? IdleP50Ms,
    double? LoadedP50Ms,
    double? LoadedP95Ms,
    double? LatencyIncreaseMs,
    double DownloadMbps,
    string Grade,
    string Verdict,
    IReadOnlyList<BufferbloatPoint> Points);

// SSE wire event envelopes (exact tagged JSON parity with Rust serde `#[serde(tag = "type")]`)
public sealed record SampleStreamEvent(
    string Type,
    string RunId,
    PingSample Sample,
    StabilitySummary Summary,
    long ElapsedMs,
    long? RemainingMs);

public sealed record FinishedStreamEvent(string Type, TestRun Run);
public sealed record BufferbloatPointEvent(string Type, BufferbloatPoint Point);
public sealed record BufferbloatCompletedEvent(string Type, BufferbloatResult Result);
public sealed record BufferbloatErrorEvent(string Type, string Message);
