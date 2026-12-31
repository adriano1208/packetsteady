using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization;
using Microsoft.Extensions.FileProviders;
using PacketSteady.Api;
using PacketSteady.Core;
using Scalar.AspNetCore;

// Ensure decimal formatting (e.g. "12.4 ms", "0.25%", CSV) never uses locale commas
CultureInfo.DefaultThreadCurrentCulture = CultureInfo.InvariantCulture;
CultureInfo.DefaultThreadCurrentUICulture = CultureInfo.InvariantCulture;

var builder = WebApplication.CreateBuilder(args);

var port = int.TryParse(Environment.GetEnvironmentVariable("PACKETSTEADY_PORT"), out var envPort)
    ? envPort
    : 3001;
builder.WebHost.UseUrls($"http://127.0.0.1:{port}");

var dbPath = ResolveDbPath();
var staticDir = ResolveStaticDir();
var defaultGateway = NativeProbeExecutor.DetectDefaultGateway();

// Shared camelCase + kebab-case enum JSON contract matching Rust 1:1 (nulls preserved as null)
builder.Services.ConfigureHttpJsonOptions(o =>
{
    o.SerializerOptions.PropertyNamingPolicy = JsonNamingPolicy.CamelCase;
    o.SerializerOptions.Converters.Add(new JsonStringEnumConverter(JsonNamingPolicy.KebabCaseLower));
});

builder.Services.AddCors(o => o.AddDefaultPolicy(p => p.AllowAnyOrigin().AllowAnyMethod().AllowAnyHeader()));

builder.Services.AddOpenApi("v1", options =>
{
    options.AddDocumentTransformer((doc, _, _) =>
    {
        doc.Info.Title = "PacketSteady API (.NET 11)";
        doc.Info.Version = "0.1.0";
        doc.Info.Description =
            "Real-time network stability, 3-hop mesh backhaul isolation, Wi-Fi roaming telemetry, and bufferbloat auditing API.";
        return Task.CompletedTask;
    });
});

// Core engine singletons (zero ASP.NET coupling inside PacketSteady.Core)
builder.Services.AddSingleton<ITestStore>(_ => SqliteTestStore.Open(dbPath));
builder.Services.AddSingleton<IProbeExecutor, NativeProbeExecutor>();
builder.Services.AddSingleton<TestSessionManager>();
builder.Services.AddSingleton(new AppHostInfo(defaultGateway));

var app = builder.Build();

app.UseCors();

// Map CoreException & invalid JSON payloads cleanly to JSON error responses without endpoint boilerplate
app.Use(async (ctx, next) =>
{
    try
    {
        await next(ctx);
    }
    catch (CoreException ex)
    {
        ctx.Response.StatusCode = ex.Kind switch
        {
            CoreErrorKind.InvalidConfig or CoreErrorKind.DnsResolution => StatusCodes.Status400BadRequest,
            CoreErrorKind.NotFound => StatusCodes.Status404NotFound,
            CoreErrorKind.Conflict => StatusCodes.Status409Conflict,
            _ => StatusCodes.Status500InternalServerError,
        };
        await ctx.Response.WriteAsJsonAsync(new ErrorResponse(ex.Message), PacketSteadyJson.Options);
    }
    catch (BadHttpRequestException ex)
    {
        ctx.Response.StatusCode = StatusCodes.Status400BadRequest;
        await ctx.Response.WriteAsJsonAsync(new ErrorResponse(ex.Message), PacketSteadyJson.Options);
    }
    catch (JsonException ex)
    {
        ctx.Response.StatusCode = StatusCodes.Status400BadRequest;
        await ctx.Response.WriteAsJsonAsync(new ErrorResponse($"Invalid JSON payload: {ex.Message}"), PacketSteadyJson.Options);
    }
});

// OpenAPI 3.1 JSON + Scalar Interactive Docs (exact same URLs as Rust backend)
app.MapOpenApi("/api-docs/openapi.json");
app.MapScalarApiReference("/docs", options =>
{
    options
        .WithTitle("PacketSteady API (.NET 11)")
        .WithOpenApiRoutePattern("/api-docs/openapi.json");
});

app.MapPacketSteadyEndpoints();

// Serve built Svelte 5 SPA bundle if present
if (staticDir is not null)
{
    var fileProvider = new PhysicalFileProvider(staticDir);
    app.UseDefaultFiles(new DefaultFilesOptions { FileProvider = fileProvider });
    app.UseStaticFiles(new StaticFileOptions { FileProvider = fileProvider });
    app.MapFallback(async ctx =>
    {
        if (ctx.Request.Path.StartsWithSegments("/api") || ctx.Request.Path.StartsWithSegments("/docs"))
        {
            ctx.Response.StatusCode = StatusCodes.Status404NotFound;
            return;
        }
        ctx.Response.ContentType = "text/html; charset=utf-8";
        await ctx.Response.SendFileAsync(Path.Combine(staticDir, "index.html"));
    });
    app.Logger.LogInformation("Serving Svelte 5 production bundle from {StaticDir}", staticDir);
}

app.Logger.LogInformation(
    "PacketSteady (.NET 11) ready | db={Db} | gateway={Gateway} | http://127.0.0.1:{Port} | docs=/docs",
    dbPath, defaultGateway ?? "none", port);

app.Run();

static string ResolveDbPath()
{
    if (Environment.GetEnvironmentVariable("PACKETSTEADY_DB") is { Length: > 0 } envDb)
        return envDb;

    var repoRoot = FindRepoRoot();
    return Path.Combine(repoRoot, "data", "packetsteady.db");
}

static string? ResolveStaticDir()
{
    if (Environment.GetEnvironmentVariable("PACKETSTEADY_STATIC_DIR") is { Length: > 0 } envDir)
        return File.Exists(Path.Combine(envDir, "index.html")) ? Path.GetFullPath(envDir) : null;

    var dist = Path.Combine(FindRepoRoot(), "web-svelte", "dist");
    return File.Exists(Path.Combine(dist, "index.html")) ? dist : null;
}

static string FindRepoRoot()
{
    var dir = new DirectoryInfo(Directory.GetCurrentDirectory());
    for (var i = 0; i < 5 && dir is not null; i++)
    {
        if (Directory.Exists(Path.Combine(dir.FullName, "web-svelte")))
            return dir.FullName;
        dir = dir.Parent;
    }
    return Directory.GetCurrentDirectory();
}
