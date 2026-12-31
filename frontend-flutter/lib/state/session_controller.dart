import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models/models.dart';
import '../transport/ffi_transport.dart';
import '../transport/http_sse_transport.dart';
import '../transport/native_wifi_bridge.dart';
import '../transport/transport.dart';

const _maxLiveSamples = 5000;
const _prefBackendMode = 'packetsteady_backend_mode';
const _prefRemoteUrl = 'packetsteady_remote_url';
const _prefMeshNode = 'packetsteady_mesh_node';

class PacketSteadySession extends ChangeNotifier {
  PacketSteadyTransport? _transport;
  PacketSteadyTransport? get transport => _transport;

  BackendMode preferredMode = BackendMode.embeddedFfi;
  String remoteServerUrl = 'http://127.0.0.1:3001';
  String savedMeshNodeHost = '';
  bool androidWifiPermissionGranted = true;
  String? fallbackNotice;

  HealthResponse? health;
  WifiSnapshot? wifi;
  List<BssidAlias> aliases = [];
  bool backendOnline = false;
  List<TestRun> runs = [];
  TestRun? selectedRun;
  List<PingSample> samples = [];
  int samplesVersion = 0;

  bool hasOkSamples = false;
  bool hasGatewaySamples = false;
  bool hasMeshNodeSamples = false;
  bool hasWifiSignalSamples = false;

  RunAnalysis? analysis;
  List<double> ratingHistory = [];
  int elapsedMs = 0;
  int? remainingMs;

  bool isStarting = false;
  bool isStopping = false;
  bool isLoadingSamples = false;
  bool isConnecting = false;
  String? error;

  // Chart overlay toggles
  bool showStabilityBand = true;
  bool showDropMarkers = true;
  bool showGatewaySeries = true;
  bool showMeshNodeSeries = true;
  bool showPureWanSeries = false;
  bool showWifiSignal = false;
  bool showRoamMarkers = true;

  UnsubscribeFn? _unsubscribeStream;
  Timer? _wifiPollTimer;
  Timer? _nativeBridgeTimer;
  int _samplesSinceAnalysis = 0;
  DateTime _lastAnalysisAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastRunListSyncAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _wifiPollTick = 0;
  bool _disposed = false;

  bool get isRunning => selectedRun?.status == TestStatus.running;
  int get sampleCount => samples.length;

  Map<String, String> get aliasMap {
    final map = <String, String>{};
    for (final a in aliases) {
      map[a.bssid.toUpperCase()] = a.alias;
    }
    return map;
  }

  double? get progressPct {
    final dur = selectedRun?.config.durationSecs;
    if (dur == null || dur <= 0 || !isRunning) return null;
    return ((elapsedMs / (dur * 1000)) * 100).clamp(0.0, 100.0);
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      preferredMode = BackendMode.fromId(prefs.getString(_prefBackendMode));
      remoteServerUrl =
          prefs.getString(_prefRemoteUrl) ?? 'http://127.0.0.1:3001';
      savedMeshNodeHost = prefs.getString(_prefMeshNode) ?? '';
    } catch (_) {}

    if (Platform.isAndroid || Platform.isIOS) {
      androidWifiPermissionGranted =
          await NativeNetworkBridge.hasWifiPermission();
    }

