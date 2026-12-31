import { client } from '../api/client';
import type {
  BssidAlias,
  HealthResponse,
  PingSample,
  RunAnalysis,
  TestConfig,
  TestRun,
  WifiSnapshot,
} from '../types';

const MAX_LIVE_SAMPLES = 5000;
const IDLE_WIFI_POLL_MS = 5000;

function wifiSnapshotsEqual(a: WifiSnapshot | null, b: WifiSnapshot | null): boolean {
  if (a === b) return true;
  if (!a || !b) return false;
  return (
    a.interface === b.interface &&
    a.connected === b.connected &&
    a.bssid === b.bssid &&
    a.ssid === b.ssid &&
    a.freqMhz === b.freqMhz &&
    a.band === b.band &&
    a.channel === b.channel &&
    a.signalDbm === b.signalDbm &&
    a.rxBitrateMbps === b.rxBitrateMbps &&
    a.txBitrateMbps === b.txBitrateMbps &&
    a.nodeAlias === b.nodeAlias
  );
}

export class PacketSteadySession {
  health = $state.raw<HealthResponse | null>(null);
  wifi = $state.raw<WifiSnapshot | null>(null);
  aliases = $state.raw<BssidAlias[]>([]);
  backendOnline = $state<boolean>(false);
  runs = $state.raw<TestRun[]>([]);
  selectedRun = $state.raw<TestRun | null>(null);
  /** Non-proxied sample buffer; pair reads with `samplesVersion` or `sampleCount` for reactivity. */
  samples: PingSample[] = [];
  samplesVersion = $state<number>(0);
  sampleCount = $state<number>(0);
  hasOkSamples = $state<boolean>(false);
  hasGatewaySamples = $state<boolean>(false);
  hasMeshNodeSamples = $state<boolean>(false);
  hasWifiSignalSamples = $state<boolean>(false);
  analysis = $state.raw<RunAnalysis | null>(null);
  ratingHistory = $state.raw<number[]>([]);
  elapsedMs = $state<number>(0);
  remainingMs = $state<number | null>(null);
  isStarting = $state<boolean>(false);
  isStopping = $state<boolean>(false);
  isLoadingSamples = $state<boolean>(false);
  error = $state<string | null>(null);

  // Chart overlay toggles
  showStabilityBand = $state<boolean>(true);
  showDropMarkers = $state<boolean>(true);
  showGatewaySeries = $state<boolean>(true);
  showMeshNodeSeries = $state<boolean>(true);
  showPureWanSeries = $state<boolean>(false);
  showWifiSignal = $state<boolean>(false);
  showRoamMarkers = $state<boolean>(true);

  // Modals
  showBufferbloatModal = $state<boolean>(false);
  showCompareModal = $state<boolean>(false);
  showHistoryModal = $state<boolean>(false);
  showClearConfirmModal = $state<boolean>(false);

  private unsubscribeStream: (() => void) | null = null;
  private wifiPollTimer: ReturnType<typeof setInterval> | null = null;
  private visibilityHandler: (() => void) | null = null;
  private samplesSinceAnalysis = 0;
  private lastAnalysisAt = 0;
  private lastRunListSyncAt = 0;
  private wifiPollTick = 0;

  isRunning = $derived(this.selectedRun?.status === 'running');

  aliasMap = $derived.by(() => {
    const map: Record<string, string> = {};
    for (const a of this.aliases) {
      map[a.bssid.toUpperCase()] = a.alias;
    }
    return map;
  });

  progressPct = $derived.by(() => {
    const dur = this.selectedRun?.config.durationSecs;
    if (!dur || !this.isRunning) return null;
    return Math.min(100, Math.max(0, (this.elapsedMs / (dur * 1000)) * 100));
  });

  async init() {
    this.error = null;
    try {
      const [health, runs, wifi, aliases] = await Promise.all([
        client.health(),
        client.listRuns(50),
        client.wifi().catch(() => null),
        client.listAliases().catch(() => [] as BssidAlias[]),
      ]);
      this.health = health;
      this.backendOnline = true;
      this.runs = runs;
      this.wifi = wifi;
      this.aliases = aliases;

      // Poll live Wi-Fi radio telemetry every 2.5s so the Mesh Radio bar stays fresh even when idle
      this.startWifiPolling();

      const running = runs.find((r) => r.status === 'running');
      if (running) {
        await this.selectRun(running.id);
      } else if (runs.length > 0 && !this.selectedRun) {
        await this.selectRun(runs[0].id);
      }
    } catch (err) {
      this.backendOnline = false;
      this.error =
        err instanceof Error
          ? `Cannot reach PacketSteady backend: ${err.message}`
          : 'Cannot reach PacketSteady backend';
    }
  }

