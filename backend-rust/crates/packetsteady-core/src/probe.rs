use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::sync::atomic::{AtomicU16, Ordering};
use std::time::{Duration, Instant};

use async_trait::async_trait;
use surge_ping::{Client, Config, IcmpPacket, PingIdentifier, PingSequence, ICMP};
use tokio::net::{lookup_host, TcpStream, UdpSocket};
use tokio::process::Command;
use tracing::{info, warn};

use crate::error::CoreError;
use crate::models::{ProbeMode, ProbeProtocol, SampleStatus};

/// Output of a single executed network probe.
#[derive(Debug, Clone)]
pub struct ProbeResult {
    pub rtt_ms: Option<f64>,
    pub status: SampleStatus,
    pub ttl: Option<u8>,
    pub error: Option<String>,
}

/// Abstraction over how network probes are executed (ICMP, TCP handshake, and UDP DNS query).
#[async_trait]
pub trait ProbeExecutor: Send + Sync {
    async fn resolve(&self, host: &str) -> Result<IpAddr, CoreError>;
    async fn ping(
        &self,
        ip: IpAddr,
        seq: u16,
        timeout: Duration,
        payload_size: usize,
    ) -> ProbeResult;
    async fn probe(
        &self,
        ip: IpAddr,
        protocol: ProbeProtocol,
        tcp_port: u16,
        seq: u16,
        timeout: Duration,
        payload_size: usize,
    ) -> ProbeResult {
        match protocol {
            ProbeProtocol::Icmp => self.ping(ip, seq, timeout, payload_size).await,
            ProbeProtocol::Tcp => probe_tcp(ip, tcp_port, timeout).await,
            ProbeProtocol::Dns => probe_dns(ip, seq, timeout).await,
        }
    }
    fn mode(&self) -> ProbeMode;
}

/// Measures TCP 3-way handshake latency (great when targets block ICMP or to audit HTTPS responsiveness).
pub async fn probe_tcp(ip: IpAddr, port: u16, timeout: Duration) -> ProbeResult {
    let addr = SocketAddr::new(ip, port);
    let started = Instant::now();
    match tokio::time::timeout(timeout, TcpStream::connect(addr)).await {
        Ok(Ok(_stream)) => ProbeResult {
            rtt_ms: Some(started.elapsed().as_secs_f64() * 1000.0),
            status: SampleStatus::Ok,
            ttl: None,
            error: None,
        },
        Ok(Err(e)) => ProbeResult {
            rtt_ms: None,
            status: SampleStatus::Unreachable,
            ttl: None,
            error: Some(format!("TCP :{port} error: {e}")),
        },
        Err(_) => ProbeResult {
            rtt_ms: None,
            status: SampleStatus::Timeout,
            ttl: None,
            error: Some(format!("TCP :{port} timed out")),
        },
    }
}

/// Sends a raw RFC 1035 UDP DNS A-record query for `example.com` directly to `ip:53` (bypasses OS cache).
pub async fn probe_dns(ip: IpAddr, seq: u16, timeout: Duration) -> ProbeResult {
    let bind_addr = if ip.is_ipv6() { "[::]:0" } else { "0.0.0.0:0" };
    let socket = match UdpSocket::bind(bind_addr).await {
        Ok(s) => s,
        Err(e) => {
            return ProbeResult {
                rtt_ms: None,
                status: SampleStatus::Error,
                ttl: None,
                error: Some(format!("DNS socket bind failed: {e}")),
            };
        }
    };

    let target = SocketAddr::new(ip, 53);
    // Minimal 29-byte DNS query for `example.com` IN A (RD=1)
    let tx_id = seq.wrapping_add(0x5053);
    let query: [u8; 29] = [
        (tx_id >> 8) as u8,
        (tx_id & 0xFF) as u8,
        0x01,
        0x00, // Standard query, Recursion Desired
        0x00,
        0x01, // QDCOUNT = 1
        0x00,
        0x00, // ANCOUNT = 0
        0x00,
        0x00, // NSCOUNT = 0
        0x00,
        0x00, // ARCOUNT = 0
        7,
        b'e',
        b'x',
        b'a',
        b'm',
        b'p',
        b'l',
        b'e',
        3,
        b'c',
        b'o',
        b'm',
        0x00,
        0x00,
        0x01, // QTYPE = A
        0x00,
        0x01, // QCLASS = IN
    ];

    let started = Instant::now();
    if let Err(e) = socket.send_to(&query, target).await {
        return ProbeResult {
            rtt_ms: None,
            status: SampleStatus::Unreachable,
            ttl: None,
            error: Some(format!("DNS send failed: {e}")),
        };
    }

    let mut resp = [0u8; 512];
    match tokio::time::timeout(timeout, socket.recv_from(&mut resp)).await {
        Ok(Ok((n, _))) if n >= 12 => ProbeResult {
            rtt_ms: Some(started.elapsed().as_secs_f64() * 1000.0),
            status: SampleStatus::Ok,
            ttl: None,
            error: None,
        },
        Ok(Ok(_)) => ProbeResult {
            rtt_ms: None,
            status: SampleStatus::Error,
            ttl: None,
            error: Some("Malformed DNS response".into()),
        },
        Ok(Err(e)) => ProbeResult {
            rtt_ms: None,
            status: SampleStatus::Unreachable,
            ttl: None,
            error: Some(format!("DNS recv error: {e}")),
        },
        Err(_) => ProbeResult {
            rtt_ms: None,
            status: SampleStatus::Timeout,
            ttl: None,
            error: Some("DNS :53 timed out".into()),
        },
    }
}

