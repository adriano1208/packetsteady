#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FLUTTER_DIR="$ROOT_DIR/frontend-flutter"

if ! command -v flutter >/dev/null 2>&1; then
  echo "Flutter SDK not found in PATH. Install Flutter first, then re-run this script."
  exit 1
fi

cd "$FLUTTER_DIR"

echo "==> Generating native platform scaffolding (linux, android, windows, macos, ios)..."
flutter create \
  --org com.packetsteady \
  --project-name packetsteady_flutter \
  --platforms=linux,android,windows,macos,ios \
  .

# 1. Install native Android Wi-Fi & Gateway MethodChannel bridge
ANDROID_KT_DIR="$FLUTTER_DIR/android/app/src/main/kotlin/com/packetsteady/packetsteady_flutter"
if [ -d "$ANDROID_KT_DIR" ]; then
  echo "==> Installing Android MainActivity.kt (WifiManager + Gateway MethodChannel)..."
  cp "$FLUTTER_DIR/platform_templates/android/MainActivity.kt" "$ANDROID_KT_DIR/MainActivity.kt"
fi

# 2. Patch AndroidManifest.xml with required network & Wi-Fi permissions
MANIFEST="$FLUTTER_DIR/android/app/src/main/AndroidManifest.xml"
if [ -f "$MANIFEST" ] && ! grep -q "ACCESS_WIFI_STATE" "$MANIFEST"; then
  echo "==> Adding PacketSteady network & Wi-Fi permissions to AndroidManifest.xml..."
  python3 - "$MANIFEST" <<'PY'
import sys, pathlib
p = pathlib.Path(sys.argv[1])
txt = p.read_text()
perms = """    <uses-permission android:name="android.permission.INTERNET" />
    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
    <uses-permission android:name="android.permission.ACCESS_WIFI_STATE" />
    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />
    <uses-permission android:name="android.permission.NEARBY_WIFI_DEVICES" />
    <uses-permission android:name="android.permission.WAKE_LOCK" />
"""
txt = txt.replace("<application", perms + "\n    <application", 1)
if 'usesCleartextTraffic' not in txt:
    txt = txt.replace("<application", '<application\n        android:usesCleartextTraffic="true"', 1)
p.write_text(txt)
PY
fi

# 3. Patch Linux CMakeLists.txt to bundle libpacketsteady_ffi.so in release builds
LINUX_CMAKE="$FLUTTER_DIR/linux/CMakeLists.txt"
if [ -f "$LINUX_CMAKE" ] && ! grep -q "libpacketsteady_ffi.so" "$LINUX_CMAKE"; then
  echo "==> Wiring libpacketsteady_ffi.so into linux/CMakeLists.txt..."
  cat <<'EOF' >> "$LINUX_CMAKE"

# Bundle embedded PacketSteady Rust FFI library alongside the Linux executable
if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/native/libpacketsteady_ffi.so")
  install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/native/libpacketsteady_ffi.so"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}" COMPONENT Runtime)
endif()
EOF
fi

echo "==> Running flutter pub get..."
flutter pub get

echo "==> Building Linux native Rust FFI library..."
"$FLUTTER_DIR/scripts/build_linux_ffi.sh"

echo ""
echo "✅ Flutter platform setup complete!"
echo "   Run on Linux desktop:   cd frontend-flutter && flutter run -d linux"
echo "   Build Android FFI libs: cd frontend-flutter && ./scripts/build_android_ffi.sh"
echo "   Run on Android device:  cd frontend-flutter && flutter run -d <android-device-id>"
