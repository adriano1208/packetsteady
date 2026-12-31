using System.Collections.Concurrent;
using System.Diagnostics;
using System.Globalization;
using System.Net;
using System.Runtime.CompilerServices;
using System.Text;
using System.Threading.Channels;

namespace PacketSteady.Core;

/// <summary>
/// Coordinates active stability test runs, 3-hop concurrent probing, live Wi-Fi telemetry,
/// zero-gap SSE subscriptions, and non-blocking background SQLite batch persistence.
/// </summary>
public sealed class TestSessionManager : IAsyncDisposable
{
    private const int MaxLiveMemorySamples = 5_000;

    private readonly IProbeExecutor _prober;
    private readonly ITestStore _store;
    private readonly ConcurrentDictionary<string, ActiveSession> _active = new();
    private readonly Channel<PersistOp> _persistChannel = Channel.CreateUnbounded<PersistOp>();
    private readonly Task _persistWorker;

    private sealed record PersistOp(string RunId, IReadOnlyList<PingSample>? Samples, TestRun Snapshot);

    private sealed class ActiveSession(TestRun initialRun)
    {
        public readonly Lock Gate = new();
        public TestRun Run = initialRun;
        public readonly CancellationTokenSource Cts = new();
        public readonly List<PingSample> Samples = [];
        public bool EvictedToDisk;
        public readonly ConcurrentDictionary<Guid, Channel<(string EventType, object Payload)>> Subscribers = new();

        public void Broadcast(string eventType, object payload)
        {
            foreach (var sub in Subscribers.Values)
                sub.Writer.TryWrite((eventType, payload));
        }

        public void CompleteAllSubscribers()
        {
            foreach (var sub in Subscribers.Values)
                sub.Writer.TryComplete();
        }
    }

    public TestSessionManager(IProbeExecutor prober, ITestStore store)
    {
        _prober = prober;
        _store = store;
        _store.MarkStaleRunningAsStopped();
        _persistWorker = Task.Run(RunPersistLoopAsync);
    }

    public ProbeMode ProbeMode => _prober.Mode;

    private async Task RunPersistLoopAsync()
    {
        await foreach (var op in _persistChannel.Reader.ReadAllAsync())
        {
            try
            {
                if (op.Samples is { Count: > 0 })
                    _store.InsertSamples(op.RunId, op.Samples);
                _store.UpdateRun(op.Snapshot);
            }
            catch
            {
                // Keep persistence loop resilient
            }
        }
    }

    public async Task<WifiSnapshot?> GetCurrentWifiAsync(CancellationToken ct = default)
    {
        var snap = await WifiMonitor.PollSnapshotAsync(null, ct);
        if (snap is { Bssid: { } bssid })
        {
            var aliases = _store.GetAliasMap();
            if (aliases.TryGetValue(bssid, out var alias))
                snap = snap with { NodeAlias = alias };
        }
        return snap;
    }

    public IReadOnlyList<BssidAlias> ListAliases() => _store.ListAliases();
    public BssidAlias UpsertAlias(string bssid, string alias) => _store.UpsertAlias(bssid, alias);
    public bool DeleteAlias(string bssid) => _store.DeleteAlias(bssid);

    public async Task<TestRun> StartTestAsync(TestConfig input, CancellationToken ct = default)
    {
        var target = input.TargetHost.Trim();
        var gw = string.IsNullOrWhiteSpace(input.GatewayHost) ? null : input.GatewayHost.Trim();
        var node = string.IsNullOrWhiteSpace(input.MeshNodeHost) ? null : input.MeshNodeHost.Trim();

        if (string.Equals(gw, target, StringComparison.OrdinalIgnoreCase)) gw = null;
        if (string.Equals(node, target, StringComparison.OrdinalIgnoreCase) ||
            (node is not null && string.Equals(node, gw, StringComparison.OrdinalIgnoreCase)))
            node = null;

        var config = input with { TargetHost = target, GatewayHost = gw, MeshNodeHost = node };
        config.Validate();

        var resolvedIp = await _prober.ResolveAsync(config.TargetHost, ct);
        IPAddress? gatewayIp = config.GatewayHost is not null ? await _prober.ResolveAsync(config.GatewayHost, ct) : null;
        IPAddress? meshNodeIp = config.MeshNodeHost is not null ? await _prober.ResolveAsync(config.MeshNodeHost, ct) : null;

        var wifiIface = await WifiMonitor.DetectInterfaceAsync(ct);
        var initialWifi = wifiIface is not null ? await WifiMonitor.PollSnapshotAsync(wifiIface, ct) : null;

        var id = Guid.NewGuid().ToString();
        var nowMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();

        var run = new TestRun(
            id, config,
            resolvedIp.ToString(),
            gatewayIp?.ToString(),
            meshNodeIp?.ToString(),
            initialWifi?.Ssid,
            TestStatus.Running,
            nowMs, null,
            StabilitySummary.Empty);

        _store.CreateRun(run);

        var session = new ActiveSession(run);
        _active[id] = session;

        _ = Task.Run(() => RunSessionLoopAsync(session, resolvedIp, gatewayIp, meshNodeIp, wifiIface, initialWifi));
        return run;
    }

