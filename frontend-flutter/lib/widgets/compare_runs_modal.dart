import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../charts/multi_series_line_chart.dart';
import '../models/models.dart';
import '../state/session_controller.dart';
import '../theme/ps_theme.dart';
import '../utils/format.dart';
import 'ps_brand_icon.dart';

Future<void> showCompareRunsModal(
  BuildContext context,
  PacketSteadySession session,
) {
  return showDialog<void>(
    context: context,
    builder: (_) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(16),
      child: _CompareDialogBody(session: session),
    ),
  );
}

class _CompareDialogBody extends StatefulWidget {
  const _CompareDialogBody({required this.session});
  final PacketSteadySession session;

  @override
  State<_CompareDialogBody> createState() => _CompareDialogBodyState();
}

class _CompareDialogBodyState extends State<_CompareDialogBody> {
  String? _runAId;
  String? _runBId;
  CompareRunsResponse? _data;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final runs = widget.session.runs;
    if (runs.length >= 2) {
      _runBId = runs[0].id;
      _runAId = runs[1].id;
      _loadComparison();
    }
  }

  Future<void> _loadComparison() async {
    final t = widget.session.transport;
    if (t == null || _runAId == null || _runBId == null || _runAId == _runBId) {
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await t.compareRuns(_runAId!, _runBId!);
      if (!mounted) return;
      setState(() => _data = res);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  (String, Color) _deltaMeta(
    double? val,
    PsPalette p, {
    bool higherIsBetter = false,
    String suffix = ' ms',
  }) {
    if (val == null || val.isNaN) return ('—', p.textMuted);
    if (val.abs() < 0.05) return ('0$suffix', p.textMuted);
    final sign = val > 0 ? '+' : '';
    final improved = higherIsBetter ? val > 0 : val < 0;
    return (
      '$sign${val.toStringAsFixed(1)}$suffix',
      improved ? p.emerald : p.rose,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    final runs = widget.session.runs;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 920, maxHeight: 740),
      child: PsCard(
        padding: EdgeInsets.zero,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
              child: Row(
                children: [
                  Icon(Icons.compare_arrows_rounded, size: 20, color: p.violet),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'A/B Run Comparison (Before vs. After)',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: p.textPrimary,
                          ),
                        ),
                        Text(
                          'Compare two saved runs to verify mesh node placement, channel changes, or wired vs. wireless backhaul',
                          style: TextStyle(fontSize: 11, color: p.textMuted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded, color: p.textMuted),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: p.border),

            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Run pickers
                    LayoutBuilder(builder: (context, c) {
                      final wide = c.maxWidth >= 560;
                      final pickerA = _RunPicker(
                        label: 'RUN A (BASELINE)',
                        accent: p.cyan,
                        value: _runAId,
                        runs: runs,
                        onChanged: (id) {
                          setState(() => _runAId = id);
                          _loadComparison();
                        },
                      );
                      final pickerB = _RunPicker(
                        label: 'RUN B (COMPARISON)',
                        accent: p.amber,
                        value: _runBId,
                        runs: runs,
                        onChanged: (id) {
                          setState(() => _runBId = id);
                          _loadComparison();
                        },
                      );
                      if (wide) {
                        return Row(
                          children: [
                            Expanded(child: pickerA),
                            const SizedBox(width: 12),
                            Expanded(child: pickerB),
                          ],
                        );
                      }
                      return Column(
                        children: [
                          pickerA,
                          const SizedBox(height: 10),
                          pickerB,
                        ],
                      );
                    }),

                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: p.rose.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                          border:
                              Border.all(color: p.rose.withValues(alpha: 0.35)),
                        ),
                        child: Text(_error!,
                            style: TextStyle(fontSize: 12, color: p.rose)),
                      ),
                    ],

                    const SizedBox(height: 14),

                    if (_loading && _data == null)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 40),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (_data != null) ...[
                      Builder(builder: (_) {
                        final d = _data!;
                        final ratingM = _deltaMeta(d.deltas.ratingDelta, p,
                            higherIsBetter: true, suffix: ' pts');
                        final meanM = _deltaMeta(d.deltas.meanRttDeltaMs, p);
                        final jitterM = _deltaMeta(d.deltas.jitterDeltaMs, p);
                        final stdM = _deltaMeta(d.deltas.stdDevDeltaMs, p);
                        final p99M = _deltaMeta(d.deltas.p99RttDeltaMs, p);
                        final lossM = _deltaMeta(d.deltas.packetLossDeltaPct, p,
                            suffix: '%');

                        final maxLen =
                            math.max(d.samplesA.length, d.samplesB.length);
                        final labels =
                            List.generate(maxLen, (i) => '#${i + 1}');
                        final serA = d.samplesA
                            .map((s) =>
                                s.status == SampleStatus.ok ? s.rttMs : null)
                            .toList();
                        final serB = d.samplesB
                            .map((s) =>
                                s.status == SampleStatus.ok ? s.rttMs : null)
                            .toList();

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                _DeltaCard(
                                  title: 'RATING',
                                  delta: ratingM.$1,
                                  color: ratingM.$2,
                                  sub:
                                      '${d.runA.summary.rating.score.toStringAsFixed(0)} → ${d.runB.summary.rating.score.toStringAsFixed(0)}',
                                ),
                                _DeltaCard(
                                  title: 'AVG RTT',
                                  delta: meanM.$1,
                                  color: meanM.$2,
                                  sub:
                                      '${formatMs(d.runA.summary.meanRttMs)} → ${formatMs(d.runB.summary.meanRttMs)}',
                                ),
                                _DeltaCard(
                                  title: 'JITTER',
                                  delta: jitterM.$1,
                                  color: jitterM.$2,
                                  sub:
                                      '${formatMs(d.runA.summary.jitterMs)} → ${formatMs(d.runB.summary.jitterMs)}',
                                ),
                                _DeltaCard(
                                  title: 'STD DEV',
                                  delta: stdM.$1,
                                  color: stdM.$2,
                                  sub:
                                      '${formatMs(d.runA.summary.stdDevMs)} → ${formatMs(d.runB.summary.stdDevMs)}',
                                ),
                                _DeltaCard(
                                  title: 'P99 SPIKES',
                                  delta: p99M.$1,
                                  color: p99M.$2,
                                  sub:
                                      '${formatMs(d.runA.summary.p99RttMs)} → ${formatMs(d.runB.summary.p99RttMs)}',
                                ),
                                _DeltaCard(
                                  title: 'LOSS',
                                  delta: lossM.$1,
                                  color: lossM.$2,
                                  sub:
                                      '${formatPct(d.runA.summary.packetLossPct)} → ${formatPct(d.runB.summary.packetLossPct)}',
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            PsInset(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        'Overlaid RTT Comparison (aligned by ping sequence)',
                                        style: psMono(
                                            size: 10.5, color: p.textMuted),
                                      ),
                                      Row(
                                        children: [
                                          Text('● Run A',
                                              style: psMono(
                                                  size: 10.5, color: p.cyan)),
                                          const SizedBox(width: 10),
                                          Text('● Run B',
                                              style: psMono(
                                                  size: 10.5, color: p.amber)),
                                        ],
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  SizedBox(
                                    height: 240,
                                    child: MultiSeriesLineChart(
                                      labels: labels,
                                      series: [
                                        LineChartSeries(
                                          name:
                                              'Run A (${d.runA.config.targetHost})',
                                          color: p.cyan,
                                          values: serA,
                                        ),
                                        LineChartSeries(
                                          name:
                                              'Run B (${d.runB.config.targetHost})',
                                          color: p.amber,
                                          values: serB,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                      }),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RunPicker extends StatelessWidget {
  const _RunPicker({
    required this.label,
    required this.accent,
    required this.value,
    required this.runs,
    required this.onChanged,
  });

  final String label;
  final Color accent;
  final String? value;
  final List<TestRun> runs;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: psMono(size: 10.5, color: accent)),
        const SizedBox(height: 5),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: p.insetBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: accent.withValues(alpha: 0.4)),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: runs.any((r) => r.id == value) ? value : null,
              isExpanded: true,
              dropdownColor: p.cardBg,
              style: psMono(size: 11.5, color: p.textPrimary),
              items: [
                for (final r in runs)
                  DropdownMenuItem(
                    value: r.id,
                    child: Text(
                      '${r.config.targetHost} · ${formatShortDate(r.startedAtMs)} (${r.summary.rating.tier} ${r.summary.rating.score.toStringAsFixed(0)})',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: onChanged,
            ),
          ),
        ),
      ],
    );
  }
}

class _DeltaCard extends StatelessWidget {
  const _DeltaCard({
    required this.title,
    required this.delta,
    required this.color,
    required this.sub,
  });

  final String title;
  final String delta;
  final Color color;
  final String sub;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    return PsInset(
      padding: const EdgeInsets.all(10),
      child: SizedBox(
        width: 120,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: psMono(size: 9.5, color: p.textMuted)),
            const SizedBox(height: 4),
            Text(
              delta,
              style: psMono(size: 14, weight: FontWeight.w700, color: color),
            ),
            const SizedBox(height: 3),
            Text(sub, style: psMono(size: 10, color: p.textMuted)),
          ],
        ),
      ),
    );
  }
}
