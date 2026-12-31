#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FLUTTER_DIR="$ROOT_DIR/frontend-flutter"
RUST_DIR="$ROOT_DIR/backend-rust"

echo "==> Building libpacketsteady_ffi.so (release) for Linux..."
cd "$RUST_DIR"
cargo build --release -p packetsteady-ffi

mkdir -p "$FLUTTER_DIR/linux/native"
cp "$RUST_DIR/target/release/libpacketsteady_ffi.so" "$FLUTTER_DIR/linux/native/libpacketsteady_ffi.so"

echo "==> Done: $FLUTTER_DIR/linux/native/libpacketsteady_ffi.so"
