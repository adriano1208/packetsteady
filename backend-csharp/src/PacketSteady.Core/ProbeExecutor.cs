using System.Diagnostics;
using System.Globalization;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;

namespace PacketSteady.Core;

public readonly record struct ProbeResult(
    double? RttMs,
    SampleStatus Status,
    int? Ttl = null,
    string? Error = null);

/// <summary>Abstraction for network probing (ICMP, TCP handshake, and raw UDP DNS :53).</summary>
public interface IProbeExecutor
{
    ProbeMode Mode { get; }
    Task<IPAddress> ResolveAsync(string host, CancellationToken ct = default);
    Task<ProbeResult> PingAsync(IPAddress ip, ushort seq, TimeSpan timeout, int payloadSize, CancellationToken ct = default);
    Task<ProbeResult> ProbeAsync(IPAddress ip, ProbeProtocol protocol, int tcpPort, ushort seq, TimeSpan timeout, int payloadSize, CancellationToken ct = default);
}

/// <summary>
/// Native .NET async prober:
/// - ICMP via `System.Net.NetworkInformation.Ping` with sub-millisecond `Stopwatch` measurement
/// - TCP 3-way handshake timing via `TcpClient`
/// - Raw RFC 1035 UDP DNS :53 query via `UdpClient` (bypasses OS resolver cache)
/// </summary>
public sealed class NativeProbeExecutor : IProbeExecutor
{
    public ProbeMode Mode => ProbeMode.NativeIcmp;

    public async Task<IPAddress> ResolveAsync(string host, CancellationToken ct = default)
    {
        var trimmed = host.Trim();
        if (IPAddress.TryParse(trimmed, out var parsed))
            return parsed;

        try
        {
            var addresses = await Dns.GetHostAddressesAsync(trimmed, ct);
            var preferred = addresses.OrderBy(a => a.AddressFamily == AddressFamily.InterNetwork ? 0 : 1).FirstOrDefault();
            return preferred ?? throw new CoreException(CoreErrorKind.DnsResolution, $"Could not resolve host '{trimmed}': No IP addresses returned");
        }
        catch (CoreException) { throw; }
        catch (Exception ex)
        {
            throw new CoreException(CoreErrorKind.DnsResolution, $"Could not resolve host '{trimmed}': {ex.Message}");
        }
    }

    public async Task<ProbeResult> PingAsync(IPAddress ip, ushort seq, TimeSpan timeout, int payloadSize, CancellationToken ct = default)
    {
        if (OperatingSystem.IsLinux())
        {
            var dgram = await TryPingDgramLinuxAsync(ip, seq, timeout, payloadSize, ct);
            if (dgram is not null)
                return dgram.Value;
        }

        return await PingManagedFallbackAsync(ip, timeout, ct);
    }