/// Hybrid ICMP prober:
/// - Prefers native unprivileged ICMP sockets via `surge-ping` (sub-ms precision, zero subprocess spawning).
/// - Automatically falls back to `/usr/bin/ping` if the host OS blocks ICMP DGRAM sockets.
pub struct HybridIcmpProber {
    v4_client: Option<Client>,
    v6_client: Option<Client>,
    mode: ProbeMode,
    ident_seq: AtomicU16,
}

impl HybridIcmpProber {
    pub fn new() -> Self {
        let v4_client = Client::new(&Config::builder().kind(ICMP::V4).build()).ok();
        let v6_client = Client::new(&Config::builder().kind(ICMP::V6).build()).ok();

        let mode = if v4_client.is_some() || v6_client.is_some() {
            info!(
                "Initialized native ICMP socket prober (v4={}, v6={})",
                v4_client.is_some(),
                v6_client.is_some()
            );
            ProbeMode::NativeIcmp
        } else {
            warn!("Native ICMP socket unavailable; falling back to system `ping` binary");
            ProbeMode::SystemPing
        };

        let seed = (std::process::id() & 0xFFFF) as u16;
        Self {
            v4_client,
            v6_client,
            mode,
            ident_seq: AtomicU16::new(seed),
        }
    }

    async fn ping_native(
        &self,
        client: &Client,
        ip: IpAddr,
        seq: u16,
        timeout: Duration,
        payload_size: usize,
    ) -> ProbeResult {
        let ident = PingIdentifier(self.ident_seq.fetch_add(1, Ordering::Relaxed));
        let mut pinger = client.pinger(ip, ident).await;
        pinger.timeout(timeout);
        let payload = vec![0x50u8; payload_size]; // 'P' for PacketSteady

        match pinger.ping(PingSequence(seq), &payload).await {
            Ok((packet, rtt)) => {
                let ttl = match packet {
                    IcmpPacket::V4(pkt) => pkt.get_ttl(),
                    IcmpPacket::V6(_) => None,
                };
                ProbeResult {
                    rtt_ms: Some(rtt.as_secs_f64() * 1000.0),
                    status: SampleStatus::Ok,
                    ttl,
                    error: None,
                }
            }
            Err(err) => {
                let msg = err.to_string();
                let lower = msg.to_lowercase();
                let status = if lower.contains("timeout") {
                    SampleStatus::Timeout
                } else if lower.contains("unreachable") {
                    SampleStatus::Unreachable
                } else {
                    SampleStatus::Error
                };
                ProbeResult {
                    rtt_ms: None,
                    status,
                    ttl: None,
                    error: Some(msg),
                }
            }
        }
    }

    async fn ping_system(&self, ip: IpAddr, timeout: Duration, payload_size: usize) -> ProbeResult {
        #[cfg(target_os = "ios")]
        {
            let _ = (ip, timeout, payload_size);
            return ProbeResult {
                rtt_ms: None,
                status: SampleStatus::Error,
                ttl: None,
                error: Some("System ping binary is unavailable in the iOS sandbox; use native ICMP, TCP, or DNS".into()),
            };
        }

        #[cfg(not(target_os = "ios"))]
        {
            let timeout_secs = timeout.as_secs_f64().max(0.2);
            let size_arg = payload_size.to_string();
            let ip_str = ip.to_string();

            let mut cmd = if cfg!(target_os = "android") && std::path::Path::new("/system/bin/ping").exists() {
                Command::new(if ip.is_ipv6() { "/system/bin/ping6" } else { "/system/bin/ping" })
            } else {
                Command::new("ping")
            };

            #[cfg(target_os = "windows")]
            {
                let timeout_ms = timeout.as_millis().max(200).to_string();
                cmd.args([
                    if ip.is_ipv6() { "-6" } else { "-4" },
                    "-n",
                    "1",
                    "-w",
                    &timeout_ms,
                    "-l",
                    &size_arg,
                    &ip_str,
                ]);
            }

            #[cfg(target_os = "macos")]
            {
                let timeout_ms = timeout.as_millis().max(200).to_string();
                cmd.args(["-c", "1", "-n", "-W", &timeout_ms, "-s", &size_arg, &ip_str]);
            }

            #[cfg(not(any(target_os = "windows", target_os = "macos")))]
            {
                let timeout_arg = if cfg!(target_os = "android") {
                    timeout_secs.ceil().max(1.0).to_string()
                } else {
                    format!("{timeout_secs:.2}")
                };
                if !cfg!(target_os = "android") {
                    if ip.is_ipv6() {
                        cmd.arg("-6");
                    } else {
                        cmd.arg("-4");
                    }
                }
                cmd.args(["-c", "1", "-n", "-W", &timeout_arg, "-s", &size_arg, &ip_str]);
            }

            let started = Instant::now();
            let output = match tokio::time::timeout(timeout + Duration::from_millis(500), cmd.output()).await {
                Ok(Ok(out)) => out,
                Ok(Err(e)) => {
                    return ProbeResult {
                        rtt_ms: None,
                        status: SampleStatus::Error,
                        ttl: None,
                        error: Some(format!("Failed to run system ping: {e}")),
                    };
                }
                Err(_) => {
                    return ProbeResult {
                        rtt_ms: None,
                        status: SampleStatus::Timeout,
                        ttl: None,
                        error: Some("System ping timed out".into()),
                    };
                }
            };

            let stdout = String::from_utf8_lossy(&output.stdout);
            if output.status.success() {
                let rtt_ms = parse_ping_time_ms(&stdout)
                    .unwrap_or_else(|| started.elapsed().as_secs_f64() * 1000.0);
                let ttl = parse_ping_ttl(&stdout);
                ProbeResult {
                    rtt_ms: Some(rtt_ms),
                    status: SampleStatus::Ok,
                    ttl,
                    error: None,
                }
            } else {
                let stderr = String::from_utf8_lossy(&output.stderr);
                let combined = format!("{stdout} {stderr}").to_lowercase();
                let status = if combined.contains("unreachable") {
                    SampleStatus::Unreachable
                } else {
                    SampleStatus::Timeout
                };
                ProbeResult {
                    rtt_ms: None,
                    status,
                    ttl: None,
                    error: Some("Request timed out".into()),
                }
            }
        }
    }
}

