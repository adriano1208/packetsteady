# PacketSteady — Architecture & Implementation Plan (Finalized)

> **Deep network stability, jitter, and latency auditing** — built with a **100% Rust** modular backend + **Svelte 5** live dashboard today, ready to drop straight into a **Tauri v2** native desktop app tomorrow with zero engine rewrite.

---

## 1. Locked-In Decisions

| Area | Decision | Why |
|---|---|---|
| **Backend** | **100% Rust** (`packetsteady-core` + `packetsteady-api` Cargo workspace, **Axum** + **Tokio**) | Pure modular core crate, sub-ms async timing, tiny binary, and a direct 0%-rewrite path into **Tauri v2** (Rust + Svelte) for a future native desktop app. |
| **Database** | **Bundled SQLite** from Phase 1 (`rusqlite` `bundled` + WAL mode behind a `TestStore` trait) | Zero external DB server, embedded in the single binary, gives instant run history, browser-refresh recovery during active tests, downsampling for long runs, and CSV/JSON export. |
| **Charts** | **Apache ECharts** (tree-shaken `echarts/core`) | Canvas rendering, dark-theme polish, interactive zoom/pan slider (`dataZoom`), shaded $\pm 1\sigma$ stability bands, vertical drop markers, and latency distribution histogram. |
| **Frontend** | **Vite + Svelte 5 (Runes, SPA) + TypeScript + Tailwind CSS v4 + `lucide-svelte`** | Lean static build served by Axum in prod (no Node runtime needed), `tabular-nums` for rock-steady live readouts, and a single transport module for easy Tauri IPC swap later. |
| **v1 Scope** | **Single target per run in v1** (with multi-target-ready core model) | Cleanest UI and focused charts first, while structuring `targets` / `samples` cleanly so simultaneous Router + ISP comparison is an additive feature later. |

---

## 2. System Architecture & Modularity

```text
┌─────────────────────────────────────────────────────────────────────────┐
│  TODAY:   Web UI (Vite + Svelte 5 SPA + Tailwind v4 + Apache ECharts)  │
│  TOMORROW: Tauri v2 Desktop App (same Svelte 5 bundle + direct Rust)   │
└────────────────────────────────────┬────────────────────────────────────┘
                                     │ Single Transport Module (api/client.ts)
                                     │ REST + SSE over HTTP today;
                                     │ Tauri invoke/events tomorrow
                                     ▼
┌─────────────────────────────────────────────────────────────────────────┐
│  packetsteady-api  (Thin Axum HTTP + SSE Host)                          │
│  - REST routes for starting/stopping/listing/exporting runs             │
│  - SSE stream (/api/tests/:id/stream) via tokio::sync::broadcast        │
│  - Serves built Svelte 5 static assets in production                    │
└────────────────────────────────────┬────────────────────────────────────┘
                                     │ Direct Rust Crate Dependency
                                     ▼
┌─────────────────────────────────────────────────────────────────────────┐
│  packetsteady-core  (100% UI-agnostic & HTTP-agnostic Rust Crate)       │
│  - probe:   ProbeExecutor trait (Native ICMP via surge-ping +           │
│             /usr/bin/ping fallback for restricted Linux kernels)        │
│  - stats:   StatisticsEngine (Welford online mean/std-dev, RFC 3550     │
│             jitter, min/max, packet loss %, drop streaks, P50/P95/P99)  │
│  - runner:  TestSessionManager (tokio interval loop, cancellation,      │
│             live broadcast channel, non-blocking persistence queue)     │
│  - storage: TestStore trait + SqliteTestStore (WAL mode, downsampling)  │
└─────────────────────────────────────────────────────────────────────────┘
```

### Why this keeps future desktop migration trivial
1. `packetsteady-core` has **zero** Axum/HTTP dependencies. A future `packetsteady-desktop` Tauri crate simply adds `packetsteady-core` to its `Cargo.toml` and calls the exact same `TestSessionManager` and `SqliteTestStore` methods in-process.
2. The Svelte 5 frontend has **zero** direct `fetch`/`EventSource` calls inside components — everything goes through `src/lib/api/client.ts`, so swapping HTTP/SSE for Tauri `invoke`/events is localized to one file.

---

## 3. Rust Backend Design & Crates

### Workspace Crates
- **`crates/packetsteady-core`**
  - `tokio` — async runtime (`time::interval`, `sync::broadcast`, `sync::mpsc`, `CancellationToken` via `tokio-util`)
  - `serde` / `serde_json` — clean serialization of models & metrics
  - `rusqlite` (`features = ["bundled"]`) — embedded SQLite with zero system library dependency, configured in `WAL` mode with `synchronous = NORMAL`
  - `surge-ping` — native async ICMP ping using unprivileged sockets where supported, wrapped behind a `ProbeExecutor` trait with an automatic fallback to `/usr/bin/ping` if Linux socket permissions block ICMP
  - `uuid` + `chrono` — test run IDs & UTC timestamps
  - `thiserror` — clean domain error types
