use std::collections::HashMap;
use std::path::Path;
use std::sync::Mutex;

use rusqlite::{params, Connection, OptionalExtension};

use crate::error::CoreError;
use crate::models::{
    PingSample, ProbeProtocol, SampleStatus, StabilitySummary, TestConfig, TestRun, TestStatus,
};
use crate::scoring::{compute_rating, StabilityRating};
use crate::stats::compute_grade;
use crate::wifi::BssidAlias;

/// Persistence boundary for test runs, samples, and custom mesh node BSSID aliases.
pub trait TestStore: Send + Sync {
    fn create_run(&self, run: &TestRun) -> Result<(), CoreError>;
    fn update_run(&self, run: &TestRun) -> Result<(), CoreError>;
    fn insert_samples(&self, run_id: &str, samples: &[PingSample]) -> Result<(), CoreError>;
    fn list_runs(&self, limit: usize) -> Result<Vec<TestRun>, CoreError>;
    fn get_run(&self, id: &str) -> Result<Option<TestRun>, CoreError>;
    fn get_samples(&self, id: &str, max_points: Option<usize>) -> Result<Vec<PingSample>, CoreError>;
    fn delete_run(&self, id: &str) -> Result<bool, CoreError>;
    fn clear_all_runs(&self, clear_aliases: bool) -> Result<usize, CoreError>;
    fn mark_stale_running_as_stopped(&self) -> Result<(), CoreError>;
    fn list_aliases(&self) -> Result<Vec<BssidAlias>, CoreError>;
    fn alias_map(&self) -> Result<HashMap<String, String>, CoreError>;
    fn upsert_alias(&self, bssid: &str, alias: &str) -> Result<BssidAlias, CoreError>;
    fn delete_alias(&self, bssid: &str) -> Result<bool, CoreError>;
}

/// Embedded SQLite store configured with WAL mode for fast, safe concurrent reads & writes.
pub struct SqliteTestStore {
    conn: Mutex<Connection>,
}

impl SqliteTestStore {
    fn lock_conn(&self) -> std::sync::MutexGuard<'_, Connection> {
        self.conn.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub fn open<P: AsRef<Path>>(path: P) -> Result<Self, CoreError> {
        if let Some(parent) = path.as_ref().parent() {
            if !parent.as_os_str().is_empty() {
                std::fs::create_dir_all(parent)
                    .map_err(|e| CoreError::Storage(format!("Failed to create DB dir: {e}")))?;
            }
        }
        let conn = Connection::open(path)
            .map_err(|e| CoreError::Storage(format!("Failed to open SQLite DB: {e}")))?;
        Self::init(conn)
    }

    pub fn in_memory() -> Result<Self, CoreError> {
        let conn = Connection::open_in_memory()
            .map_err(|e| CoreError::Storage(format!("Failed to open in-memory SQLite: {e}")))?;
        Self::init(conn)
    }

