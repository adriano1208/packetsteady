namespace PacketSteady.Core;

/// <summary>
/// Diagnostic analyzer computing 2-hop & 3-hop Fault Attribution (Client Wi-Fi vs. Mesh Backhaul vs. ISP),
/// Wi-Fi BSSID roaming, band switching, drop bursts, and rhythmic background-scan periodicity.
/// </summary>
public static class AnomalyAnalyzer
{
    public static RunAnalysis Analyze(IReadOnlyList<PingSample> samples, IReadOnlyDictionary<string, string> aliases)
    {
        var okRtts = samples
            .Where(s => s is { Status: SampleStatus.Ok, RttMs: not null })
            .Select(s => s.RttMs!.Value)
            .Order()
            .ToList();
        var medianRtt = MedianOfSorted(okRtts);

        var gwRtts = samples
            .Where(s => s is { GatewayStatus: SampleStatus.Ok, GatewayRttMs: not null })
            .Select(s => s.GatewayRttMs!.Value)
            .Order()
            .ToList();
        var medianGw = MedianOfSorted(gwRtts);

        var nodeRtts = samples
            .Where(s => s is { MeshNodeStatus: SampleStatus.Ok, MeshNodeRttMs: not null })
            .Select(s => s.MeshNodeRttMs!.Value)
            .Order()
            .ToList();
        var medianNode = MedianOfSorted(nodeRtts);

        double? spikeThresh = medianRtt is { } m ? Math.Max(m * 3.0, m + 25.0) : null;
        double? gwSpikeThresh = medianGw is { } gm ? Math.Max(gm * 3.0, gm + 15.0) : null;
        double? nodeSpikeThresh = medianNode is { } nm ? Math.Max(nm * 3.0, nm + 12.0) : null;
        var threeHopActive = gwRtts.Count > 0 && nodeRtts.Count > 0;

        List<AnomalyEvent> anomalies = [];
        List<long> spikeTimestamps = [];
        List<string> uniqueBssids = [];

        string? prevBssid = null, prevBand = null;
        int roamCount = 0, minSignal = int.MaxValue;
        long signalSum = 0, signalCount = 0;
        var inWeakSignal = false;
        ulong dropStreak = 0;

        int clientWifiSpikes = 0, meshBackhaulSpikes = 0, localMeshSpikes = 0, ispWanSpikes = 0, unattributedSpikes = 0;

        foreach (var s in samples)
        {
            if (s.WifiBssid is { } bssid)
            {
                if (!uniqueBssids.Contains(bssid)) uniqueBssids.Add(bssid);
                if (prevBssid is not null && prevBssid != bssid)
                {
                    roamCount++;
                    var fromName = FormatBssid(prevBssid, aliases);
                    var toName = FormatBssid(bssid, aliases);
                    var bandNote = s.WifiBand is { } b ? $" ({b})" : "";
                    anomalies.Add(new(
                        s.Seq, s.TimestampMs, AnomalyKind.WifiRoam, AnomalySeverity.Warning,
                        $"Roamed to {toName}{bandNote}",
                        $"Switched AP from {fromName} → {toName}",
                        s.RttMs, s.GatewayRttMs, s.MeshNodeRttMs, bssid));
                }
                prevBssid = bssid;
            }

            if (s.WifiBand is { } band)
            {
                if (prevBand is not null && prevBand != band)
                {
                    anomalies.Add(new(
                        s.Seq, s.TimestampMs, AnomalyKind.BandSwitch, AnomalySeverity.Info,
                        $"Band switch: {prevBand} → {band}",
                        "Wi-Fi radio changed frequency band mid-test.",
                        s.RttMs, s.GatewayRttMs, s.MeshNodeRttMs, s.WifiBssid));
                }
                prevBand = band;
            }

            if (s.WifiSignalDbm is { } dbm)
            {
                signalSum += dbm;
                signalCount++;
                if (dbm < minSignal) minSignal = dbm;
                if (dbm <= -74 && !inWeakSignal)
                {
                    inWeakSignal = true;
                    anomalies.Add(new(
                        s.Seq, s.TimestampMs, AnomalyKind.WeakSignal, AnomalySeverity.Warning,
                        $"Weak Wi-Fi signal ({dbm} dBm)",
                        "Possible sticky mesh client clinging to a distant node.",
                        s.RttMs, s.GatewayRttMs, s.MeshNodeRttMs, s.WifiBssid));
                }
                else if (dbm > -70)
                {
                    inWeakSignal = false;
                }
            }

            if (s.Status != SampleStatus.Ok || s.RttMs is null)
            {
                dropStreak++;
                if (dropStreak == 1)
                {
                    anomalies.Add(new(
                        s.Seq, s.TimestampMs, AnomalyKind.PacketDrop, AnomalySeverity.Warning,
                        $"Packet dropped (seq #{s.Seq})",
                        s.Error ?? "Probe timed out",
                        null, s.GatewayRttMs, s.MeshNodeRttMs, s.WifiBssid));
                }
                else if (dropStreak == 3)
                {
                    anomalies.Add(new(
                        s.Seq, s.TimestampMs, AnomalyKind.DropBurst, AnomalySeverity.Critical,
                        "Multi-packet dropout burst (3+ lost)",
                        "Consecutive losses indicate a link stall, mesh backhaul drop, or roam handoff.",
                        null, s.GatewayRttMs, s.MeshNodeRttMs, s.WifiBssid));
                }
                continue;
            }
            dropStreak = 0;

            if (s.RttMs is { } rtt && spikeThresh is { } thresh && medianRtt is { } med && rtt >= thresh)
            {
                spikeTimestamps.Add(s.TimestampMs);
                var ratio = med > 0.1 ? rtt / med : 1.0;

                AnomalyKind kind;
                string title, detail;

                if (s.GatewayRttMs is { } gwRtt && gwSpikeThresh is { } gwT)
                {
                    if (gwRtt >= gwT)
                    {
                        if (s.MeshNodeRttMs is { } nodeRtt && nodeSpikeThresh is { } nodeT)
                        {
                            if (nodeRtt >= nodeT)
                            {
                                clientWifiSpikes++;
                                kind = AnomalyKind.ClientWifiSpike;
                                title = $"Client Wi-Fi spike: {rtt:F1} ms";
                                detail = $"Mesh node ({nodeRtt:F1} ms) & router ({gwRtt:F1} ms) both spiked — issue is between this device and the mesh node.";
                            }
                            else
                            {
                                meshBackhaulSpikes++;
                                kind = AnomalyKind.MeshBackhaulSpike;
                                title = $"Mesh backhaul spike: {rtt:F1} ms";
                                detail = $"Mesh node stayed steady ({nodeRtt:F1} ms) while main router spiked to {gwRtt:F1} ms — wireless mesh backhaul bottleneck.";
                            }
                        }
                        else
                        {
                            localMeshSpikes++;
                            kind = AnomalyKind.MeshWifiSpike;
                            title = $"Mesh/Wi-Fi spike: {rtt:F1} ms";
                            detail = $"Router also spiked to {gwRtt:F1} ms ({ratio:F1}× median) — local Wi-Fi or mesh backhaul contention.";
                        }
                    }
                    else
                    {
                        ispWanSpikes++;
                        kind = AnomalyKind.IspWanSpike;
                        title = $"ISP/WAN spike: {rtt:F1} ms";
                        detail = $"Router stayed steady at {gwRtt:F1} ms while external target spiked ({ratio:F1}× median) — upstream ISP jitter.";
                    }
                }
                else
                {
                    unattributedSpikes++;
                    kind = AnomalyKind.LatencySpike;
                    title = $"Latency spike: {rtt:F1} ms";
                    detail = $"{ratio:F1}× above median ({med:F1} ms)";
                }

                anomalies.Add(new(
                    s.Seq, s.TimestampMs, kind,
                    rtt >= thresh * 2.0 ? AnomalySeverity.Critical : AnomalySeverity.Warning,
                    title, detail, rtt, s.GatewayRttMs, s.MeshNodeRttMs, s.WifiBssid));
            }
        }

        var periodicity = DetectPeriodicity(spikeTimestamps);

        var gwTotal = (ulong)samples.Count(s => s.GatewayStatus is not null);
        GatewayAnalysis? gateway = null;
        if (gwTotal > 0)
        {
            var gwRecv = (ulong)gwRtts.Count;
            var gwDrop = gwTotal - gwRecv;
            var wanDeltas = samples
                .Where(s => s is { RttMs: not null, GatewayRttMs: not null })
                .Select(s => Math.Max(0.0, s.RttMs!.Value - s.GatewayRttMs!.Value))
                .ToList();
            var backhaulDeltas = samples
                .Where(s => s is { GatewayRttMs: not null, MeshNodeRttMs: not null })
                .Select(s => Math.Max(0.0, s.GatewayRttMs!.Value - s.MeshNodeRttMs!.Value))
                .ToList();

            gateway = new GatewayAnalysis(
                gwTotal, gwRecv, gwDrop,
                Round2((double)gwDrop / gwTotal * 100.0),
                MeanOf(gwRtts),
                P95OfSorted(gwRtts),
                gwRtts.Count > 0 ? Round2(gwRtts[^1]) : null,
                MeanOf(wanDeltas),
                MeanOf(nodeRtts),
                P95OfSorted(nodeRtts),
                MeanOf(backhaulDeltas),
                clientWifiSpikes + meshBackhaulSpikes + localMeshSpikes,
                ispWanSpikes);
        }

        var attribution = BuildAttribution(
            threeHopActive, clientWifiSpikes, meshBackhaulSpikes, localMeshSpikes,
            ispWanSpikes, unattributedSpikes, gateway);

        anomalies.Reverse();
        if (anomalies.Count > 150) anomalies.RemoveRange(150, anomalies.Count - 150);

        return new RunAnalysis(
            anomalies, periodicity, gateway, attribution,
            roamCount, uniqueBssids,
            signalCount > 0 ? minSignal : null,
            signalCount > 0 ? Round2((double)signalSum / signalCount) : null);
    }

