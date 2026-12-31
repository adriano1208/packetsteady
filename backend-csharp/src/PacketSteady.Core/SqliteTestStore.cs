using Microsoft.Data.Sqlite;

namespace PacketSteady.Core;

public interface ITestStore : IDisposable
{
    void CreateRun(TestRun run);
    void UpdateRun(TestRun run);
    void InsertSamples(string runId, IReadOnlyList<PingSample> samples);
    IReadOnlyList<TestRun> ListRuns(int limit);
    TestRun? GetRun(string id);
    IReadOnlyList<PingSample> GetSamples(string id, int? maxPoints);
    bool DeleteRun(string id);
    int ClearAllRuns(bool clearAliases);
    void MarkStaleRunningAsStopped();
    IReadOnlyList<BssidAlias> ListAliases();
    Dictionary<string, string> GetAliasMap();
    BssidAlias UpsertAlias(string bssid, string alias);
    bool DeleteAlias(string bssid);
}

/// <summary>
/// Embedded SQLite store sharing the exact same schema (`test_runs`, `ping_samples`, `bssid_aliases`)
/// and WAL configuration as the Rust backend so both backends read/write the same `packetsteady.db`.
/// </summary>
public sealed class SqliteTestStore : ITestStore
{
    private readonly SqliteConnection _conn;
    private readonly Lock _gate = new();

    private const string SelectRunCols = """
        id, target_host, resolved_ip, duration_secs, interval_ms, timeout_ms, packet_size_bytes,
        status, started_at_ms, ended_at_ms, sent_count, received_count, dropped_count,
        packet_loss_pct, last_rtt_ms, min_rtt_ms, max_rtt_ms, mean_rtt_ms, std_dev_ms,
        jitter_ms, mean_abs_delta_ms, p50_rtt_ms, p95_rtt_ms, p99_rtt_ms, max_drop_streak,
        protocol, tcp_port, gateway_host, gateway_resolved_ip, mesh_node_host, mesh_node_resolved_ip, wifi_ssid
        """;

    public static SqliteTestStore Open(string path)
    {
        var dir = Path.GetDirectoryName(path);
        if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
        var conn = new SqliteConnection($"Data Source={path};Cache=Shared");
        conn.Open();
        return new SqliteTestStore(conn);
    }

    public static SqliteTestStore InMemory()
    {
        var conn = new SqliteConnection("Data Source=:memory:");
        conn.Open();
        return new SqliteTestStore(conn);
    }

    private SqliteTestStore(SqliteConnection conn)
    {
        _conn = conn;
        InitializeSchema();
    }