    fn init(conn: Connection) -> Result<Self, CoreError> {
        conn.execute_batch(
            "
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous = NORMAL;
            PRAGMA foreign_keys = ON;
            PRAGMA busy_timeout = 5000;
            PRAGMA cache_size = -4000;
            PRAGMA temp_store = MEMORY;
            PRAGMA wal_autocheckpoint = 1000;

            CREATE TABLE IF NOT EXISTS test_runs (
                id                  TEXT PRIMARY KEY,
                target_host         TEXT NOT NULL,
                resolved_ip         TEXT,
                duration_secs       INTEGER,
                interval_ms         INTEGER NOT NULL,
                timeout_ms          INTEGER NOT NULL,
                packet_size_bytes   INTEGER NOT NULL,
                status              TEXT NOT NULL,
                started_at_ms       INTEGER NOT NULL,
                ended_at_ms         INTEGER,
                sent_count          INTEGER NOT NULL DEFAULT 0,
                received_count      INTEGER NOT NULL DEFAULT 0,
                dropped_count       INTEGER NOT NULL DEFAULT 0,
                packet_loss_pct     REAL NOT NULL DEFAULT 0.0,
                last_rtt_ms         REAL,
                min_rtt_ms          REAL,
                max_rtt_ms          REAL,
                mean_rtt_ms         REAL,
                std_dev_ms          REAL,
                jitter_ms           REAL,
                mean_abs_delta_ms   REAL,
                p50_rtt_ms          REAL,
                p95_rtt_ms          REAL,
                p99_rtt_ms          REAL,
                max_drop_streak     INTEGER NOT NULL DEFAULT 0,
                protocol            TEXT NOT NULL DEFAULT 'icmp',
                tcp_port            INTEGER,
                gateway_host        TEXT,
                gateway_resolved_ip TEXT,
                mesh_node_host      TEXT,
                mesh_node_resolved_ip TEXT,
                wifi_ssid           TEXT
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
            ",
        )
        .map_err(|e| CoreError::Storage(format!("Failed to initialize schema: {e}")))?;

        // Additive migrations for existing v1 databases (ignores "duplicate column name")
        let migrations = [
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
        for sql in migrations {
            if let Err(e) = conn.execute(sql, []) {
                let msg = e.to_string().to_lowercase();
                if !msg.contains("duplicate column") {
                    return Err(CoreError::Storage(format!("Migration failed ({sql}): {e}")));
                }
            }
        }

        Ok(Self {
            conn: Mutex::new(conn),
        })
    }
}

fn row_to_test_run(row: &rusqlite::Row<'_>) -> rusqlite::Result<TestRun> {
    let duration_secs: Option<i64> = row.get(3)?;
    let sent: i64 = row.get(10)?;
    let received: i64 = row.get(11)?;
    let dropped: i64 = row.get(12)?;
    let packet_loss_pct: f64 = row.get(13)?;
    let last_rtt_ms: Option<f64> = row.get(14)?;
    let min_rtt_ms: Option<f64> = row.get(15)?;
    let max_rtt_ms: Option<f64> = row.get(16)?;
    let mean_rtt_ms: Option<f64> = row.get(17)?;
    let std_dev_ms: Option<f64> = row.get(18)?;
    let jitter_ms: Option<f64> = row.get(19)?;
    let mean_abs_delta_ms: Option<f64> = row.get(20)?;
    let p50_rtt_ms: Option<f64> = row.get(21)?;
    let p95_rtt_ms: Option<f64> = row.get(22)?;
    let p99_rtt_ms: Option<f64> = row.get(23)?;
    let max_drop_streak: i64 = row.get(24)?;
    let protocol_str: String = row.get(25)?;
    let tcp_port: Option<i64> = row.get(26)?;
    let gateway_host: Option<String> = row.get(27)?;
    let gateway_resolved_ip: Option<String> = row.get(28)?;
    let mesh_node_host: Option<String> = row.get(29)?;
    let mesh_node_resolved_ip: Option<String> = row.get(30)?;
    let wifi_ssid: Option<String> = row.get(31)?;

    let grade = compute_grade(
        sent.max(0) as u64,
        received.max(0) as u64,
        packet_loss_pct,
        jitter_ms,
        std_dev_ms,
        max_drop_streak.max(0) as u64,
    );

    let mut summary = StabilitySummary {
        sent: sent.max(0) as u64,
        received: received.max(0) as u64,
        dropped: dropped.max(0) as u64,
        packet_loss_pct,
        last_rtt_ms,
        min_rtt_ms,
        max_rtt_ms,
        mean_rtt_ms,
        std_dev_ms,
        jitter_ms,
        mean_abs_delta_ms,
        p50_rtt_ms,
        p95_rtt_ms,
        p99_rtt_ms,
        current_drop_streak: 0,
        max_drop_streak: max_drop_streak.max(0) as u64,
        grade,
        rating: StabilityRating::default(),
    };
    summary.rating = compute_rating(&summary, None);

    Ok(TestRun {
        id: row.get(0)?,
        config: TestConfig {
            target_host: row.get(1)?,
            duration_secs: duration_secs.map(|d| d as u64),
            interval_ms: row.get::<_, i64>(4)? as u64,
            timeout_ms: row.get::<_, i64>(5)? as u64,
            packet_size_bytes: row.get::<_, i64>(6)? as usize,
            protocol: ProbeProtocol::from_db(&protocol_str),
            tcp_port: tcp_port.map(|p| p as u16),
            gateway_host,
            mesh_node_host,
        },
        resolved_ip: row.get(2)?,
        gateway_resolved_ip,
        mesh_node_resolved_ip,
        wifi_ssid,
        status: TestStatus::from_db(&row.get::<_, String>(7)?),
        started_at_ms: row.get(8)?,
        ended_at_ms: row.get(9)?,
        summary,
    })
}

const SELECT_RUN_COLS: &str = "
    id, target_host, resolved_ip, duration_secs, interval_ms, timeout_ms, packet_size_bytes,
    status, started_at_ms, ended_at_ms, sent_count, received_count, dropped_count,
    packet_loss_pct, last_rtt_ms, min_rtt_ms, max_rtt_ms, mean_rtt_ms, std_dev_ms,
    jitter_ms, mean_abs_delta_ms, p50_rtt_ms, p95_rtt_ms, p99_rtt_ms, max_drop_streak,
    protocol, tcp_port, gateway_host, gateway_resolved_ip, mesh_node_host, mesh_node_resolved_ip, wifi_ssid
";

impl TestStore for SqliteTestStore {
    fn create_run(&self, run: &TestRun) -> Result<(), CoreError> {
        let conn = self.lock_conn();
        conn.execute(
            "INSERT INTO test_runs (
                id, target_host, resolved_ip, duration_secs, interval_ms, timeout_ms,
                packet_size_bytes, status, started_at_ms, ended_at_ms,
                sent_count, received_count, dropped_count, packet_loss_pct,
                last_rtt_ms, min_rtt_ms, max_rtt_ms, mean_rtt_ms, std_dev_ms,
                jitter_ms, mean_abs_delta_ms, p50_rtt_ms, p95_rtt_ms, p99_rtt_ms, max_drop_streak,
                protocol, tcp_port, gateway_host, gateway_resolved_ip, mesh_node_host, mesh_node_resolved_ip, wifi_ssid
            ) VALUES (
                ?1, ?2, ?3, ?4, ?5, ?6,
                ?7, ?8, ?9, ?10,
                ?11, ?12, ?13, ?14,
                ?15, ?16, ?17, ?18, ?19,
                ?20, ?21, ?22, ?23, ?24, ?25,
                ?26, ?27, ?28, ?29, ?30, ?31, ?32
            )",
            params![
                run.id,
                run.config.target_host,
                run.resolved_ip,
                run.config.duration_secs.map(|d| d as i64),
                run.config.interval_ms as i64,
                run.config.timeout_ms as i64,
                run.config.packet_size_bytes as i64,
                run.status.as_str(),
                run.started_at_ms,
                run.ended_at_ms,
                run.summary.sent as i64,
                run.summary.received as i64,
                run.summary.dropped as i64,
                run.summary.packet_loss_pct,
                run.summary.last_rtt_ms,
                run.summary.min_rtt_ms,
                run.summary.max_rtt_ms,
                run.summary.mean_rtt_ms,
                run.summary.std_dev_ms,
                run.summary.jitter_ms,
                run.summary.mean_abs_delta_ms,
                run.summary.p50_rtt_ms,
                run.summary.p95_rtt_ms,
                run.summary.p99_rtt_ms,
                run.summary.max_drop_streak as i64,
                run.config.protocol.as_str(),
                run.config.tcp_port.map(|p| p as i64),
                run.config.gateway_host,
                run.gateway_resolved_ip,
                run.config.mesh_node_host,
                run.mesh_node_resolved_ip,
                run.wifi_ssid,
            ],
        )
        .map_err(|e| CoreError::Storage(format!("Failed to insert test run: {e}")))?;
        Ok(())
    }

    fn update_run(&self, run: &TestRun) -> Result<(), CoreError> {
        let conn = self.lock_conn();
        conn.execute(
            "UPDATE test_runs SET
                status = ?2,
                ended_at_ms = ?3,
                sent_count = ?4,
                received_count = ?5,
                dropped_count = ?6,
                packet_loss_pct = ?7,
                last_rtt_ms = ?8,
                min_rtt_ms = ?9,
                max_rtt_ms = ?10,
                mean_rtt_ms = ?11,
                std_dev_ms = ?12,
                jitter_ms = ?13,
                mean_abs_delta_ms = ?14,
                p50_rtt_ms = ?15,
                p95_rtt_ms = ?16,
                p99_rtt_ms = ?17,
                max_drop_streak = ?18,
                wifi_ssid = COALESCE(?19, wifi_ssid)
            WHERE id = ?1",
            params![
                run.id,
                run.status.as_str(),
                run.ended_at_ms,
                run.summary.sent as i64,
                run.summary.received as i64,
                run.summary.dropped as i64,
                run.summary.packet_loss_pct,
                run.summary.last_rtt_ms,
                run.summary.min_rtt_ms,
                run.summary.max_rtt_ms,
                run.summary.mean_rtt_ms,
                run.summary.std_dev_ms,
                run.summary.jitter_ms,
                run.summary.mean_abs_delta_ms,
                run.summary.p50_rtt_ms,
                run.summary.p95_rtt_ms,
                run.summary.p99_rtt_ms,
                run.summary.max_drop_streak as i64,
                run.wifi_ssid,
            ],
        )
        .map_err(|e| CoreError::Storage(format!("Failed to update test run: {e}")))?;
        Ok(())
    }

    fn insert_samples(&self, run_id: &str, samples: &[PingSample]) -> Result<(), CoreError> {
        if samples.is_empty() {
            return Ok(());
        }
        let mut conn = self.lock_conn();
        let tx = conn
            .transaction()
            .map_err(|e| CoreError::Storage(format!("Failed to start transaction: {e}")))?;
        {
            let mut stmt = tx
                .prepare_cached(
                    "INSERT INTO ping_samples (
                        run_id, seq, timestamp_ms, rtt_ms, status, ttl, error,
                        gateway_rtt_ms, gateway_status, mesh_node_rtt_ms, mesh_node_status,
                        wifi_bssid, wifi_signal_dbm, wifi_freq_mhz, wifi_band, wifi_tx_mbps, wifi_rx_mbps
                     ) VALUES (
                        ?1, ?2, ?3, ?4, ?5, ?6, ?7,
                        ?8, ?9, ?10, ?11,
                        ?12, ?13, ?14, ?15, ?16, ?17
                     )",
                )
                .map_err(|e| CoreError::Storage(format!("Failed to prepare sample insert: {e}")))?;

            for s in samples {
                stmt.execute(params![
                    run_id,
                    s.seq as i64,
                    s.timestamp_ms,
                    s.rtt_ms,
                    s.status.as_str(),
                    s.ttl.map(|t| t as i64),
                    s.error,
                    s.gateway_rtt_ms,
                    s.gateway_status.map(|st| st.as_str()),
                    s.mesh_node_rtt_ms,
                    s.mesh_node_status.map(|st| st.as_str()),
                    s.wifi_bssid,
                    s.wifi_signal_dbm,
                    s.wifi_freq_mhz.map(|f| f as i64),
                    s.wifi_band,
                    s.wifi_tx_mbps,
                    s.wifi_rx_mbps,
                ])
                .map_err(|e| CoreError::Storage(format!("Failed to insert sample: {e}")))?;
            }
        }
        tx.commit()
            .map_err(|e| CoreError::Storage(format!("Failed to commit samples: {e}")))?;
        Ok(())
    }

