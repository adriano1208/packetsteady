import 'package:material_ui/material_ui.dart';

import '../charts/multi_series_line_chart.dart';
import '../models/models.dart';
import '../state/session_controller.dart';
import '../theme/ps_theme.dart';
import '../transport/transport.dart';
import 'ps_brand_icon.dart';

Future<void> showBufferbloatModal(
  BuildContext context,
  PacketSteadySession session,
) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(16),
      child: _BufferbloatDialogBody(session: session),
    ),
  );
}

class _BufferbloatDialogBody extends StatefulWidget {
  const _BufferbloatDialogBody({required this.session});
  final PacketSteadySession session;

  @override
  State<_BufferbloatDialogBody> createState() => _BufferbloatDialogBodyState();
}

class _BufferbloatDialogBodyState extends State<_BufferbloatDialogBody> {
  final _targetCtrl = TextEditingController(text: '1.1.1.1');
  bool _running = false;
  BufferbloatPhase? _phase;
  List<BufferbloatPoint> _points = [];
  BufferbloatResult? _result;
  String? _error;
  UnsubscribeFn? _unsub;

  void _start() {
    _stop();
    final t = widget.session.transport;
    if (t == null) return;
    setState(() {
      _running = true;
      _error = null;
      _result = null;
      _points = [];
      _phase = BufferbloatPhase.idle;
    });

    final target = _targetCtrl.text.trim().isEmpty
        ? '1.1.1.1'
        : _targetCtrl.text.trim();

    _unsub = t.streamBufferbloat(
      target,
      BufferbloatCallbacks(
        onPoint: (pt) {
          if (!mounted) return;
          setState(() {
            _phase = pt.phase;
            _points = [..._points, pt];
          });
        },
        onCompleted: (res) {
          if (!mounted) return;
          setState(() {
            _result = res;
            _running = false;
            _phase = null;
            _unsub = null;
          });
        },
        onError: (msg) {
          if (!mounted) return;
          setState(() {
            _error = msg;
            _running = false;
            _phase = null;
            _unsub = null;
          });
        },
      ),
    );
  }

  void _stop() {
    _unsub?.call();
    _unsub = null;
    _running = false;
  }

  @override
  void dispose() {
    _stop();
    _targetCtrl.dispose();
    super.dispose();
  }