    private void InitializeSchema()
    {
        using var cmd = _conn.CreateCommand();
        cmd.CommandText = """
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous = NORMAL;
            PRAGMA foreign_keys = ON;
            PRAGMA busy_timeout = 5000;

            CREATE TABLE IF NOT EXISTS test_runs (
                id                    TEXT PRIMARY KEY,
                target_host           TEXT NOT NULL,
                resolved_ip           TEXT,
                duration_secs         INTEGER,
                interval_ms           INTEGER NOT NULL,
                timeout_ms            INTEGER NOT NULL,
                packet_size_bytes     INTEGER NOT NULL,
                status                TEXT NOT NULL,
                started_at_ms         INTEGER NOT NULL,
                ended_at_ms           INTEGER,
                sent_count            INTEGER NOT NULL DEFAULT 0,
                received_count        INTEGER NOT NULL DEFAULT 0,
                dropped_count         INTEGER NOT NULL DEFAULT 0,
                packet_loss_pct       REAL NOT NULL DEFAULT 0.0,
                last_rtt_ms           REAL,
                min_rtt_ms            REAL,
                max_rtt_ms            REAL,
                mean_rtt_ms           REAL,
                std_dev_ms            REAL,
                jitter_ms             REAL,
                mean_abs_delta_ms     REAL,
                p50_rtt_ms            REAL,
                p95_rtt_ms            REAL,
                p99_rtt_ms            REAL,
                max_drop_streak       INTEGER NOT NULL DEFAULT 0,
                protocol              TEXT NOT NULL DEFAULT 'icmp',
                tcp_port              INTEGER,
                gateway_host          TEXT,
                gateway_resolved_ip   TEXT,
                mesh_node_host        TEXT,
                mesh_node_resolved_ip TEXT,
                wifi_ssid             TEXT
            );

            CREATE TABLE IF NOT EXISTS ping_samples (
                id               INTEGER PRIMARY KEY AUTOINCREMENT,
                run_id           TEXT NOT NULL REFERENCES test_runs(id) ON DELETE CASCADE,
                seq              INTEGER NOT NULL,
                timestamp_ms     INTEGER NOT NULL,
                rtt_ms           REAL,
                status           TEXT NOT NULL,
                ttl              INTEGER,
                error            TEXT,
                gateway_rtt_ms   REAL,
                gateway_status   TEXT,
                mesh_node_rtt_ms REAL,
                mesh_node_status TEXT,
                wifi_bssid       TEXT,
                wifi_signal_dbm  INTEGER,
                wifi_freq_mhz    INTEGER,
                wifi_band        TEXT,
                wifi_tx_mbps     REAL,
                wifi_rx_mbps     REAL
            );

            CREATE TABLE IF NOT EXISTS bssid_aliases (
                bssid          TEXT PRIMARY KEY,
                alias          TEXT NOT NULL,
                updated_at_ms  INTEGER NOT NULL
            );

            CREATE INDEX IF NOT EXISTS idx_samples_run_seq ON ping_samples(run_id, seq);
            CREATE INDEX IF NOT EXISTS idx_runs_started_at ON test_runs(started_at_ms DESC);
            """;
        cmd.ExecuteNonQuery();

        string[] migrations =
        [
            "ALTER TABLE test_runs ADD COLUMN protocol TEXT NOT NULL DEFAULT 'icmp'",
            "ALTER TABLE test_runs ADD COLUMN tcp_port INTEGER",
            "ALTER TABLE test_runs ADD COLUMN gateway_host TEXT",
            "ALTER TABLE test_runs ADD COLUMN gateway_resolved_ip TEXT",
            "ALTER TABLE test_runs ADD COLUMN mesh_node_host TEXT",
            "ALTER TABLE test_runs ADD COLUMN mesh_node_resolved_ip TEXT",
            "ALTER TABLE test_runs ADD COLUMN wifi_ssid TEXT",
            "ALTER TABLE ping_samples ADD COLUMN gateway_rtt_ms REAL",
            "ALTER TABLE ping_samples ADD COLUMN gateway_status TEXT",
            "ALTER TABLE ping_samples ADD COLUMN mesh_node_rtt_ms REAL",
            "ALTER TABLE ping_samples ADD COLUMN mesh_node_status TEXT",
            "ALTER TABLE ping_samples ADD COLUMN wifi_bssid TEXT",
            "ALTER TABLE ping_samples ADD COLUMN wifi_signal_dbm INTEGER",
            "ALTER TABLE ping_samples ADD COLUMN wifi_freq_mhz INTEGER",
            "ALTER TABLE ping_samples ADD COLUMN wifi_band TEXT",
            "ALTER TABLE ping_samples ADD COLUMN wifi_tx_mbps REAL",
            "ALTER TABLE ping_samples ADD COLUMN wifi_rx_mbps REAL",
        ];

        foreach (var sql in migrations)
        {
            try
            {
                using var m = _conn.CreateCommand();
                m.CommandText = sql;
                m.ExecuteNonQuery();
            }
            catch (SqliteException ex) when (ex.Message.Contains("duplicate column", StringComparison.OrdinalIgnoreCase))
            {
                // Already migrated
            }
        }
    }