    fn list_runs(&self, limit: usize) -> Result<Vec<TestRun>, CoreError> {
        let conn = self.lock_conn();
        let sql = format!(
            "SELECT {SELECT_RUN_COLS} FROM test_runs ORDER BY started_at_ms DESC LIMIT ?1"
        );
        let mut stmt = conn
            .prepare(&sql)
            .map_err(|e| CoreError::Storage(format!("Failed to prepare list_runs: {e}")))?;
        let rows = stmt
            .query_map(params![limit as i64], row_to_test_run)
            .map_err(|e| CoreError::Storage(format!("Failed to query runs: {e}")))?;

        let mut runs = Vec::new();
        for row in rows {
            runs.push(row.map_err(|e| CoreError::Storage(format!("Row decode error: {e}")))?);
        }
        Ok(runs)
    }

    fn get_run(&self, id: &str) -> Result<Option<TestRun>, CoreError> {
        let conn = self.lock_conn();
        let sql = format!("SELECT {SELECT_RUN_COLS} FROM test_runs WHERE id = ?1");
        conn.query_row(&sql, params![id], row_to_test_run)
            .optional()
            .map_err(|e| CoreError::Storage(format!("Failed to fetch run: {e}")))
    }

    fn get_samples(&self, id: &str, max_points: Option<usize>) -> Result<Vec<PingSample>, CoreError> {
        let conn = self.lock_conn();
        let mut stmt = conn
            .prepare(
                "SELECT seq, timestamp_ms, rtt_ms, status, ttl, error,
                        gateway_rtt_ms, gateway_status, mesh_node_rtt_ms, mesh_node_status,
                        wifi_bssid, wifi_signal_dbm, wifi_freq_mhz, wifi_band, wifi_tx_mbps, wifi_rx_mbps
                 FROM ping_samples
                 WHERE run_id = ?1
                 ORDER BY seq ASC",
            )
            .map_err(|e| CoreError::Storage(format!("Failed to prepare get_samples: {e}")))?;

        let rows = stmt
            .query_map(params![id], |row| {
                let ttl: Option<i64> = row.get(4)?;
                let gw_status: Option<String> = row.get(7)?;
                let node_status: Option<String> = row.get(9)?;
                let freq: Option<i64> = row.get(12)?;
                Ok(PingSample {
                    seq: row.get::<_, i64>(0)? as u64,
                    timestamp_ms: row.get(1)?,
                    rtt_ms: row.get(2)?,
                    status: SampleStatus::from_db(&row.get::<_, String>(3)?),
                    ttl: ttl.map(|t| t as u8),
                    error: row.get(5)?,
                    gateway_rtt_ms: row.get(6)?,
                    gateway_status: gw_status.as_deref().map(SampleStatus::from_db),
                    mesh_node_rtt_ms: row.get(8)?,
                    mesh_node_status: node_status.as_deref().map(SampleStatus::from_db),
                    wifi_bssid: row.get(10)?,
                    wifi_signal_dbm: row.get(11)?,
                    wifi_freq_mhz: freq.map(|f| f as u32),
                    wifi_band: row.get(13)?,
                    wifi_tx_mbps: row.get(14)?,
                    wifi_rx_mbps: row.get(15)?,
                })
            })
            .map_err(|e| CoreError::Storage(format!("Failed to query samples: {e}")))?;

        let mut all = Vec::new();
        for row in rows {
            all.push(row.map_err(|e| CoreError::Storage(format!("Sample decode error: {e}")))?);
        }

        match max_points {
            Some(limit) if limit > 0 && all.len() > limit => {
                Ok(downsample_preserving_anomalies(&all, limit))
            }
            _ => Ok(all),
        }
    }