  Color _gradeColor(String grade, PsPalette p) {
    if (grade == 'A+' || grade == 'A') return p.emerald;
    if (grade == 'B') return p.cyan;
    if (grade == 'C') return p.amber;
    return p.rose;
  }

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    final labels = _points.map((e) => '#${e.seq}').toList();
    final idleVals =
        _points.map((e) => e.phase == BufferbloatPhase.idle ? e.rttMs : null).toList();
    final loadVals = _points
        .map((e) => e.phase == BufferbloatPhase.loaded ? e.rttMs : null)
        .toList();
    final recVals = _points
        .map((e) => e.phase == BufferbloatPhase.recovery ? e.rttMs : null)
        .toList();

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680, maxHeight: 680),
      child: PsCard(
        padding: EdgeInsets.zero,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
              child: Row(
                children: [
                  Icon(Icons.speed_rounded, size: 20, color: p.amber),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Bufferbloat (Under-Load Latency) Test',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: p.textPrimary,
                          ),
                        ),
                        Text(
                          'Measures how much your router/mesh latency inflates during an active 6s download burst',
                          style: TextStyle(fontSize: 11, color: p.textMuted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      _stop();
                      Navigator.of(context).pop();
                    },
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
                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 38,
                            child: TextField(
                              controller: _targetCtrl,
                              enabled: !_running,
                              style: psMono(size: 12, color: p.textPrimary),
                              decoration: const InputDecoration(
                                hintText: 'Target IP (e.g. 1.1.1.1)',
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        FilledButton.icon(
                          onPressed: _running ? null : _start,
                          icon: _running
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.play_arrow_rounded, size: 17),
                          label: Text(
                            _running
                                ? 'Running (${_phase?.wire ?? 'starting'}…)'
                                : 'Run ~11s Test',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: p.amber,
                            foregroundColor: p.isDark
                                ? const Color(0xFF020617)
                                : Colors.white,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // 3 phases strip
                    Row(
                      children: [
                        Expanded(
                          child: _PhasePill(
                            text: '1. Idle (3s)',
                            active: _phase == BufferbloatPhase.idle,
                            color: p.cyan,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _PhasePill(
                            text: '2. Load (6s)',
                            active: _phase == BufferbloatPhase.loaded,
                            color: p.amber,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _PhasePill(
                            text: '3. Recovery (2s)',
                            active: _phase == BufferbloatPhase.recovery,
                            color: p.emerald,
                          ),
                        ),
                      ],
                    ),

                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: p.rose.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                          border:
                              Border.all(color: p.rose.withValues(alpha: 0.35)),
                        ),
                        child: Text(
                          _error!,
                          style: TextStyle(fontSize: 12, color: p.rose),
                        ),
                      ),
                    ],

                    const SizedBox(height: 12),
                    PsInset(
                      padding: const EdgeInsets.all(8),
                      child: SizedBox(
                        height: 200,
                        child: MultiSeriesLineChart(
                          labels: labels,
                          emptyMessage:
                              'Click "Run ~11s Test" to measure idle vs. loaded latency',
                          series: [
                            LineChartSeries(
                              name: 'Idle',
                              color: p.cyan,
                              values: idleVals,
                            ),
                            LineChartSeries(
                              name: 'Under Load',
                              color: p.amber,
                              values: loadVals,
                              strokeWidth: 2.5,
                            ),
                            LineChartSeries(
                              name: 'Recovery',
                              color: p.emerald,
                              values: recVals,
                            ),
                          ],
                        ),
                      ),
                    ),

                    if (_result != null) ...[
                      const SizedBox(height: 14),
                      PsInset(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Builder(builder: (_) {
                                  final gc = _gradeColor(_result!.grade, p);
                                  return Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: gc.withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                          color: gc.withValues(alpha: 0.35)),
                                    ),
                                    child: Text(
                                      _result!.grade,
                                      style: psMono(
                                        size: 20,
                                        weight: FontWeight.w700,
                                        color: gc,
                                      ),
                                    ),
                                  );
                                }),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Bufferbloat Grade',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: p.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        _result!.verdict,
                                        style: TextStyle(
                                            fontSize: 11.5, color: p.textMuted),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                _BloatStat(
                                  label: 'IDLE MEDIAN',
                                  value:
                                      '${_result!.idleP50Ms?.toStringAsFixed(1) ?? '—'} ms',
                                  color: p.cyan,
                                ),
                                _BloatStat(
                                  label: 'LOADED MEDIAN',
                                  value:
                                      '${_result!.loadedP50Ms?.toStringAsFixed(1) ?? '—'} ms',
                                  color: p.amber,
                                ),
                                _BloatStat(
                                  label: 'INFLATION',
                                  value:
                                      '+${_result!.latencyIncreaseMs?.toStringAsFixed(1) ?? '—'} ms',
                                  color: p.rose,
                                ),
                                _BloatStat(
                                  label: 'LOAD RATE',
                                  value:
                                      '${_result!.downloadMbps.toStringAsFixed(1)} Mbps',
                                  color: p.emerald,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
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

class _PhasePill extends StatelessWidget {
  const _PhasePill({
    required this.text,
    required this.active,
    required this.color,
  });

  final String text;
  final bool active;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: active ? color.withValues(alpha: 0.15) : p.insetBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: active ? color.withValues(alpha: 0.6) : p.border,
        ),
      ),
      child: Text(
        text,
        overflow: TextOverflow.ellipsis,
        style: psMono(size: 10.5, color: active ? color : p.textMuted),
      ),
    );
  }
}

class _BloatStat extends StatelessWidget {
  const _BloatStat({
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
      width: 136,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: p.elevatedBg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: psMono(size: 9.5, color: p.textMuted)),
          const SizedBox(height: 3),
          Text(
            value,
            style: psMono(size: 13, weight: FontWeight.w700, color: color),
          ),
        ],
      ),
    );
  }
}
