import 'dart:io';

import 'package:flutter/services.dart';

import '../models/models.dart';

/// Platform MethodChannel bridge for native Wi-Fi radio telemetry and default gateway lookup
/// on platforms where `packetsteady-core`'s Linux `iw` / `/proc/net/route` cannot run
/// (Android `WifiManager` + `ConnectivityManager`, and future Windows/macOS/iOS adapters).
class NativeNetworkBridge {
  static const _channel = MethodChannel('com.packetsteady.app/network');

  static bool get usesPlatformChannel =>
      Platform.isAndroid || Platform.isIOS || Platform.isWindows || Platform.isMacOS;

  /// Requests Android Location / Nearby Wi-Fi permission required to read SSID/BSSID/RSSI.
  /// Returns `true` if granted (or not needed on this platform).
  static Future<bool> requestWifiPermission() async {
    if (!Platform.isAndroid && !Platform.isIOS) return true;
    try {
      final ok = await _channel.invokeMethod<bool>('requestWifiPermission');
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> hasWifiPermission() async {
    if (!Platform.isAndroid && !Platform.isIOS) return true;
    try {
      final ok = await _channel.invokeMethod<bool>('hasWifiPermission');
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Queries the active Wi-Fi snapshot from the native host (Android `WifiInfo`, etc.).
  static Future<WifiSnapshot?> pollWifiSnapshot() async {
    if (!usesPlatformChannel) return null;
    try {
      final raw =
          await _channel.invokeMapMethod<String, dynamic>('getWifiSnapshot');
      if (raw == null) return null;
      return WifiSnapshot.fromJson(raw);
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Queries the active IPv4 default gateway (e.g., Android `LinkProperties.routes`).
  static Future<String?> getDefaultGateway() async {
    if (!usesPlatformChannel) return null;
    try {
      final gw = await _channel.invokeMethod<String>('getDefaultGateway');
      if (gw == null || gw.trim().isEmpty) return null;
      return gw.trim();
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }
}