    public void CreateRun(TestRun run)
    {
        lock (_gate)
        {
            using var cmd = _conn.CreateCommand();
            cmd.CommandText = """
                INSERT INTO test_runs (
                    id, target_host, resolved_ip, duration_secs, interval_ms, timeout_ms,
                    packet_size_bytes, status, started_at_ms, ended_at_ms,
                    sent_count, received_count, dropped_count, packet_loss_pct,
                    last_rtt_ms, min_rtt_ms, max_rtt_ms, mean_rtt_ms, std_dev_ms,
                    jitter_ms, mean_abs_delta_ms, p50_rtt_ms, p95_rtt_ms, p99_rtt_ms, max_drop_streak,
                    protocol, tcp_port, gateway_host, gateway_resolved_ip, mesh_node_host, mesh_node_resolved_ip, wifi_ssid
                ) VALUES (
                    $1, $2, $3, $4, $5, $6,
                    $7, $8, $9, $10,
                    $11, $12, $13, $14,
                    $15, $16, $17, $18, $19,
                    $20, $21, $22, $23, $24, $25,
                    $26, $27, $28, $29, $30, $31, $32
                )
                """;
            AddParam(cmd, "$1", run.Id);
            AddParam(cmd, "$2", run.Config.TargetHost);
            AddParam(cmd, "$3", run.ResolvedIp);
            AddParam(cmd, "$4", run.Config.DurationSecs is { } d ? (long)d : null);
            AddParam(cmd, "$5", (long)run.Config.IntervalMs);
            AddParam(cmd, "$6", (long)run.Config.TimeoutMs);
            AddParam(cmd, "$7", run.Config.PacketSizeBytes);
            AddParam(cmd, "$8", run.Status.ToDb());
            AddParam(cmd, "$9", run.StartedAtMs);
            AddParam(cmd, "$10", run.EndedAtMs);
            AddParam(cmd, "$11", (long)run.Summary.Sent);
            AddParam(cmd, "$12", (long)run.Summary.Received);
            AddParam(cmd, "$13", (long)run.Summary.Dropped);
            AddParam(cmd, "$14", run.Summary.PacketLossPct);
            AddParam(cmd, "$15", run.Summary.LastRttMs);
            AddParam(cmd, "$16", run.Summary.MinRttMs);
            AddParam(cmd, "$17", run.Summary.MaxRttMs);
            AddParam(cmd, "$18", run.Summary.MeanRttMs);
            AddParam(cmd, "$19", run.Summary.StdDevMs);
            AddParam(cmd, "$20", run.Summary.JitterMs);
            AddParam(cmd, "$21", run.Summary.MeanAbsDeltaMs);
            AddParam(cmd, "$22", run.Summary.P50RttMs);
            AddParam(cmd, "$23", run.Summary.P95RttMs);
            AddParam(cmd, "$24", run.Summary.P99RttMs);
            AddParam(cmd, "$25", (long)run.Summary.MaxDropStreak);
            AddParam(cmd, "$26", run.Config.Protocol.ToDb());
            AddParam(cmd, "$27", run.Config.TcpPort);
            AddParam(cmd, "$28", run.Config.GatewayHost);
            AddParam(cmd, "$29", run.GatewayResolvedIp);
            AddParam(cmd, "$30", run.Config.MeshNodeHost);
            AddParam(cmd, "$31", run.MeshNodeResolvedIp);
            AddParam(cmd, "$32", run.WifiSsid);
            cmd.ExecuteNonQuery();
        }
    }

