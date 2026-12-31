using System.Net;
using PacketSteady.Core;
using Xunit;

namespace PacketSteady.Core.Tests;

public sealed class CoreEngineTests
{
    private static PingSample OkSample(ulong seq, double rttMs, double? gw = null, double? node = null, string? bssid = null) =>
        new(seq, (long)seq * 1000, rttMs, SampleStatus.Ok, 64, null,
            gw, gw is not null ? SampleStatus.Ok : null,
            node, node is not null ? SampleStatus.Ok : null,
            bssid, -45, 5180, "5 GHz", 200.0, 200.0);

    private static PingSample DropSample(ulong seq) =>
        new(seq, (long)seq * 1000, null, SampleStatus.Timeout, null, "Request timed out");

    [Fact]
    public void StatisticsEngine_ComputesWelfordMeanStdDevAndPercentiles()
    {
        var engine = new StatisticsEngine();
        double[] values = [10.0, 12.0, 23.0, 23.0, 16.0, 23.0, 21.0, 16.0];
        for (var i = 0; i < values.Length; i++)
            engine.Record(OkSample((ulong)(i + 1), values[i]));

        var s = engine.GetSummary();
        Assert.Equal(8UL, s.Sent);
        Assert.Equal(8UL, s.Received);
        Assert.Equal(0UL, s.Dropped);
        Assert.Equal(10.0, s.MinRttMs);
        Assert.Equal(23.0, s.MaxRttMs);
        Assert.Equal(18.0, s.MeanRttMs);
        Assert.InRange(s.StdDevMs!.Value, 5.22, 5.25);
        Assert.True(s.JitterMs > 0);
        Assert.Equal(StabilityGrade.Steady, s.Grade);
    }

    [Fact]
    public void StatisticsEngine_TracksDropStreaksAndDegradesGrade()
    {
        var engine = new StatisticsEngine();
        engine.Record(OkSample(1, 12.0));
        engine.Record(DropSample(2));
        engine.Record(DropSample(3));
        engine.Record(DropSample(4));
        engine.Record(OkSample(5, 14.0));

        var s = engine.GetSummary();
        Assert.Equal(5UL, s.Sent);
        Assert.Equal(2UL, s.Received);
        Assert.Equal(3UL, s.Dropped);
        Assert.Equal(60.0, s.PacketLossPct);
        Assert.Equal(3UL, s.MaxDropStreak);
        Assert.Equal(StabilityGrade.Degraded, s.Grade);
    }

    [Fact]
    public void StabilityScoring_FluctuatesDownwardOnDegradedRecentWindow()
    {
        var summary = new StabilitySummary(
            100, 100, 0, 0.0, 80.0, 4.0, 80.0, 8.0, 6.0, 5.0, 4.0, 5.0, 25.0, 70.0,
            0, 0, StabilityGrade.MinorJitter, StabilityRating.Empty);
        var badWindow = new RollingWindowSnapshot(10.0, 2, 30.0, 35.0, 20.0, 120.0, 54, 60);

        var rating = StabilityScoring.ComputeRating(summary, badWindow);
        Assert.True(rating.RecentScore < rating.OverallScore);
        Assert.True(rating.Score < rating.OverallScore);
        Assert.Equal(RatingTrend.Declining, rating.Trend);
        Assert.Equal(60UL, rating.WindowSize);
    }

    [Fact]
    public void WifiMonitor_ParsesRealIwLinkOutput()
    {
        const string sample = """
            Connected to 18:31:bf:36:ec:5c (on wlp3s0)
            	SSID: C&A_5
            	freq: 5180.0
            	signal: -39 dBm
            	rx bitrate: 200.0 MBit/s VHT-MCS 9 40MHz short GI VHT-NSS 1
            	tx bitrate: 180.5 MBit/s VHT-MCS 8 40MHz short GI VHT-NSS 1
            """;

        var snap = WifiMonitor.ParseIwLink("wlp3s0", sample);
        Assert.True(snap.Connected);
        Assert.Equal("18:31:BF:36:EC:5C", snap.Bssid);
        Assert.Equal("C&A_5", snap.Ssid);
        Assert.Equal(5180, snap.FreqMhz);
        Assert.Equal("5 GHz", snap.Band);
        Assert.Equal(36, snap.Channel);
        Assert.Equal(-39, snap.SignalDbm);
        Assert.Equal(200.0, snap.RxBitrateMbps);
        Assert.Equal(180.5, snap.TxBitrateMbps);
    }

    [Fact]
    public void AnomalyAnalyzer_AttributesThreeHopClientBackhaulAndIspSpikes()
    {
        List<PingSample> samples = [];
        for (var sec = 1; sec <= 180; sec++)
        {
            var bssid = sec >= 90 ? "AA:BB:CC:00:00:02" : "AA:BB:CC:00:00:01";
            var (rtt, gw, node) = sec switch
            {
                60 => (72.0, 68.0, 65.0),  // Client Wi-Fi
                120 => (75.0, 71.0, 2.0),  // Mesh Backhaul
                180 => (85.0, 4.0, 2.0),   // ISP / WAN
                _ => (6.0, 4.0, 2.0),
            };
            samples.Add(OkSample((ulong)sec, rtt, gw, node, bssid));
        }

        var aliases = new Dictionary<string, string> { ["AA:BB:CC:00:00:02"] = "Office Node" };
        var report = AnomalyAnalyzer.Analyze(samples, aliases);

        Assert.Equal(1, report.RoamCount);
        Assert.True(report.Periodicity.Detected);
        Assert.True(report.Attribution.ThreeHopActive);
        Assert.Equal(1, report.Attribution.ClientWifiSpikes);
        Assert.Equal(1, report.Attribution.MeshBackhaulSpikes);
        Assert.Equal(1, report.Attribution.IspWanSpikes);
        Assert.True(report.Gateway!.BackhaulDeltaMeanMs >= 2.0);
    }

