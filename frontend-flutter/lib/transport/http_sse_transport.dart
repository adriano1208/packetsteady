import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/models.dart';
import 'transport.dart';

/// HTTP REST + Server-Sent Events (SSE) transport targeting either `backend-rust`
/// (`packetsteady-api`) or `backend-csharp` (`PacketSteady.Api`).
class HttpSseTransport extends PacketSteadyTransport {
  HttpSseTransport({required String baseUrl})
      : baseUrl = _normalizeBaseUrl(baseUrl),
        _client = http.Client();

  final String baseUrl;
  final http.Client _client;

  static String _normalizeBaseUrl(String raw) {
    final trimmed = raw.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.isEmpty) return 'http://127.0.0.1:3001';
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      return 'http://$trimmed';
    }
    return trimmed;
  }

  @override
  BackendMode get mode => BackendMode.remoteHttp;

  @override
  String get endpointDescription => baseUrl;

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = Uri.parse('$baseUrl$path');
    if (query == null || query.isEmpty) return base;
    return base.replace(queryParameters: query);
  }

  dynamic _decodeResponse(http.Response res) {
    if (res.statusCode < 200 || res.statusCode >= 300) {
      var message = 'Request failed (${res.statusCode})';
      try {
        final body = jsonDecode(res.body);
        if (body is Map<String, dynamic> && body['error'] is String) {
          message = body['error'] as String;
        }
      } catch (_) {}
      throw Exception(message);
    }
    if (res.statusCode == 204 || res.body.trim().isEmpty) return null;
    return jsonDecode(res.body);
  }

  @override
  Future<HealthResponse> health() async {
    final res = await _client
        .get(_uri('/api/health'))
        .timeout(const Duration(seconds: 5));
    return HealthResponse.fromJson(_decodeResponse(res) as Map<String, dynamic>);
  }

  @override
  Future<WifiSnapshot?> wifi() async {
    final res = await _client
        .get(_uri('/api/wifi'))
        .timeout(const Duration(seconds: 5));
    final data = _decodeResponse(res);
    if (data == null) return null;
    return WifiSnapshot.fromJson(data as Map<String, dynamic>);
  }

  @override
  Future<List<BssidAlias>> listAliases() async {
    final res = await _client.get(_uri('/api/nodes'));
    final data = _decodeResponse(res) as List<dynamic>;
    return data
        .map((e) => BssidAlias.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<BssidAlias> upsertAlias(String bssid, String alias) async {
    final res = await _client.put(
      _uri('/api/nodes/${Uri.encodeComponent(bssid)}'),
      headers: const {'Content-Type': 'application/json'},
      body: jsonEncode({'alias': alias}),
    );
    return BssidAlias.fromJson(_decodeResponse(res) as Map<String, dynamic>);
  }

  @override
  Future<void> deleteAlias(String bssid) async {
    final res = await _client.delete(
      _uri('/api/nodes/${Uri.encodeComponent(bssid)}'),
    );
    if (res.statusCode != 204) _decodeResponse(res);
  }

  @override
  Future<List<TestRun>> listRuns({int limit = 50}) async {
    final res = await _client.get(_uri('/api/tests', {'limit': '$limit'}));
    final data = _decodeResponse(res) as List<dynamic>;
    return data.map((e) => TestRun.fromJson(e as Map<String, dynamic>)).toList();
  }

  @override
  Future<TestRun> getRun(String id) async {
    final res =
        await _client.get(_uri('/api/tests/${Uri.encodeComponent(id)}'));
    return TestRun.fromJson(_decodeResponse(res) as Map<String, dynamic>);
  }

  @override
  Future<TestRun> startTest(TestConfig config) async {
    final res = await _client.post(
      _uri('/api/tests'),
      headers: const {'Content-Type': 'application/json'},
      body: jsonEncode(config.toJson()),
    );
    return TestRun.fromJson(_decodeResponse(res) as Map<String, dynamic>);
  }

  @override
  Future<TestRun> stopTest(String id) async {
    final res = await _client.post(
      _uri('/api/tests/${Uri.encodeComponent(id)}/stop'),
    );
    return TestRun.fromJson(_decodeResponse(res) as Map<String, dynamic>);
  }

  @override
  Future<void> deleteRun(String id) async {
    final res = await _client.delete(
      _uri('/api/tests/${Uri.encodeComponent(id)}'),
    );
    if (res.statusCode != 204) _decodeResponse(res);
  }

  @override
  Future<int> clearAllRuns({bool clearAliases = false}) async {
    final res = await _client.delete(
      _uri('/api/tests', clearAliases ? {'clearAliases': 'true'} : null),
    );
    final data = _decodeResponse(res) as Map<String, dynamic>;
    return (data['deletedRuns'] as num?)?.toInt() ?? 0;
  }

  @override
  Future<List<PingSample>> getSamples(String id, {int? maxPoints}) async {
    final res = await _client.get(
      _uri(
        '/api/tests/${Uri.encodeComponent(id)}/samples',
        maxPoints != null ? {'maxPoints': '$maxPoints'} : null,
      ),
    );
    final data = _decodeResponse(res) as List<dynamic>;
    return data
        .map((e) => PingSample.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<RunAnalysis> getAnalysis(String id) async {
    final res = await _client
        .get(_uri('/api/tests/${Uri.encodeComponent(id)}/analysis'));
    return RunAnalysis.fromJson(_decodeResponse(res) as Map<String, dynamic>);
  }

  @override
  Future<CompareRunsResponse> compareRuns(String idA, String idB) async {
    final res = await _client.get(_uri('/api/compare', {'a': idA, 'b': idB}));
    return CompareRunsResponse.fromJson(
      _decodeResponse(res) as Map<String, dynamic>,
    );
  }

  @override
  Future<ExportDataPayload> exportRunData(String id, String format) async {
    final res = await _client.get(
      _uri('/api/tests/${Uri.encodeComponent(id)}/export', {'format': format}),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Export failed (${res.statusCode})');
    }
    final isJson = format.toLowerCase() == 'json';
    final cd = res.headers['content-disposition'] ?? '';
    final match = RegExp(r'filename="?([^";]+)"?').firstMatch(cd);
    final shortId = id.length > 8 ? id.substring(0, 8) : id;
    final filename =
        match?.group(1) ?? 'packetsteady-$shortId.${isJson ? 'json' : 'csv'}';
    return ExportDataPayload(
      filename: filename,
      mimeType: isJson ? 'application/json' : 'text/csv',
      content: res.body,
    );
  }

  UnsubscribeFn _openSse(
    Uri uri,
    void Function(String eventName, String data) onFrame,
    void Function(String error)? onError,
  ) {
    final streamClient = http.Client();
    StreamSubscription<String>? sub;
    var closed = false;

    void cancel() {
      if (closed) return;
      closed = true;
      sub?.cancel();
      streamClient.close();
    }

    () async {
      try {
        final req = http.Request('GET', uri)
          ..headers['Accept'] = 'text/event-stream'
          ..headers['Cache-Control'] = 'no-cache';
        final streamed = await streamClient.send(req);
        if (closed) return;
        if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
          onError?.call('SSE connection failed (${streamed.statusCode})');
          cancel();
          return;
        }

        var currentEvent = 'message';
        final dataLines = <String>[];

        sub = streamed.stream
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen(
          (line) {
            if (closed) return;
            if (line.isEmpty) {
              if (dataLines.isNotEmpty) {
                final payload = dataLines.join('\n');
                final evt = currentEvent;
                currentEvent = 'message';
                dataLines.clear();
                onFrame(evt, payload);
              }
              return;
            }
            if (line.startsWith(':')) return; // SSE comment / keepalive
            if (line.startsWith('event:')) {
              currentEvent = line.substring(6).trim();
            } else if (line.startsWith('data:')) {
              dataLines.add(line.substring(5).trimLeft());
            }
          },
          onError: (Object err) {
            if (!closed) {
              onError?.call(err.toString());
              cancel();
            }
          },
          onDone: cancel,
          cancelOnError: true,
        );
      } catch (e) {
        if (!closed) {
          onError?.call(e.toString());
          cancel();
        }
      }
    }();

    return cancel;
  }

  @override
  UnsubscribeFn subscribe(
    String id,
    StreamCallbacks callbacks, {
    int afterSeq = 0,
  }) {
    late UnsubscribeFn cancel;
    cancel = _openSse(
      _uri(
        '/api/tests/${Uri.encodeComponent(id)}/stream',
        {'afterSeq': '$afterSeq'},
      ),
      (eventName, data) {
        try {
          final json = jsonDecode(data) as Map<String, dynamic>;
          if (eventName == 'sample' || json['type'] == 'sample') {
            callbacks.onSample(SampleEventPayload.fromJson(json));
          } else if (eventName == 'finished' || json['type'] == 'finished') {
            callbacks.onFinished(FinishedEventPayload.fromJson(json));
            cancel();
          }
        } catch (_) {}
      },
      callbacks.onError,
    );
    return cancel;
  }

  @override
  UnsubscribeFn streamBufferbloat(
    String target,
    BufferbloatCallbacks callbacks,
  ) {
    late UnsubscribeFn cancel;
    cancel = _openSse(
      _uri('/api/bufferbloat/stream', {'target': target}),
      (eventName, data) {
        try {
          final json = jsonDecode(data) as Map<String, dynamic>;
          if (eventName == 'point' || json['type'] == 'point') {
            callbacks.onPoint(
              BufferbloatPoint.fromJson(json['point'] as Map<String, dynamic>),
            );
          } else if (eventName == 'completed' || json['type'] == 'completed') {
            callbacks.onCompleted(
              BufferbloatResult.fromJson(
                  json['result'] as Map<String, dynamic>),
            );
            cancel();
          } else if (eventName == 'error' || json['type'] == 'error') {
            callbacks.onError(
              (json['message'] as String?) ?? 'Bufferbloat stream error',
            );
            cancel();
          }
        } catch (_) {}
      },
      callbacks.onError,
    );
    return cancel;
  }

  @override
  Future<void> dispose() async {
    _client.close();
  }
}
