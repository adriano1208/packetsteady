import 'package:flutter_test/flutter_test.dart';
import 'package:packetsteady_flutter/models/models.dart';
import 'package:packetsteady_flutter/utils/format.dart';

void main() {
  group('Models JSON deserialization', () {
    test('parses HealthResponse and TestRun payload matching Rust/C# API', () {
      final health = HealthResponse.fromJson({
        'status': 'ok',
        'version': '0.1.0',
        'probeMode': 'native-icmp',
        'defaultGateway': '192.168.1.1',
      });
      expect(health.probeMode, ProbeMode.nativeIcmp);
      expect(health.defaultGateway, '192.168.1.1');

      final run = TestRun.fromJson({
        'id': 'run-123',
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
        'status': 'running',
        'startedAtMs': 1700000000000,
        'endedAtMs': null,
        'summary': {
          'sent': 10,
          'received': 10,
          'dropped': 0,
          'packetLossPct': 0.0,
          'lastRttMs': 12.4,
          'minRttMs': 10.1,
          'maxRttMs': 15.2,
          'meanRttMs': 12.3,
          'stdDevMs': 1.1,
          'jitterMs': 0.8,
          'meanAbsDeltaMs': 0.9,
          'p50RttMs': 12.2,
          'p95RttMs': 14.8,
          'p99RttMs': 15.1,
          'currentDropStreak': 0,
          'maxDropStreak': 0,
          'grade': 'steady',
          'rating': {
            'score': 96.4,
            'overallScore': 96.4,
            'recentScore': 97.0,
            'sampleCount': 10,
            'windowSize': 60,
            'trendDelta': 0.6,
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
      });

      expect(run.status, TestStatus.running);
      expect(run.summary.grade, StabilityGrade.steady);
      expect(run.summary.rating.tier, 'A+');
      expect(run.summary.rating.readiness.gaming, WorkloadStatus.excellent);
    });
  });

  group('Formatters', () {
    test('formats milliseconds, percentages, and durations', () {
      expect(formatMs(null), '—');
      expect(formatMs(0.456), '0.46');
      expect(formatMs(12.34), '12.3');
      expect(formatPct(0), '0%');
      expect(formatPct(1.25), '1.25%');
      expect(formatDurationMs(65000), '01:05');
      expect(formatDurationMs(3661000), '1:01:01');
    });
  });
}
