import 'package:material_ui/material_ui.dart';
import '../models/models.dart';

String formatMs(double? value, {int digits = 1}) {
  if (value == null || value.isNaN) return '—';
  if (value < 1) return value.toStringAsFixed(2);
  return value.toStringAsFixed(digits);
}

String formatPct(double? value) {
  if (value == null || value.isNaN) return '—';
  return '${value.toStringAsFixed(value == 0 ? 0 : 2)}%';
}

String formatDurationMs(int? ms) {
  if (ms == null || ms < 0) return '—';
  final totalSec = (ms / 1000).round();
  final hrs = totalSec ~/ 3600;
  final mins = (totalSec % 3600) ~/ 60;
  final secs = totalSec % 60;
  String pad(int n) => n.toString().padLeft(2, '0');
  if (hrs > 0) {
    return '$hrs:${pad(mins)}:${pad(secs)}';
  }
  return '${pad(mins)}:${pad(secs)}';
}

String formatClock(int timestampMs) {
  final dt = DateTime.fromMillisecondsSinceEpoch(timestampMs);
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${pad(dt.hour)}:${pad(dt.minute)}:${pad(dt.second)}';
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String formatShortDate(int timestampMs) {
  final dt = DateTime.fromMillisecondsSinceEpoch(timestampMs);
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${_months[dt.month - 1]} ${dt.day}, ${pad(dt.hour)}:${pad(dt.minute)}';
}

class GradeMeta {
  const GradeMeta({
    required this.label,
    required this.color,
    required this.bgColor,
    required this.borderColor,
  });

  final String label;
  final Color color;
  final Color bgColor;
  final Color borderColor;
}

GradeMeta gradeMeta(StabilityGrade grade, bool isDark) {
  switch (grade) {
    case StabilityGrade.steady:
      final c = isDark ? const Color(0xFF6EE7B7) : const Color(0xFF047857);
      return GradeMeta(
        label: 'Steady',
        color: c,
        bgColor: const Color(0xFF10B981).withValues(alpha: 0.15),
        borderColor: const Color(0xFF10B981).withValues(alpha: 0.32),
      );
    case StabilityGrade.minorJitter:
      final c = isDark ? const Color(0xFFFCD34D) : const Color(0xFFB45309);
      return GradeMeta(
        label: 'Minor Jitter',
        color: c,
        bgColor: const Color(0xFFF59E0B).withValues(alpha: 0.15),
        borderColor: const Color(0xFFF59E0B).withValues(alpha: 0.32),
      );
    case StabilityGrade.unstable:
      final c = isDark ? const Color(0xFFFDBA74) : const Color(0xFFC2410C);
      return GradeMeta(
        label: 'Unstable',
        color: c,
        bgColor: const Color(0xFFF97316).withValues(alpha: 0.15),
        borderColor: const Color(0xFFF97316).withValues(alpha: 0.32),
      );
    case StabilityGrade.degraded:
      final c = isDark ? const Color(0xFFFDA4AF) : const Color(0xFFBE123C);
      return GradeMeta(
        label: 'Degraded',
        color: c,
        bgColor: const Color(0xFFF43F5E).withValues(alpha: 0.15),
        borderColor: const Color(0xFFF43F5E).withValues(alpha: 0.32),
      );
    case StabilityGrade.pending:
      final c = isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569);
      return GradeMeta(
        label: 'Waiting',
        color: c,
        bgColor: const Color(0xFF64748B).withValues(alpha: 0.15),
        borderColor: const Color(0xFF64748B).withValues(alpha: 0.32),
      );
  }
}
