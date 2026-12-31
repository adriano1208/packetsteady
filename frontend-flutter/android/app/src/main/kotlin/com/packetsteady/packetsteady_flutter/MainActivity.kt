package com.packetsteady.packetsteady_flutter

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.wifi.WifiInfo
import android.net.wifi.WifiManager
import android.os.Build
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address

/**
 * Native Android bridge providing live Wi-Fi radio telemetry (SSID, BSSID, RSSI dBm,
 * frequency MHz, RX/TX Mbps) and active IPv4 default gateway to `packetsteady-core`
 * via `NativeNetworkBridge` -> `EmbeddedFfiTransport`.
 */
class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.packetsteady.app/network"
        private const val REQ_WIFI_PERM = 9042
    }

    private var pendingPermResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasWifiPermission" -> result.success(hasWifiPermission())
                    "requestWifiPermission" -> requestWifiPermission(result)
                    "getWifiSnapshot" -> result.success(readWifiSnapshot())
                    "getDefaultGateway" -> result.success(readDefaultGateway())
                    else -> result.notImplemented()
                }
            }
    }

    private fun requiredPermissions(): Array<String> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            arrayOf(
                Manifest.permission.ACCESS_FINE_LOCATION,
                Manifest.permission.NEARBY_WIFI_DEVICES,
            )
        } else {
            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
        }
    }

    private fun hasWifiPermission(): Boolean {
        return ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_FINE_LOCATION,
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun requestWifiPermission(result: MethodChannel.Result) {
        if (hasWifiPermission()) {
            result.success(true)
            return
        }
        pendingPermResult?.success(false)
        pendingPermResult = result
        ActivityCompat.requestPermissions(this, requiredPermissions(), REQ_WIFI_PERM)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_WIFI_PERM) {
            val granted = hasWifiPermission()
            pendingPermResult?.success(granted)
            pendingPermResult = null
        }
    }

    @Suppress("DEPRECATION")
    private fun readWifiSnapshot(): Map<String, Any?>? {
        val cm = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return null
        val active = cm.activeNetwork ?: return null
        val caps = cm.getNetworkCapabilities(active) ?: return null
        if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
            return null
        }

        val info: WifiInfo? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            caps.transportInfo as? WifiInfo
        } else {
            null
        } ?: run {
            val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            wm?.connectionInfo
        }

        if (info == null) return null

        val rawSsid = info.ssid?.trim()?.removeSurrounding("\"")
        val cleanSsid = if (rawSsid.isNullOrEmpty() || rawSsid == "<unknown ssid>") null else rawSsid

        val rawBssid = info.bssid?.trim()
        val cleanBssid = if (rawBssid.isNullOrEmpty() || rawBssid == "02:00:00:00:00:00") {
            null
        } else {
            rawBssid.uppercase()
        }

        val freqMhz = if (info.frequency > 0) info.frequency else null
        val signalDbm = if (info.rssi in -120..-10) info.rssi else null

        val txMbps: Double? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && info.txLinkSpeedMbps > 0) {
            info.txLinkSpeedMbps.toDouble()
        } else if (info.linkSpeed > 0) {
            info.linkSpeed.toDouble()
        } else {
            null
        }

        val rxMbps: Double? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && info.rxLinkSpeedMbps > 0) {
            info.rxLinkSpeedMbps.toDouble()
        } else {
            txMbps
        }

        val ifaceName = cm.getLinkProperties(active)?.interfaceName ?: "wlan0"

        return mapOf(
            "interface" to ifaceName,
            "connected" to true,
            "bssid" to cleanBssid,
            "ssid" to cleanSsid,
            "freqMhz" to freqMhz,
            "band" to null,
            "channel" to null,
            "signalDbm" to signalDbm,
            "rxBitrateMbps" to rxMbps,
            "txBitrateMbps" to txMbps,
            "nodeAlias" to null,
        )
    }

    private fun readDefaultGateway(): String? {
        val cm = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return null
        val active = cm.activeNetwork ?: return null
        val linkProps = cm.getLinkProperties(active) ?: return null
        for (route in linkProps.routes) {
            if (route.isDefaultRoute) {
                val gw = route.gateway
                if (gw is Inet4Address && !gw.isAnyLocalAddress) {
                    return gw.hostAddress
                }
            }
        }
        return null
    }
}