    private async Task RunSessionLoopAsync(
        ActiveSession session,
        IPAddress resolvedIp,
        IPAddress? gatewayIp,
        IPAddress? meshNodeIp,
        string? wifiIface,
        WifiSnapshot? initialWifi)
    {
        var config = session.Run.Config;
        var ct = session.Cts.Token;
        var stats = new StatisticsEngine();
        var timeout = TimeSpan.FromMilliseconds(config.TimeoutMs);
        var durationLimit = config.DurationSecs is { } secs ? TimeSpan.FromSeconds(secs) : (TimeSpan?)null;
        var tcpPort = config.TcpPort ?? 443;
        var startTick = Stopwatch.GetTimestamp();

        ulong seq = 0;
        List<PingSample> pendingBatch = new(16);
        var lastFlush = startTick;
        var lastWifi = initialWifi;
        var lastWifiPoll = startTick;

        using var timer = new PeriodicTimer(TimeSpan.FromMilliseconds(config.IntervalMs));
        var finalStatus = TestStatus.Completed;

        try
        {
            while (!ct.IsCancellationRequested)
            {
                if (seq > 0)
                {
                    if (!await timer.WaitForNextTickAsync(ct)) break;
                }

                if (durationLimit is { } lim && Stopwatch.GetElapsedTime(startTick) >= lim)
                {
                    finalStatus = TestStatus.Completed;
                    break;
                }

                seq++;
                var seq16 = (ushort)(seq & 0xFFFF);
                var shouldPollWifi = wifiIface is not null &&
                    (seq == 1 || Stopwatch.GetElapsedTime(lastWifiPoll).TotalMilliseconds >= 900);

                var primaryTask = _prober.ProbeAsync(resolvedIp, config.Protocol, tcpPort, seq16, timeout, config.PacketSizeBytes, ct);
                var gwTask = PingOptionalAsync(gatewayIp, seq16, timeout, ct);
                var nodeTask = PingOptionalAsync(meshNodeIp, seq16, timeout, ct);
                var wifiTask = shouldPollWifi
                    ? WifiMonitor.PollSnapshotAsync(wifiIface, ct)
                    : Task.FromResult<WifiSnapshot?>(null);

                await Task.WhenAll(primaryTask, gwTask, nodeTask, wifiTask);

                var probeRes = primaryTask.Result;
                var gwRes = gwTask.Result;
                var nodeRes = nodeTask.Result;
                if (wifiTask.Result is { } freshWifi)
                {
                    lastWifi = freshWifi;
                    lastWifiPoll = Stopwatch.GetTimestamp();
                }

                var activeWifi = lastWifi is { Connected: true } w ? w : null;

                var sample = new PingSample(
                    seq,
                    DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(),
                    probeRes.RttMs,
                    probeRes.Status,
                    probeRes.Ttl,
                    probeRes.Error,
                    gwRes?.RttMs,
                    gwRes?.Status,
                    nodeRes?.RttMs,
                    nodeRes?.Status,
                    activeWifi?.Bssid,
                    activeWifi?.SignalDbm,
                    activeWifi?.FreqMhz,
                    activeWifi?.Band,
                    activeWifi?.TxBitrateMbps,
                    activeWifi?.RxBitrateMbps);

                var summary = stats.Record(sample);
                var elapsed = Stopwatch.GetElapsedTime(startTick);
                var elapsedMs = (long)elapsed.TotalMilliseconds;
                long? remainingMs = durationLimit is { } dLim
                    ? Math.Max(0L, (long)(dLim - elapsed).TotalMilliseconds)
                    : null;

                TestRun snapshot;
                lock (session.Gate)
                {
                    session.Run = session.Run with
                    {
                        Summary = summary,
                        WifiSsid = session.Run.WifiSsid ?? activeWifi?.Ssid,
                    };
                    if (session.Samples.Count >= MaxLiveMemorySamples)
                    {
                        session.Samples.RemoveAt(0);
                        session.EvictedToDisk = true;
                    }
                    session.Samples.Add(sample);
                    snapshot = session.Run;
                }

                session.Broadcast("sample", new SampleStreamEvent("sample", snapshot.Id, sample, summary, elapsedMs, remainingMs));
                pendingBatch.Add(sample);

                if (pendingBatch.Count >= 5 || Stopwatch.GetElapsedTime(lastFlush).TotalSeconds >= 2.0)
                {
                    _persistChannel.Writer.TryWrite(new PersistOp(snapshot.Id, pendingBatch.ToArray(), snapshot));
                    pendingBatch.Clear();
                    lastFlush = Stopwatch.GetTimestamp();
                }

                if (durationLimit is { } limitAfter && Stopwatch.GetElapsedTime(startTick) >= limitAfter)
                {
                    finalStatus = TestStatus.Completed;
                    break;
                }
            }
        }
        catch (OperationCanceledException)
        {
            finalStatus = TestStatus.Stopped;
        }
        catch
        {
            finalStatus = TestStatus.Failed;
        }

        var endedAtMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        var finalSummary = stats.GetSummary();

        TestRun finalRun;
        lock (session.Gate)
        {
            session.Run = session.Run with
            {
                Status = finalStatus,
                EndedAtMs = endedAtMs,
                Summary = finalSummary,
            };
            finalRun = session.Run;
        }

        _active.TryRemove(finalRun.Id, out _);
        _persistChannel.Writer.TryWrite(new PersistOp(finalRun.Id, pendingBatch.Count > 0 ? pendingBatch.ToArray() : null, finalRun));
        session.Broadcast("finished", new FinishedStreamEvent("finished", finalRun));
        session.CompleteAllSubscribers();
        session.Cts.Dispose();
    }