    /// <summary>
    /// Native Linux unprivileged ICMP via SOCK_DGRAM + IPPROTO_ICMP (identical kernel mechanism to Rust's surge-ping).
    /// Supports custom payload sizes and sub-millisecond Stopwatch RTT without root or CAP_NET_RAW.
    /// </summary>
    private static async Task<ProbeResult?> TryPingDgramLinuxAsync(
        IPAddress ip, ushort seq, TimeSpan timeout, int payloadSize, CancellationToken ct)
    {
        var isV6 = ip.AddressFamily == AddressFamily.InterNetworkV6;
        Socket socket;
        try
        {
            socket = new Socket(
                ip.AddressFamily,
                SocketType.Dgram,
                isV6 ? ProtocolType.IcmpV6 : ProtocolType.Icmp);
        }
        catch (SocketException)
        {
            return null;
        }

        using (socket)
        {
            try
            {
                socket.Connect(new IPEndPoint(ip, 0));

                var dataLen = Math.Clamp(payloadSize, 8, 1472);
                var packet = new byte[8 + dataLen];
                packet[0] = isV6 ? (byte)128 : (byte)8; // ICMPv6 / ICMPv4 Echo Request
                packet[1] = 0;                          // Code
                packet[6] = (byte)(seq >> 8);           // Sequence (big-endian)
                packet[7] = (byte)(seq & 0xFF);
                Array.Fill(packet, (byte)'P', 8, dataLen);

                if (!isV6)
                {
                    var checksum = ComputeIcmpChecksum(packet);
                    packet[2] = (byte)(checksum >> 8);
                    packet[3] = (byte)(checksum & 0xFF);
                }

                using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
                timeoutCts.CancelAfter(timeout);

                var recvBuf = new byte[Math.Max(2048, packet.Length + 64)];
                var started = Stopwatch.GetTimestamp();
                await socket.SendAsync(packet, SocketFlags.None, timeoutCts.Token);

                while (true)
                {
                    var n = await socket.ReceiveAsync(recvBuf, SocketFlags.None, timeoutCts.Token);
                    var elapsedMs = Stopwatch.GetElapsedTime(started).TotalMilliseconds;

                    if (n >= 8)
                    {
                        var replyType = recvBuf[0];
                        var expectedReply = isV6 ? (byte)129 : (byte)0;
                        var replySeq = (ushort)((recvBuf[6] << 8) | recvBuf[7]);

                        if (replyType == expectedReply && replySeq == seq)
                            return new ProbeResult(Math.Max(0.05, elapsedMs), SampleStatus.Ok, null);

                        // Destination Unreachable (ICMPv4 type 3 / ICMPv6 type 1)
                        if ((!isV6 && replyType == 3) || (isV6 && replyType == 1))
                            return new ProbeResult(null, SampleStatus.Unreachable, null, "Destination unreachable");
                    }
                }
            }
            catch (OperationCanceledException) when (!ct.IsCancellationRequested)
            {
                return new ProbeResult(null, SampleStatus.Timeout, null, "Request timed out");
            }
            catch (OperationCanceledException)
            {
                throw;
            }
            catch (SocketException ex) when (ex.SocketErrorCode is SocketError.HostUnreachable or SocketError.NetworkUnreachable)
            {
                return new ProbeResult(null, SampleStatus.Unreachable, null, ex.Message);
            }
            catch (SocketException ex) when (ex.SocketErrorCode is SocketError.AccessDenied or SocketError.ProtocolNotSupported)
            {
                return null; // Fall back to managed Ping
            }
            catch (Exception ex)
            {
                return new ProbeResult(null, SampleStatus.Error, null, ex.Message);
            }
        }
    }

    private static async Task<ProbeResult> PingManagedFallbackAsync(IPAddress ip, TimeSpan timeout, CancellationToken ct)
    {
        using var ping = new Ping();
        var started = Stopwatch.GetTimestamp();
        try
        {
            // Avoid custom payload/PingOptions so .NET's unprivileged Linux ping helper works without CAP_NET_RAW
            var reply = await ping.SendPingAsync(ip, timeout, cancellationToken: ct);
            var elapsedMs = Stopwatch.GetElapsedTime(started).TotalMilliseconds;

            return reply.Status switch
            {
                IPStatus.Success => new(
                    reply.RoundtripTime > 0 ? Math.Min(elapsedMs, reply.RoundtripTime + 0.5) : Math.Max(0.05, elapsedMs),
                    SampleStatus.Ok,
                    reply.Options?.Ttl),
                IPStatus.TimedOut => new(null, SampleStatus.Timeout, null, "Request timed out"),
                IPStatus.DestinationHostUnreachable or IPStatus.DestinationNetworkUnreachable or IPStatus.DestinationUnreachable =>
                    new(null, SampleStatus.Unreachable, null, reply.Status.ToString()),
                _ => new(null, SampleStatus.Error, null, reply.Status.ToString()),
            };
        }
        catch (OperationCanceledException)
        {
            throw;
        }
        catch (Exception ex)
        {
            return new(null, SampleStatus.Error, null, ex.Message);
        }
    }

    private static ushort ComputeIcmpChecksum(ReadOnlySpan<byte> data)
    {
        uint sum = 0;
        var i = 0;
        while (i + 1 < data.Length)
        {
            sum += (uint)((data[i] << 8) | data[i + 1]);
            i += 2;
        }
        if (i < data.Length)
            sum += (uint)(data[i] << 8);

        while ((sum >> 16) != 0)
            sum = (sum & 0xFFFF) + (sum >> 16);

        return (ushort)~sum;
    }

