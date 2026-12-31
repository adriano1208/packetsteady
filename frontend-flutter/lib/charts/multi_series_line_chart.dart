import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/ps_theme.dart';

class LineChartSeries {
  const LineChartSeries({
    required this.name,
    required this.color,
    required this.values,
    this.strokeWidth = 2.0,
  });

  final String name;
  final Color color;
  final List<double?> values;
  final double strokeWidth;
}

/// Reusable interactive multi-series line chart used by Bufferbloat & A/B Compare modals.
class MultiSeriesLineChart extends StatefulWidget {
  const MultiSeriesLineChart({
    super.key,
    required this.labels,
    required this.series,
    this.emptyMessage = 'No data yet',
  });

  final List<String> labels;
  final List<LineChartSeries> series;
  final String emptyMessage;

  @override
  State<MultiSeriesLineChart> createState() => _MultiSeriesLineChartState();
}

class _MultiSeriesLineChartState extends State<MultiSeriesLineChart> {
  int? _hoverIdx;
  Offset? _hoverPos;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    if (widget.labels.isEmpty) {
      return Center(
        child: Text(
          widget.emptyMessage,
          style: TextStyle(fontSize: 12, color: p.textMuted),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        void hit(Offset pos) {
          const leftPad = 48.0;
          const rightPad = 14.0;
          final plotW = (size.width - leftPad - rightPad).clamp(1.0, 1e9);
          if (pos.dx < leftPad || pos.dx > size.width - rightPad) {
            if (_hoverIdx != null) setState(() => _hoverIdx = null);
            return;
          }
          final n = widget.labels.length;
          final idx = (((pos.dx - leftPad) / plotW) * math.max(1, n - 1))
              .round()
              .clamp(0, n - 1);
          setState(() {
            _hoverIdx = idx;
            _hoverPos = pos;
          });
        }

        return MouseRegion(
          onHover: (e) => hit(e.localPosition),
          onExit: (_) => setState(() => _hoverIdx = null),
          child: GestureDetector(
            onTapDown: (d) => hit(d.localPosition),
            onHorizontalDragUpdate: (d) => hit(d.localPosition),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                CustomPaint(
                  size: size,
                  painter: _MultiLinePainter(
                    palette: p,
                    labels: widget.labels,
                    series: widget.series,
                    hoverIdx: _hoverIdx,
                  ),
                ),
                if (_hoverIdx != null &&
                    _hoverIdx! < widget.labels.length &&
                    _hoverPos != null)
                  Positioned(
                    left: (_hoverPos!.dx > size.width * 0.55
                            ? _hoverPos!.dx - 180
                            : _hoverPos!.dx + 12)
                        .clamp(8.0, math.max(8.0, size.width - 186)),
                    top: 10,
                    child: IgnorePointer(
                      child: Container(
                        width: 174,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          color: p.isDark
                              ? const Color(0xF50B1221)
                              : const Color(0xF7FFFFFF),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: p.borderStrong),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              widget.labels[_hoverIdx!],
                              style: psMono(size: 10, color: p.textMuted),
                            ),
                            const SizedBox(height: 3),
                            for (final s in widget.series)
                              if (_hoverIdx! < s.values.length &&
                                  s.values[_hoverIdx!] != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          '● ${s.name}',
                                          overflow: TextOverflow.ellipsis,
                                          style: psMono(
                                              size: 10.5, color: s.color),
                                        ),
                                      ),
                                      Text(
                                        '${s.values[_hoverIdx!]!.toStringAsFixed(1)} ms',
                                        style: psMono(
                                          size: 10.5,
                                          weight: FontWeight.w700,
                                          color: p.textPrimary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _MultiLinePainter extends CustomPainter {
  const _MultiLinePainter({
    required this.palette,
    required this.labels,
    required this.series,
    required this.hoverIdx,
  });

  final PsPalette palette;
  final List<String> labels;
  final List<LineChartSeries> series;
  final int? hoverIdx;

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 48.0;
    const rightPad = 14.0;
    const topPad = 14.0;
    const bottomPad = 24.0;
    final plot = Rect.fromLTRB(
      leftPad,
      topPad,
      size.width - rightPad,
      size.height - bottomPad,
    );
    if (plot.width <= 4 || plot.height <= 4) return;

    var maxV = 10.0;
    for (final s in series) {
      for (final v in s.values) {
        if (v != null && v > maxV) maxV = v;
      }
    }
    final yMax = (maxV * 1.15).ceilToDouble();

    // Y gridlines
    const ticks = 4;
    final gridPaint = Paint()
      ..color = palette.isDark
          ? const Color(0x801E2D4A)
          : const Color(0xCCCBD5E1)
      ..strokeWidth = 1;
    for (var i = 0; i <= ticks; i++) {
      final frac = i / ticks;
      final y = plot.bottom - frac * plot.height;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), gridPaint);
      final tp = TextPainter(
        text: TextSpan(
          text: '${(yMax * frac).round()} ms',
          style: psMono(size: 9.5, color: palette.textMuted),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(plot.left - tp.width - 6, y - 6));
    }

    final n = labels.length;
    double xFor(int idx) =>
        n <= 1 ? plot.left : plot.left + (idx / (n - 1)) * plot.width;
    double yFor(double v) =>
        plot.bottom - (v / yMax).clamp(0.0, 1.0) * plot.height;

    // X labels
    final xSteps = math.min(n - 1, math.max(1, (plot.width / 80).floor()));
    for (var k = 0; k <= xSteps; k++) {
      final idx = n <= 1 ? 0 : ((k / xSteps) * (n - 1)).round();
      final tp = TextPainter(
        text: TextSpan(
          text: labels[idx],
          style: psMono(size: 9.5, color: palette.textMuted),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset(
          (xFor(idx) - tp.width / 2)
              .clamp(plot.left, math.max(plot.left, plot.right - tp.width)),
          plot.bottom + 6,
        ),
      );
    }

    // Series paths
    for (final s in series) {
      final path = Path();
      var open = false;
      for (var i = 0; i < s.values.length && i < n; i++) {
        final v = s.values[i];
        if (v == null) {
          open = false;
          continue;
        }
        final pt = Offset(xFor(i), yFor(v));
        if (!open) {
          path.moveTo(pt.dx, pt.dy);
          open = true;
        } else {
          path.lineTo(pt.dx, pt.dy);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = s.color
          ..strokeWidth = s.strokeWidth
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke,
      );
    }

    if (hoverIdx != null && hoverIdx! < n) {
      final hx = xFor(hoverIdx!);
      canvas.drawLine(
        Offset(hx, plot.top),
        Offset(hx, plot.bottom),
        Paint()
          ..color = palette.textMuted.withValues(alpha: 0.65)
          ..strokeWidth = 1,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MultiLinePainter old) => true;
}