    private async Task<ProbeResult?> PingOptionalAsync(IPAddress? ip, ushort seq, TimeSpan timeout, CancellationToken ct) =>
        ip is null ? null : await _prober.PingAsync(ip, seq, timeout, 32, ct);

    public TestRun StopTest(string id)
    {
        if (_active.TryGetValue(id, out var session))
        {
            session.Cts.Cancel();
            lock (session.Gate)
            {
                return session.Run with
                {
                    Status = TestStatus.Stopped,
                    EndedAtMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(),
                };
            }
        }

        return GetRun(id) ?? throw new CoreException(CoreErrorKind.NotFound, $"Test run '{id}' not found");
    }

    public TestRun? GetRun(string id)
    {
        if (_active.TryGetValue(id, out var session))
        {
            lock (session.Gate) return session.Run;
        }
        return _store.GetRun(id);
    }

    public IReadOnlyList<TestRun> ListRuns(int limit)
    {
        var runs = _store.ListRuns(limit).ToList();
        for (var i = 0; i < runs.Count; i++)
        {
            if (_active.TryGetValue(runs[i].Id, out var session))
            {
                lock (session.Gate) runs[i] = session.Run;
            }
        }
        return runs;
    }

    public IReadOnlyList<PingSample> GetSamples(string id, int? maxPoints)
    {
        if (_active.TryGetValue(id, out var session))
        {
            lock (session.Gate)
            {
                if (!session.EvictedToDisk)
                {
                    return maxPoints is > 0 and var lim && session.Samples.Count > lim
                        ? SqliteTestStore.DownsamplePreservingAnomalies(session.Samples, lim)
                        : session.Samples.ToArray();
                }
            }
        }
        return _store.GetSamples(id, maxPoints);
    }

    public RunAnalysis AnalyzeRun(string id)
    {
        if (GetRun(id) is null)
            throw new CoreException(CoreErrorKind.NotFound, $"Test run '{id}' not found");

        var samples = GetSamples(id, null);
        var aliases = _store.GetAliasMap();
        return AnomalyAnalyzer.Analyze(samples, aliases);
    }

    public CompareRunsResponse CompareRuns(string idA, string idB)
    {
        var runA = GetRun(idA) ?? throw new CoreException(CoreErrorKind.NotFound, $"Test run '{idA}' not found");
        var runB = GetRun(idB) ?? throw new CoreException(CoreErrorKind.NotFound, $"Test run '{idB}' not found");

        var samplesA = GetSamples(idA, 1500);
        var samplesB = GetSamples(idB, 1500);

        static double? Diff(double? a, double? b) => a is { } va && b is { } vb ? Math.Round(vb - va, 2) : null;

        var deltas = new RunComparisonDeltas(
            Math.Round(runB.Summary.Rating.Score - runA.Summary.Rating.Score, 1),
            Diff(runA.Summary.MeanRttMs, runB.Summary.MeanRttMs),
            Diff(runA.Summary.P95RttMs, runB.Summary.P95RttMs),
            Diff(runA.Summary.P99RttMs, runB.Summary.P99RttMs),
            Diff(runA.Summary.JitterMs, runB.Summary.JitterMs),
            Diff(runA.Summary.StdDevMs, runB.Summary.StdDevMs),
            Math.Round(runB.Summary.PacketLossPct - runA.Summary.PacketLossPct, 2));

        return new CompareRunsResponse(runA, runB, samplesA, samplesB, deltas);
    }

