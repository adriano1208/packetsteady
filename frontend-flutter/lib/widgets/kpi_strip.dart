import 'package:material_ui/material_ui.dart';

import '../models/models.dart';
import '../state/session_controller.dart';
import '../theme/ps_theme.dart';
import '../utils/format.dart';
import 'ps_brand_icon.dart';

class KpiStrip extends StatelessWidget {
  const KpiStrip({super.key, required this.session});
  final PacketSteadySession session;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    final summary = session.selectedRun?.summary;
    final grade = gradeMeta(summary?.grade ?? StabilityGrade.pending, p.isDark);
    final hasLoss = (summary?.dropped ?? 0) > 0;

    final cards = [
      // 1. Live / Last Ping
      _KpiCard(
        icon: Icons.show_chart_rounded,
        iconColor: p.cyan,
        label: 'Live',
        trailing: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: grade.bgColor,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: grade.borderColor),
          ),
          child: Text(
            grade.label,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              color: grade.color,
            ),
          ),
        ),
        value: formatMs(summary?.lastRttMs),
        unit: 'ms',
        valueColor: p.textPrimary,
        footer: summary != null
            ? '${summary.received}/${summary.sent} ok'
            : 'Idle',
      ),
      // 2. Average & Median
      _KpiCard(
        icon: Icons.speed_rounded,
        iconColor: p.sky,
        label: 'Average',
        trailing: Text('Mean', style: psMono(size: 10, color: p.textMuted)),
        value: formatMs(summary?.meanRttMs),
        unit: 'ms',
        valueColor: p.sky,
        footer: 'Median: ${formatMs(summary?.p50RttMs)} ms',
      ),
      // 3. Min / Max
      _KpiCard(
        icon: Icons.swap_vert_rounded,
        iconColor: p.emerald,
        label: 'Min / Max',
        customValue: RichText(
          overflow: TextOverflow.ellipsis,
          text: TextSpan(
            children: [
              TextSpan(
                text: formatMs(summary?.minRttMs),
                style: psMono(
                    size: 17, weight: FontWeight.w700, color: p.emerald),
              ),
              TextSpan(
                text: ' / ',
                style: psMono(size: 12, color: p.textMuted),
              ),
              TextSpan(
                text: formatMs(summary?.maxRttMs),
                style:
                    psMono(size: 17, weight: FontWeight.w700, color: p.amber),
              ),
              TextSpan(
                text: ' ms',
                style: psMono(size: 10, color: p.textMuted),
              ),
            ],
          ),
        ),
        footer:
            'P95 ${formatMs(summary?.p95RttMs)} · P99 ${formatMs(summary?.p99RttMs)}',
      ),
      // 4. Std Dev
      _KpiCard(
        icon: Icons.functions_rounded,
        iconColor: p.violet,
        label: 'Std Dev',
        trailing: Text('Spread', style: TextStyle(fontSize: 10, color: p.textMuted)),
        value: formatMs(summary?.stdDevMs),
        unit: 'ms',
        valueColor: p.violet,
        footer: 'Swing around avg',
      ),
      // 5. Jitter
      _KpiCard(
        icon: Icons.waves_rounded,
        iconColor: p.amber,
        label: 'Jitter',
        trailing:
            Text('Variance', style: TextStyle(fontSize: 10, color: p.textMuted)),
        value: formatMs(summary?.jitterMs),
        unit: 'ms',
        valueColor: p.amber,
        footer: 'Avg jump: ${formatMs(summary?.meanAbsDeltaMs)} ms',
      ),
      // 6. Packet Loss
      _KpiCard(
        icon: Icons.gpp_maybe_rounded,
        iconColor: hasLoss ? p.rose : p.emerald,
        label: 'Loss',
        borderColor: hasLoss ? p.rose.withValues(alpha: 0.55) : null,
        value: summary != null ? formatPct(summary.packetLossPct) : '—',
        valueColor: hasLoss ? p.rose : p.emerald,
        footer: summary != null
            ? '${summary.dropped} lost · streak ${summary.maxDropStreak}'
            : '0 lost',
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final cols = w >= 920 ? 6 : (w >= 540 ? 3 : 2);
        const gap = 10.0;
        final cardW = (w - gap * (cols - 1)) / cols;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final c in cards) SizedBox(width: cardW, child: c),
          ],
        );
      },
    );
  }
}

class _KpiCard extends StatelessWidget {
  const _KpiCard({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.footer,
    this.trailing,
    this.value,
    this.unit,
    this.valueColor,
    this.customValue,
    this.borderColor,
  });

  final IconData icon;
  final Color iconColor;
  final String label;
  final Widget? trailing;
  final String? value;
  final String? unit;
  final Color? valueColor;
  final Widget? customValue;
  final String footer;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    return PsCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      borderRadius: 12,
      borderColor: borderColor,
      child: SizedBox(
        height: 68,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            SizedBox(
              height: 18,
              child: Row(
                children: [
                  Icon(icon, size: 13, color: iconColor),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: p.textMuted),
                    ),
                  ),
                  if (trailing != null) trailing!,
                ],
              ),
            ),
            customValue ??
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Flexible(
                      child: Text(
                        value ?? '—',
                        overflow: TextOverflow.ellipsis,
                        style: psMono(
                          size: 19,
                          weight: FontWeight.w700,
                          color: valueColor ?? p.textPrimary,
                        ),
                      ),
                    ),
                    if (unit != null) ...[
                      const SizedBox(width: 4),
                      Text(unit!, style: psMono(size: 11, color: p.textMuted)),
                    ],
                  ],
                ),
            Text(
              footer,
              overflow: TextOverflow.ellipsis,
              style: psMono(size: 10, color: p.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}
