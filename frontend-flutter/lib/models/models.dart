// Typed data models mirroring `packetsteady-core` (Rust), `PacketSteady.Core` (C#),
// and `web-svelte/src/lib/types.ts` with 1:1 camelCase JSON parity.

enum ProbeMode {
  nativeIcmp('native-icmp'),
  systemPing('system-ping');

  const ProbeMode(this.wire);
  final String wire;

  static ProbeMode fromWire(String? v) =>
      v == 'native-icmp' ? ProbeMode.nativeIcmp : ProbeMode.systemPing;
}

enum ProbeProtocol {
  icmp('icmp', 'ICMP', 'Standard ping'),
  tcp('tcp', 'TCP', 'Handshake :443'),
  dns('dns', 'DNS', 'UDP query :53');

  const ProbeProtocol(this.wire, this.label, this.hint);
  final String wire;
  final String label;
  final String hint;

  static ProbeProtocol fromWire(String? v) {
    switch (v) {
      case 'tcp':
        return ProbeProtocol.tcp;
      case 'dns':
        return ProbeProtocol.dns;
      default:
        return ProbeProtocol.icmp;
    }
  }
}

enum SampleStatus {
  ok('ok'),
  timeout('timeout'),
  unreachable('unreachable'),
  error('error');

  const SampleStatus(this.wire);
  final String wire;

  static SampleStatus fromWire(String? v) {
    switch (v) {
      case 'ok':
        return SampleStatus.ok;
      case 'timeout':
        return SampleStatus.timeout;
      case 'unreachable':
        return SampleStatus.unreachable;
      default:
        return SampleStatus.error;
    }
  }
}

enum TestStatus {
  running('running'),
  completed('completed'),
  stopped('stopped'),
  failed('failed');

  const TestStatus(this.wire);
  final String wire;

  static TestStatus fromWire(String? v) {
    switch (v) {
      case 'running':
        return TestStatus.running;
      case 'completed':
        return TestStatus.completed;
      case 'stopped':
        return TestStatus.stopped;
      default:
        return TestStatus.failed;
    }
  }
}

enum StabilityGrade {
  pending('pending'),
  steady('steady'),
  minorJitter('minor-jitter'),
  unstable('unstable'),
  degraded('degraded');

  const StabilityGrade(this.wire);
  final String wire;

  static StabilityGrade fromWire(String? v) {
    switch (v) {
      case 'steady':
        return StabilityGrade.steady;
      case 'minor-jitter':
        return StabilityGrade.minorJitter;
      case 'unstable':
        return StabilityGrade.unstable;
      case 'degraded':
        return StabilityGrade.degraded;
      default:
        return StabilityGrade.pending;
    }
  }
}

enum RatingTrend {
  improving('improving'),
  stable('stable'),
  declining('declining');

  const RatingTrend(this.wire);
  final String wire;

  static RatingTrend fromWire(String? v) {
    switch (v) {
      case 'improving':
        return RatingTrend.improving;
      case 'declining':
        return RatingTrend.declining;
      default:
        return RatingTrend.stable;
    }
  }
}

enum WorkloadStatus {
  excellent('excellent'),
  good('good'),
  fair('fair'),
  poor('poor');

  const WorkloadStatus(this.wire);
  final String wire;

  static WorkloadStatus fromWire(String? v) {
    switch (v) {
      case 'excellent':
        return WorkloadStatus.excellent;
      case 'good':
        return WorkloadStatus.good;
      case 'fair':
        return WorkloadStatus.fair;
      default:
        return WorkloadStatus.poor;
    }
  }
}

enum AnomalyKind {
  latencySpike('latency-spike'),
  clientWifiSpike('client-wifi-spike'),
  meshBackhaulSpike('mesh-backhaul-spike'),
  meshWifiSpike('mesh-wifi-spike'),
  ispWanSpike('isp-wan-spike'),
  packetDrop('packet-drop'),
  dropBurst('drop-burst'),
  wifiRoam('wifi-roam'),
  bandSwitch('band-switch'),
  weakSignal('weak-signal');

  const AnomalyKind(this.wire);
  final String wire;

  static AnomalyKind fromWire(String? v) {
    for (final k in AnomalyKind.values) {
      if (k.wire == v) return k;
    }
    return AnomalyKind.latencySpike;
  }
}

enum AnomalySeverity {
  info('info'),
  warning('warning'),
  critical('critical');

  const AnomalySeverity(this.wire);
  final String wire;

