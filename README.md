# PacketSteady

Deep network stability, jitter, and latency auditing — built with an isolated **100% Rust** core engine (`packetsteady-core`), a thin **Axum** REST + SSE server (`packetsteady-api`), embedded **SQLite** persistence, and a **Svelte 5 + Tailwind v4 + Apache ECharts** real-time dashboard.

## Architecture

- `crates/packetsteady-core` — Pure, UI- and HTTP-agnostic Rust engine:
  - Hybrid ICMP prober (`surge-ping` native unprivileged ICMP sockets with automatic `/usr/bin/ping` fallback + default gateway detection)
  - Online `StatisticsEngine` (Welford mean/std-dev, RFC 3550 jitter, P50/P95/P99 percentiles, packet loss & drop streaks)
  - Bundled SQLite store (`rusqlite` WAL mode) with anomaly-preserving downsampling
  - `TestSessionManager` ready to drop into a future **Tauri v2** desktop app with zero rewrite
- `crates/packetsteady-api` — Thin Axum HTTP + SSE host + static Svelte bundle server
- `frontend/` — Vite + Svelte 5 (Runes) + Tailwind CSS v4 + tree-shaken Apache ECharts

## Quick Start

### Production Single-Port Mode (Rust serves API + built Svelte UI)

```bash
# 1. Build the Svelte 5 static bundle (one-time or after UI edits)
cd /home/adriano/Code/packetsteady/frontend
corepack pnpm build

# 2. Run the Rust server (serves both API and UI on http://127.0.0.1:3001)
cd /home/adriano/Code/packetsteady
cargo run --release -p packetsteady-api
```

Open **http://127.0.0.1:3001** in your browser.
Interactive Scalar API docs are available at **http://127.0.0.1:3001/docs** (OpenAPI 3.1 JSON at `/api-docs/openapi.json`).

### Development Mode (Hot Module Reloading)

Terminal 1 (Rust backend on `:3001`):
```bash
cd /home/adriano/Code/packetsteady
cargo run -p packetsteady-api
```

Terminal 2 (Vite Svelte 5 dev server on `:5173`, proxying `/api` to `:3001`):
```bash
cd /home/adriano/Code/packetsteady/frontend
corepack pnpm dev
```

## Configuration (Environment Variables)

- `PACKETSTEADY_PORT` — Server port (default: `3001`)
- `PACKETSTEADY_DB` — SQLite database file path (default: `data/packetsteady.db`)
- `PACKETSTEADY_STATIC_DIR` — Path to built Svelte bundle (default: `frontend/dist`)

## Running Tests

```bash
# Backend unit & integration tests
cargo test --workspace

# Frontend Svelte 5 / TypeScript diagnostics
cd frontend && corepack pnpm check
```
