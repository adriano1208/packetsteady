# PacketSteady

Deep network stability, 3-hop mesh backhaul isolation, Wi-Fi roaming telemetry, and latency auditing — with an isolated backend contract (`OpenAPI 3.1 + Scalar`) powering a **Svelte 5 + Tailwind v4 + Apache ECharts** live dashboard.

## Repository Layout

- `backend-rust/` — Rust Cargo workspace:
  - `crates/packetsteady-core` — Pure UI- and HTTP-agnostic engine (ICMP/TCP/DNS probing, 3-hop concurrent Mesh Node + Router + Internet isolation, Linux Wi-Fi radio/roaming tracker, Welford/RFC-3550 stats & 60-ping blended stability rating, anomaly/periodicity detector, bufferbloat load engine, WAL-mode SQLite store)
  - `crates/packetsteady-api` — Thin Axum REST + SSE host, OpenAPI 3.1 + Scalar docs (`/docs`), and static frontend server
- `backend-csharp/` — .NET 11 (`net11.0`) solution (`PacketSteady.slnx`) with 1:1 API, SSE, OpenAPI/Scalar, and SQLite parity:
  - `src/PacketSteady.Core` — Pure ASP.NET-free class library (`SOCK_DGRAM` native Linux ICMP + TCP/DNS probing, 3-hop isolation, Wi-Fi telemetry, stats/scoring, anomaly/periodicity, bufferbloat, shared WAL SQLite store)
  - `src/PacketSteady.Api` — Minimal API host (`TypedResults.ServerSentEvents`, OpenAPI + Scalar at `/docs`, static Svelte SPA hosting)
  - `tests/PacketSteady.Core.Tests` — xUnit test suite mirroring the Rust core tests
- `desktop-tauri/` — Native **Tauri v2** desktop host (`packetsteady-desktop`) embedding `packetsteady-core` directly in-process via typed IPC `invoke()` + `Channel<T>` streaming and native OS Save dialogs (zero open ports)
- `web-svelte/` — Vite + Svelte 5 (Runes) + Tailwind CSS v4 + Apache ECharts dashboard (`System / Light / Dark` theme) — auto-switches between HTTP/SSE web mode (Rust or C#) and Tauri v2 IPC desktop mode with zero UI changes
- `data/` — Shared local SQLite database (`packetsteady.db`) read/written interchangeably by both backends

## Quick Start

### Native Desktop App (Tauri v2 — Linux `.deb` / `.AppImage`)

```bash
# Development mode (hot-reloading Svelte 5 + native Tauri window, sharing ../data/packetsteady.db)
cd /home/adriano/Code/packetsteady/web-svelte
corepack pnpm desktop:dev

# Production bundle (.deb & .AppImage under desktop-tauri/target/release/bundle/)
cd /home/adriano/Code/packetsteady/web-svelte
corepack pnpm desktop:build
```

### Production Single-Port Mode (API + built Svelte UI on `:3001`)

```bash
# 1. Build the Svelte 5 static bundle (one-time or after UI edits)
cd /home/adriano/Code/packetsteady/web-svelte
corepack pnpm build
```

Run **either** backend (both serve the exact same UI, API, Scalar docs, and shared SQLite database on `http://127.0.0.1:3001`):

```bash
# Option A: Rust backend
cd /home/adriano/Code/packetsteady/backend-rust
cargo run --release -p packetsteady-api

# Option B: C# / .NET 11 backend
cd /home/adriano/Code/packetsteady/backend-csharp
dotnet run -c Release --project src/PacketSteady.Api
```

- Dashboard: **http://127.0.0.1:3001**
- Interactive Scalar API Docs: **http://127.0.0.1:3001/docs**
- OpenAPI JSON Spec: **http://127.0.0.1:3001/api-docs/openapi.json**

### Development Mode (Hot Module Reloading)

Terminal 1 (start either backend on `:3001`):
```bash
# Rust:
cd /home/adriano/Code/packetsteady/backend-rust && cargo run -p packetsteady-api

# OR C# / .NET 11:
cd /home/adriano/Code/packetsteady/backend-csharp && dotnet run --project src/PacketSteady.Api
```

Terminal 2 (Vite Svelte 5 dev server on `:5173`, proxying `/api` to `:3001`):
```bash
cd /home/adriano/Code/packetsteady/web-svelte
corepack pnpm dev
```

## Configuration (Environment Variables)

- `PACKETSTEADY_PORT` — Server port (default: `3001`)
- `PACKETSTEADY_DB` — SQLite database file path (auto-resolves to `../data/packetsteady.db`)
- `PACKETSTEADY_STATIC_DIR` — Path to built Svelte bundle (auto-resolves to `../web-svelte/dist`)

## Running Tests

```bash
# Rust backend tests
cd /home/adriano/Code/packetsteady/backend-rust && cargo test --workspace

# C# / .NET 11 backend tests
cd /home/adriano/Code/packetsteady/backend-csharp && dotnet test PacketSteady.slnx

# Frontend Svelte 5 / TypeScript diagnostics
cd /home/adriano/Code/packetsteady/web-svelte && corepack pnpm check
```