  static AnomalySeverity fromWire(String? v) {
    switch (v) {
      case 'critical':
        return AnomalySeverity.critical;
      case 'warning':
        return AnomalySeverity.warning;
      default:
        return AnomalySeverity.info;
    }
  }
}

enum BufferbloatPhase {
  idle('idle'),
  loaded('loaded'),
  recovery('recovery');

  const BufferbloatPhase(this.wire);
  final String wire;

  static BufferbloatPhase fromWire(String? v) {
    switch (v) {
      case 'loaded':
        return BufferbloatPhase.loaded;
      case 'recovery':
        return BufferbloatPhase.recovery;
      default:
        return BufferbloatPhase.idle;
    }
  }
}

double? _toDouble(dynamic v) => v == null ? null : (v as num).toDouble();
int? _toInt(dynamic v) => v == null ? null : (v as num).toInt();

class HealthResponse {
  const HealthResponse({
    required this.status,
    required this.version,
    required this.probeMode,
    this.defaultGateway,
  });

  final String status;
  final String version;
  final ProbeMode probeMode;
  final String? defaultGateway;

  factory HealthResponse.fromJson(Map<String, dynamic> j) => HealthResponse(
        status: (j['status'] as String?) ?? 'ok',
        version: (j['version'] as String?) ?? '0.1.0',
        probeMode: ProbeMode.fromWire(j['probeMode'] as String?),
        defaultGateway: j['defaultGateway'] as String?,
      );
}

class WifiSnapshot {
  const WifiSnapshot({
    required this.interfaceName,
    required this.connected,
    this.bssid,
    this.ssid,
    this.freqMhz,
    this.band,
    this.channel,
    this.signalDbm,
    this.rxBitrateMbps,
    this.txBitrateMbps,
    this.nodeAlias,
  });

  final String interfaceName;
  final bool connected;
  final String? bssid;
  final String? ssid;
  final int? freqMhz;
  final String? band;
  final int? channel;
  final int? signalDbm;
  final double? rxBitrateMbps;
  final double? txBitrateMbps;
  final String? nodeAlias;

