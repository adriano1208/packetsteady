import '../models/models.dart';

enum BackendMode {
  embeddedFfi('embedded', 'Embedded Rust Core'),
  remoteHttp('remote', 'Remote HTTP/SSE Server');

  const BackendMode(this.id, this.label);
  final String id;
  final String label;

  static BackendMode fromId(String? id) =>
      id == 'remote' ? BackendMode.remoteHttp : BackendMode.embeddedFfi;
}

typedef UnsubscribeFn = void Function();

class StreamCallbacks {
  const StreamCallbacks({
    required this.onSample,
    required this.onFinished,
    this.onError,
  });

  final void Function(SampleEventPayload event) onSample;
  final void Function(FinishedEventPayload event) onFinished;
  final void Function(String error)? onError;
}

class BufferbloatCallbacks {
  const BufferbloatCallbacks({
    required this.onPoint,
    required this.onCompleted,
    required this.onError,
  });

  final void Function(BufferbloatPoint point) onPoint;
  final void Function(BufferbloatResult result) onCompleted;
  final void Function(String message) onError;
}

/// Isolated backend transport boundary mirroring `web-svelte/src/lib/api/client.ts`.
///
/// Implemented by:
/// - `EmbeddedFfiTransport` (in-process `packetsteady-core` via `dart:ffi`, zero open ports)
/// - `HttpSseTransport` (REST + SSE against `backend-rust` or `backend-csharp`)
abstract class PacketSteadyTransport {
  BackendMode get mode;
  String get endpointDescription;

  Future<HealthResponse> health();
  Future<WifiSnapshot?> wifi();
  Future<List<BssidAlias>> listAliases();
  Future<BssidAlias> upsertAlias(String bssid, String alias);
  Future<void> deleteAlias(String bssid);
  Future<List<TestRun>> listRuns({int limit = 50});
  Future<TestRun> getRun(String id);
  Future<TestRun> startTest(TestConfig config);
  Future<TestRun> stopTest(String id);
  Future<void> deleteRun(String id);
  Future<int> clearAllRuns({bool clearAliases = false});
  Future<List<PingSample>> getSamples(String id, {int? maxPoints});
  Future<RunAnalysis> getAnalysis(String id);
  Future<CompareRunsResponse> compareRuns(String idA, String idB);
  Future<ExportDataPayload> exportRunData(String id, String format);

  UnsubscribeFn subscribe(
    String id,
    StreamCallbacks callbacks, {
    int afterSeq = 0,
  });

  UnsubscribeFn streamBufferbloat(
    String target,
    BufferbloatCallbacks callbacks,
  );

  /// Optional platform push hooks (used by EmbeddedFfiTransport on Android/iOS/Windows/macOS).
  void pushWifiSnapshot(WifiSnapshot? snapshot) {}
  void setDefaultGateway(String? gateway) {}

  Future<void> dispose();
}
