import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import 'ffi_bindings.dart';
import 'transport.dart';

/// In-process embedded Rust `packetsteady-core` transport powered by `dart:ffi`
/// and `NativeCallable.listener` (zero open ports, zero UI isolate blocking).
class EmbeddedFfiTransport extends PacketSteadyTransport {
  EmbeddedFfiTransport._({
    required PacketSteadyFfiBindings bindings,
    required Pointer<PsHandle> handle,
    required this.dbPath,
  })  : _bindings = bindings,
        _handle = handle;

  final PacketSteadyFfiBindings _bindings;
  Pointer<PsHandle> _handle;
  final String dbPath;
  bool _disposed = false;

  final Map<String, NativeCallable<PsCallbackNative>> _activeCallables = {};

  @override
  BackendMode get mode => BackendMode.embeddedFfi;

  @override
  String get endpointDescription => 'In-process Rust core ($dbPath)';

  /// Initializes the embedded Rust engine, reusing `../data/packetsteady.db` on Linux dev runs
  /// (matching `desktop-tauri` and `packetsteady-api`) or OS app-support storage on mobile/release.
  static Future<EmbeddedFfiTransport> open({
    String? defaultGatewayOverride,
  }) async {
    final bindings = PacketSteadyFfiBindings.load();
    final dbPath = await _resolveDbPath();
    final useExternalWifi = Platform.isLinux ? 0 : 1;

    final dbPtr = dbPath.toNativeUtf8();
    final gwPtr = (defaultGatewayOverride != null &&
            defaultGatewayOverride.trim().isNotEmpty)
        ? defaultGatewayOverride.trim().toNativeUtf8()
        : nullptr;

    try {
      final handle = bindings.psInit(dbPtr, useExternalWifi, gwPtr);
      if (handle == nullptr) {
        final errPtr = bindings.psLastError();
        final errMsg = errPtr != nullptr
            ? _consumeNativeString(bindings, errPtr)
            : 'Unknown initialization error';
        throw StateError('Failed to initialize embedded PacketSteady core: $errMsg');
      }
      return EmbeddedFfiTransport._(
        bindings: bindings,
        handle: handle,
        dbPath: dbPath,
      );
    } finally {
      calloc.free(dbPtr);
      if (gwPtr != nullptr) calloc.free(gwPtr);
    }
  }

  static Future<String> _resolveDbPath() async {
    final envPath = Platform.environment['PACKETSTEADY_DB'];
    if (envPath != null && envPath.trim().isNotEmpty) {
      return envPath.trim();
    }

    // On Linux desktop dev, share the repo's `../data/packetsteady.db` if present.
    if (Platform.isLinux) {
      final repoDbDir =
          Directory(p.normalize(p.join(Directory.current.path, '..', 'data')));
      if (repoDbDir.existsSync()) {
        return p.join(repoDbDir.path, 'packetsteady.db');
      }
    }

    final appDir = await getApplicationSupportDirectory();
    return p.join(appDir.path, 'packetsteady.db');
  }

  static String _consumeNativeString(
    PacketSteadyFfiBindings bindings,
    Pointer<Utf8> ptr,
  ) {
    if (ptr == nullptr) return '';
    try {
      return ptr.toDartString();
    } finally {
      bindings.psFreeString(ptr);
    }
  }

  Future<dynamic> _invoke(String cmd, [Map<String, dynamic>? payload]) {
    if (_disposed || _handle == nullptr) {
      return Future.error(StateError('Embedded PacketSteady core is disposed'));
    }

    final completer = Completer<dynamic>();
    late final NativeCallable<PsCallbackNative> callable;

    void onResult(int status, Pointer<Utf8> payloadPtr) {
      final text = _consumeNativeString(_bindings, payloadPtr);
      callable.close();
      if (completer.isCompleted) return;
      if (status == 1) {
        try {
          completer.complete(text.isEmpty ? null : jsonDecode(text));
        } catch (e) {
          completer.completeError(FormatException('Invalid JSON from Rust FFI: $e'));
        }
      } else {
        completer.completeError(Exception(text.isEmpty ? 'FFI error' : text));
      }
    }

    callable = NativeCallable<PsCallbackNative>.listener(onResult);

    final cmdPtr = cmd.toNativeUtf8();
    final payloadPtr = jsonEncode(payload ?? const <String, dynamic>{}).toNativeUtf8();
    try {
      _bindings.psInvokeAsync(
        _handle,
        cmdPtr,
        payloadPtr,
        callable.nativeFunction,
      );
    } catch (e) {
      callable.close();
      rethrow;
    } finally {
      calloc.free(cmdPtr);
      calloc.free(payloadPtr);
    }

    return completer.future;
  }