    private static FaultAttribution BuildAttribution(
        bool threeHopActive, int clientWifi, int meshBackhaul, int localMesh,
        int ispWan, int unattributed, GatewayAnalysis? gateway)
    {
        var total = clientWifi + meshBackhaul + localMesh + ispWan + unattributed;
        if (total == 0)
        {
            var wanNote = gateway?.PureWanMeanMs is { } w ? $" Pure WAN averages {w:F1} ms." : "";
            return new(threeHopActive, 0, 0, 0, 0, 0, 0, "Healthy",
                $"No significant latency spikes detected across hops.{wanNote}");
        }

        if (gateway is null)
        {
            return new(false, total, clientWifi, meshBackhaul, localMesh, ispWan, unattributed,
                "Enable Multi-Hop",
                $"{total} spike{(total == 1 ? "" : "s")} detected — enable Multi-Hop (Router + optional Mesh Node IP) to pinpoint Wi-Fi vs. Mesh Backhaul vs. ISP.");
        }

        (string Name, int Count)[] buckets =
        [
            ("Client Wi-Fi", clientWifi),
            ("Mesh Backhaul", meshBackhaul),
            ("Local Wi-Fi / Mesh", localMesh),
            ("ISP / WAN", ispWan),
        ];

        var top = buckets.MaxBy(b => b.Count);
        var pct = (int)Math.Round((double)top.Count / total * 100.0);

        var (culprit, verdict) = pct >= 60
            ? (top.Name, top.Name switch
            {
                "Client Wi-Fi" => $"{pct}% of spikes originate on your device-to-mesh-node Wi-Fi link (check client signal, band, or OS background scans).",
                "Mesh Backhaul" => $"{pct}% of spikes originate on the wireless backhaul between your mesh node and main router (try moving the node closer or using wired Ethernet backhaul).",
                "Local Wi-Fi / Mesh" => $"{pct}% of spikes are inside your local Wi-Fi/mesh rather than your ISP — add your Mesh Node IP to isolate client Wi-Fi vs. backhaul.",
                _ => $"{pct}% of spikes are upstream on your ISP / WAN while your local router stays steady.",
            })
            : ("Mixed", "Spikes are split across local Wi-Fi/mesh and upstream ISP hops.");

        return new(threeHopActive, total, clientWifi, meshBackhaul, localMesh, ispWan, unattributed, culprit, verdict);
    }