  private async pollWifiOnce() {
    if (!this.backendOnline) return;
    if (typeof document !== 'undefined' && document.hidden) return;
    try {
      const next = await client.wifi();
      if (!wifiSnapshotsEqual(this.wifi, next)) {
        this.wifi = next;
      }
    } catch {
      // ignore transient Wi-Fi poll errors
    }
  }

  private resetSamples(next: PingSample[]) {
    this.samples = next;
    this.sampleCount = next.length;
    let hasOk = false;
    let hasGw = false;
    let hasNode = false;
    let hasSig = false;
    for (let i = 0; i < next.length; i++) {
      const s = next[i];
      if (!hasOk && s.status === 'ok') hasOk = true;
      if (!hasGw && s.gatewayRttMs !== null && s.gatewayRttMs !== undefined) hasGw = true;
      if (!hasNode && s.meshNodeRttMs !== null && s.meshNodeRttMs !== undefined) hasNode = true;
      if (!hasSig && s.wifiSignalDbm !== null && s.wifiSignalDbm !== undefined) hasSig = true;
      if (hasOk && hasGw && hasNode && hasSig) break;
    }
    this.hasOkSamples = hasOk;
    this.hasGatewaySamples = hasGw;
    this.hasMeshNodeSamples = hasNode;
    this.hasWifiSignalSamples = hasSig;
    this.samplesVersion++;
  }

  private appendSample(sample: PingSample) {
    if (this.samples.length >= MAX_LIVE_SAMPLES) {
      this.samples.shift();
    }
    this.samples.push(sample);
    this.sampleCount = this.samples.length;
    if (!this.hasOkSamples && sample.status === 'ok') this.hasOkSamples = true;
    if (!this.hasGatewaySamples && sample.gatewayRttMs !== null && sample.gatewayRttMs !== undefined) {
      this.hasGatewaySamples = true;
    }
    if (!this.hasMeshNodeSamples && sample.meshNodeRttMs !== null && sample.meshNodeRttMs !== undefined) {
      this.hasMeshNodeSamples = true;
    }
    if (!this.hasWifiSignalSamples && sample.wifiSignalDbm !== null && sample.wifiSignalDbm !== undefined) {
      this.hasWifiSignalSamples = true;
    }
    this.samplesVersion++;
  }

  private startWifiPolling() {
    if (this.wifiPollTimer) clearInterval(this.wifiPollTimer);
    this.wifiPollTimer = setInterval(() => {
      this.wifiPollTick++;
      // While a test is running, live samples already stream Wi-Fi radio telemetry;
      // cut standalone `iw` polling frequency in half to avoid redundant subprocesses.
      if (this.isRunning && this.wifiPollTick % 2 !== 0) return;
      void this.pollWifiOnce();
    }, IDLE_WIFI_POLL_MS);

    if (typeof document !== 'undefined' && !this.visibilityHandler) {
      this.visibilityHandler = () => {
        if (!document.hidden) {
          void this.pollWifiOnce();
        }
      };
      document.addEventListener('visibilitychange', this.visibilityHandler);
    }
  }

  async saveAlias(bssid: string, alias: string) {
    const saved = await client.upsertAlias(bssid, alias);
    this.aliases = [saved, ...this.aliases.filter((a) => a.bssid !== saved.bssid)];
    if (this.wifi?.bssid?.toUpperCase() === saved.bssid) {
      this.wifi = { ...this.wifi, nodeAlias: saved.alias };
    }
    if (this.selectedRun) {
      await this.refreshAnalysis(this.selectedRun.id);
    }
  }

  async removeAlias(bssid: string) {
    const norm = bssid.toUpperCase();
    await client.deleteAlias(norm);
    this.aliases = this.aliases.filter((a) => a.bssid !== norm);
    if (this.wifi?.bssid?.toUpperCase() === norm) {
      this.wifi = { ...this.wifi, nodeAlias: null };
    }
    if (this.selectedRun) {
      await this.refreshAnalysis(this.selectedRun.id);
    }
  }

  formatNodeName(bssid: string | null | undefined): string {
    if (!bssid) return 'Unknown AP';
    return this.aliasMap[bssid.toUpperCase()] ?? bssid;
  }

