using System.Diagnostics;
using System.Globalization;

namespace PacketSteady.Core;

/// <summary>
/// Polls live Linux Wi-Fi radio telemetry via `/usr/sbin/iw` (zero root required)
/// for mesh BSSID roaming, band/channel, RSSI dBm, and RX/TX bitrate tracking.
/// </summary>
public static class WifiMonitor
{
    private static string IwBinary =>
        File.Exists("/usr/sbin/iw") ? "/usr/sbin/iw" :
        File.Exists("/sbin/iw") ? "/sbin/iw" : "iw";

    public static async Task<string?> DetectInterfaceAsync(CancellationToken ct = default)
    {
        if (File.Exists("/proc/net/wireless"))
        {
            try
            {
                var lines = await File.ReadAllLinesAsync("/proc/net/wireless", ct);
                foreach (var line in lines.Skip(2))
                {
                    var colon = line.IndexOf(':');
                    if (colon > 0)
                    {
                        var iface = line[..colon].Trim();
                        if (!string.IsNullOrEmpty(iface)) return iface;
                    }
                }
            }
            catch { /* fall through */ }
        }

        var output = await RunCommandAsync(IwBinary, ["dev"], ct);
        if (output is null) return null;

        string? current = null;
        foreach (var raw in output.Split('\n'))
        {
            var line = raw.Trim();
            if (line.StartsWith("Interface ", StringComparison.Ordinal))
                current = line["Interface ".Length..].Trim();
            else if (line == "type managed" && current is not null)
                return current;
        }
        return null;
    }

    public static async Task<WifiSnapshot?> PollSnapshotAsync(string? interfaceHint = null, CancellationToken ct = default)
    {
        var iface = interfaceHint ?? await DetectInterfaceAsync(ct);
        if (iface is null) return null;

        var output = await RunCommandAsync(IwBinary, ["dev", iface, "link"], ct);
        return output is null ? null : ParseIwLink(iface, output);
    }

    public static WifiSnapshot ParseIwLink(string iface, string stdout)
    {
        var connected = false;
        string? bssid = null, ssid = null, band = null;
        int? freqMhz = null, channel = null, signalDbm = null;
        double? rxMbps = null, txMbps = null;

        foreach (var raw in stdout.Split('\n'))
        {
            var line = raw.Trim();
            if (line.StartsWith("Connected to ", StringComparison.Ordinal))
            {
                var tok = line["Connected to ".Length..].Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault();
                if (!string.IsNullOrEmpty(tok))
                {
                    connected = true;
                    bssid = tok.ToUpperInvariant();
                }
            }
            else if (line.StartsWith("SSID:", StringComparison.Ordinal))
            {
                var val = line["SSID:".Length..].Trim();
                if (!string.IsNullOrEmpty(val)) ssid = val;
            }
            else if (line.StartsWith("freq:", StringComparison.Ordinal))
            {
                if (double.TryParse(line["freq:".Length..].Trim(), CultureInfo.InvariantCulture, out var f))
                {
                    var freq = (int)Math.Round(f);
                    freqMhz = freq;
                    band = FreqToBand(freq);
                    channel = FreqToChannel(freq);
                }
            }
            else if (line.StartsWith("signal:", StringComparison.Ordinal))
            {
                var tok = line["signal:".Length..].Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault();
                if (int.TryParse(tok, CultureInfo.InvariantCulture, out var dbm))
                    signalDbm = dbm;
            }
            else if (line.StartsWith("rx bitrate:", StringComparison.Ordinal))
            {
                var tok = line["rx bitrate:".Length..].Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault();
                if (double.TryParse(tok, CultureInfo.InvariantCulture, out var mbps))
                    rxMbps = Math.Round(mbps, 1);
            }
            else if (line.StartsWith("tx bitrate:", StringComparison.Ordinal))
            {
                var tok = line["tx bitrate:".Length..].Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault();
                if (double.TryParse(tok, CultureInfo.InvariantCulture, out var mbps))
                    txMbps = Math.Round(mbps, 1);
            }
        }

        return new WifiSnapshot(iface, connected, bssid, ssid, freqMhz, band, channel, signalDbm, rxMbps, txMbps);
    }

    public static string FreqToBand(int freqMhz) => freqMhz switch
    {
        >= 5925 => "6 GHz",
        >= 4900 => "5 GHz",
        _ => "2.4 GHz",
    };

    public static int? FreqToChannel(int freqMhz) => freqMhz switch
    {
        >= 2412 and <= 2472 => (freqMhz - 2407) / 5,
        2484 => 14,
        >= 5180 and <= 5885 => (freqMhz - 5000) / 5,
        >= 5955 and <= 7115 => (freqMhz - 5950) / 5,
        _ => null,
    };

    private static async Task<string?> RunCommandAsync(string file, string[] args, CancellationToken ct)
    {
        try
        {
            var psi = new ProcessStartInfo(file)
            {
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                UseShellExecute = false,
            };
            foreach (var a in args) psi.ArgumentList.Add(a);

            using var proc = Process.Start(psi);
            if (proc is null) return null;

            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeoutCts.CancelAfter(TimeSpan.FromMilliseconds(800));

            var output = await proc.StandardOutput.ReadToEndAsync(timeoutCts.Token);
            await proc.WaitForExitAsync(timeoutCts.Token);
            return proc.ExitCode == 0 ? output : null;
        }
        catch
        {
            return null;
        }
    }
}
