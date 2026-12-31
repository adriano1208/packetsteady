#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FLUTTER_DIR="$ROOT_DIR/frontend-flutter"
ICONS_DIR="$ROOT_DIR/desktop-tauri/icons"
SVG_ICON="$ROOT_DIR/desktop-tauri/app-icon.svg"

PKG_NAME="packetsteady-flutter"
VERSION="$(grep -E '^version:' "$FLUTTER_DIR/pubspec.yaml" | head -n1 | awk '{print $2}' | cut -d+ -f1)"
ARCH="$(dpkg --print-architecture 2>/dev/null || echo amd64)"

if [ "$ARCH" = "arm64" ]; then
  FLUTTER_ARCH="arm64"
else
  FLUTTER_ARCH="x64"
fi

echo "==> 1/3 Building Rust FFI library (libpacketsteady_ffi.so)..."
"$FLUTTER_DIR/scripts/build_linux_ffi.sh"

echo "==> 2/3 Building Flutter Linux release bundle..."
cd "$FLUTTER_DIR"
flutter build linux --release

BUNDLE_DIR="$FLUTTER_DIR/build/linux/$FLUTTER_ARCH/release/bundle"
if [ ! -f "$BUNDLE_DIR/packetsteady_flutter" ]; then
  echo "Error: Release bundle not found at $BUNDLE_DIR"
  exit 1
fi

echo "==> 3/3 Packaging .deb installer ($PKG_NAME $VERSION $ARCH)..."
STAGE_DIR="$FLUTTER_DIR/build/linux/deb-stage"
OUT_DEB="$FLUTTER_DIR/build/linux/${PKG_NAME}_${VERSION}_${ARCH}.deb"

rm -rf "$STAGE_DIR"
mkdir -p \
  "$STAGE_DIR/DEBIAN" \
  "$STAGE_DIR/usr/lib/$PKG_NAME" \
  "$STAGE_DIR/usr/bin" \
  "$STAGE_DIR/usr/share/applications" \
  "$STAGE_DIR/usr/share/icons/hicolor/32x32/apps" \
  "$STAGE_DIR/usr/share/icons/hicolor/64x64/apps" \
  "$STAGE_DIR/usr/share/icons/hicolor/128x128/apps" \
  "$STAGE_DIR/usr/share/icons/hicolor/256x256/apps" \
  "$STAGE_DIR/usr/share/icons/hicolor/scalable/apps"

cp -a "$BUNDLE_DIR/." "$STAGE_DIR/usr/lib/$PKG_NAME/"
ln -sf "/usr/lib/$PKG_NAME/packetsteady_flutter" "$STAGE_DIR/usr/bin/$PKG_NAME"

# Install PacketSteady icons across standard Linux hicolor sizes
[ -f "$ICONS_DIR/32x32.png" ] && cp "$ICONS_DIR/32x32.png" "$STAGE_DIR/usr/share/icons/hicolor/32x32/apps/$PKG_NAME.png"
[ -f "$ICONS_DIR/64x64.png" ] && cp "$ICONS_DIR/64x64.png" "$STAGE_DIR/usr/share/icons/hicolor/64x64/apps/$PKG_NAME.png"
[ -f "$ICONS_DIR/128x128.png" ] && cp "$ICONS_DIR/128x128.png" "$STAGE_DIR/usr/share/icons/hicolor/128x128/apps/$PKG_NAME.png"
[ -f "$ICONS_DIR/128x128@2x.png" ] && cp "$ICONS_DIR/128x128@2x.png" "$STAGE_DIR/usr/share/icons/hicolor/256x256/apps/$PKG_NAME.png"
[ -f "$SVG_ICON" ] && cp "$SVG_ICON" "$STAGE_DIR/usr/share/icons/hicolor/scalable/apps/$PKG_NAME.svg"

cat > "$STAGE_DIR/usr/share/applications/$PKG_NAME.desktop" <<EOF
[Desktop Entry]
Version=1.0
Type=Application
Name=PacketSteady (Flutter)
GenericName=Network Stability Auditor
Comment=Deep network stability, 3-hop mesh backhaul isolation, Wi-Fi roaming telemetry & latency auditing
Exec=/usr/bin/$PKG_NAME %U
Icon=$PKG_NAME
Terminal=false
Categories=Network;Utility;System;
Keywords=ping;latency;jitter;wifi;mesh;bufferbloat;network;
StartupWMClass=com.packetsteady.packetsteady_flutter
EOF

INSTALLED_KB="$(du -sk "$STAGE_DIR/usr" | awk '{print $1}')"

cat > "$STAGE_DIR/DEBIAN/control" <<EOF
Package: $PKG_NAME
Version: $VERSION
Section: net
Priority: optional
Architecture: $ARCH
Installed-Size: $INSTALLED_KB
Depends: libgtk-3-0, libblkid1, liblzma5
Maintainer: PacketSteady <dev@packetsteady.local>
Description: PacketSteady native Flutter desktop app with embedded Rust core
 Deep network stability, 3-hop mesh backhaul isolation, Wi-Fi roaming telemetry,
 bufferbloat diagnostics, and latency auditing powered by in-process Rust FFI.
EOF

cat > "$STAGE_DIR/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
EOF
chmod 0755 "$STAGE_DIR/DEBIAN/postinst"

cat > "$STAGE_DIR/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
EOF
chmod 0755 "$STAGE_DIR/DEBIAN/postrm"

dpkg-deb --build --root-owner-group "$STAGE_DIR" "$OUT_DEB"
rm -rf "$STAGE_DIR"

echo ""
echo "✅ Built production Debian package:"
ls -lh "$OUT_DEB"
echo ""
echo "Install with:"
echo "  sudo apt install $OUT_DEB"
echo "Run from your app launcher as 'PacketSteady (Flutter)' or via CLI:"
echo "  $PKG_NAME"
