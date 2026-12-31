#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FLUTTER_DIR="$ROOT_DIR/frontend-flutter"
RUST_DIR="$ROOT_DIR/backend-rust"
OUT_DIR="$FLUTTER_DIR/android/app/src/main/jniLibs"

if ! command -v cargo-ndk >/dev/null 2>&1; then
  echo "cargo-ndk not found. Install it with: cargo install cargo-ndk"
  exit 1
fi

echo "==> Ensuring Android Rust targets are installed..."
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android

echo "==> Cross-compiling packetsteady-ffi for Android ABIs into $OUT_DIR..."
mkdir -p "$OUT_DIR"
cd "$RUST_DIR"
cargo ndk \
  -t arm64-v8a \
  -t armeabi-v7a \
  -t x86_64 \
  -o "$OUT_DIR" \
  build --release -p packetsteady-ffi

echo "==> Built Android JNI libraries:"
find "$OUT_DIR" -name "libpacketsteady_ffi.so" -ls
