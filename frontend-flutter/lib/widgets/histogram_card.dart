import 'package:material_ui/material_ui.dart';

import '../charts/histogram_bar_chart.dart';
import '../state/session_controller.dart';
import '../theme/ps_theme.dart';
import '../utils/format.dart';
import 'ps_brand_icon.dart';

class HistogramCard extends StatelessWidget {
  const HistogramCard({super.key, required this.session});
  final PacketSteadySession session;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    final summary = session.selectedRun?.summary;

    return PsCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.bar_chart_rounded, size: 16, color: p.amber),
                      const SizedBox(width: 6),
                      Text(
                        'Latency Distribution',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: p.textPrimary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Tight clustering = steady line · long right tail = spikes',
                    style: TextStyle(fontSize: 11.5, color: p.textMuted),
                  ),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  _PctPill(
                    label: 'Median',
                    value: formatMs(summary?.p50RttMs),
                    color: p.cyan,
                  ),
                  _PctPill(
                    label: 'P95',
                    value: formatMs(summary?.p95RttMs),
                    color: p.sky,
                  ),
                  _PctPill(
                    label: 'P99',
                    value: formatMs(summary?.p99RttMs),
                    color: p.amber,
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 224,
            child: HistogramBarChart(samples: session.samples),
          ),
        ],
      ),
    );
  }
}

class _PctPill extends StatelessWidget {
  const _PctPill({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    return PsInset(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      borderRadius: 8,
      child: RichText(
        text: TextSpan(
          style: psMono(size: 10.5, color: p.textMuted),
          children: [
            TextSpan(text: '$label '),
            TextSpan(
              text: value,
              style: psMono(size: 10.5, weight: FontWeight.w700, color: color),
            ),
          ],
        ),
      ),
    );
  }
}
