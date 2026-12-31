using System.Diagnostics;
using System.Net.Sockets;
using System.Runtime.CompilerServices;
using System.Text;

namespace PacketSteady.Core;

/// <summary>
/// Streams a ~11-second Idle -> 6s Download Load -> Recovery Bufferbloat test as typed SSE items.
/// </summary>
public static class BufferbloatRunner
{
    public static async IAsyncEnumerable<(string EventType, object Payload)> RunAsync(
        IProbeExecutor prober,
        string targetHost,
        [EnumeratorCancellation] CancellationToken ct = default)
    {
        System.Net.IPAddress ip;
        string? resolveError = null;
        try
        {
            ip = await prober.ResolveAsync(targetHost, ct);
        }
        catch (Exception ex)
        {
            ip = System.Net.IPAddress.Loopback;
            resolveError = ex.Message;
        }

        if (resolveError is not null)
        {
            yield return ("error", new BufferbloatErrorEvent("error", resolveError));
            yield break;
        }

        var timeout = TimeSpan.FromMilliseconds(1500);
        List<BufferbloatPoint> points = [];
        List<double> idleRtts = [];
        List<double> loadedRtts = [];
        ulong seq = 0;

        // 1. IDLE PHASE (3s)
        var idleEnd = Stopwatch.GetTimestamp() + Stopwatch.Frequency * 3;
        while (Stopwatch.GetTimestamp() < idleEnd && !ct.IsCancellationRequested)
        {
            seq++;
            var res = await prober.PingAsync(ip, (ushort)seq, timeout, 32, ct);
            if (res is { Status: SampleStatus.Ok, RttMs: { } rtt }) idleRtts.Add(rtt);

            var pt = new BufferbloatPoint(seq, DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(),
                BufferbloatPhase.Idle, res.RttMs is { } v ? Math.Round(v, 2) : null, 0.0);
            points.Add(pt);
            yield return ("point", new BufferbloatPointEvent("point", pt));
            await Task.Delay(250, ct);
        }

        // 2. LOADED PHASE (6s) — 3 concurrent plain HTTP download streams to Cloudflare speed endpoint
        var counter = new ByteCounter();
        using var loadCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        loadCts.CancelAfter(TimeSpan.FromSeconds(6));
        var loadStart = Stopwatch.GetTimestamp();

        var workers = Enumerable.Range(0, 3)
            .Select(_ => DownloadLoadWorkerAsync(counter, loadCts.Token))
            .ToArray();

        long prevBytes = 0;
        var prevTick = loadStart;
        var loadEnd = loadStart + Stopwatch.Frequency * 6;

        while (Stopwatch.GetTimestamp() < loadEnd && !ct.IsCancellationRequested)
        {
            seq++;
            var res = await prober.PingAsync(ip, (ushort)seq, timeout, 32, ct);
            if (res is { Status: SampleStatus.Ok, RttMs: { } rtt }) loadedRtts.Add(rtt);

            var now = Stopwatch.GetTimestamp();
            var curBytes = Interlocked.Read(ref counter.Bytes);
            var dt = Math.Max(0.05, Stopwatch.GetElapsedTime(prevTick, now).TotalSeconds);
            var instMbps = ((curBytes - prevBytes) * 8.0) / (dt * 1_000_000.0);
            prevBytes = curBytes;
            prevTick = now;

            var pt = new BufferbloatPoint(seq, DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(),
                BufferbloatPhase.Loaded, res.RttMs is { } v ? Math.Round(v, 2) : null, Math.Round(instMbps, 2));
            points.Add(pt);
            yield return ("point", new BufferbloatPointEvent("point", pt));
            await Task.Delay(250, ct);
        }

        await loadCts.CancelAsync();
        try { await Task.WhenAll(workers); } catch { /* expected on cancel */ }

        var totalBytes = Interlocked.Read(ref counter.Bytes);
        var downloadMbps = Math.Round((totalBytes * 8.0) / (6.0 * 1_000_000.0), 2);

        // 3. RECOVERY PHASE (2s)
        var recEnd = Stopwatch.GetTimestamp() + Stopwatch.Frequency * 2;
        while (Stopwatch.GetTimestamp() < recEnd && !ct.IsCancellationRequested)
        {
            seq++;
            var res = await prober.PingAsync(ip, (ushort)seq, timeout, 32, ct);
            var pt = new BufferbloatPoint(seq, DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(),
                BufferbloatPhase.Recovery, res.RttMs is { } v ? Math.Round(v, 2) : null, 0.0);
            points.Add(pt);
            yield return ("point", new BufferbloatPointEvent("point", pt));
            await Task.Delay(250, ct);
        }

        idleRtts.Sort();
        loadedRtts.Sort();

        double? idleP50 = idleRtts.Count > 0 ? Math.Round(StatisticsEngine.Percentile(idleRtts, 50.0), 2) : null;
        double? loadedP50 = loadedRtts.Count > 0 ? Math.Round(StatisticsEngine.Percentile(loadedRtts, 50.0), 2) : null;
        double? loadedP95 = loadedRtts.Count > 0 ? Math.Round(StatisticsEngine.Percentile(loadedRtts, 95.0), 2) : null;
        double? increase = idleP50 is { } i && loadedP50 is { } l ? Math.Round(Math.Max(0.0, l - i), 2) : null;

        var (grade, verdict) = increase switch
        {
            < 5.0 => ("A+", "Minimal bufferbloat — latency stays rock solid even under heavy download load."),
            < 30.0 => ("A", "Low bufferbloat — video calls and gaming remain smooth during active downloads."),
            < 60.0 => ("B", "Moderate bufferbloat — slight latency rise under load; generally fine for calls."),
            < 150.0 => ("C", "Noticeable bufferbloat — heavy downloads may cause lag spikes on real-time apps. Consider enabling QoS/SQM on your router."),
            < 300.0 => ("D", "Heavy bufferbloat — router/mesh queues bloat significantly under load."),
            not null => ("F", "Severe bufferbloat — downloads cause major latency spikes (>300ms)."),
            null => ("—", "Could not measure latency inflation."),
        };

        var result = new BufferbloatResult(
            targetHost, idleP50, loadedP50, loadedP95, increase, downloadMbps, grade, verdict, points);

        yield return ("completed", new BufferbloatCompletedEvent("completed", result));
    }

    private sealed class ByteCounter
    {
        public long Bytes;
    }

    private static async Task DownloadLoadWorkerAsync(ByteCounter counter, CancellationToken ct)
    {
        var reqBytes = Encoding.ASCII.GetBytes(
            "GET /__down?bytes=25000000 HTTP/1.1\r\nHost: speed.cloudflare.com\r\nConnection: close\r\nUser-Agent: PacketSteady/0.1\r\n\r\n");
        var buf = new byte[32 * 1024];

        while (!ct.IsCancellationRequested)
        {
            try
            {
                using var tcp = new TcpClient();
                await tcp.ConnectAsync("speed.cloudflare.com", 80, ct);
                using var stream = tcp.GetStream();
                await stream.WriteAsync(reqBytes, ct);

                while (!ct.IsCancellationRequested)
                {
                    var n = await stream.ReadAsync(buf, ct);
                    if (n == 0) break;
                    Interlocked.Add(ref counter.Bytes, n);
                }
            }
            catch
            {
                if (ct.IsCancellationRequested) break;
                await Task.Delay(200, ct);
            }
        }
    }
}
