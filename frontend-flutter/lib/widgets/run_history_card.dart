import 'package:material_ui/material_ui.dart';

import '../state/session_controller.dart';
import '../theme/ps_theme.dart';
import '../utils/format.dart';
import 'ps_brand_icon.dart';

class RunHistoryCard extends StatelessWidget {
  const RunHistoryCard({
    super.key,
    required this.session,
    required this.onBrowseAll,
    required this.onConfirmClear,
    required this.onExportRun,
  });

  final PacketSteadySession session;
  final VoidCallback onBrowseAll;
  final VoidCallback onConfirmClear;
  final void Function(String runId) onExportRun;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    final recent = session.runs.take(3).toList();
    final extra = (session.runs.length - recent.length).clamp(0, 9999);

    return PsCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.history_rounded, size: 16, color: p.cyan),
                  const SizedBox(width: 6),
                  Text(
                    'Recent History',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${session.runs.length} saved',
                    style: psMono(size: 11, color: p.textMuted),
                  ),
                  if (session.runs.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: onConfirmClear,
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 3),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.delete_outline_rounded,
                                size: 13, color: p.rose),
                            const SizedBox(width: 3),
                            Text(
                              'Clear',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: p.rose,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          Divider(height: 1, color: p.border),
          const SizedBox(height: 12),

          if (session.runs.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 8),
              child: Column(
                children: [
                  Text(
                    'No saved runs yet',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: p.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Every stability audit is persisted automatically to SQLite so you can revisit and export it anytime.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11, color: p.textMuted),
                  ),
                ],
              ),
            )
          else ...[
            for (final run in recent) ...[
              Builder(builder: (context) {
                final selected = session.selectedRun?.id == run.id;
                final gm = gradeMeta(run.summary.grade, p.isDark);
                return InkWell(
                  onTap: () => session.selectRun(run.id),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: selected
                          ? p.cyan.withValues(alpha: 0.1)
                          : p.insetBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: selected
                            ? p.cyan.withValues(alpha: 0.5)
                            : p.border,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        width: 8,
                                        height: 8,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: gm.color,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          run.config.targetHost,
                                          overflow: TextOverflow.ellipsis,
                                          style: psMono(
                                            size: 12,
                                            weight: FontWeight.w700,
                                            color: p.textPrimary,
                                          ),
                                        ),
                                      ),
                                      if (run.summary.sent > 0) ...[
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 5, vertical: 1),
                                          decoration: BoxDecoration(
                                            color: p.elevatedBg,
                                            borderRadius:
                                                BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            '${run.summary.rating.tier} · ${run.summary.rating.score.toStringAsFixed(0)}',
                                            style:
                                                psMono(size: 10, color: p.cyan),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${formatShortDate(run.startedAtMs)} · ${run.status.wire}',
                                    style: TextStyle(
                                        fontSize: 10, color: p.textMuted),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed: () => onExportRun(run.id),
                              icon: Icon(Icons.download_rounded,
                                  size: 15, color: p.textMuted),
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                  minWidth: 28, minHeight: 28),
                              tooltip: 'Export CSV',
                            ),
                            IconButton(
                              onPressed: () => session.deleteRun(run.id),
                              icon: Icon(Icons.delete_outline_rounded,
                                  size: 15, color: p.textMuted),
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                  minWidth: 28, minHeight: 28),
                              tooltip: 'Delete run',
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: _MiniStat(
                                label: 'AVG',
                                value: '${formatMs(run.summary.meanRttMs)}ms',
                                color: p.textPrimary,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: _MiniStat(
                                label: 'STD DEV',
                                value: '${formatMs(run.summary.stdDevMs)}ms',
                                color: p.violet,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: _MiniStat(
                                label: 'LOSS',
                                value: formatPct(run.summary.packetLossPct),
                                color: run.summary.dropped > 0
                                    ? p.rose
                                    : p.emerald,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }),
              const SizedBox(height: 8),
            ],
            const SizedBox(height: 4),
            OutlinedButton(
              onPressed: onBrowseAll,
              style: OutlinedButton.styleFrom(
                foregroundColor: p.textSecondary,
                backgroundColor: p.insetBg,
                side: BorderSide(color: p.border),
                padding: const EdgeInsets.symmetric(vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(11),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    extra > 0
                        ? 'View all ${session.runs.length} runs (+$extra more)'
                        : 'Browse full history (${session.runs.length})',
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.chevron_right_rounded, size: 16),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({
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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: p.elevatedBg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: psMono(size: 8.5, color: p.textMuted)),
          Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: psMono(size: 11, color: color),
          ),
        ],
      ),
    );
  }
}