    public void UpdateRun(TestRun run)
    {
        lock (_gate)
        {
            using var cmd = _conn.CreateCommand();
            cmd.CommandText = """
                UPDATE test_runs SET
                    status = $2, ended_at_ms = $3,
                    sent_count = $4, received_count = $5, dropped_count = $6, packet_loss_pct = $7,
                    last_rtt_ms = $8, min_rtt_ms = $9, max_rtt_ms = $10, mean_rtt_ms = $11,
                    std_dev_ms = $12, jitter_ms = $13, mean_abs_delta_ms = $14,
                    p50_rtt_ms = $15, p95_rtt_ms = $16, p99_rtt_ms = $17,
                    max_drop_streak = $18, wifi_ssid = COALESCE($19, wifi_ssid)
                WHERE id = $1
                """;
            AddParam(cmd, "$1", run.Id);
            AddParam(cmd, "$2", run.Status.ToDb());
            AddParam(cmd, "$3", run.EndedAtMs);
            AddParam(cmd, "$4", (long)run.Summary.Sent);
            AddParam(cmd, "$5", (long)run.Summary.Received);
            AddParam(cmd, "$6", (long)run.Summary.Dropped);
            AddParam(cmd, "$7", run.Summary.PacketLossPct);
            AddParam(cmd, "$8", run.Summary.LastRttMs);
            AddParam(cmd, "$9", run.Summary.MinRttMs);
            AddParam(cmd, "$10", run.Summary.MaxRttMs);
            AddParam(cmd, "$11", run.Summary.MeanRttMs);
            AddParam(cmd, "$12", run.Summary.StdDevMs);
            AddParam(cmd, "$13", run.Summary.JitterMs);
            AddParam(cmd, "$14", run.Summary.MeanAbsDeltaMs);
            AddParam(cmd, "$15", run.Summary.P50RttMs);
            AddParam(cmd, "$16", run.Summary.P95RttMs);
            AddParam(cmd, "$17", run.Summary.P99RttMs);
            AddParam(cmd, "$18", (long)run.Summary.MaxDropStreak);
            AddParam(cmd, "$19", run.WifiSsid);
            cmd.ExecuteNonQuery();
        }
    }

    public void InsertSamples(string runId, IReadOnlyList<PingSample> samples)
    {
        if (samples.Count == 0) return;
        lock (_gate)
        {
            using var tx = _conn.BeginTransaction();
            using var cmd = _conn.CreateCommand();
            cmd.Transaction = tx;
            cmd.CommandText = """
                INSERT INTO ping_samples (
                    run_id, seq, timestamp_ms, rtt_ms, status, ttl, error,
                    gateway_rtt_ms, gateway_status, mesh_node_rtt_ms, mesh_node_status,
                    wifi_bssid, wifi_signal_dbm, wifi_freq_mhz, wifi_band, wifi_tx_mbps, wifi_rx_mbps
                ) VALUES (
                    $1, $2, $3, $4, $5, $6, $7,
                    $8, $9, $10, $11,
                    $12, $13, $14, $15, $16, $17
                )
                """;
            var p = Enumerable.Range(1, 17).Select(i => cmd.Parameters.Add($"${i}", SqliteType.Text)).ToArray();

            foreach (var s in samples)
            {
                p[0].Value = runId;
                p[1].Value = (long)s.Seq;
                p[2].Value = s.TimestampMs;
                p[3].Value = (object?)s.RttMs ?? DBNull.Value;
                p[4].Value = s.Status.ToDb();
                p[5].Value = (object?)s.Ttl ?? DBNull.Value;
                p[6].Value = (object?)s.Error ?? DBNull.Value;
                p[7].Value = (object?)s.GatewayRttMs ?? DBNull.Value;
                p[8].Value = (object?)s.GatewayStatus?.ToDb() ?? DBNull.Value;
                p[9].Value = (object?)s.MeshNodeRttMs ?? DBNull.Value;
                p[10].Value = (object?)s.MeshNodeStatus?.ToDb() ?? DBNull.Value;
                p[11].Value = (object?)s.WifiBssid ?? DBNull.Value;
                p[12].Value = (object?)s.WifiSignalDbm ?? DBNull.Value;
                p[13].Value = (object?)s.WifiFreqMhz ?? DBNull.Value;
                p[14].Value = (object?)s.WifiBand ?? DBNull.Value;
                p[15].Value = (object?)s.WifiTxMbps ?? DBNull.Value;
                p[16].Value = (object?)s.WifiRxMbps ?? DBNull.Value;
                cmd.ExecuteNonQuery();
            }
            tx.Commit();
        }
    }