    [Fact]
    public void SqliteTestStore_RoundTripsRunsSamplesAliasesAndClearAll()
    {
        using var store = SqliteTestStore.InMemory();
        var run = new TestRun(
            "run-1",
            new TestConfig
            {
                TargetHost = "1.1.1.1",
                DurationSecs = 60,
                GatewayHost = "192.168.50.1",
                MeshNodeHost = "192.168.50.251",
            },
            "1.1.1.1", "192.168.50.1", "192.168.50.251", "C&A_5",
            TestStatus.Running, 1_700_000_000_000, null, StabilitySummary.Empty);

        store.CreateRun(run);
        store.InsertSamples("run-1", [OkSample(1, 11.5, 4.0, 1.8, "18:31:BF:36:EC:5C"), DropSample(2)]);
        store.UpsertAlias("18:31:bf:36:ec:5c", "Guest bedroom");

        var fetched = store.GetRun("run-1");
        Assert.NotNull(fetched);
        Assert.Equal("192.168.50.251", fetched.Config.MeshNodeHost);

        var samples = store.GetSamples("run-1", null);
        Assert.Equal(2, samples.Count);
        Assert.Equal(1.8, samples[0].MeshNodeRttMs);

        Assert.Equal("Guest bedroom", store.GetAliasMap()["18:31:BF:36:EC:5C"]);
        Assert.Equal(1, store.ClearAllRuns(clearAliases: false));
        Assert.Null(store.GetRun("run-1"));
        Assert.Single(store.ListAliases());
    }

    private sealed class FakeProber : IProbeExecutor
    {
        private int _count;
        public ProbeMode Mode => ProbeMode.NativeIcmp;

        public Task<IPAddress> ResolveAsync(string host, CancellationToken ct = default) =>
            Task.FromResult(IPAddress.TryParse(host, out var ip) ? ip : IPAddress.Parse("1.1.1.1"));

        public Task<ProbeResult> PingAsync(IPAddress ip, ushort seq, TimeSpan timeout, int payloadSize, CancellationToken ct = default)
        {
            if (ip.ToString() == "192.168.50.1")
                return Task.FromResult(new ProbeResult(4.0, SampleStatus.Ok, 64));
            if (ip.ToString() == "192.168.50.251")
                return Task.FromResult(new ProbeResult(1.8, SampleStatus.Ok, 64));

            var n = Interlocked.Increment(ref _count);
            return n == 3
                ? Task.FromResult(new ProbeResult(null, SampleStatus.Timeout, null, "Timed out"))
                : Task.FromResult(new ProbeResult(10.0 + n, SampleStatus.Ok, 64));
        }

        public Task<ProbeResult> ProbeAsync(IPAddress ip, ProbeProtocol protocol, int tcpPort, ushort seq, TimeSpan timeout, int payloadSize, CancellationToken ct = default) =>
            PingAsync(ip, seq, timeout, payloadSize, ct);
    }

    [Fact]
    public async Task TestSessionManager_StreamsThreeHopEventsAndPersists()
    {
        var store = SqliteTestStore.InMemory();
        await using var mgr = new TestSessionManager(new FakeProber(), store);

        var run = await mgr.StartTestAsync(new TestConfig
        {
            TargetHost = "1.1.1.1",
            GatewayHost = "192.168.50.1",
            MeshNodeHost = "192.168.50.251",
            DurationSecs = 1,
            IntervalMs = 150,
            TimeoutMs = 500,
        });

        var sampleCount = 0;
        var sawFinished = false;

        await foreach (var (evtType, payload) in mgr.SubscribeAsync(run.Id, afterSeq: 0))
        {
            if (evtType == "sample" && payload is SampleStreamEvent se)
            {
                Assert.Equal(4.0, se.Sample.GatewayRttMs);
                Assert.Equal(1.8, se.Sample.MeshNodeRttMs);
                sampleCount++;
            }
            else if (evtType == "finished" && payload is FinishedStreamEvent fe)
            {
                sawFinished = true;
                Assert.Equal(TestStatus.Completed, fe.Run.Status);
                Assert.True(fe.Run.Summary.Sent >= 3);
                Assert.True(fe.Run.Summary.Dropped >= 1);
            }
        }

        Assert.True(sampleCount >= 3);
        Assert.True(sawFinished);

        await Task.Delay(120);
        var analysis = mgr.AnalyzeRun(run.Id);
        Assert.True(analysis.Attribution.ThreeHopActive);
        Assert.Equal(1.8, analysis.Gateway!.MeshNodeMeanRttMs);
    }
}