    public async IAsyncEnumerable<(string EventType, object Payload)> SubscribeAsync(
        string id,
        ulong? afterSeq,
        [EnumeratorCancellation] CancellationToken ct = default)
    {
        if (!_active.TryGetValue(id, out var session))
        {
            var done = GetRun(id) ?? throw new CoreException(CoreErrorKind.NotFound, $"Test run '{id}' not found");
            yield return ("finished", new FinishedStreamEvent("finished", done));
            yield break;
        }

        var subId = Guid.NewGuid();
        var ch = Channel.CreateBounded<(string, object)>(new BoundedChannelOptions(512)
        {
            FullMode = BoundedChannelFullMode.DropOldest,
        });

        List<SampleStreamEvent> backlog = [];
        lock (session.Gate)
        {
            session.Subscribers[subId] = ch;
            if (afterSeq is { } minSeq)
            {
                var durMs = session.Run.Config.DurationSecs is { } d ? (long)(d * 1000) : (long?)null;
                foreach (var s in session.Samples.Where(s => s.Seq > minSeq))
                {
                    var elapsedMs = Math.Max(0L, s.TimestampMs - session.Run.StartedAtMs);
                    long? remMs = durMs is { } dm ? Math.Max(0L, dm - elapsedMs) : null;
                    backlog.Add(new SampleStreamEvent("sample", session.Run.Id, s, session.Run.Summary, elapsedMs, remMs));
                }
            }
        }

        try
        {
            foreach (var evt in backlog)
                yield return ("sample", evt);

            await foreach (var item in ch.Reader.ReadAllAsync(ct))
                yield return item;
        }
        finally
        {
            session.Subscribers.TryRemove(subId, out _);
        }
    }

    public IAsyncEnumerable<(string EventType, object Payload)> StreamBufferbloatAsync(string targetHost, CancellationToken ct) =>
        BufferbloatRunner.RunAsync(_prober, targetHost, ct);

    public async Task<bool> DeleteRunAsync(string id)
    {
        if (_active.TryGetValue(id, out var session))
        {
            await session.Cts.CancelAsync();
            await Task.Delay(30);
        }
        return _store.DeleteRun(id);
    }

    public async Task<int> ClearAllRunsAsync(bool clearAliases)
    {
        foreach (var session in _active.Values)
            await session.Cts.CancelAsync();

        if (!_active.IsEmpty) await Task.Delay(45);
        return _store.ClearAllRuns(clearAliases);
    }

    public string ExportCsv(string id)
    {
        var run = GetRun(id) ?? throw new CoreException(CoreErrorKind.NotFound, $"Test run '{id}' not found");
        var samples = GetSamples(id, null);

        var sb = new StringBuilder(samples.Count * 80 + 180);
        sb.AppendLine($"# PacketSteady Export | run_id={run.Id} | target={run.Config.TargetHost} | protocol={run.Config.Protocol.ToDb()} | gateway={run.Config.GatewayHost ?? ""} | mesh_node={run.Config.MeshNodeHost ?? ""} | ssid={run.WifiSsid ?? ""}");
        sb.AppendLine("seq,timestamp_ms,status,rtt_ms,ttl,gateway_status,gateway_rtt_ms,mesh_node_status,mesh_node_rtt_ms,wifi_bssid,wifi_band,wifi_signal_dbm,wifi_tx_mbps,error");

        foreach (var s in samples)
        {
            var rtt = s.RttMs?.ToString("F3", CultureInfo.InvariantCulture) ?? "";
            var ttl = s.Ttl?.ToString(CultureInfo.InvariantCulture) ?? "";
            var gwSt = s.GatewayStatus?.ToDb() ?? "";
            var gwRtt = s.GatewayRttMs?.ToString("F3", CultureInfo.InvariantCulture) ?? "";
            var nSt = s.MeshNodeStatus?.ToDb() ?? "";
            var nRtt = s.MeshNodeRttMs?.ToString("F3", CultureInfo.InvariantCulture) ?? "";
            var sig = s.WifiSignalDbm?.ToString(CultureInfo.InvariantCulture) ?? "";
            var tx = s.WifiTxMbps?.ToString("F1", CultureInfo.InvariantCulture) ?? "";
            var err = (s.Error ?? "").Replace("\"", "\"\"");

            sb.AppendLine($"{s.Seq},{s.TimestampMs},{s.Status.ToDb()},{rtt},{ttl},{gwSt},{gwRtt},{nSt},{nRtt},{s.WifiBssid ?? ""},{s.WifiBand ?? ""},{sig},{tx},\"{err}\"");
        }
        return sb.ToString();
    }

    public async ValueTask DisposeAsync()
    {
        foreach (var s in _active.Values) await s.Cts.CancelAsync();
        _persistChannel.Writer.TryComplete();
        try { await _persistWorker; } catch { /* ignore */ }
        _store.Dispose();
    }
}