  factory WifiSnapshot.fromJson(Map<String, dynamic> j) => WifiSnapshot(
        interfaceName: (j['interface'] as String?) ?? 'wlan0',
        connected: (j['connected'] as bool?) ?? false,
        bssid: j['bssid'] as String?,
        ssid: j['ssid'] as String?,
        freqMhz: _toInt(j['freqMhz']),
        band: j['band'] as String?,
        channel: _toInt(j['channel']),
        signalDbm: _toInt(j['signalDbm']),
        rxBitrateMbps: _toDouble(j['rxBitrateMbps']),
        txBitrateMbps: _toDouble(j['txBitrateMbps']),
        nodeAlias: j['nodeAlias'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'interface': interfaceName,
        'connected': connected,
        'bssid': bssid,
        'ssid': ssid,
        'freqMhz': freqMhz,
        'band': band,
        'channel': channel,
        'signalDbm': signalDbm,
        'rxBitrateMbps': rxBitrateMbps,
        'txBitrateMbps': txBitrateMbps,
        'nodeAlias': nodeAlias,
      };

  WifiSnapshot copyWith({
    String? interfaceName,
    bool? connected,
    String? bssid,
    String? ssid,
    int? freqMhz,
    String? band,
    int? channel,
    int? signalDbm,
    double? rxBitrateMbps,
    double? txBitrateMbps,
    String? nodeAlias,
    bool clearNodeAlias = false,
  }) =>
      WifiSnapshot(
        interfaceName: interfaceName ?? this.interfaceName,
        connected: connected ?? this.connected,
        bssid: bssid ?? this.bssid,
        ssid: ssid ?? this.ssid,
        freqMhz: freqMhz ?? this.freqMhz,
        band: band ?? this.band,
        channel: channel ?? this.channel,
        signalDbm: signalDbm ?? this.signalDbm,
        rxBitrateMbps: rxBitrateMbps ?? this.rxBitrateMbps,
        txBitrateMbps: txBitrateMbps ?? this.txBitrateMbps,
        nodeAlias: clearNodeAlias ? null : (nodeAlias ?? this.nodeAlias),
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WifiSnapshot &&
          interfaceName == other.interfaceName &&
          connected == other.connected &&
          bssid == other.bssid &&
          ssid == other.ssid &&
          freqMhz == other.freqMhz &&
          band == other.band &&
          channel == other.channel &&
          signalDbm == other.signalDbm &&
          rxBitrateMbps == other.rxBitrateMbps &&
          txBitrateMbps == other.txBitrateMbps &&
          nodeAlias == other.nodeAlias;

  @override
  int get hashCode => Object.hash(
        interfaceName,
        connected,
        bssid,
        ssid,
        freqMhz,
        band,
        channel,
        signalDbm,
        rxBitrateMbps,
        txBitrateMbps,
        nodeAlias,
      );
}

class BssidAlias {
  const BssidAlias({
    required this.bssid,
    required this.alias,
    required this.updatedAtMs,
  });

  final String bssid;
  final String alias;
  final int updatedAtMs;

  factory BssidAlias.fromJson(Map<String, dynamic> j) => BssidAlias(
        bssid: (j['bssid'] as String?) ?? '',
        alias: (j['alias'] as String?) ?? '',
        updatedAtMs: _toInt(j['updatedAtMs']) ?? 0,
      );
}

class RatingFactor {
  const RatingFactor({
    required this.key,
    required this.label,
    required this.weightPct,
    required this.score,
    required this.weightedPoints,
    required this.metricDisplay,
  });

  final String key;
  final String label;
  final int weightPct;
  final double score;
  final double weightedPoints;
  final String metricDisplay;

  factory RatingFactor.fromJson(Map<String, dynamic> j) => RatingFactor(
        key: (j['key'] as String?) ?? '',
        label: (j['label'] as String?) ?? '',
        weightPct: _toInt(j['weightPct']) ?? 0,
        score: _toDouble(j['score']) ?? 0,
        weightedPoints: _toDouble(j['weightedPoints']) ?? 0,
        metricDisplay: (j['metricDisplay'] as String?) ?? '—',
      );
}

class WorkloadReadiness {
  const WorkloadReadiness({
    required this.videoCalls,
    required this.gaming,
    required this.streaming,
  });

  final WorkloadStatus videoCalls;
  final WorkloadStatus gaming;
  final WorkloadStatus streaming;

  factory WorkloadReadiness.fromJson(Map<String, dynamic>? j) {
    if (j == null) {
      return const WorkloadReadiness(
        videoCalls: WorkloadStatus.poor,
        gaming: WorkloadStatus.poor,
        streaming: WorkloadStatus.poor,
      );
    }
    return WorkloadReadiness(
      videoCalls: WorkloadStatus.fromWire(j['videoCalls'] as String?),
      gaming: WorkloadStatus.fromWire(j['gaming'] as String?),
      streaming: WorkloadStatus.fromWire(j['streaming'] as String?),
    );
  }
}

class StabilityRating {
  const StabilityRating({
    required this.score,
    required this.overallScore,
    required this.recentScore,
    required this.sampleCount,
    required this.windowSize,
    required this.trendDelta,
    required this.trend,
    required this.tier,
    required this.label,
    required this.insight,
    required this.factors,
    required this.readiness,
  });

  final double score;
  final double overallScore;
  final double recentScore;
  final int sampleCount;
  final int windowSize;
  final double trendDelta;
  final RatingTrend trend;
  final String tier;
  final String label;
  final String insight;
  final List<RatingFactor> factors;
  final WorkloadReadiness readiness;

  factory StabilityRating.fromJson(Map<String, dynamic>? j) {
    if (j == null) {
      return const StabilityRating(
        score: 0,
        overallScore: 0,
        recentScore: 0,
        sampleCount: 0,
        windowSize: 60,
        trendDelta: 0,
        trend: RatingTrend.stable,
        tier: '—',
        label: 'Waiting',
        insight: '',
        factors: [],
        readiness: WorkloadReadiness(
          videoCalls: WorkloadStatus.poor,
          gaming: WorkloadStatus.poor,
          streaming: WorkloadStatus.poor,
        ),
      );
    }
    final rawFactors = (j['factors'] as List<dynamic>?) ?? const [];
    return StabilityRating(
      score: _toDouble(j['score']) ?? 0,
      overallScore: _toDouble(j['overallScore']) ?? 0,
      recentScore: _toDouble(j['recentScore']) ?? 0,
      sampleCount: _toInt(j['sampleCount']) ?? 0,
      windowSize: _toInt(j['windowSize']) ?? 60,
      trendDelta: _toDouble(j['trendDelta']) ?? 0,
      trend: RatingTrend.fromWire(j['trend'] as String?),
      tier: (j['tier'] as String?) ?? '—',
      label: (j['label'] as String?) ?? 'Waiting',
      insight: (j['insight'] as String?) ?? '',
      factors: rawFactors
          .map((e) => RatingFactor.fromJson(e as Map<String, dynamic>))
          .toList(),
      readiness:
          WorkloadReadiness.fromJson(j['readiness'] as Map<String, dynamic>?),
    );
  }
}

class TestConfig {
  const TestConfig({
    required this.targetHost,
    this.durationSecs,
    this.intervalMs = 1000,
    this.timeoutMs = 1500,
    this.packetSizeBytes = 32,
    this.protocol = ProbeProtocol.icmp,
    this.tcpPort,
    this.gatewayHost,
    this.meshNodeHost,
  });

  final String targetHost;
  final int? durationSecs;
  final int intervalMs;
  final int timeoutMs;
  final int packetSizeBytes;
  final ProbeProtocol protocol;
  final int? tcpPort;
  final String? gatewayHost;
  final String? meshNodeHost;

  factory TestConfig.fromJson(Map<String, dynamic> j) => TestConfig(
        targetHost: (j['targetHost'] as String?) ?? '',
        durationSecs: _toInt(j['durationSecs']),
        intervalMs: _toInt(j['intervalMs']) ?? 1000,
        timeoutMs: _toInt(j['timeoutMs']) ?? 1500,
        packetSizeBytes: _toInt(j['packetSizeBytes']) ?? 32,
        protocol: ProbeProtocol.fromWire(j['protocol'] as String?),
        tcpPort: _toInt(j['tcpPort']),
        gatewayHost: j['gatewayHost'] as String?,
        meshNodeHost: j['meshNodeHost'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'targetHost': targetHost,
        'durationSecs': durationSecs,
        'intervalMs': intervalMs,
        'timeoutMs': timeoutMs,
        'packetSizeBytes': packetSizeBytes,
        'protocol': protocol.wire,
        if (tcpPort != null) 'tcpPort': tcpPort,
        if (gatewayHost != null) 'gatewayHost': gatewayHost,
        if (meshNodeHost != null) 'meshNodeHost': meshNodeHost,
      };
}

class PingSample {
  const PingSample({
    required this.seq,
    required this.timestampMs,
    this.rttMs,
    required this.status,
    this.ttl,
    this.error,
    this.gatewayRttMs,
    this.gatewayStatus,
    this.meshNodeRttMs,
    this.meshNodeStatus,
    this.wifiBssid,
    this.wifiSignalDbm,
    this.wifiFreqMhz,
    this.wifiBand,
    this.wifiTxMbps,
    this.wifiRxMbps,
  });

  final int seq;
  final int timestampMs;
  final double? rttMs;
  final SampleStatus status;
  final int? ttl;
  final String? error;
  final double? gatewayRttMs;
  final SampleStatus? gatewayStatus;
  final double? meshNodeRttMs;
  final SampleStatus? meshNodeStatus;
  final String? wifiBssid;
  final int? wifiSignalDbm;
  final int? wifiFreqMhz;
  final String? wifiBand;
  final double? wifiTxMbps;
  final double? wifiRxMbps;

  factory PingSample.fromJson(Map<String, dynamic> j) => PingSample(
        seq: _toInt(j['seq']) ?? 0,
        timestampMs: _toInt(j['timestampMs']) ?? 0,
        rttMs: _toDouble(j['rttMs']),
        status: SampleStatus.fromWire(j['status'] as String?),
        ttl: _toInt(j['ttl']),
        error: j['error'] as String?,
        gatewayRttMs: _toDouble(j['gatewayRttMs']),
        gatewayStatus: j['gatewayStatus'] != null
            ? SampleStatus.fromWire(j['gatewayStatus'] as String?)
            : null,
        meshNodeRttMs: _toDouble(j['meshNodeRttMs']),
        meshNodeStatus: j['meshNodeStatus'] != null
            ? SampleStatus.fromWire(j['meshNodeStatus'] as String?)
            : null,
        wifiBssid: j['wifiBssid'] as String?,
        wifiSignalDbm: _toInt(j['wifiSignalDbm']),
        wifiFreqMhz: _toInt(j['wifiFreqMhz']),
        wifiBand: j['wifiBand'] as String?,
        wifiTxMbps: _toDouble(j['wifiTxMbps']),
        wifiRxMbps: _toDouble(j['wifiRxMbps']),
      );
}

class StabilitySummary {
  const StabilitySummary({
    required this.sent,
    required this.received,
    required this.dropped,
    required this.packetLossPct,
    this.lastRttMs,
    this.minRttMs,
    this.maxRttMs,
    this.meanRttMs,
    this.stdDevMs,
    this.jitterMs,
    this.meanAbsDeltaMs,
    this.p50RttMs,
    this.p95RttMs,
    this.p99RttMs,
    required this.currentDropStreak,
    required this.maxDropStreak,
    required this.grade,
    required this.rating,
  });

  final int sent;
  final int received;
  final int dropped;
  final double packetLossPct;
  final double? lastRttMs;
  final double? minRttMs;
  final double? maxRttMs;
  final double? meanRttMs;
  final double? stdDevMs;
  final double? jitterMs;
  final double? meanAbsDeltaMs;
  final double? p50RttMs;
  final double? p95RttMs;
  final double? p99RttMs;
  final int currentDropStreak;
  final int maxDropStreak;
  final StabilityGrade grade;
  final StabilityRating rating;

  factory StabilitySummary.fromJson(Map<String, dynamic> j) => StabilitySummary(
        sent: _toInt(j['sent']) ?? 0,
        received: _toInt(j['received']) ?? 0,
        dropped: _toInt(j['dropped']) ?? 0,
        packetLossPct: _toDouble(j['packetLossPct']) ?? 0,
        lastRttMs: _toDouble(j['lastRttMs']),
        minRttMs: _toDouble(j['minRttMs']),
        maxRttMs: _toDouble(j['maxRttMs']),
        meanRttMs: _toDouble(j['meanRttMs']),
        stdDevMs: _toDouble(j['stdDevMs']),
        jitterMs: _toDouble(j['jitterMs']),
        meanAbsDeltaMs: _toDouble(j['meanAbsDeltaMs']),
        p50RttMs: _toDouble(j['p50RttMs']),
        p95RttMs: _toDouble(j['p95RttMs']),
        p99RttMs: _toDouble(j['p99RttMs']),
        currentDropStreak: _toInt(j['currentDropStreak']) ?? 0,
        maxDropStreak: _toInt(j['maxDropStreak']) ?? 0,
        grade: StabilityGrade.fromWire(j['grade'] as String?),
        rating:
            StabilityRating.fromJson(j['rating'] as Map<String, dynamic>?),
      );
}

class TestRun {
  const TestRun({
    required this.id,
    required this.config,
    this.resolvedIp,
    this.gatewayResolvedIp,
    this.meshNodeResolvedIp,
    this.wifiSsid,
    required this.status,
    required this.startedAtMs,
    this.endedAtMs,
    required this.summary,
  });

  final String id;
  final TestConfig config;
  final String? resolvedIp;
  final String? gatewayResolvedIp;
  final String? meshNodeResolvedIp;
  final String? wifiSsid;
  final TestStatus status;
  final int startedAtMs;
  final int? endedAtMs;
  final StabilitySummary summary;

  factory TestRun.fromJson(Map<String, dynamic> j) => TestRun(
        id: (j['id'] as String?) ?? '',
        config: TestConfig.fromJson(j['config'] as Map<String, dynamic>),
        resolvedIp: j['resolvedIp'] as String?,
        gatewayResolvedIp: j['gatewayResolvedIp'] as String?,
        meshNodeResolvedIp: j['meshNodeResolvedIp'] as String?,
        wifiSsid: j['wifiSsid'] as String?,
        status: TestStatus.fromWire(j['status'] as String?),
        startedAtMs: _toInt(j['startedAtMs']) ?? 0,
        endedAtMs: _toInt(j['endedAtMs']),
        summary:
            StabilitySummary.fromJson(j['summary'] as Map<String, dynamic>),
      );

  TestRun copyWith({
    StabilitySummary? summary,
    TestStatus? status,
    int? endedAtMs,
  }) =>
      TestRun(
        id: id,
        config: config,
        resolvedIp: resolvedIp,
        gatewayResolvedIp: gatewayResolvedIp,
        meshNodeResolvedIp: meshNodeResolvedIp,
        wifiSsid: wifiSsid,
        status: status ?? this.status,
        startedAtMs: startedAtMs,
        endedAtMs: endedAtMs ?? this.endedAtMs,
        summary: summary ?? this.summary,
      );
}

class AnomalyEvent {
  const AnomalyEvent({
    required this.seq,
    required this.timestampMs,
    required this.kind,
    required this.severity,
    required this.title,
    required this.detail,
    this.rttMs,
    this.gatewayRttMs,
    this.meshNodeRttMs,
    this.bssid,
  });

  final int seq;
  final int timestampMs;
  final AnomalyKind kind;
  final AnomalySeverity severity;
  final String title;
  final String detail;
  final double? rttMs;
  final double? gatewayRttMs;
  final double? meshNodeRttMs;
  final String? bssid;

  factory AnomalyEvent.fromJson(Map<String, dynamic> j) => AnomalyEvent(
        seq: _toInt(j['seq']) ?? 0,
        timestampMs: _toInt(j['timestampMs']) ?? 0,
        kind: AnomalyKind.fromWire(j['kind'] as String?),
        severity: AnomalySeverity.fromWire(j['severity'] as String?),
        title: (j['title'] as String?) ?? '',
        detail: (j['detail'] as String?) ?? '',
        rttMs: _toDouble(j['rttMs']),
        gatewayRttMs: _toDouble(j['gatewayRttMs']),
        meshNodeRttMs: _toDouble(j['meshNodeRttMs']),
        bssid: j['bssid'] as String?,
      );
}

class PeriodicityReport {
  const PeriodicityReport({
    required this.detected,
    this.estimatedIntervalSecs,
    required this.spikeCount,
    required this.confidence,
    required this.message,
  });

  final bool detected;
  final double? estimatedIntervalSecs;
  final int spikeCount;
  final double confidence;
  final String message;

  factory PeriodicityReport.fromJson(Map<String, dynamic> j) =>
      PeriodicityReport(
        detected: (j['detected'] as bool?) ?? false,
        estimatedIntervalSecs: _toDouble(j['estimatedIntervalSecs']),
        spikeCount: _toInt(j['spikeCount']) ?? 0,
        confidence: _toDouble(j['confidence']) ?? 0,
        message: (j['message'] as String?) ?? '',
      );
}

class GatewayAnalysis {
  const GatewayAnalysis({
    required this.sent,
    required this.received,
    required this.dropped,
    required this.packetLossPct,
    this.meanRttMs,
    this.p95RttMs,
    this.maxRttMs,
    this.pureWanMeanMs,
    this.meshNodeMeanRttMs,
    this.meshNodeP95RttMs,
    this.backhaulDeltaMeanMs,
    required this.meshAttributedSpikes,
    required this.wanAttributedSpikes,
  });

  final int sent;
  final int received;
  final int dropped;
  final double packetLossPct;
  final double? meanRttMs;
  final double? p95RttMs;
  final double? maxRttMs;
  final double? pureWanMeanMs;
  final double? meshNodeMeanRttMs;
  final double? meshNodeP95RttMs;
  final double? backhaulDeltaMeanMs;
  final int meshAttributedSpikes;
  final int wanAttributedSpikes;

  factory GatewayAnalysis.fromJson(Map<String, dynamic> j) => GatewayAnalysis(
        sent: _toInt(j['sent']) ?? 0,
        received: _toInt(j['received']) ?? 0,
        dropped: _toInt(j['dropped']) ?? 0,
        packetLossPct: _toDouble(j['packetLossPct']) ?? 0,
        meanRttMs: _toDouble(j['meanRttMs']),
        p95RttMs: _toDouble(j['p95RttMs']),
        maxRttMs: _toDouble(j['maxRttMs']),
        pureWanMeanMs: _toDouble(j['pureWanMeanMs']),
        meshNodeMeanRttMs: _toDouble(j['meshNodeMeanRttMs']),
        meshNodeP95RttMs: _toDouble(j['meshNodeP95RttMs']),
        backhaulDeltaMeanMs: _toDouble(j['backhaulDeltaMeanMs']),
        meshAttributedSpikes: _toInt(j['meshAttributedSpikes']) ?? 0,
        wanAttributedSpikes: _toInt(j['wanAttributedSpikes']) ?? 0,
      );
}

class FaultAttribution {
  const FaultAttribution({
    required this.threeHopActive,
    required this.totalSpikes,
    required this.clientWifiSpikes,
    required this.meshBackhaulSpikes,
    required this.localMeshSpikes,
    required this.ispWanSpikes,
    required this.unattributedSpikes,
    required this.primaryCulprit,
    required this.verdict,
  });

  final bool threeHopActive;
  final int totalSpikes;
  final int clientWifiSpikes;
  final int meshBackhaulSpikes;
  final int localMeshSpikes;
  final int ispWanSpikes;
  final int unattributedSpikes;
  final String primaryCulprit;
  final String verdict;

  factory FaultAttribution.fromJson(Map<String, dynamic> j) => FaultAttribution(
        threeHopActive: (j['threeHopActive'] as bool?) ?? false,
        totalSpikes: _toInt(j['totalSpikes']) ?? 0,
        clientWifiSpikes: _toInt(j['clientWifiSpikes']) ?? 0,
        meshBackhaulSpikes: _toInt(j['meshBackhaulSpikes']) ?? 0,
        localMeshSpikes: _toInt(j['localMeshSpikes']) ?? 0,
        ispWanSpikes: _toInt(j['ispWanSpikes']) ?? 0,
        unattributedSpikes: _toInt(j['unattributedSpikes']) ?? 0,
        primaryCulprit: (j['primaryCulprit'] as String?) ?? 'Healthy',
        verdict: (j['verdict'] as String?) ?? '',
      );
}

class RunAnalysis {
  const RunAnalysis({
    required this.anomalies,
    required this.periodicity,
    this.gateway,
    required this.attribution,
    required this.roamCount,
    required this.uniqueBssids,
    this.minSignalDbm,
    this.avgSignalDbm,
  });

  final List<AnomalyEvent> anomalies;
  final PeriodicityReport periodicity;
  final GatewayAnalysis? gateway;
  final FaultAttribution attribution;
  final int roamCount;
  final List<String> uniqueBssids;
  final int? minSignalDbm;
  final double? avgSignalDbm;

  factory RunAnalysis.fromJson(Map<String, dynamic> j) => RunAnalysis(
        anomalies: ((j['anomalies'] as List<dynamic>?) ?? const [])
            .map((e) => AnomalyEvent.fromJson(e as Map<String, dynamic>))
            .toList(),
        periodicity: PeriodicityReport.fromJson(
            j['periodicity'] as Map<String, dynamic>),
        gateway: j['gateway'] != null
            ? GatewayAnalysis.fromJson(j['gateway'] as Map<String, dynamic>)
            : null,
        attribution: FaultAttribution.fromJson(
            j['attribution'] as Map<String, dynamic>),
        roamCount: _toInt(j['roamCount']) ?? 0,
        uniqueBssids: ((j['uniqueBssids'] as List<dynamic>?) ?? const [])
            .map((e) => e.toString())
            .toList(),
        minSignalDbm: _toInt(j['minSignalDbm']),
        avgSignalDbm: _toDouble(j['avgSignalDbm']),
      );
}

class RunComparisonDeltas {
  const RunComparisonDeltas({
    required this.ratingDelta,
    this.meanRttDeltaMs,
    this.p95RttDeltaMs,
    this.p99RttDeltaMs,
    this.jitterDeltaMs,
    this.stdDevDeltaMs,
    required this.packetLossDeltaPct,
  });

  final double ratingDelta;
  final double? meanRttDeltaMs;
  final double? p95RttDeltaMs;
  final double? p99RttDeltaMs;
  final double? jitterDeltaMs;
  final double? stdDevDeltaMs;
  final double packetLossDeltaPct;

  factory RunComparisonDeltas.fromJson(Map<String, dynamic> j) =>
      RunComparisonDeltas(
        ratingDelta: _toDouble(j['ratingDelta']) ?? 0,
        meanRttDeltaMs: _toDouble(j['meanRttDeltaMs']),
        p95RttDeltaMs: _toDouble(j['p95RttDeltaMs']),
        p99RttDeltaMs: _toDouble(j['p99RttDeltaMs']),
        jitterDeltaMs: _toDouble(j['jitterDeltaMs']),
        stdDevDeltaMs: _toDouble(j['stdDevDeltaMs']),
        packetLossDeltaPct: _toDouble(j['packetLossDeltaPct']) ?? 0,
      );
}

class CompareRunsResponse {
  const CompareRunsResponse({
    required this.runA,
    required this.runB,
    required this.samplesA,
    required this.samplesB,
    required this.deltas,
  });

  final TestRun runA;
  final TestRun runB;
  final List<PingSample> samplesA;
  final List<PingSample> samplesB;
  final RunComparisonDeltas deltas;

  factory CompareRunsResponse.fromJson(Map<String, dynamic> j) =>
      CompareRunsResponse(
        runA: TestRun.fromJson(j['runA'] as Map<String, dynamic>),
        runB: TestRun.fromJson(j['runB'] as Map<String, dynamic>),
        samplesA: ((j['samplesA'] as List<dynamic>?) ?? const [])
            .map((e) => PingSample.fromJson(e as Map<String, dynamic>))
            .toList(),
        samplesB: ((j['samplesB'] as List<dynamic>?) ?? const [])
            .map((e) => PingSample.fromJson(e as Map<String, dynamic>))
            .toList(),
        deltas: RunComparisonDeltas.fromJson(
            j['deltas'] as Map<String, dynamic>),
      );
}

class BufferbloatPoint {
  const BufferbloatPoint({
    required this.seq,
    required this.timestampMs,
    required this.phase,
    this.rttMs,
    this.downloadMbps,
  });

  final int seq;
  final int timestampMs;
  final BufferbloatPhase phase;
  final double? rttMs;
  final double? downloadMbps;

  factory BufferbloatPoint.fromJson(Map<String, dynamic> j) => BufferbloatPoint(
        seq: _toInt(j['seq']) ?? 0,
        timestampMs: _toInt(j['timestampMs']) ?? 0,
        phase: BufferbloatPhase.fromWire(j['phase'] as String?),
        rttMs: _toDouble(j['rttMs']),
        downloadMbps: _toDouble(j['downloadMbps']),
      );
}

class BufferbloatResult {
  const BufferbloatResult({
    required this.targetHost,
    this.idleP50Ms,
    this.loadedP50Ms,
    this.loadedP95Ms,
    this.latencyIncreaseMs,
    required this.downloadMbps,
    required this.grade,
    required this.verdict,
    required this.points,
  });

  final String targetHost;
  final double? idleP50Ms;
  final double? loadedP50Ms;
  final double? loadedP95Ms;
  final double? latencyIncreaseMs;
  final double downloadMbps;
  final String grade;
  final String verdict;
  final List<BufferbloatPoint> points;

  factory BufferbloatResult.fromJson(Map<String, dynamic> j) =>
      BufferbloatResult(
        targetHost: (j['targetHost'] as String?) ?? '',
        idleP50Ms: _toDouble(j['idleP50Ms']),
        loadedP50Ms: _toDouble(j['loadedP50Ms']),
        loadedP95Ms: _toDouble(j['loadedP95Ms']),
        latencyIncreaseMs: _toDouble(j['latencyIncreaseMs']),
        downloadMbps: _toDouble(j['downloadMbps']) ?? 0,
        grade: (j['grade'] as String?) ?? '—',
        verdict: (j['verdict'] as String?) ?? '',
        points: ((j['points'] as List<dynamic>?) ?? const [])
            .map((e) => BufferbloatPoint.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class SampleEventPayload {
  const SampleEventPayload({
    required this.runId,
    required this.sample,
    required this.summary,
    required this.elapsedMs,
    this.remainingMs,
  });

  final String runId;
  final PingSample sample;
  final StabilitySummary summary;
  final int elapsedMs;
  final int? remainingMs;

  factory SampleEventPayload.fromJson(Map<String, dynamic> j) =>
      SampleEventPayload(
        runId: (j['runId'] as String?) ?? '',
        sample: PingSample.fromJson(j['sample'] as Map<String, dynamic>),
        summary:
            StabilitySummary.fromJson(j['summary'] as Map<String, dynamic>),
        elapsedMs: _toInt(j['elapsedMs']) ?? 0,
        remainingMs: _toInt(j['remainingMs']),
      );
}

class FinishedEventPayload {
  const FinishedEventPayload({required this.run});
  final TestRun run;

  factory FinishedEventPayload.fromJson(Map<String, dynamic> j) =>
      FinishedEventPayload(
        run: TestRun.fromJson(j['run'] as Map<String, dynamic>),
      );
}

class ExportDataPayload {
  const ExportDataPayload({
    required this.filename,
    required this.mimeType,
    required this.content,
  });

  final String filename;
  final String mimeType;
  final String content;

  factory ExportDataPayload.fromJson(Map<String, dynamic> j) =>
      ExportDataPayload(
        filename: (j['filename'] as String?) ?? 'packetsteady-export.csv',
        mimeType: (j['mimeType'] as String?) ?? 'text/csv',
        content: (j['content'] as String?) ?? '',
      );
}