- **`crates/packetsteady-api`**
  - `axum` — lightweight async web framework + built-in `axum::response::sse::Sse`
  - `tower-http` — CORS (for Vite dev server) + static file serving (`ServeDir`) for production builds
  - `tracing` + `tracing-subscriber` — structured logs

### Core Data Model & SQLite Schema (Multi-Target Ready)
Even though v1 runs one target per test in the UI, keeping a clean normalized schema ensures zero migrations later when adding dual-target runs:

```sql
-- Test runs (metadata + final/latest summary snapshot)
CREATE TABLE IF NOT EXISTS test_runs (
    id                 TEXT PRIMARY KEY,
    target_host        TEXT NOT NULL,
    resolved_ip        TEXT,
    duration_secs      INTEGER,          -- NULL = continuous until stopped
    interval_ms        INTEGER NOT NULL,
    timeout_ms         INTEGER NOT NULL,
    packet_size_bytes  INTEGER NOT NULL,
    status             TEXT NOT NULL,    -- 'running' | 'completed' | 'stopped' | 'failed'
    started_at_ms      INTEGER NOT NULL,
    ended_at_ms        INTEGER,
    sent_count         INTEGER NOT NULL DEFAULT 0,
    received_count     INTEGER NOT NULL DEFAULT 0,
    dropped_count      INTEGER NOT NULL DEFAULT 0,
    min_rtt_ms         REAL,
    max_rtt_ms         REAL,
    mean_rtt_ms        REAL,
    std_dev_ms         REAL,
    jitter_ms          REAL,
    p50_rtt_ms         REAL,
    p95_rtt_ms         REAL,
    p99_rtt_ms         REAL,
    max_drop_streak    INTEGER NOT NULL DEFAULT 0
);

-- Individual ping samples
CREATE TABLE IF NOT EXISTS ping_samples (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    run_id        TEXT NOT NULL REFERENCES test_runs(id) ON DELETE CASCADE,
    seq           INTEGER NOT NULL,
    timestamp_ms  INTEGER NOT NULL,
    rtt_ms        REAL,               -- NULL when dropped/timed out
    status        TEXT NOT NULL,      -- 'ok' | 'timeout' | 'unreachable' | 'error'
    ttl           INTEGER
);

CREATE INDEX IF NOT EXISTS idx_samples_run_seq ON ping_samples(run_id, seq);
```

> **Hot-path performance guarantee:** Live samples are pushed immediately over an in-memory `tokio::sync::broadcast` channel to connected SSE clients *and* queued to a background SQLite writer task (batching commits) so disk I/O never adds latency jitter to the ping loop.

---

## 4. Metrics Calculated Live (`StatisticsEngine`)

Updated incrementally on every sample in `packetsteady-core`:
- **Current RTT (ms)** — latest successful ping
- **Min / Max / Mean RTT (ms)**
- **Standard Deviation ($\sigma$, ms)** — computed in $O(1)$ per sample via **Welford's online algorithm** (numerically stable, zero drift)
- **Jitter (ms)** — RFC 3550 smoothed jitter + mean absolute consecutive RTT delta
- **Packet Loss** — `dropped / sent`, **Packet Loss %**, and **Max Consecutive Drop Streak**
- **Percentiles (`P50`, `P95`, `P99`)** — tail latency visibility
- **Stability Grade** — derived status badge (`Steady`, `Minor Jitter`, `Unstable`, `Degraded`)

---

## 5. REST + SSE API Contract

| Method & Route | Description |
|---|---|
| `GET /api/health` | Backend health + active probe mode (`native-icmp` vs `system-ping`) |
| `POST /api/tests` | Start a new stability test (`targetHost`, `durationSecs`, `intervalMs`, `timeoutMs`, `packetSizeBytes`) |
| `POST /api/tests/:id/stop` | Stop an active test early and finalize summary |
| `GET /api/tests` | List active and historical runs (newest first) |
| `GET /api/tests/:id` | Get run config + latest aggregate summary |
| `GET /api/tests/:id/samples?maxPoints=` | Load samples (supports bucketed min/avg/max/loss downsampling for multi-hour runs) |
| `GET /api/tests/:id/stream` | **SSE stream:** emits `sample` (new `PingSample` + updated `StabilitySummary`) and `done` events |
| `GET /api/tests/:id/export?format=csv\|json` | Download full raw run data |
| `DELETE /api/tests/:id` | Delete a historical run and its samples |

---

## 6. Frontend Design (Svelte 5 + Tailwind v4 + Apache ECharts)

