# PacketSteady Flutter Frontend (Linux, Android, + Windows/macOS/iOS ready)

Native Flutter dashboard with feature parity against `web-svelte` + `desktop-tauri`, powered directly by your existing Rust `packetsteady-core` engine via a zero-port C-ABI FFI bridge (`backend-rust/crates/packetsteady-ffi`), **plus** a runtime-switchable HTTP + SSE mode for talking to `packetsteady-api` (Rust or C#).

## Features Included (1:1 Parity)

- **Dual Backend Engine Modes (switchable live via header status pill):**
  - **Embedded Rust Core (`dart:ffi` + `NativeCallable.listener`):** Embeds `packetsteady-core` directly in-process with WAL SQLite, zero open ports, and zero UI isolate blocking.
  - **Remote HTTP + SSE Mode:** Connects to `backend-rust` or `backend-csharp` on `:3001` (great for LAN monitoring or trying Android UI before cross-compiling NDK libs).
- **Adaptive Desktop & Mobile Layout:**
  - Wide desktop (`>= 1120px`): 12-column Bento cockpit matching `web-svelte`.
  - Mobile (`< 720px`): Bottom navigation tabs (`Live` / `Diagnostics` / `History`) with `wakelock_plus` screen-awake during active runs.
- **Full Custom-Painted Interactive Charts (60/120fps, zero license restrictions):**
  - **Live Stability Timeline:** Dual Y-axis (`ms` + `dBm`), shaded ±1σ band, rolling mean, 3-hop series (Primary, Mesh Node, Router, Pure WAN), Wi-Fi Signal dBm, vertical drop lines + diamond markers, labeled Wi-Fi roam lines, hover/touch crosshair tooltip, mouse-wheel zoom, and interactive `dataZoom` range slider with sparkline preview.
  - **Latency Distribution Histogram:** Dynamic binning, tail color gradient, Median/P95/P99 pills, interactive hover/tap tooltip.
  - **Bufferbloat (~11s Idle → Load → Recovery) Modal:** Live 3-phase chart, grade badge, inflation & download rate readouts.
  - **A/B Run Comparison Modal:** 6 improvement delta cards + sequence-aligned overlaid RTT chart.
- **Full History & Diagnostics:**
  - Stability Rating circular gauge, trend sparkline, weighted factor breakdown, Calls/Gaming/Stream readiness.
  - 1-Glance Fault Attribution & Hop Isolation bar + Anomaly & Periodicity Event Log.
  - Live Wi-Fi Mesh Radio Strip with inline BSSID alias editing (Linux `iw` natively, Android `WifiManager` via `MainActivity.kt` MethodChannel).
  - Native Export: OS Save dialog on Desktop (`file_picker`), OS Share sheet on Android/iOS (`share_plus`).
  - 3-Way Theme Toggle (`System` / `Light` / `Dark`) persisted locally.

## Quick Start (Once Flutter SDK Is Installed)

### 1. One-time platform scaffolding & Linux FFI build

```bash
cd /home/adriano/Code/packetsteady/frontend-flutter
./scripts/setup_flutter_platforms.sh
```

This runs `flutter create` for `linux,android,windows,macos,ios` (preserving `lib/` and `pubspec.yaml`), installs the native Android `MainActivity.kt` Wi-Fi/Gateway MethodChannel bridge, adds Android permissions to `AndroidManifest.xml`, wires `libpacketsteady_ffi.so` into `linux/CMakeLists.txt`, runs `flutter pub get`, and compiles `libpacketsteady_ffi.so`.

### 2. Run on Linux Desktop (Embedded Rust Core — zero open ports)

```bash
cd /home/adriano/Code/packetsteady/frontend-flutter
flutter run -d linux
```

> Shares `../data/packetsteady.db` automatically in dev mode, so your saved runs from Tauri/Web appear immediately!

### 3. Build a Standalone Linux `.deb` Installer (with App Icon & Desktop Entry)

```bash
cd /home/adriano/Code/packetsteady/frontend-flutter
./scripts/build_linux_deb.sh

# Install system-wide (creates 'PacketSteady (Flutter)' launcher with app icon + CLI command)
sudo apt install ./build/linux/packetsteady-flutter_0.1.0_amd64.deb
```

- Installs side-by-side with Tauri v2 (no package conflict).
- Stores its SQLite database in `~/.local/share/com.packetsteady.packetsteady_flutter/packetsteady.db` (override anytime via `PACKETSTEADY_DB=/path/to/db`).
- Uninstall cleanly with `sudo apt remove packetsteady-flutter`.

### 4. Build & Run on Android (Standalone Embedded Rust Core)

1. Install Android NDK + `cargo-ndk` (`cargo install cargo-ndk`).
2. Cross-compile `packetsteady-ffi` for Android ABIs:
   ```bash
   cd /home/adriano/Code/packetsteady/frontend-flutter
   ./scripts/build_android_ffi.sh
   ```
3. Run on a connected device or build a release `.apk`:
   ```bash
   flutter run -d <device-id>
   # Or build an installable APK:
   flutter build apk --release
   ```

> **Quick Android UI feel-test without NDK:** Even before running `build_android_ffi.sh`, launching on Android will automatically fall back to HTTP/SSE mode — just tap the status pill in the header and point it at your desktop's LAN IP (`http://<your-linux-ip>:3001`) running `packetsteady-api`!

### 4. Future Windows & iOS Notes

- **Windows:** `cargo build --release -p packetsteady-ffi` produces `packetsteady_ffi.dll` (already wired in `ffi_bindings.dart`). For unprivileged Windows ICMP and Wi-Fi telemetry, add a Win32 `IcmpSendEcho` prober and `WlanQueryInterface` provider behind `ProbeExecutor` / `WifiProvider`.
- **iOS:** Compile `libpacketsteady_ffi.a` (`staticlib` is already enabled in `packetsteady-ffi/Cargo.toml`) into an XCFramework (`DynamicLibrary.process()` is already wired in `ffi_bindings.dart`). Add `NSLocalNetworkUsageDescription` + `Access WiFi Information` entitlement for SSID/BSSID roams (note: iOS does not expose RSSI dBm or bitrate).