    public IReadOnlyList<TestRun> ListRuns(int limit)
    {
        lock (_gate)
        {
            using var cmd = _conn.CreateCommand();
            cmd.CommandText = $"SELECT {SelectRunCols} FROM test_runs ORDER BY started_at_ms DESC LIMIT $1";
            AddParam(cmd, "$1", limit);
            using var reader = cmd.ExecuteReader();
            List<TestRun> runs = [];
            while (reader.Read()) runs.Add(ReadTestRun(reader));
            return runs;
        }
    }

    public TestRun? GetRun(string id)
    {
        lock (_gate)
        {
            using var cmd = _conn.CreateCommand();
            cmd.CommandText = $"SELECT {SelectRunCols} FROM test_runs WHERE id = $1";
            AddParam(cmd, "$1", id);
            using var reader = cmd.ExecuteReader();
            return reader.Read() ? ReadTestRun(reader) : null;
        }
    }

    public IReadOnlyList<PingSample> GetSamples(string id, int? maxPoints)
    {
        List<PingSample> all = [];
        lock (_gate)
        {
            using var cmd = _conn.CreateCommand();
            cmd.CommandText = """
                SELECT seq, timestamp_ms, rtt_ms, status, ttl, error,
                       gateway_rtt_ms, gateway_status, mesh_node_rtt_ms, mesh_node_status,
                       wifi_bssid, wifi_signal_dbm, wifi_freq_mhz, wifi_band, wifi_tx_mbps, wifi_rx_mbps
                FROM ping_samples
                WHERE run_id = $1
                ORDER BY seq ASC
                """;
            AddParam(cmd, "$1", id);
            using var reader = cmd.ExecuteReader();
            while (reader.Read())
            {
                all.Add(new PingSample(
                    (ulong)reader.GetInt64(0),
                    reader.GetInt64(1),
                    GetNullableDouble(reader, 2),
                    EnumDbExtensions.ParseSampleStatus(reader.GetString(3)),
                    GetNullableInt(reader, 4),
                    GetNullableString(reader, 5),
                    GetNullableDouble(reader, 6),
                    GetNullableString(reader, 7) is { } gwS ? EnumDbExtensions.ParseSampleStatus(gwS) : null,
                    GetNullableDouble(reader, 8),
                    GetNullableString(reader, 9) is { } nS ? EnumDbExtensions.ParseSampleStatus(nS) : null,
                    GetNullableString(reader, 10),
                    GetNullableInt(reader, 11),
                    GetNullableInt(reader, 12),
                    GetNullableString(reader, 13),
                    GetNullableDouble(reader, 14),
                    GetNullableDouble(reader, 15)));
            }
        }

        return maxPoints is > 0 and var lim && all.Count > lim
            ? DownsamplePreservingAnomalies(all, lim)
            : all;
    }

    public bool DeleteRun(string id)
    {
        lock (_gate)
        {
            using var cmd = _conn.CreateCommand();
            cmd.CommandText = "DELETE FROM test_runs WHERE id = $1";
            AddParam(cmd, "$1", id);
            return cmd.ExecuteNonQuery() > 0;
        }
    }

    public int ClearAllRuns(bool clearAliases)
    {
        lock (_gate)
        {
            using var tx = _conn.BeginTransaction();
            int deleted;
            using (var cmd = _conn.CreateCommand())
            {
                cmd.Transaction = tx;
                cmd.CommandText = "DELETE FROM test_runs";
                deleted = cmd.ExecuteNonQuery();
            }
            if (clearAliases)
            {
                using var cmd = _conn.CreateCommand();
                cmd.Transaction = tx;
                cmd.CommandText = "DELETE FROM bssid_aliases";
                cmd.ExecuteNonQuery();
            }
            tx.Commit();

            using (var ck = _conn.CreateCommand())
            {
                ck.CommandText = "PRAGMA wal_checkpoint(TRUNCATE);";
                ck.ExecuteNonQuery();
            }
            return deleted;
        }
    }

