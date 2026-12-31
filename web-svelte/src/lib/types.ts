export type ProbeMode = 'native-icmp' | 'system-ping';
export type ProbeProtocol = 'icmp' | 'tcp' | 'dns';
export type SampleStatus = 'ok' | 'timeout' | 'unreachable' | 'error';
export type TestStatus = 'running' | 'completed' | 'stopped' | 'failed';
export type StabilityGrade = 'pending' | 'steady' | 'minor-jitter' | 'unstable' | 'degraded';
export type RatingTrend = 'improving' | 'stable' | 'declining';
export type WorkloadStatus = 'excellent' | 'good' | 'fair' | 'poor';

export type AnomalyKind =
  | 'latency-spike'
  | 'client-wifi-spike'
  | 'mesh-backhaul-spike'
  | 'mesh-wifi-spike'
  | 'isp-wan-spike'
  | 'packet-drop'
  | 'drop-burst'
  | 'wifi-roam'
  | 'band-switch'
  | 'weak-signal';

export type AnomalySeverity = 'info' | 'warning' | 'critical';
export type BufferbloatPhase = 'idle' | 'loaded' | 'recovery';

export interface HealthResponse {
  status: string;
  version: string;
  probeMode: ProbeMode;
  defaultGateway: string | null;
}

export interface WifiSnapshot {
  interface: string;
  connected: boolean;
  bssid: string | null;
  ssid: string | null;
  freqMhz: number | null;
  band: string | null;
  channel: number | null;
  signalDbm: number | null;
  rxBitrateMbps: number | null;
  txBitrateMbps: number | null;
  nodeAlias: string | null;
}

export interface BssidAlias {
  bssid: string;
  alias: string;
  updatedAtMs: number;
}

export interface RatingFactor {
  key: string;
  label: string;
  weightPct: number;
  score: number;
  weightedPoints: number;
  metricDisplay: string;
}

export interface WorkloadReadiness {
  videoCalls: WorkloadStatus;
  gaming: WorkloadStatus;
  streaming: WorkloadStatus;
}

export interface StabilityRating {
  score: number;
  overallScore: number;
  recentScore: number;
  sampleCount: number;
  windowSize: number;
  trendDelta: number;
  trend: RatingTrend;
  tier: string;
  label: string;
  insight: string;
  factors: RatingFactor[];
  readiness: WorkloadReadiness;
}

export interface TestConfig {
  targetHost: string;
  durationSecs: number | null;
  intervalMs: number;
  timeoutMs: number;
  packetSizeBytes: number;
  protocol: ProbeProtocol;
  tcpPort?: number | null;
  gatewayHost?: string | null;
  meshNodeHost?: string | null;
}

export interface PingSample {
  seq: number;
  timestampMs: number;
  rttMs: number | null;
  status: SampleStatus;
  ttl: number | null;
  error?: string | null;
  gatewayRttMs?: number | null;
  gatewayStatus?: SampleStatus | null;
  meshNodeRttMs?: number | null;
  meshNodeStatus?: SampleStatus | null;
  wifiBssid?: string | null;
  wifiSignalDbm?: number | null;
  wifiFreqMhz?: number | null;
  wifiBand?: string | null;
  wifiTxMbps?: number | null;
  wifiRxMbps?: number | null;
}

export interface StabilitySummary {
  sent: number;
  received: number;
  dropped: number;
  packetLossPct: number;
  lastRttMs: number | null;
  minRttMs: number | null;
  maxRttMs: number | null;
  meanRttMs: number | null;
  stdDevMs: number | null;
  jitterMs: number | null;
  meanAbsDeltaMs: number | null;
  p50RttMs: number | null;
  p95RttMs: number | null;
  p99RttMs: number | null;
  currentDropStreak: number;
  maxDropStreak: number;
  grade: StabilityGrade;
  rating: StabilityRating;
}

export interface TestRun {
  id: string;
  config: TestConfig;
  resolvedIp: string | null;
  gatewayResolvedIp?: string | null;
  meshNodeResolvedIp?: string | null;
  wifiSsid?: string | null;
  status: TestStatus;
  startedAtMs: number;
  endedAtMs: number | null;
  summary: StabilitySummary;
}

export interface AnomalyEvent {
  seq: number;
  timestampMs: number;
  kind: AnomalyKind;
  severity: AnomalySeverity;
  title: string;
  detail: string;
  rttMs?: number | null;
  gatewayRttMs?: number | null;
  meshNodeRttMs?: number | null;
  bssid?: string | null;
}

export interface PeriodicityReport {
  detected: boolean;
  estimatedIntervalSecs: number | null;
  spikeCount: number;
  confidence: number;
  message: string;
}

export interface GatewayAnalysis {
  sent: number;
  received: number;
  dropped: number;
  packetLossPct: number;
  meanRttMs: number | null;
  p95RttMs: number | null;
  maxRttMs: number | null;
  pureWanMeanMs: number | null;
  meshNodeMeanRttMs: number | null;
  meshNodeP95RttMs: number | null;
  backhaulDeltaMeanMs: number | null;
  meshAttributedSpikes: number;
  wanAttributedSpikes: number;
}

export interface FaultAttribution {
  threeHopActive: boolean;
  totalSpikes: number;
  clientWifiSpikes: number;
  meshBackhaulSpikes: number;
  localMeshSpikes: number;
  ispWanSpikes: number;
  unattributedSpikes: number;
  primaryCulprit: string;
  verdict: string;
}

export interface RunAnalysis {
  anomalies: AnomalyEvent[];
  periodicity: PeriodicityReport;
  gateway: GatewayAnalysis | null;
  attribution: FaultAttribution;
  roamCount: number;
  uniqueBssids: string[];
  minSignalDbm: number | null;
  avgSignalDbm: number | null;
}

export interface RunComparisonDeltas {
  ratingDelta: number;
  meanRttDeltaMs: number | null;
  p95RttDeltaMs: number | null;
  p99RttDeltaMs: number | null;
  jitterDeltaMs: number | null;
  stdDevDeltaMs: number | null;
  packetLossDeltaPct: number;
}

export interface CompareRunsResponse {
  runA: TestRun;
  runB: TestRun;
  samplesA: PingSample[];
  samplesB: PingSample[];
  deltas: RunComparisonDeltas;
}

export interface BufferbloatPoint {
  seq: number;
  timestampMs: number;
  phase: BufferbloatPhase;
  rttMs: number | null;
  downloadMbps: number | null;
}

export interface BufferbloatResult {
  targetHost: string;
  idleP50Ms: number | null;
  loadedP50Ms: number | null;
  loadedP95Ms: number | null;
  latencyIncreaseMs: number | null;
  downloadMbps: number;
  grade: string;
  verdict: string;
  points: BufferbloatPoint[];
}

export interface SampleEventPayload {
  type: 'sample';
  runId: string;
  sample: PingSample;
  summary: StabilitySummary;
  elapsedMs: number;
  remainingMs: number | null;
}

export interface FinishedEventPayload {
  type: 'finished';
  run: TestRun;
}

export type StreamCallbacks = {
  onSample: (event: SampleEventPayload) => void;
  onFinished: (event: FinishedEventPayload) => void;
  onError?: (err: Event) => void;
};

export type BufferbloatCallbacks = {
  onPoint: (point: BufferbloatPoint) => void;
  onCompleted: (result: BufferbloatResult) => void;
  onError: (message: string) => void;
};