    fn delete_run(&self, id: &str) -> Result<bool, CoreError> {
        let conn = self.lock_conn();
        let affected = conn
            .execute("DELETE FROM test_runs WHERE id = ?1", params![id])
            .map_err(|e| CoreError::Storage(format!("Failed to delete run: {e}")))?;
        Ok(affected > 0)
    }

    fn clear_all_runs(&self, clear_aliases: bool) -> Result<usize, CoreError> {
        let mut conn = self.lock_conn();
        let tx = conn
            .transaction()
            .map_err(|e| CoreError::Storage(format!("Failed to start clear transaction: {e}")))?;
        let deleted = tx
            .execute("DELETE FROM test_runs", [])
            .map_err(|e| CoreError::Storage(format!("Failed to clear test runs: {e}")))?;
        if clear_aliases {
            tx.execute("DELETE FROM bssid_aliases", [])
                .map_err(|e| CoreError::Storage(format!("Failed to clear BSSID aliases: {e}")))?;
        }
        tx.commit()
            .map_err(|e| CoreError::Storage(format!("Failed to commit clear transaction: {e}")))?;
        let _ = conn.execute_batch("PRAGMA wal_checkpoint(TRUNCATE);");
        Ok(deleted)
    }

    fn mark_stale_running_as_stopped(&self) -> Result<(), CoreError> {
        let conn = self.lock_conn();
        let now = chrono::Utc::now().timestamp_millis();
        conn.execute(
            "UPDATE test_runs SET status = 'stopped', ended_at_ms = COALESCE(ended_at_ms, ?1)
             WHERE status = 'running'",
            params![now],
        )
        .map_err(|e| CoreError::Storage(format!("Failed to clean stale runs: {e}")))?;
        Ok(())
    }