  async refreshAnalysis(runId: string) {
    try {
      this.analysis = await client.getAnalysis(runId);
    } catch {
      // ignore transient analysis errors
    }
  }

  async startTest(config: TestConfig) {
    this.error = null;
    this.isStarting = true;
    this.detachStream();

    try {
      const run = await client.startTest(config);
      this.selectedRun = run;
      this.resetSamples([]);
      this.analysis = null;
      this.ratingHistory = [];
      this.samplesSinceAnalysis = 0;
      this.lastAnalysisAt = 0;
      this.lastRunListSyncAt = performance.now();
      this.elapsedMs = 0;
      this.remainingMs = config.durationSecs ? config.durationSecs * 1000 : null;
      this.runs = [run, ...this.runs.filter((r) => r.id !== run.id)];
      this.attachStream(run.id, 0);
    } catch (err) {
      this.error = err instanceof Error ? err.message : 'Failed to start test';
    } finally {
      this.isStarting = false;
    }
  }

  async stopTest() {
    if (!this.selectedRun || this.selectedRun.status !== 'running') return;
    this.isStopping = true;
    this.error = null;
    try {
      const stopped = await client.stopTest(this.selectedRun.id);
      this.selectedRun = stopped;
      this.updateRunInList(stopped);
      await this.refreshAnalysis(stopped.id);
    } catch (err) {
      this.error = err instanceof Error ? err.message : 'Failed to stop test';
    } finally {
      this.isStopping = false;
    }
  }

  async selectRun(id: string) {
    this.error = null;
    this.detachStream();
    this.isLoadingSamples = true;

    try {
      const [run, samples, analysis] = await Promise.all([
        client.getRun(id),
        client.getSamples(id, 4000),
        client.getAnalysis(id).catch(() => null),
      ]);
      this.selectedRun = run;
      this.resetSamples(samples);
      this.analysis = analysis;
      this.ratingHistory = run.summary.sent > 0 ? [run.summary.rating.score] : [];
      this.elapsedMs =
        run.endedAtMs !== null
          ? Math.max(0, run.endedAtMs - run.startedAtMs)
          : Math.max(0, Date.now() - run.startedAtMs);
      this.remainingMs =
        run.status === 'running' && run.config.durationSecs
          ? Math.max(0, run.config.durationSecs * 1000 - this.elapsedMs)
          : null;
      this.updateRunInList(run);

      if (run.status === 'running') {
        const lastSeq = samples.length > 0 ? samples[samples.length - 1].seq : 0;
        this.attachStream(run.id, lastSeq);
      }
    } catch (err) {
      this.error = err instanceof Error ? err.message : 'Failed to load run';
    } finally {
      this.isLoadingSamples = false;
    }
  }

  async deleteRun(id: string) {
    this.error = null;
    try {
      if (this.selectedRun?.id === id) {
        this.detachStream();
      }
      await client.deleteRun(id);
      this.runs = this.runs.filter((r) => r.id !== id);
      if (this.selectedRun?.id === id) {
        if (this.runs.length > 0) {
          await this.selectRun(this.runs[0].id);
        } else {
          this.selectedRun = null;
          this.resetSamples([]);
          this.analysis = null;
        }
      }
    } catch (err) {
      this.error = err instanceof Error ? err.message : 'Failed to delete run';
    }
  }

  async clearAllRuns(clearAliases = false) {
    this.error = null;
    try {
      this.detachStream();
      await client.clearAllRuns(clearAliases);
      this.runs = [];
      this.selectedRun = null;
      this.resetSamples([]);
      this.analysis = null;
      this.ratingHistory = [];
      this.elapsedMs = 0;
      this.remainingMs = null;
      if (clearAliases) {
        this.aliases = [];
        if (this.wifi) {
          this.wifi = { ...this.wifi, nodeAlias: null };
        }
      }
      this.showClearConfirmModal = false;
      this.showHistoryModal = false;
    } catch (err) {
      this.error = err instanceof Error ? err.message : 'Failed to clear history';
    }
  }

  async exportRun(format: 'csv' | 'json', runId?: string) {
    const id = runId ?? this.selectedRun?.id;
    if (!id) return;
    this.error = null;
    try {
      await client.exportRun(id, format);
    } catch (err) {
      this.error = err instanceof Error ? err.message : `Failed to export ${format.toUpperCase()}`;
    }
  }

