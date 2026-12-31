using System.Net.ServerSentEvents;
using System.Runtime.CompilerServices;
using System.Text;
using System.Text.Json;
using Microsoft.AspNetCore.Http.HttpResults;
using PacketSteady.Core;

namespace PacketSteady.Api;

public sealed record AppHostInfo(string? DefaultGateway);
public sealed record HealthResponse(string Status, string Version, ProbeMode ProbeMode, string? DefaultGateway);
public sealed record AliasRequest(string Alias);
public sealed record ClearAllResponse(int DeletedRuns);
public sealed record ErrorResponse(string Error);

public static class ApiEndpoints
{
    public static IEndpointRouteBuilder MapPacketSteadyEndpoints(this IEndpointRouteBuilder app)
    {
        var api = app.MapGroup("/api");

        // --- System ---
        var sys = api.MapGroup("").WithTags("System");

        sys.MapGet("/health", (TestSessionManager mgr, AppHostInfo info) =>
            TypedResults.Ok(new HealthResponse("ok", "0.1.0", mgr.ProbeMode, info.DefaultGateway)))
            .WithSummary("Engine health, active ICMP probe mode, and auto-detected default gateway");

        sys.MapGet("/wifi", async (TestSessionManager mgr, CancellationToken ct) =>
            TypedResults.Ok(await mgr.GetCurrentWifiAsync(ct)))
            .WithSummary("Poll live Wi-Fi radio telemetry (SSID, BSSID, band/channel, RSSI dBm, RX/TX Mbps, node alias)");

        // --- Mesh Nodes ---
        var nodes = api.MapGroup("/nodes").WithTags("Mesh Nodes");

        nodes.MapGet("", (TestSessionManager mgr) => TypedResults.Ok(mgr.ListAliases()))
            .WithSummary("List all saved friendly mesh node names mapped to BSSIDs");

        nodes.MapPut("/{bssid}", (string bssid, AliasRequest body, TestSessionManager mgr) =>
            TypedResults.Ok(mgr.UpsertAlias(bssid, body.Alias)))
            .WithSummary("Assign or update a friendly name for a Wi-Fi AP BSSID");

        nodes.MapDelete("/{bssid}", (string bssid, TestSessionManager mgr) =>
        {
            mgr.DeleteAlias(bssid);
            return TypedResults.NoContent();
        }).WithSummary("Remove a saved friendly name for a Wi-Fi AP BSSID");

        // --- Stability Tests ---
        var tests = api.MapGroup("/tests").WithTags("Stability Tests");

        tests.MapGet("", (int? limit, TestSessionManager mgr) =>
            TypedResults.Ok(mgr.ListRuns(Math.Clamp(limit ?? 50, 1, 200))))
            .WithSummary("List recent stability test runs (newest first), overlaying live stats for active runs");

        tests.MapPost("", async (TestConfig config, TestSessionManager mgr, CancellationToken ct) =>
        {
            var run = await mgr.StartTestAsync(config, ct);
            return TypedResults.Created($"/api/tests/{run.Id}", run);
        }).WithSummary("Start a new network stability test run (supports ICMP/TCP/DNS and 2-hop/3-hop mesh isolation)");

        tests.MapDelete("", async (bool? clearAliases, TestSessionManager mgr) =>
        {
            var deleted = await mgr.ClearAllRunsAsync(clearAliases ?? false);
            return TypedResults.Ok(new ClearAllResponse(deleted));
        }).WithSummary("Stop any active test and permanently delete all saved runs and ping samples");

        tests.MapGet("/{id}", Results<Ok<TestRun>, NotFound<ErrorResponse>> (string id, TestSessionManager mgr) =>
            mgr.GetRun(id) is { } run
                ? TypedResults.Ok(run)
                : TypedResults.NotFound(new ErrorResponse($"Test run '{id}' not found")))
            .WithSummary("Fetch metadata, aggregate stats, and weighted stability rating for a single test run");

        tests.MapPost("/{id}/stop", (string id, TestSessionManager mgr) =>
            TypedResults.Ok(mgr.StopTest(id)))
            .WithSummary("Gracefully stop an active test run early and finalize its summary in SQLite");

        tests.MapDelete("/{id}", async Task<Results<NoContent, NotFound<ErrorResponse>>> (string id, TestSessionManager mgr) =>
            await mgr.DeleteRunAsync(id)
                ? TypedResults.NoContent()
                : TypedResults.NotFound(new ErrorResponse($"Test run '{id}' not found")))
            .WithSummary("Delete a single test run and its cascaded ping samples");

        tests.MapGet("/{id}/samples", (string id, int? maxPoints, TestSessionManager mgr) =>
        {
            if (mgr.GetRun(id) is null)
                throw new CoreException(CoreErrorKind.NotFound, $"Test run '{id}' not found");
            return TypedResults.Ok(mgr.GetSamples(id, maxPoints));
        }).WithSummary("Retrieve recorded ping samples (with optional anomaly-preserving downsampling)");

        tests.MapGet("/{id}/analysis", (string id, TestSessionManager mgr) =>
            TypedResults.Ok(mgr.AnalyzeRun(id)))
            .WithSummary("Analyze a run for anomalies, 2-hop/3-hop fault attribution, roams, and periodicity");

        tests.MapGet("/{id}/stream", (string id, ulong? afterSeq, TestSessionManager mgr, CancellationToken ct) =>
        {
            if (mgr.GetRun(id) is null)
                throw new CoreException(CoreErrorKind.NotFound, $"Test run '{id}' not found");

            return TypedResults.ServerSentEvents(ToSseItems(mgr.SubscribeAsync(id, afterSeq, ct), ct));
        }).WithSummary("Subscribe to live telemetry (`sample` and `finished` events) via Server-Sent Events (SSE)");

        tests.MapGet("/{id}/export", (string id, string? format, TestSessionManager mgr) =>
        {
            var run = mgr.GetRun(id) ?? throw new CoreException(CoreErrorKind.NotFound, $"Test run '{id}' not found");
            var safeHost = new string(run.Config.TargetHost
                .Select(c => char.IsAsciiLetterOrDigit(c) || c is '.' or '-' ? c : '_').ToArray());
            var shortId = run.Id[..Math.Min(8, run.Id.Length)];

            if (string.Equals(format, "json", StringComparison.OrdinalIgnoreCase))
            {
                var payload = new { run, samples = mgr.GetSamples(id, null) };
                var json = JsonSerializer.Serialize(payload, new JsonSerializerOptions(PacketSteadyJson.Options) { WriteIndented = true });
                return Results.File(Encoding.UTF8.GetBytes(json), "application/json; charset=utf-8",
                    $"packetsteady-{safeHost}-{shortId}.json");
            }

            var csv = mgr.ExportCsv(id);
            return Results.File(Encoding.UTF8.GetBytes(csv), "text/csv; charset=utf-8",
                $"packetsteady-{safeHost}-{shortId}.csv");
        }).WithSummary("Download raw test run telemetry as CSV or JSON");

        // --- Diagnostics ---
        var diag = api.MapGroup("").WithTags("Diagnostics");

        diag.MapGet("/compare", (string a, string b, TestSessionManager mgr) =>
            TypedResults.Ok(mgr.CompareRuns(a, b)))
            .WithSummary("Compare two saved stability test runs side-by-side with latency, jitter, and rating deltas");

        diag.MapGet("/bufferbloat/stream", (string? target, TestSessionManager mgr, CancellationToken ct) =>
        {
            var cleanTarget = string.IsNullOrWhiteSpace(target) ? "1.1.1.1" : target.Trim();
            return TypedResults.ServerSentEvents(ToSseItems(mgr.StreamBufferbloatAsync(cleanTarget, ct), ct));
        }).WithSummary("Stream a ~11s Bufferbloat (Idle -> Download Load -> Recovery) test over SSE");

        return app;
    }

    private static async IAsyncEnumerable<SseItem<string>> ToSseItems(
        IAsyncEnumerable<(string EventType, object Payload)> source,
        [EnumeratorCancellation] CancellationToken ct)
    {
        await foreach (var (eventType, payload) in source.WithCancellation(ct))
        {
            var json = JsonSerializer.Serialize(payload, PacketSteadyJson.Options);
            yield return new SseItem<string>(json, eventType: eventType);
        }
    }
}