  @override
  void pushWifiSnapshot(WifiSnapshot? snapshot) {
    if (_disposed || _handle == nullptr) return;
    final ptr = snapshot != null
        ? jsonEncode(snapshot.toJson()).toNativeUtf8()
        : nullptr;
    try {
      _bindings.psSetWifiSnapshot(_handle, ptr);
    } finally {
      if (ptr != nullptr) calloc.free(ptr);
    }
  }

  @override
  void setDefaultGateway(String? gateway) {
    if (_disposed || _handle == nullptr) return;
    final clean = gateway?.trim();
    final ptr =
        (clean != null && clean.isNotEmpty) ? clean.toNativeUtf8() : nullptr;
    try {
      _bindings.psSetDefaultGateway(_handle, ptr);
    } finally {
      if (ptr != nullptr) calloc.free(ptr);
    }
  }

  @override
  Future<HealthResponse> health() async {
    final res = await _invoke('health') as Map<String, dynamic>;
    return HealthResponse.fromJson(res);
  }

  @override
  Future<WifiSnapshot?> wifi() async {
    final res = await _invoke('get_wifi');
    if (res == null) return null;
    return WifiSnapshot.fromJson(res as Map<String, dynamic>);
  }

  @override
  Future<List<BssidAlias>> listAliases() async {
    final res = await _invoke('list_aliases') as List<dynamic>;
    return res
        .map((e) => BssidAlias.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<BssidAlias> upsertAlias(String bssid, String alias) async {
    final res = await _invoke('upsert_alias', {'bssid': bssid, 'alias': alias})
        as Map<String, dynamic>;
    return BssidAlias.fromJson(res);
  }

  @override
  Future<void> deleteAlias(String bssid) async {
    await _invoke('delete_alias', {'bssid': bssid});
  }

  @override
  Future<List<TestRun>> listRuns({int limit = 50}) async {
    final res = await _invoke('list_runs', {'limit': limit}) as List<dynamic>;
    return res.map((e) => TestRun.fromJson(e as Map<String, dynamic>)).toList();
  }

  @override
  Future<TestRun> getRun(String id) async {
    final res = await _invoke('get_run', {'id': id}) as Map<String, dynamic>;
    return TestRun.fromJson(res);
  }

  @override
  Future<TestRun> startTest(TestConfig config) async {
    final res =
        await _invoke('start_test', config.toJson()) as Map<String, dynamic>;
    return TestRun.fromJson(res);
  }

  @override
  Future<TestRun> stopTest(String id) async {
    final res = await _invoke('stop_test', {'id': id}) as Map<String, dynamic>;
    return TestRun.fromJson(res);
  }

  @override
  Future<void> deleteRun(String id) async {
    await _invoke('delete_run', {'id': id});
  }

  @override
  Future<int> clearAllRuns({bool clearAliases = false}) async {
    final res = await _invoke('clear_all_runs', {'clearAliases': clearAliases})
        as Map<String, dynamic>;
    return (res['deletedRuns'] as num?)?.toInt() ?? 0;
  }

  @override
  Future<List<PingSample>> getSamples(String id, {int? maxPoints}) async {
    final res = await _invoke('get_samples', {
      'id': id,
      if (maxPoints != null) 'maxPoints': maxPoints,
    }) as List<dynamic>;
    return res
        .map((e) => PingSample.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<RunAnalysis> getAnalysis(String id) async {
    final res =
        await _invoke('get_analysis', {'id': id}) as Map<String, dynamic>;
    return RunAnalysis.fromJson(res);
  }

  @override
  Future<CompareRunsResponse> compareRuns(String idA, String idB) async {
    final res = await _invoke('compare_runs', {'idA': idA, 'idB': idB})
        as Map<String, dynamic>;
    return CompareRunsResponse.fromJson(res);
  }

  @override
  Future<ExportDataPayload> exportRunData(String id, String format) async {
    final res =
        await _invoke('export_run_data', {'id': id, 'format': format})
            as Map<String, dynamic>;
    return ExportDataPayload.fromJson(res);
  }

  @override
  UnsubscribeFn subscribe(
    String id,
    StreamCallbacks callbacks, {
    int afterSeq = 0,
  }) {
    if (_disposed || _handle == nullptr) return () {};

    var active = true;
    String? subId;
    late final NativeCallable<PsCallbackNative> callable;

    void closeCallable() {
      if (subId != null) {
        _activeCallables.remove(subId);
      }
      callable.close();
    }

    void onEvent(int status, Pointer<Utf8> payloadPtr) {
      final text = _consumeNativeString(_bindings, payloadPtr);
      if (status == 1) {
        active = false;
        closeCallable();
        return;
      }
      if (!active) return;

      if (status == 2) {
        active = false;
        callbacks.onError?.call(text.isEmpty ? 'Stream error' : text);
        closeCallable();
        return;
      }

      try {
        final json = jsonDecode(text) as Map<String, dynamic>;
        final type = json['type'] as String?;
        if (type == 'sample') {
          callbacks.onSample(SampleEventPayload.fromJson(json));
        } else if (type == 'finished') {
          active = false;
          callbacks.onFinished(FinishedEventPayload.fromJson(json));
        }
      } catch (e) {
        callbacks.onError?.call('Malformed event payload: $e');
      }
    }

    callable = NativeCallable<PsCallbackNative>.listener(onEvent);

    final idPtr = id.toNativeUtf8();
    try {
      final subPtr = _bindings.psSubscribeTest(
        _handle,
        idPtr,
        afterSeq,
        callable.nativeFunction,
      );
      if (subPtr != nullptr) {
        subId = _consumeNativeString(_bindings, subPtr);
        _activeCallables[subId] = callable;
      }
    } finally {
      calloc.free(idPtr);
    }

    return () {
      if (!active) return;
      active = false;
      final toCancel = subId;
      subId = null;
      if (toCancel != null && !_disposed && _handle != nullptr) {
        final ptr = toCancel.toNativeUtf8();
        try {
          _bindings.psUnsubscribe(_handle, ptr);
        } finally {
          calloc.free(ptr);
        }
      }
    };
  }

  @override
  UnsubscribeFn streamBufferbloat(
    String target,
    BufferbloatCallbacks callbacks,
  ) {
    if (_disposed || _handle == nullptr) return () {};

    var active = true;
    String? subId;
    late final NativeCallable<PsCallbackNative> callable;

    void closeCallable() {
      if (subId != null) {
        _activeCallables.remove(subId);
      }
      callable.close();
    }

    void onEvent(int status, Pointer<Utf8> payloadPtr) {
      final text = _consumeNativeString(_bindings, payloadPtr);
      if (status == 1) {
        active = false;
        closeCallable();
        return;
      }
      if (!active) return;

      if (status == 2) {
        active = false;
        callbacks.onError(text.isEmpty ? 'Bufferbloat stream error' : text);
        closeCallable();
        return;
      }

      try {
        final json = jsonDecode(text) as Map<String, dynamic>;
        final type = json['type'] as String?;
        if (type == 'point') {
          callbacks.onPoint(
            BufferbloatPoint.fromJson(json['point'] as Map<String, dynamic>),
          );
        } else if (type == 'completed') {
          active = false;
          callbacks.onCompleted(
            BufferbloatResult.fromJson(json['result'] as Map<String, dynamic>),
          );
        } else if (type == 'error') {
          active = false;
          callbacks.onError((json['message'] as String?) ?? 'Bufferbloat error');
        }
      } catch (e) {
        callbacks.onError('Malformed bufferbloat payload: $e');
      }
    }

    callable = NativeCallable<PsCallbackNative>.listener(onEvent);

    final targetPtr = target.toNativeUtf8();
    try {
      final subPtr = _bindings.psStreamBufferbloat(
        _handle,
        targetPtr,
        callable.nativeFunction,
      );
      if (subPtr != nullptr) {
        subId = _consumeNativeString(_bindings, subPtr);
        _activeCallables[subId] = callable;
      }
    } finally {
      calloc.free(targetPtr);
    }

    return () {
      if (!active) return;
      active = false;
      final toCancel = subId;
      subId = null;
      if (toCancel != null && !_disposed && _handle != nullptr) {
        final ptr = toCancel.toNativeUtf8();
        try {
          _bindings.psUnsubscribe(_handle, ptr);
        } finally {
          calloc.free(ptr);
        }
      }
    };
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final h = _handle;
    _handle = nullptr;
    if (h != nullptr) {
      _bindings.psDestroy(h);
    }
    for (final c in _activeCallables.values) {
      c.close();
    }
    _activeCallables.clear();
  }
}