    private static PeriodicityReport DetectPeriodicity(List<long> timestampsMs)
    {
        if (timestampsMs.Count < 3)
            return new(false, null, timestampsMs.Count, 0.0, "No rhythmic spike pattern detected.");

        List<long> clusters = [];
        foreach (var ts in timestampsMs)
        {
            if (clusters.Count == 0 || ts - clusters[^1] >= 4_000)
                clusters.Add(ts);
        }

        if (clusters.Count < 3)
            return new(false, null, clusters.Count, 0.0, "Too few distinct spike events to assess periodicity.");

        List<double> intervals = [];
        for (var i = 1; i < clusters.Count; i++)
        {
            var dt = (clusters[i] - clusters[i - 1]) / 1000.0;
            if (dt >= 5.0) intervals.Add(dt);
        }

        if (intervals.Count < 2)
            return new(false, null, clusters.Count, 0.0, "Spikes appear irregular rather than periodic.");

        var mean = intervals.Average();
        var variance = intervals.Sum(v => (v - mean) * (v - mean)) / intervals.Count;
        var cv = mean > 0.0 ? Math.Sqrt(variance) / mean : 1.0;

        if (cv <= 0.25 && mean >= 8.0)
        {
            var conf = Math.Clamp((1.0 - cv / 0.25) * 0.6 + 0.4, 0.0, 1.0);
            return new(true, Round2(mean), clusters.Count, Round2(conf),
                $"Periodic spikes detected roughly every {mean:F0}s ({clusters.Count} clusters) — common signature of Linux background Wi-Fi scanning or mesh topology beacons.");
        }

        return new(false, null, clusters.Count, 0.0, "Spikes do not follow a fixed periodic schedule.");
    }

    private static string FormatBssid(string bssid, IReadOnlyDictionary<string, string> aliases) =>
        aliases.TryGetValue(bssid, out var alias) ? alias : bssid;

    private static double? MedianOfSorted(List<double> sorted) =>
        sorted.Count == 0 ? null : sorted[sorted.Count / 2];

    private static double? P95OfSorted(List<double> sorted) =>
        sorted.Count == 0 ? null : Round2(sorted[(int)Math.Round((sorted.Count - 1) * 0.95)]);

    private static double? MeanOf(List<double> values) =>
        values.Count == 0 ? null : Round2(values.Average());

    private static double Round2(double v) => Math.Round(v, 2);
}
