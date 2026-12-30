# PacketSteady

Deep network stability, 3-hop mesh backhaul isolation, Wi-Fi roaming telemetry, and latency auditing — with an isolated backend contract (`OpenAPI 3.1 + Scalar`) powering a **Svelte 5 + Tailwind v4 + Apache ECharts** live dashboard.

## Repository Layout

- `backend-rust/` — Rust Cargo workspace:
  - `crates/packetsteady-core` — Pure UI- and HTTP-agnostic engine (ICMP/TCP/DNS probing, 3-hop concurrent Mesh Node + Router + Internet isolation, Linux Wi-Fi radio/roaming tracker, Welford/RFC-3550 stats & 60-ping blended stability rating, anomaly/periodicity detector, bufferbloat load engine, WAL-mode SQLite store)
  - `crates/packetsteady-api` — Thin Axum REST + SSE host, OpenAPI 3.1 + Scalar docs (`/docs`), and static frontend server
- `frontend/` — Vite + Svelte 5 (Runes) + Tailwind CSS v4 + Apache ECharts dashboard (`System / Light / Dark` theme)
- `data/` — Shared local SQLite database (`packetsteady.db`)

## Quick Start

### Production Single-Port Mode (Rust serves API + built Svelte UI)

```bash
# 1. Build the Svelte 5 static bundle (one-time or after UI edits)
cd /home/adriano/Code/packetsteady/frontend
corepack pnpm build

# 2. Run the Rust server (serves API, Scalar docs, and UI on http://127.0.0.1:3001)
cd /home/adriano/Code/packetsteady/backend-rust
cargo run --release -p packetsteady-api
```

- Dashboard: **http://127.0.0.1:3001**
- Interactive Scalar API Docs: **http://127.0.0.1:3001/docs**
- OpenAPI 3.1 JSON Spec: **http://127.0.0.1:3001/api-docs/openapi.json**

### Development Mode (Hot Module Reloading)

Terminal 1 (Rust backend on `:3001`):
```bash
cd /home/adriano/Code/packetsteady/backend-rust
cargo run -p packetsteady-api
```

Terminal 2 (Vite Svelte 5 dev server on `:5173`, proxying `/api` to `:3001`):
```bash
cd /home/adriano/Code/packetsteady/frontend
corepack pnpm dev
```

## Configuration (Environment Variables)

- `PACKETSTEADY_PORT` — Server port (default: `3001`)
- `PACKETSTEADY_DB` — SQLite database file path (auto-resolves to `../data/packetsteady.db` when run inside `backend-rust/`)
- `PACKETSTEADY_STATIC_DIR` — Path to built Svelte bundle (auto-resolves to `../frontend/dist` when run inside `backend-rust/`)

## Running Tests

```bash
# Rust backend tests
cd /home/adriano/Code/packetsteady/backend-rust && cargo test --workspace

# Frontend Svelte 5 / TypeScript diagnostics
cd /home/adriano/Code/packetsteady/frontend && corepack pnpm check
```
