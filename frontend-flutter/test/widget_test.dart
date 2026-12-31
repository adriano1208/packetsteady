import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:packetsteady_flutter/main.dart';
import 'package:packetsteady_flutter/models/models.dart';
import 'package:packetsteady_flutter/state/session_controller.dart';
import 'package:packetsteady_flutter/state/theme_controller.dart';
import 'package:packetsteady_flutter/theme/ps_theme.dart';

PacketSteadySession _sampleSession() {
  final session = PacketSteadySession()
    ..backendOnline = true
    ..health = const HealthResponse(
      status: 'ok',
      version: '0.1.0',
      probeMode: ProbeMode.nativeIcmp,
      defaultGateway: '192.168.1.1',
    )
    ..wifi = const WifiSnapshot(
      interfaceName: 'wlp3s0',
      connected: true,
      bssid: 'AA:BB:CC:DD:EE:FF',
      ssid: 'MeshHome',
      freqMhz: 5180,
      band: '5 GHz',
      channel: 36,
      signalDbm: -48,
      rxBitrateMbps: 866,
      txBitrateMbps: 780,
      nodeAlias: 'Office Node',
    )
    ..selectedRun = TestRun.fromJson({
      'id': 'run-1',
      'config': {
        'targetHost': '1.1.1.1',
        'durationSecs': 60,
        'intervalMs': 1000,
        'timeoutMs': 1500,
        'packetSizeBytes': 32,
        'protocol': 'icmp',
        'gatewayHost': '192.168.1.1',
      },
      'resolvedIp': '1.1.1.1',
      'status': 'completed',
      'startedAtMs': 1700000000000,
      'endedAtMs': 1700000060000,
      'summary': {
        'sent': 3,
        'received': 3,
        'dropped': 0,
        'packetLossPct': 0.0,
        'lastRttMs': 12.4,
        'minRttMs': 11.2,
        'maxRttMs': 14.0,
        'meanRttMs': 12.5,
        'stdDevMs': 1.1,
        'jitterMs': 0.7,
        'meanAbsDeltaMs': 0.9,
        'p50RttMs': 12.4,
        'p95RttMs': 13.9,
        'p99RttMs': 14.0,
        'currentDropStreak': 0,
        'maxDropStreak': 0,
        'grade': 'steady',
        'rating': {
          'score': 96.0,
          'overallScore': 96.0,
          'recentScore': 96.5,
          'sampleCount': 3,
          'windowSize': 60,
          'trendDelta': 0.5,
          'trend': 'improving',
          'tier': 'A+',
          'label': 'Rock Solid',
          'insight': 'Steady low-jitter connection.',
          'factors': [],
          'readiness': {
            'videoCalls': 'excellent',
            'gaming': 'excellent',
            'streaming': 'excellent',
          },
        },
      },
    })
    ..samples = [
      const PingSample(
        seq: 1,
        timestampMs: 1700000001000,
        rttMs: 11.2,
        status: SampleStatus.ok,
        gatewayRttMs: 2.1,
        gatewayStatus: SampleStatus.ok,
        wifiSignalDbm: -48,
      ),
      const PingSample(
        seq: 2,
        timestampMs: 1700000002000,
        rttMs: 12.4,
        status: SampleStatus.ok,
        gatewayRttMs: 2.3,
        gatewayStatus: SampleStatus.ok,
        wifiSignalDbm: -49,
      ),
      const PingSample(
        seq: 3,
        timestampMs: 1700000003000,
        rttMs: 14.0,
        status: SampleStatus.ok,
        gatewayRttMs: 2.0,
        gatewayStatus: SampleStatus.ok,
        wifiSignalDbm: -48,
      ),
    ]
    ..hasOkSamples = true
    ..hasGatewaySamples = true
    ..hasWifiSignalSamples = true;
  session.runs = [session.selectedRun!];
  return session;
}

void main() {
  for (final entry in {
    'Desktop (1400x880)': const Size(1400, 880),
    'Tablet (900x800)': const Size(900, 800),
    'Mobile (390x844)': const Size(390, 844),
  }.entries) {
    testWidgets('DashboardScreen renders cleanly on ${entry.key}',
        (WidgetTester tester) async {
      tester.view.physicalSize = entry.value;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final session = _sampleSession();
      final theme = ThemeController();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildPsTheme(PsPalette.dark),
          home: DashboardScreen(
            session: session,
            themeController: theme,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('PacketSteady'), findsOneWidget);
      expect(find.text('Live Latency & Stability Timeline'), findsOneWidget);
      expect(tester.takeException(), isNull);

      session.dispose();
      theme.dispose();
    });
  }
}