    public void MarkStaleRunningAsStopped()
    {
        lock (_gate)
        {
            using var cmd = _conn.CreateCommand();
            cmd.CommandText = "UPDATE test_runs SET status = 'stopped', ended_at_ms = COALESCE(ended_at_ms, $1) WHERE status = 'running'";
            AddParam(cmd, "$1", DateTimeOffset.UtcNow.ToUnixTimeMilliseconds());
            cmd.ExecuteNonQuery();
        }
    }

    public IReadOnlyList<BssidAlias> ListAliases()
    {
        lock (_gate)
        {
            using var cmd = _conn.CreateCommand();
            cmd.CommandText = "SELECT bssid, alias, updated_at_ms FROM bssid_aliases ORDER BY alias ASC";
            using var reader = cmd.ExecuteReader();
            List<BssidAlias> list = [];
            while (reader.Read())
                list.Add(new BssidAlias(reader.GetString(0), reader.GetString(1), reader.GetInt64(2)));
            return list;
        }
    }

    public Dictionary<string, string> GetAliasMap() =>
        ListAliases().ToDictionary(a => a.Bssid, a => a.Alias, StringComparer.OrdinalIgnoreCase);

    public BssidAlias UpsertAlias(string bssid, string alias)
    {
        var normBssid = (bssid ?? string.Empty).Trim().ToUpperInvariant();
        var cleanAlias = (alias ?? string.Empty).Trim();
        if (string.IsNullOrEmpty(normBssid) || string.IsNullOrEmpty(cleanAlias))
            throw new CoreException(CoreErrorKind.InvalidConfig, "BSSID and alias cannot be empty");

        var now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        lock (_gate)
        {
            using var cmd = _conn.CreateCommand();
            cmd.CommandText = """
                INSERT INTO bssid_aliases (bssid, alias, updated_at_ms) VALUES ($1, $2, $3)
                ON CONFLICT(bssid) DO UPDATE SET alias = excluded.alias, updated_at_ms = excluded.updated_at_ms
                """;
            AddParam(cmd, "$1", normBssid);
            AddParam(cmd, "$2", cleanAlias);
            AddParam(cmd, "$3", now);
            cmd.ExecuteNonQuery();
        }
        return new BssidAlias(normBssid, cleanAlias, now);
    }

    public bool DeleteAlias(string bssid)
    {
        lock (_gate)
        {
            using var cmd = _conn.CreateCommand();
            cmd.CommandText = "DELETE FROM bssid_aliases WHERE bssid = $1";
            AddParam(cmd, "$1", bssid.Trim().ToUpperInvariant());
            return cmd.ExecuteNonQuery() > 0;
        }
    }

    public static IReadOnlyList<PingSample> DownsamplePreservingAnomalies(IReadOnlyList<PingSample> samples, int maxPoints)
    {
        if (samples.Count <= maxPoints || maxPoints < 4) return samples;

        var numBuckets = Math.Max(1, maxPoints / 2);
        var bucketSize = Math.Max(1, (int)Math.Ceiling((double)samples.Count / numBuckets));
        List<PingSample> output = new(maxPoints);
        string? lastBssid = null;

        for (var start = 0; start < samples.Count; start += bucketSize)
        {
            var end = Math.Min(samples.Count, start + bucketSize);
            int? minIdx = null, maxIdx = null, firstDrop = null, roamIdx = null;

            for (var i = start; i < end; i++)
            {
                var s = samples[i];
                if (s.WifiBssid is { } b)
                {
                    if (lastBssid is not null && lastBssid != b && roamIdx is null) roamIdx = i;
                    lastBssid = b;
                }

                if (s.Status != SampleStatus.Ok || s.RttMs is null)
                {
                    firstDrop ??= i;
                }
                else
                {
                    var rtt = s.RttMs.Value;
                    if (minIdx is null || rtt < (samples[minIdx.Value].RttMs ?? double.MaxValue)) minIdx = i;
                    if (maxIdx is null || rtt > (samples[maxIdx.Value].RttMs ?? double.MinValue)) maxIdx = i;
                }
            }

            List<int> picked = [];
            foreach (var c in new[] { roamIdx, firstDrop, minIdx, maxIdx })
            {
                if (c is { } idx && !picked.Contains(idx)) picked.Add(idx);
            }
            picked.Sort();
            foreach (var idx in picked) output.Add(samples[idx]);
        }

        return output;
    }