    public Task<ProbeResult> ProbeAsync(
        IPAddress ip, ProbeProtocol protocol, int tcpPort, ushort seq,
        TimeSpan timeout, int payloadSize, CancellationToken ct = default) => protocol switch
    {
        ProbeProtocol.Tcp => ProbeTcpAsync(ip, tcpPort, timeout, ct),
        ProbeProtocol.Dns => ProbeDnsAsync(ip, seq, timeout, ct),
        _ => PingAsync(ip, seq, timeout, payloadSize, ct),
    };

    private static async Task<ProbeResult> ProbeTcpAsync(IPAddress ip, int port, TimeSpan timeout, CancellationToken ct)
    {
        using var client = new TcpClient(ip.AddressFamily);
        using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeoutCts.CancelAfter(timeout);

        var started = Stopwatch.GetTimestamp();
        try
        {
            await client.ConnectAsync(ip, port, timeoutCts.Token);
            var elapsedMs = Stopwatch.GetElapsedTime(started).TotalMilliseconds;
            return new(elapsedMs, SampleStatus.Ok);
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            return new(null, SampleStatus.Timeout, null, $"TCP :{port} timed out");
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            return new(null, SampleStatus.Unreachable, null, $"TCP :{port} error: {ex.Message}");
        }
    }

    private static async Task<ProbeResult> ProbeDnsAsync(IPAddress ip, ushort seq, TimeSpan timeout, CancellationToken ct)
    {
        using var udp = new UdpClient(ip.AddressFamily);
        using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeoutCts.CancelAfter(timeout);

        var txId = (ushort)(seq + 0x5053);
        byte[] query =
        [
            (byte)(txId >> 8), (byte)(txId & 0xFF),
            0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            7, (byte)'e', (byte)'x', (byte)'a', (byte)'m', (byte)'p', (byte)'l', (byte)'e',
            3, (byte)'c', (byte)'o', (byte)'m',
            0x00, 0x00, 0x01, 0x00, 0x01
        ];

        var endpoint = new IPEndPoint(ip, 53);
        var started = Stopwatch.GetTimestamp();
        try
        {
            await udp.SendAsync(query, endpoint, timeoutCts.Token);
            var recv = await udp.ReceiveAsync(timeoutCts.Token);
            var elapsedMs = Stopwatch.GetElapsedTime(started).TotalMilliseconds;
            return recv.Buffer.Length >= 12
                ? new(elapsedMs, SampleStatus.Ok)
                : new(null, SampleStatus.Error, null, "Malformed DNS response");
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            return new(null, SampleStatus.Timeout, null, "DNS :53 timed out");
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            return new(null, SampleStatus.Unreachable, null, $"DNS error: {ex.Message}");
        }
    }

    /// <summary>Best-effort detection of the default gateway IP (reads Linux `/proc/net/route` or .NET NetworkInterface).</summary>
    public static string? DetectDefaultGateway()
    {
        if (File.Exists("/proc/net/route"))
        {
            try
            {
                foreach (var line in File.ReadLines("/proc/net/route").Skip(1))
                {
                    var cols = line.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
                    if (cols.Length >= 3 && cols[1] == "00000000" &&
                        uint.TryParse(cols[2], NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var hex))
                    {
                        var bytes = BitConverter.GetBytes(hex);
                        var ip = new IPAddress(bytes);
                        if (!IPAddress.Any.Equals(ip)) return ip.ToString();
                    }
                }
            }
            catch { /* fall through */ }
        }

        try
        {
            return NetworkInterface.GetAllNetworkInterfaces()
                .Where(n => n.OperationalStatus == OperationalStatus.Up && n.NetworkInterfaceType != NetworkInterfaceType.Loopback)
                .SelectMany(n => n.GetIPProperties().GatewayAddresses)
                .Select(g => g.Address)
                .FirstOrDefault(a => a.AddressFamily == AddressFamily.InterNetwork)?
                .ToString();
        }
        catch
        {
            return null;
        }
    }
}
