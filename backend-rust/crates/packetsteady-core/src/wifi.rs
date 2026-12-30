use serde::{Deserialize, Serialize};
use tokio::process::Command;

/// Snapshot of the host's active Wi-Fi radio connection (used for mesh node / roaming tracking).
#[derive(Debug, Clone, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "camelCase")]
pub struct WifiSnapshot {
    pub interface: String,
    pub connected: bool,
    pub bssid: Option<String>,
    pub ssid: Option<String>,
    pub freq_mhz: Option<u32>,
    pub band: Option<String>,
    pub channel: Option<u32>,
    pub signal_dbm: Option<i32>,
    pub rx_bitrate_mbps: Option<f64>,
    pub tx_bitrate_mbps: Option<f64>,
    #[serde(default)]
    pub node_alias: Option<String>,
}

/// User-assigned friendly name for a mesh access point BSSID (e.g. "Office Node 5GHz").
#[derive(Debug, Clone, Serialize, Deserialize)]
#[cfg_attr(feature = "openapi", derive(utoipa::ToSchema))]
#[serde(rename_all = "camelCase")]
pub struct BssidAlias {
    pub bssid: String,
    pub alias: String,
    pub updated_at_ms: i64,
}

fn iw_binary() -> &'static str {
    if std::path::Path::new("/usr/sbin/iw").exists() {
        "/usr/sbin/iw"
    } else if std::path::Path::new("/sbin/iw").exists() {
        "/sbin/iw"
    } else {
        "iw"
    }
}

/// Detect the active managed Linux Wi-Fi interface (e.g., `wlp3s0`, `wlan0`).
pub async fn detect_wifi_interface() -> Option<String> {
    // Fast path: check `/proc/net/wireless`
    if let Ok(content) = std::fs::read_to_string("/proc/net/wireless") {
        for line in content.lines().skip(2) {
            if let Some((iface, _)) = line.split_once(':') {
                let name = iface.trim();
                if !name.is_empty() {
                    return Some(name.to_string());
                }
            }
        }
    }

    // Fallback: parse `iw dev`
    let output = Command::new(iw_binary()).arg("dev").output().await.ok()?;
    if !output.status.success() {
        return None;
    }
    let stdout = String::from_utf8_lossy(&output.stdout);
    let mut current_iface: Option<String> = None;
    for raw_line in stdout.lines() {
        let line = raw_line.trim();
        if let Some(rest) = line.strip_prefix("Interface ") {
            current_iface = Some(rest.trim().to_string());
        } else if line == "type managed" {
            if let Some(iface) = current_iface.take() {
                return Some(iface);
            }
        }
    }
    None
}

/// Poll live Wi-Fi radio telemetry via `iw dev <iface> link`.
/// Returns `None` gracefully on Ethernet-only machines or non-Linux hosts.
pub async fn poll_wifi_snapshot(interface_hint: Option<&str>) -> Option<WifiSnapshot> {
    let iface = match interface_hint {
        Some(i) => i.to_string(),
        None => detect_wifi_interface().await?,
    };

    let output = Command::new(iw_binary())
        .args(["dev", &iface, "link"])
        .output()
        .await
        .ok()?;
    if !output.status.success() {
        return None;
    }
    let stdout = String::from_utf8_lossy(&output.stdout);
    Some(parse_iw_link(&iface, &stdout))
}

pub fn parse_iw_link(interface: &str, stdout: &str) -> WifiSnapshot {
    let mut snap = WifiSnapshot {
        interface: interface.to_string(),
        connected: false,
        bssid: None,
        ssid: None,
        freq_mhz: None,
        band: None,
        channel: None,
        signal_dbm: None,
        rx_bitrate_mbps: None,
        tx_bitrate_mbps: None,
        node_alias: None,
    };

    for raw_line in stdout.lines() {
        let line = raw_line.trim();
        if let Some(rest) = line.strip_prefix("Connected to ") {
            if let Some(mac) = rest.split_whitespace().next() {
                snap.connected = true;
                snap.bssid = Some(mac.to_uppercase());
            }
        } else if let Some(rest) = line.strip_prefix("SSID:") {
            let ssid = rest.trim();
            if !ssid.is_empty() {
                snap.ssid = Some(ssid.to_string());
            }
        } else if let Some(rest) = line.strip_prefix("freq:") {
            if let Ok(freq_f) = rest.trim().parse::<f64>() {
                let freq = freq_f.round() as u32;
                snap.freq_mhz = Some(freq);
                snap.band = Some(freq_to_band(freq).to_string());
                snap.channel = freq_to_channel(freq);
            }
        } else if let Some(rest) = line.strip_prefix("signal:") {
            if let Some(tok) = rest.split_whitespace().next() {
                if let Ok(dbm) = tok.parse::<i32>() {
                    snap.signal_dbm = Some(dbm);
                }
            }
        } else if let Some(rest) = line.strip_prefix("rx bitrate:") {
            if let Some(tok) = rest.split_whitespace().next() {
                if let Ok(mbps) = tok.parse::<f64>() {
                    snap.rx_bitrate_mbps = Some((mbps * 10.0).round() / 10.0);
                }
            }
        } else if let Some(rest) = line.strip_prefix("tx bitrate:") {
            if let Some(tok) = rest.split_whitespace().next() {
                if let Ok(mbps) = tok.parse::<f64>() {
                    snap.tx_bitrate_mbps = Some((mbps * 10.0).round() / 10.0);
                }
            }
        }
    }

    snap
}

pub fn freq_to_band(freq_mhz: u32) -> &'static str {
    if freq_mhz >= 5925 {
        "6 GHz"
    } else if freq_mhz >= 4900 {
        "5 GHz"
    } else {
        "2.4 GHz"
    }
}

pub fn freq_to_channel(freq_mhz: u32) -> Option<u32> {
    if (2412..=2472).contains(&freq_mhz) {
        Some((freq_mhz - 2407) / 5)
    } else if freq_mhz == 2484 {
        Some(14)
    } else if (5180..=5885).contains(&freq_mhz) {
        Some((freq_mhz - 5000) / 5)
    } else if (5955..=7115).contains(&freq_mhz) {
        Some((freq_mhz - 5950) / 5)
    } else {
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_real_iw_link_output() {
        let sample = "\
Connected to 18:31:bf:36:ec:5c (on wlp3s0)
\tSSID: C&A_5
\tfreq: 5180.0
\tsignal: -39 dBm
\trx bitrate: 200.0 MBit/s VHT-MCS 9 40MHz short GI VHT-NSS 1
\ttx bitrate: 180.5 MBit/s VHT-MCS 8 40MHz short GI VHT-NSS 1
";
        let snap = parse_iw_link("wlp3s0", sample);
        assert!(snap.connected);
        assert_eq!(snap.bssid.as_deref(), Some("18:31:BF:36:EC:5C"));
        assert_eq!(snap.ssid.as_deref(), Some("C&A_5"));
        assert_eq!(snap.freq_mhz, Some(5180));
        assert_eq!(snap.band.as_deref(), Some("5 GHz"));
        assert_eq!(snap.channel, Some(36));
        assert_eq!(snap.signal_dbm, Some(-39));
        assert_eq!(snap.rx_bitrate_mbps, Some(200.0));
        assert_eq!(snap.tx_bitrate_mbps, Some(180.5));
    }

    #[test]
    fn handles_not_connected_iw_output() {
        let snap = parse_iw_link("wlp3s0", "Not connected.\n");
        assert!(!snap.connected);
        assert_eq!(snap.bssid, None);
    }
}