    fn list_aliases(&self) -> Result<Vec<BssidAlias>, CoreError> {
        let conn = self.lock_conn();
        let mut stmt = conn
            .prepare("SELECT bssid, alias, updated_at_ms FROM bssid_aliases ORDER BY alias ASC")
            .map_err(|e| CoreError::Storage(format!("Failed to prepare list_aliases: {e}")))?;
        let rows = stmt
            .query_map([], |row| {
                Ok(BssidAlias {
                    bssid: row.get(0)?,
                    alias: row.get(1)?,
                    updated_at_ms: row.get(2)?,
                })
            })
            .map_err(|e| CoreError::Storage(format!("Failed to query aliases: {e}")))?;

        let mut list = Vec::new();
        for r in rows {
            list.push(r.map_err(|e| CoreError::Storage(format!("Alias decode error: {e}")))?);
        }
        Ok(list)
    }

    fn alias_map(&self) -> Result<HashMap<String, String>, CoreError> {
        let list = self.list_aliases()?;
        Ok(list.into_iter().map(|a| (a.bssid, a.alias)).collect())
    }

    fn upsert_alias(&self, bssid: &str, alias: &str) -> Result<BssidAlias, CoreError> {
        let norm_bssid = bssid.trim().to_uppercase();
        let clean_alias = alias.trim().to_string();
        if norm_bssid.is_empty() || clean_alias.is_empty() {
            return Err(CoreError::InvalidConfig(
                "BSSID and alias cannot be empty".into(),
            ));
        }
        let now = chrono::Utc::now().timestamp_millis();
        let conn = self.lock_conn();
        conn.execute(
            "INSERT INTO bssid_aliases (bssid, alias, updated_at_ms) VALUES (?1, ?2, ?3)
             ON CONFLICT(bssid) DO UPDATE SET alias = excluded.alias, updated_at_ms = excluded.updated_at_ms",
            params![norm_bssid, clean_alias, now],
        )
        .map_err(|e| CoreError::Storage(format!("Failed to save BSSID alias: {e}")))?;
        Ok(BssidAlias {
            bssid: norm_bssid,
            alias: clean_alias,
            updated_at_ms: now,
        })
    }