impl Default for HybridIcmpProber {
    fn default() -> Self {
        Self::new()
    }
}

#[async_trait]
impl ProbeExecutor for HybridIcmpProber {
    async fn resolve(&self, host: &str) -> Result<IpAddr, CoreError> {
        let trimmed = host.trim();
        if let Ok(ip) = trimmed.parse::<IpAddr>() {
            return Ok(ip);
        }

        let mut addrs: Vec<IpAddr> = lookup_host((trimmed, 0))
            .await
            .map_err(|e| CoreError::DnsResolution {
                host: trimmed.to_string(),
                reason: e.to_string(),
            })?
            .map(|sa| sa.ip())
            .collect();

        // Prefer IPv4 when both v4 and v6 exist (consistent with typical ICMP diagnostics)
        addrs.sort_by_key(|ip| if ip.is_ipv4() { 0 } else { 1 });

        addrs.into_iter().next().ok_or_else(|| CoreError::DnsResolution {
            host: trimmed.to_string(),
            reason: "No IP addresses returned by DNS".into(),
        })
    }

    async fn ping(
        &self,
        ip: IpAddr,
        seq: u16,
        timeout: Duration,
        payload_size: usize,
    ) -> ProbeResult {
        match ip {
            IpAddr::V4(_) => {
                if let Some(client) = &self.v4_client {
                    self.ping_native(client, ip, seq, timeout, payload_size).await
                } else {
                    self.ping_system(ip, timeout, payload_size).await
                }
            }
            IpAddr::V6(_) => {
                if let Some(client) = &self.v6_client {
                    self.ping_native(client, ip, seq, timeout, payload_size).await
                } else {
                    self.ping_system(ip, timeout, payload_size).await
                }
            }
        }
    }

    fn mode(&self) -> ProbeMode {
        self.mode
    }
}

fn parse_ping_time_ms(stdout: &str) -> Option<f64> {
    let idx = stdout.find("time=")?;
    let rest = &stdout[idx + 5..];
    let token = rest.split_whitespace().next()?;
    token.trim_end_matches("ms").parse::<f64>().ok()
}

fn parse_ping_ttl(stdout: &str) -> Option<u8> {
    let lower = stdout.to_lowercase();
    let idx = lower.find("ttl=")?;
    let rest = &lower[idx + 4..];
    let token = rest.split_whitespace().next()?;
    token.parse::<u8>().ok()
}

/// Best-effort detection of the Linux default gateway IP by reading `/proc/net/route`.
/// Returns `None` on non-Linux systems or if no default route exists.
pub fn detect_default_gateway() -> Option<String> {
    let content = std::fs::read_to_string("/proc/net/route").ok()?;
    for line in content.lines().skip(1) {
        let cols: Vec<&str> = line.split_whitespace().collect();
        if cols.len() >= 3 && cols[1] == "00000000" {
            if let Ok(hex_ip) = u32::from_str_radix(cols[2], 16) {
                // `/proc/net/route` stores IPv4 addresses in host byte order (little-endian on x86_64/arm64)
                let bytes = hex_ip.to_le_bytes();
                let ip = Ipv4Addr::new(bytes[0], bytes[1], bytes[2], bytes[3]);
                if !ip.is_unspecified() {
                    return Some(ip.to_string());
                }
            }
        }
    }
    None
}