### Aesthetic Direction
Inspired by the **PacketSteady (Power User)** dark diagnostic aesthetic:
- Deep navy/slate canvas (`#0B1221`), elevated card surfaces (`#111A2E`), crisp borders (`#1E2D4A`).
- Color-coded telemetry: **Cyan/Teal** for live RTT, **Amber** for jitter/spikes & $\pm 1\sigma$ variance cues, **Coral/Red** for dropped packets, **Emerald** for steady state.
- `tabular-nums` monospace typography for all live numbers so metrics never shift horizontally as values stream in.

### Core UI Sections
1. **Top Control Bar:** Target host input + quick presets (`1.1.1.1`, `8.8.8.8`, `9.9.9.9`, Local Gateway auto-detect/editable), configurable run time presets (`30s`, `1m`, `5m`, `15m`, `1h`, custom, or `Continuous`), interval selector (`250ms`, `500ms`, `1000ms`, `2000ms`), and primary Start / Stop button + progress bar.
2. **KPI Metric Strip:** Live Ping, Avg, Min / Max, Std Dev ($\sigma$), Jitter, Packet Loss % (`dropped / sent` + max drop streak), and Stability Badge.
3. **Primary Live Stability Chart (Apache ECharts):**
   - Real-time RTT line updated smoothly via SSE
   - Toggleable **Rolling Mean** line + **$\pm 1\sigma$ shaded stability band**
   - Unmissable **vertical red drop markers** directly on the timeline when packets are lost
   - Interactive `dataZoom` slider + mouse-wheel zoom + hover crosshair tooltip
4. **Secondary Diagnostic Panels:**
   - **Latency Distribution Histogram (ECharts):** Bucketed RTT spread to spot bimodal or spiky behavior
   - **Run History Sidebar / Drawer:** Click any saved SQLite run to inspect its charts, compare stats, export CSV/JSON, or delete. Re-attaches automatically if you refresh mid-test!

---

## 7. Repository Structure

```text
/home/adriano/Code/packetsteady/
├── PLAN.md
├── Cargo.toml                          # Rust workspace manifest
├── crates/
│   ├── packetsteady-core/
│   │   ├── Cargo.toml
│   │   └── src/
│   │       ├── lib.rs
│   │       ├── models.rs               # TestConfig, TestRun, PingSample, StabilitySummary
│   │       ├── stats.rs                # Welford std-dev, jitter, percentiles, drop streaks + unit tests
│   │       ├── probe.rs                # ProbeExecutor trait, native ICMP + system ping fallback
│   │       ├── storage.rs              # TestStore trait + SqliteTestStore (WAL, downsampling)
│   │       └── runner.rs               # TestSessionManager (lifecycle, broadcast, persistence)
│   └── packetsteady-api/
│       ├── Cargo.toml
│       └── src/
│           ├── main.rs                 # Server bootstrap, SQLite path, Axum router
│           └── routes.rs               # REST + SSE + CSV/JSON export handlers
└── frontend/                           # Vite + Svelte 5 + TypeScript + Tailwind v4
    ├── package.json
    ├── vite.config.ts                  # Proxies /api -> http://127.0.0.1:3001 (SSE-safe)
    └── src/
        ├── app.css                     # Tailwind v4 + dark theme tokens
        ├── App.svelte
        └── lib/
            ├── api/client.ts           # Typed REST + EventSource SSE transport
            ├── state/session.svelte.ts # Svelte 5 rune state (active run, samples, history)
            └── components/
                ├── ControlBar.svelte
                ├── KpiStrip.svelte
                ├── StabilityChart.svelte
                ├── HistogramChart.svelte
                └── RunHistory.svelte
```

---

## 8. Execution Plan

1. **Environment Check:** Verify `cargo` / `rustc` and `node` / `npm` (or `pnpm`) on this machine, and check Linux ICMP socket support (`ping_group_range` / `/usr/bin/ping`).
2. **Step 1 — `packetsteady-core`:** Build models, Welford/jitter/percentile `StatisticsEngine` with unit tests, `ProbeExecutor` (ICMP + fallback), `SqliteTestStore` (WAL + schema + downsampling), and `TestSessionManager`.
3. **Step 2 — `packetsteady-api`:** Build the thin Axum server exposing REST + SSE streaming + CSV/JSON export + static asset serving, and verify with `cargo test` and a live ping test.
4. **Step 3 — Svelte 5 Frontend:** Scaffold Vite + Svelte 5 + Tailwind v4 + tree-shaken Apache ECharts + `lucide-svelte`, wire the typed transport + SSE rune store, and build the PacketSteady dark dashboard UI.
5. **Step 4 — End-to-End Verification:** Run live stability tests against real targets, verify live chart rendering, dropped-packet visualization, browser refresh recovery, SQLite history reload, and CSV/JSON export.