    fn delete_alias(&self, bssid: &str) -> Result<bool, CoreError> {
        let norm_bssid = bssid.trim().to_uppercase();
        let conn = self.lock_conn();
        let affected = conn
            .execute("DELETE FROM bssid_aliases WHERE bssid = ?1", params![norm_bssid])
            .map_err(|e| CoreError::Storage(format!("Failed to delete BSSID alias: {e}")))?;
        Ok(affected > 0)
    }
}

/// Anomaly-preserving downsampling for long multi-hour runs:
/// Keeps dropped packets, Wi-Fi BSSID roam transitions, and local min/max RTT in each bucket.
pub fn downsample_preserving_anomalies(samples: &[PingSample], max_points: usize) -> Vec<PingSample> {
    if samples.len() <= max_points || max_points < 4 {
        return samples.to_vec();
    }

    let num_buckets = (max_points / 2).max(1);
    let bucket_size = (samples.len() as f64 / num_buckets as f64).ceil() as usize;
    let mut out = Vec::with_capacity(max_points);
    let mut last_bssid: Option<String> = None;

    for chunk in samples.chunks(bucket_size.max(1)) {
        let mut min_idx: Option<usize> = None;
        let mut max_idx: Option<usize> = None;
        let mut first_drop: Option<usize> = None;
        let mut roam_idx: Option<usize> = None;

        for (i, s) in chunk.iter().enumerate() {
            if let Some(ref b) = s.wifi_bssid {
                if last_bssid.as_ref().is_some_and(|prev| prev != b) && roam_idx.is_none() {
                    roam_idx = Some(i);
                }
                last_bssid = Some(b.clone());
            }

            if s.status != SampleStatus::Ok || s.rtt_ms.is_none() {
                if first_drop.is_none() {
                    first_drop = Some(i);
                }
            } else if let Some(rtt) = s.rtt_ms {
                if min_idx.map_or(true, |idx| rtt < chunk[idx].rtt_ms.unwrap_or(f64::MAX)) {
                    min_idx = Some(i);
                }
                if max_idx.map_or(true, |idx| rtt > chunk[idx].rtt_ms.unwrap_or(f64::MIN)) {
                    max_idx = Some(i);
                }
            }
        }

        let mut picked = Vec::with_capacity(4);
        for candidate in [roam_idx, first_drop, min_idx, max_idx].into_iter().flatten() {
            if !picked.contains(&candidate) {
                picked.push(candidate);
            }
        }
        picked.sort_unstable();
        for i in picked {
            out.push(chunk[i].clone());
        }
    }

    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trips_runs_samples_and_bssid_aliases_in_sqlite() {
        let store = SqliteTestStore::in_memory().unwrap();
        let run = TestRun {
            id: "run-1".into(),
            config: TestConfig {
                target_host: "1.1.1.1".into(),
                duration_secs: Some(60),
                interval_ms: 1000,
                timeout_ms: 1500,
                packet_size_bytes: 32,
                protocol: ProbeProtocol::Icmp,
                tcp_port: None,
                gateway_host: Some("192.168.50.1".into()),
                mesh_node_host: Some("192.168.50.20".into()),
            },
            resolved_ip: Some("1.1.1.1".into()),
            gateway_resolved_ip: Some("192.168.50.1".into()),
            mesh_node_resolved_ip: Some("192.168.50.20".into()),
            wifi_ssid: Some("C&A_5".into()),
            status: TestStatus::Running,
            started_at_ms: 1_700_000_000_000,
            ended_at_ms: None,
            summary: StabilitySummary::default(),
        };

        store.create_run(&run).unwrap();
        store
            .insert_samples(
                "run-1",
                &[
                    PingSample {
                        seq: 1,
                        timestamp_ms: 1_700_000_001_000,
                        rtt_ms: Some(11.5),
                        status: SampleStatus::Ok,
                        ttl: Some(58),
                        error: None,
                        gateway_rtt_ms: Some(2.4),
                        gateway_status: Some(SampleStatus::Ok),
                        mesh_node_rtt_ms: Some(1.2),
                        mesh_node_status: Some(SampleStatus::Ok),
                        wifi_bssid: Some("18:31:BF:36:EC:5C".into()),
                        wifi_signal_dbm: Some(-39),
                        wifi_freq_mhz: Some(5180),
                        wifi_band: Some("5 GHz".into()),
                        wifi_tx_mbps: Some(200.0),
                        wifi_rx_mbps: Some(200.0),
                    },
                    PingSample {
                        seq: 2,
                        timestamp_ms: 1_700_000_002_000,
                        rtt_ms: None,
                        status: SampleStatus::Timeout,
                        ttl: None,
                        error: Some("Timed out".into()),
                        gateway_rtt_ms: Some(2.5),
                        gateway_status: Some(SampleStatus::Ok),
                        mesh_node_rtt_ms: Some(1.3),
                        mesh_node_status: Some(SampleStatus::Ok),
                        wifi_bssid: Some("18:31:BF:36:EC:5C".into()),
                        wifi_signal_dbm: Some(-40),
                        wifi_freq_mhz: Some(5180),
                        wifi_band: Some("5 GHz".into()),
                        wifi_tx_mbps: Some(200.0),
                        wifi_rx_mbps: Some(200.0),
                    },
                ],
            )
            .unwrap();

        let fetched = store.get_run("run-1").unwrap().unwrap();
        assert_eq!(fetched.config.gateway_host.as_deref(), Some("192.168.50.1"));
        let samples = store.get_samples("run-1", None).unwrap();
        assert_eq!(samples.len(), 2);
        assert_eq!(samples[0].gateway_rtt_ms, Some(2.4));
        assert_eq!(samples[0].wifi_signal_dbm, Some(-39));

        store
            .upsert_alias("18:31:bf:36:ec:5c", "Main Router 5GHz")
            .unwrap();
        let aliases = store.alias_map().unwrap();
        assert_eq!(
            aliases.get("18:31:BF:36:EC:5C").map(|s| s.as_str()),
            Some("Main Router 5GHz")
        );

        assert!(store.delete_run("run-1").unwrap());
        assert!(store.get_run("run-1").unwrap().is_none());
    }
}