    await connectBackend(mode: preferredMode, remoteUrl: remoteServerUrl);
  }

  Future<void> saveMeshNodeHost(String host) async {
    savedMeshNodeHost = host.trim();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (savedMeshNodeHost.isEmpty) {
        await prefs.remove(_prefMeshNode);
      } else {
        await prefs.setString(_prefMeshNode, savedMeshNodeHost);
      }
    } catch (_) {}
  }

  Future<void> requestNativeWifiPermission() async {
    androidWifiPermissionGranted =
        await NativeNetworkBridge.requestWifiPermission();
    await _syncNativePlatformTelemetry();
    await _pollWifiOnce();
    _safeNotify();
  }

  Future<void> connectBackend({
    required BackendMode mode,
    required String remoteUrl,
  }) async {
    isConnecting = true;
    error = null;
    fallbackNotice = null;
    _safeNotify();

    _detachStream();
    _wifiPollTimer?.cancel();
    _nativeBridgeTimer?.cancel();
    await _transport?.dispose();
    _transport = null;

    preferredMode = mode;
    remoteServerUrl = remoteUrl.trim().isEmpty
        ? 'http://127.0.0.1:3001'
        : remoteUrl.trim();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefBackendMode, preferredMode.id);
      await prefs.setString(_prefRemoteUrl, remoteServerUrl);
    } catch (_) {}

    if (mode == BackendMode.embeddedFfi) {
      try {
        final gw = NativeNetworkBridge.usesPlatformChannel
            ? await NativeNetworkBridge.getDefaultGateway()
            : null;
        _transport = await EmbeddedFfiTransport.open(defaultGatewayOverride: gw);
        if (NativeNetworkBridge.usesPlatformChannel) {
          await _syncNativePlatformTelemetry();
          _startNativePlatformSync();
        }
      } catch (ffiErr) {
        // Gracefully fall back to HTTP/SSE so the user can test UI feel immediately
        // even before compiling native FFI libs for a new target.
        fallbackNotice =
            'Embedded Rust library unavailable ($ffiErr). Falling back to HTTP/SSE at $remoteServerUrl.';
        _transport = HttpSseTransport(baseUrl: remoteServerUrl);
      }
    } else {
      _transport = HttpSseTransport(baseUrl: remoteServerUrl);
    }

    await _loadInitialState();
    isConnecting = false;
    _safeNotify();
  }

  Future<void> _loadInitialState() async {
    final t = _transport;
    if (t == null) return;
    try {
      final results = await Future.wait<dynamic>([
        t.health(),
        t.listRuns(limit: 50),
        t.wifi().catchError((_) => null),
        t.listAliases().catchError((_) => <BssidAlias>[]),
      ]);
      health = results[0] as HealthResponse;
      runs = results[1] as List<TestRun>;
      wifi = results[2] as WifiSnapshot?;
      aliases = results[3] as List<BssidAlias>;
      backendOnline = true;
      error = null;

      _startWifiPolling();

      final running = runs.where((r) => r.status == TestStatus.running).toList();
      if (running.isNotEmpty) {
        await selectRun(running.first.id);
      } else if (runs.isNotEmpty) {
        await selectRun(runs.first.id);
      } else {
        selectedRun = null;
        _resetSamples([]);
        analysis = null;
      }
    } catch (e) {
      backendOnline = false;
      error = 'Cannot reach PacketSteady backend: $e';
    }
    _safeNotify();
  }

  Future<void> _syncNativePlatformTelemetry() async {
    final t = _transport;
    if (t == null || t.mode != BackendMode.embeddedFfi) return;
    final snap = await NativeNetworkBridge.pollWifiSnapshot();
    t.pushWifiSnapshot(snap);
    final gw = await NativeNetworkBridge.getDefaultGateway();
    if (gw != null) {
      t.setDefaultGateway(gw);
    }
  }

  void _startNativePlatformSync() {
    _nativeBridgeTimer?.cancel();
    _nativeBridgeTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _syncNativePlatformTelemetry(),
    );
  }

  void _startWifiPolling() {
    _wifiPollTimer?.cancel();
    _wifiPollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _wifiPollTick++;
      if (isRunning && _wifiPollTick % 2 != 0) return;
      _pollWifiOnce();
    });
  }

  Future<void> _pollWifiOnce() async {
    final t = _transport;
    if (!backendOnline || t == null) return;
    try {
      final next = await t.wifi();
      if (wifi != next) {
        wifi = next;
        _safeNotify();
      }
    } catch (_) {}
  }

  void clearError() {
    error = null;
    _safeNotify();
  }

  void clearFallbackNotice() {
    fallbackNotice = null;
    _safeNotify();
  }

  // Chart toggles
  void toggleStabilityBand() {
    showStabilityBand = !showStabilityBand;
    _safeNotify();
  }

  void toggleDropMarkers() {
    showDropMarkers = !showDropMarkers;
    _safeNotify();
  }

  void toggleGatewaySeries() {
    showGatewaySeries = !showGatewaySeries;
    _safeNotify();
  }

  void toggleMeshNodeSeries() {
    showMeshNodeSeries = !showMeshNodeSeries;
    _safeNotify();
  }

  void togglePureWanSeries() {
    showPureWanSeries = !showPureWanSeries;
    _safeNotify();
  }

  void toggleWifiSignal() {
    showWifiSignal = !showWifiSignal;
    _safeNotify();
  }

  void toggleRoamMarkers() {
    showRoamMarkers = !showRoamMarkers;
    _safeNotify();
  }

  Future<void> saveAlias(String bssid, String alias) async {
    final t = _transport;
    if (t == null) return;
    final saved = await t.upsertAlias(bssid, alias);
    aliases = [saved, ...aliases.where((a) => a.bssid != saved.bssid)];
    if (wifi?.bssid?.toUpperCase() == saved.bssid) {
      wifi = wifi!.copyWith(nodeAlias: saved.alias);
    }
    _safeNotify();
    if (selectedRun != null) {
      await refreshAnalysis(selectedRun!.id);
    }
  }

  Future<void> removeAlias(String bssid) async {
    final t = _transport;
    if (t == null) return;
    final norm = bssid.toUpperCase();
    await t.deleteAlias(norm);
    aliases = aliases.where((a) => a.bssid != norm).toList();
    if (wifi?.bssid?.toUpperCase() == norm) {
      wifi = wifi!.copyWith(clearNodeAlias: true);
    }
    _safeNotify();
    if (selectedRun != null) {
      await refreshAnalysis(selectedRun!.id);
    }
  }

  Future<void> refreshAnalysis(String runId) async {
    final t = _transport;
    if (t == null) return;
    try {
      analysis = await t.getAnalysis(runId);
      _safeNotify();
    } catch (_) {}
  }

  Future<void> startTest(TestConfig config) async {
    final t = _transport;
    if (t == null) return;
    error = null;
    isStarting = true;
    _detachStream();
    _safeNotify();

    try {
      if (Platform.isAndroid || Platform.isIOS) {
        try {
          await WakelockPlus.enable();
        } catch (_) {}
      }
      final run = await t.startTest(config);
      selectedRun = run;
      _resetSamples([]);
      analysis = null;
      ratingHistory = [];
      _samplesSinceAnalysis = 0;
      _lastAnalysisAt = DateTime.fromMillisecondsSinceEpoch(0);
      _lastRunListSyncAt = DateTime.now();
      elapsedMs = 0;
      remainingMs = config.durationSecs != null ? config.durationSecs! * 1000 : null;
      runs = [run, ...runs.where((r) => r.id != run.id)];
      _attachStream(run.id, afterSeq: 0);
    } catch (e) {
      error = e.toString().replaceFirst('Exception: ', '');
    } finally {
      isStarting = false;
      _safeNotify();
    }
  }

  Future<void> stopTest() async {
    final t = _transport;
    if (t == null || selectedRun == null || !isRunning) return;
    isStopping = true;
    error = null;
    _safeNotify();

    try {
      final stopped = await t.stopTest(selectedRun!.id);
      selectedRun = stopped;
      _updateRunInList(stopped);
      await refreshAnalysis(stopped.id);
    } catch (e) {
      error = e.toString().replaceFirst('Exception: ', '');
    } finally {
      isStopping = false;
      _releaseWakelockIfIdle();
      _safeNotify();
    }
  }

  Future<void> selectRun(String id) async {
    final t = _transport;
    if (t == null) return;
    error = null;
    _detachStream();
    isLoadingSamples = true;
    _safeNotify();

    try {
      final results = await Future.wait<dynamic>([
        t.getRun(id),
        t.getSamples(id, maxPoints: 4000),
        t.getAnalysis(id).then<RunAnalysis?>((v) => v).catchError((_) => null),
      ]);
      final run = results[0] as TestRun;
      final loadedSamples = results[1] as List<PingSample>;
      final loadedAnalysis = results[2] as RunAnalysis?;

      selectedRun = run;
      _resetSamples(loadedSamples);
      analysis = loadedAnalysis;
      ratingHistory =
          run.summary.sent > 0 ? [run.summary.rating.score] : [];
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      elapsedMs = run.endedAtMs != null
          ? (run.endedAtMs! - run.startedAtMs).clamp(0, 1 << 60)
          : (nowMs - run.startedAtMs).clamp(0, 1 << 60);
      remainingMs = (run.status == TestStatus.running &&
              run.config.durationSecs != null)
          ? (run.config.durationSecs! * 1000 - elapsedMs).clamp(0, 1 << 60)
          : null;
      _updateRunInList(run);

      if (run.status == TestStatus.running) {
        final lastSeq = loadedSamples.isNotEmpty ? loadedSamples.last.seq : 0;
        _attachStream(run.id, afterSeq: lastSeq);
      }
    } catch (e) {
      error = e.toString().replaceFirst('Exception: ', '');
    } finally {
      isLoadingSamples = false;
      _safeNotify();
    }
  }

  Future<void> deleteRun(String id) async {
    final t = _transport;
    if (t == null) return;
    error = null;
    try {
      if (selectedRun?.id == id) {
        _detachStream();
      }
      await t.deleteRun(id);
      runs = runs.where((r) => r.id != id).toList();
      if (selectedRun?.id == id) {
        if (runs.isNotEmpty) {
          await selectRun(runs.first.id);
        } else {
          selectedRun = null;
          _resetSamples([]);
          analysis = null;
        }
      }
    } catch (e) {
      error = e.toString().replaceFirst('Exception: ', '');
    }
    _safeNotify();
  }

  Future<void> clearAllRuns({bool clearAliases = false}) async {
    final t = _transport;
    if (t == null) return;
    error = null;
    try {
      _detachStream();
      await t.clearAllRuns(clearAliases: clearAliases);
      runs = [];
      selectedRun = null;
      _resetSamples([]);
      analysis = null;
      ratingHistory = [];
      elapsedMs = 0;
      remainingMs = null;
      if (clearAliases) {
        aliases = [];
        if (wifi != null) {
          wifi = wifi!.copyWith(clearNodeAlias: true);
        }
      }
      _releaseWakelockIfIdle();
    } catch (e) {
      error = e.toString().replaceFirst('Exception: ', '');
    }
    _safeNotify();
  }

  Future<String?> exportRun(String format, {String? runId}) async {
    final t = _transport;
    final id = runId ?? selectedRun?.id;
    if (t == null || id == null) return null;
    error = null;
    try {
      final data = await t.exportRunData(id, format);

      if (Platform.isAndroid || Platform.isIOS) {
        final tempDir = await getTemporaryDirectory();
        final file = File(p.join(tempDir.path, data.filename));
        await file.writeAsString(data.content);
        await Share.shareXFiles(
          [XFile(file.path, mimeType: data.mimeType)],
          subject: 'PacketSteady Export (${data.filename})',
        );
        return 'Shared ${data.filename}';
      } else {
        final ext = format.toLowerCase() == 'json' ? 'json' : 'csv';
        final savePath = await FilePicker.platform.saveFile(
          dialogTitle: 'Export PacketSteady ${ext.toUpperCase()}',
          fileName: data.filename,
          type: FileType.custom,
          allowedExtensions: [ext],
        );
        if (savePath == null) return null;
        await File(savePath).writeAsString(data.content);
        return 'Saved ${p.basename(savePath)}';
      }
    } catch (e) {
      error = 'Failed to export ${format.toUpperCase()}: $e';
      _safeNotify();
      return null;
    }
  }

  void _resetSamples(List<PingSample> next) {
    samples = List<PingSample>.from(next);
    var ok = false;
    var gw = false;
    var node = false;
    var sig = false;
    for (final s in samples) {
      if (!ok && s.status == SampleStatus.ok) ok = true;
      if (!gw && s.gatewayRttMs != null) gw = true;
      if (!node && s.meshNodeRttMs != null) node = true;
      if (!sig && s.wifiSignalDbm != null) sig = true;
      if (ok && gw && node && sig) break;
    }
    hasOkSamples = ok;
    hasGatewaySamples = gw;
    hasMeshNodeSamples = node;
    hasWifiSignalSamples = sig;
    samplesVersion++;
  }

  void _appendSample(PingSample sample) {
    if (samples.length >= _maxLiveSamples) {
      samples.removeAt(0);
    }
    samples.add(sample);
    if (!hasOkSamples && sample.status == SampleStatus.ok) hasOkSamples = true;
    if (!hasGatewaySamples && sample.gatewayRttMs != null) {
      hasGatewaySamples = true;
    }
    if (!hasMeshNodeSamples && sample.meshNodeRttMs != null) {
      hasMeshNodeSamples = true;
    }
    if (!hasWifiSignalSamples && sample.wifiSignalDbm != null) {
      hasWifiSignalSamples = true;
    }
    samplesVersion++;
  }

  void _attachStream(String runId, {int afterSeq = 0}) {
    final t = _transport;
    if (t == null) return;
    _detachStream();
    _unsubscribeStream = t.subscribe(
      runId,
      StreamCallbacks(
        onSample: (evt) {
          if (_disposed || selectedRun?.id != evt.runId) return;

          final lastSeq = samples.isNotEmpty ? samples.last.seq : 0;
          if (evt.sample.seq > lastSeq) {
            _appendSample(evt.sample);
            _samplesSinceAnalysis++;
          }

          // Keep live Wi-Fi strip fresh directly from sample telemetry
          final bssid = evt.sample.wifiBssid;
          if (wifi != null && bssid != null) {
            final s = evt.sample;
            final nextAlias = aliasMap[bssid.toUpperCase()] ?? wifi!.nodeAlias;
            wifi = wifi!.copyWith(
              connected: true,
              bssid: bssid,
              signalDbm: s.wifiSignalDbm ?? wifi!.signalDbm,
              freqMhz: s.wifiFreqMhz ?? wifi!.freqMhz,
              band: s.wifiBand ?? wifi!.band,
              txBitrateMbps: s.wifiTxMbps ?? wifi!.txBitrateMbps,
              rxBitrateMbps: s.wifiRxMbps ?? wifi!.rxBitrateMbps,
              nodeAlias: nextAlias,
            );
          }

          final updated = selectedRun!.copyWith(summary: evt.summary);
          selectedRun = updated;

          final nextScore = evt.summary.rating.score;
          if (ratingHistory.length >= 80) {
            ratingHistory = [...ratingHistory.sublist(1), nextScore];
          } else {
            ratingHistory = [...ratingHistory, nextScore];
          }

          elapsedMs = evt.elapsedMs;
          remainingMs = evt.remainingMs;

          final now = DateTime.now();
          if (now.difference(_lastRunListSyncAt).inMilliseconds >= 2500) {
            _lastRunListSyncAt = now;
            _updateRunInList(updated);
          }

          final dropOccurred = evt.sample.status != SampleStatus.ok;
          if (dropOccurred ||
              (_samplesSinceAnalysis >= 10 &&
                  now.difference(_lastAnalysisAt).inMilliseconds >= 4500)) {
            _samplesSinceAnalysis = 0;
            _lastAnalysisAt = now;
            refreshAnalysis(evt.runId);
          }

          _safeNotify();
        },
        onFinished: (evt) {
          if (_disposed) return;
          if (selectedRun?.id == evt.run.id) {
            selectedRun = evt.run;
            if (evt.run.endedAtMs != null) {
              elapsedMs = (evt.run.endedAtMs! - evt.run.startedAtMs)
                  .clamp(0, 1 << 60);
            }
            remainingMs = 0;
            refreshAnalysis(evt.run.id);
          }
          _updateRunInList(evt.run);
          _detachStream();
          _releaseWakelockIfIdle();
          _safeNotify();
        },
        onError: (msg) {
          if (_disposed) return;
          if (kDebugMode) {
            debugPrint('PacketSteady stream error: $msg');
          }
        },
      ),
      afterSeq: afterSeq,
    );
  }

  void _detachStream() {
    _unsubscribeStream?.call();
    _unsubscribeStream = null;
  }

  void _releaseWakelockIfIdle() {
    if ((Platform.isAndroid || Platform.isIOS) && !isRunning) {
      WakelockPlus.disable().catchError((_) {});
    }
  }

  void _updateRunInList(TestRun updated) {
    final idx = runs.indexWhere((r) => r.id == updated.id);
    if (idx == -1) {
      runs = [updated, ...runs];
    } else {
      final next = List<TestRun>.from(runs);
      next[idx] = updated;
      runs = next;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _detachStream();
    _wifiPollTimer?.cancel();
    _nativeBridgeTimer?.cancel();
    _transport?.dispose();
    super.dispose();
  }
}