  destroy() {
    this.detachStream();
    if (this.wifiPollTimer) {
      clearInterval(this.wifiPollTimer);
      this.wifiPollTimer = null;
    }
    if (typeof document !== 'undefined' && this.visibilityHandler) {
      document.removeEventListener('visibilitychange', this.visibilityHandler);
      this.visibilityHandler = null;
    }
  }

  private attachStream(runId: string, afterSeq = 0) {
    this.detachStream();
    this.unsubscribeStream = client.subscribe(
      runId,
      {
        onSample: (evt) => {
          if (this.selectedRun?.id !== evt.runId) return;

          const lastSeq = this.samples.length > 0 ? this.samples[this.samples.length - 1].seq : 0;
          if (evt.sample.seq > lastSeq) {
            this.appendSample(evt.sample);
            this.samplesSinceAnalysis++;
          }

          // Keep live Wi-Fi strip fresh directly from sample telemetry without extra polls
          const bssid = evt.sample.wifiBssid;
          if (this.wifi && bssid) {
            const s = evt.sample;
            const nextAlias = this.aliasMap[bssid.toUpperCase()] ?? this.wifi.nodeAlias;
            if (
              this.wifi.bssid !== bssid ||
              this.wifi.signalDbm !== (s.wifiSignalDbm ?? this.wifi.signalDbm) ||
              this.wifi.freqMhz !== (s.wifiFreqMhz ?? this.wifi.freqMhz) ||
              this.wifi.band !== (s.wifiBand ?? this.wifi.band) ||
              this.wifi.txBitrateMbps !== (s.wifiTxMbps ?? this.wifi.txBitrateMbps) ||
              this.wifi.rxBitrateMbps !== (s.wifiRxMbps ?? this.wifi.rxBitrateMbps) ||
              this.wifi.nodeAlias !== nextAlias
            ) {
              this.wifi = {
                ...this.wifi,
                connected: true,
                bssid,
                signalDbm: s.wifiSignalDbm ?? this.wifi.signalDbm,
                freqMhz: s.wifiFreqMhz ?? this.wifi.freqMhz,
                band: s.wifiBand ?? this.wifi.band,
                txBitrateMbps: s.wifiTxMbps ?? this.wifi.txBitrateMbps,
                rxBitrateMbps: s.wifiRxMbps ?? this.wifi.rxBitrateMbps,
                nodeAlias: nextAlias,
              };
            }
          }

          const updated: TestRun = {
            ...this.selectedRun,
            summary: evt.summary,
          };
          this.selectedRun = updated;

          const nextScore = evt.summary.rating.score;
          if (this.ratingHistory.length >= 80) {
            this.ratingHistory = [...this.ratingHistory.slice(1), nextScore];
          } else {
            this.ratingHistory = [...this.ratingHistory, nextScore];
          }

          this.elapsedMs = evt.elapsedMs;
          this.remainingMs = evt.remainingMs;

          const now = performance.now();
          if (now - this.lastRunListSyncAt >= 2500) {
            this.lastRunListSyncAt = now;
            this.updateRunInList(updated);
          }

          // Periodically refresh server-side anomaly & periodicity analysis while streaming
          const dropOccurred = evt.sample.status !== 'ok';
          if (
            dropOccurred ||
            (this.samplesSinceAnalysis >= 10 && now - this.lastAnalysisAt >= 4500)
          ) {
            this.samplesSinceAnalysis = 0;
            this.lastAnalysisAt = now;
            void this.refreshAnalysis(evt.runId);
          }
        },

        onFinished: (evt) => {
          if (this.selectedRun?.id === evt.run.id) {
            this.selectedRun = evt.run;
            this.elapsedMs =
              evt.run.endedAtMs !== null
                ? Math.max(0, evt.run.endedAtMs - evt.run.startedAtMs)
                : this.elapsedMs;
            this.remainingMs = 0;
            void this.refreshAnalysis(evt.run.id);
          }
          this.updateRunInList(evt.run);
          this.detachStream();
        },
      },
      afterSeq,
    );
  }

  private detachStream() {
    if (this.unsubscribeStream) {
      this.unsubscribeStream();
      this.unsubscribeStream = null;
    }
  }

  private updateRunInList(updated: TestRun) {
    const idx = this.runs.findIndex((r) => r.id === updated.id);
    if (idx === -1) {
      this.runs = [updated, ...this.runs];
    } else {
      const next = [...this.runs];
      next[idx] = updated;
      this.runs = next;
    }
  }
}

export const session = new PacketSteadySession();