    private static TestRun ReadTestRun(SqliteDataReader r)
    {
        var sent = (ulong)Math.Max(0, r.GetInt64(10));
        var recv = (ulong)Math.Max(0, r.GetInt64(11));
        var drop = (ulong)Math.Max(0, r.GetInt64(12));
        var lossPct = r.GetDouble(13);
        var lastRtt = GetNullableDouble(r, 14);
        var minRtt = GetNullableDouble(r, 15);
        var maxRtt = GetNullableDouble(r, 16);
        var meanRtt = GetNullableDouble(r, 17);
        var stdDev = GetNullableDouble(r, 18);
        var jitter = GetNullableDouble(r, 19);
        var meanDelta = GetNullableDouble(r, 20);
        var p50 = GetNullableDouble(r, 21);
        var p95 = GetNullableDouble(r, 22);
        var p99 = GetNullableDouble(r, 23);
        var maxStreak = (ulong)Math.Max(0, r.GetInt64(24));

        var grade = StatisticsEngine.ComputeGrade(sent, recv, lossPct, jitter, stdDev, maxStreak);
        var summary = new StabilitySummary(
            sent, recv, drop, lossPct,
            lastRtt, minRtt, maxRtt, meanRtt, stdDev, jitter, meanDelta,
            p50, p95, p99, 0, maxStreak, grade, StabilityRating.Empty);
        summary = summary with { Rating = StabilityScoring.ComputeRating(summary, null) };

        var config = new TestConfig
        {
            TargetHost = r.GetString(1),
            DurationSecs = GetNullableLong(r, 3) is { } d ? (ulong)d : null,
            IntervalMs = (ulong)r.GetInt64(4),
            TimeoutMs = (ulong)r.GetInt64(5),
            PacketSizeBytes = (int)r.GetInt64(6),
            Protocol = EnumDbExtensions.ParseProtocol(r.GetString(25)),
            TcpPort = GetNullableInt(r, 26),
            GatewayHost = GetNullableString(r, 27),
            MeshNodeHost = GetNullableString(r, 29),
        };

        return new TestRun(
            r.GetString(0),
            config,
            GetNullableString(r, 2),
            GetNullableString(r, 28),
            GetNullableString(r, 30),
            GetNullableString(r, 31),
            EnumDbExtensions.ParseTestStatus(r.GetString(7)),
            r.GetInt64(8),
            GetNullableLong(r, 9),
            summary);
    }

    private static void AddParam(SqliteCommand cmd, string name, object? value) =>
        cmd.Parameters.AddWithValue(name, value ?? DBNull.Value);

    private static string? GetNullableString(SqliteDataReader r, int i) => r.IsDBNull(i) ? null : r.GetString(i);
    private static double? GetNullableDouble(SqliteDataReader r, int i) => r.IsDBNull(i) ? null : r.GetDouble(i);
    private static int? GetNullableInt(SqliteDataReader r, int i) => r.IsDBNull(i) ? null : r.GetInt32(i);
    private static long? GetNullableLong(SqliteDataReader r, int i) => r.IsDBNull(i) ? null : r.GetInt64(i);

    public void Dispose() => _conn.Dispose();
}
