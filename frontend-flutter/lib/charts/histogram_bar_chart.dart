import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/models.dart';
import '../theme/ps_theme.dart';

/// Interactive RTT distribution histogram matching `web-svelte/src/lib/components/HistogramChart.svelte`.
class HistogramBarChart extends StatefulWidget {
  const HistogramBarChart({
    super.key,
    required this.samples,
  });

  final List<PingSample> samples;

  @override
  State<HistogramBarChart> createState() => _HistogramBarChartState();
}

class _HistBin {
  const _HistBin(this.label, this.count);
  final String label;
  final int count;
}

class _HistogramBarChartState extends State<HistogramBarChart> {
  int? _hoverBin;
  Offset? _hoverPos;

  (List<_HistBin> bins, int totalOk) _buildBins() {
    final rtts = <double>[];
    for (final s in widget.samples) {
      if (s.status == SampleStatus.ok && s.rttMs != null) {
        rtts.add(s.rttMs!);
      }
    }
    if (rtts.isEmpty) return (const [], 0);
    var minV = rtts.first;
    var maxV = rtts.first;
    for (final v in rtts) {
      if (v < minV) minV = v;
      if (v > maxV) maxV = v;
    }
    if (maxV - minV < 0.05) {
      return ([_HistBin('${minV.toStringAsFixed(1)} ms', rtts.length)], rtts.length);
    }

    final binCount = math.min(14, math.max(5, math.sqrt(rtts.length).ceil()));
    final width = (maxV - minV) / binCount;
    final counts = List<int>.filled(binCount, 0);
    for (final v in rtts) {
      final idx = math.min(binCount - 1, ((v - minV) / width).floor());
      counts[idx]++;
    }
    final bins = List<_HistBin>.generate(binCount, (i) {
      final lo = minV + i * width;
      final hi = lo + width;
      return _HistBin('${lo.toStringAsFixed(1)}–${hi.toStringAsFixed(1)}', counts[i]);
    });
    return (bins, rtts.length);
  }

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    final (bins, totalOk) = _buildBins();

    if (bins.isEmpty) {
      return Center(
        child: Text(
          'Histogram populates as replies arrive',
          style: TextStyle(fontSize: 12, color: p.textMuted),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        void hitTest(Offset pos) {
          const leftPad = 38.0;
          const rightPad = 10.0;
          final plotW = (size.width - leftPad - rightPad).clamp(1.0, 1e9);
          if (pos.dx < leftPad || pos.dx > size.width - rightPad) {
            if (_hoverBin != null) setState(() => _hoverBin = null);
            return;
          }
          final idx = (((pos.dx - leftPad) / plotW) * bins.length)
              .floor()
              .clamp(0, bins.length - 1);
          setState(() {
            _hoverBin = idx;
            _hoverPos = pos;
          });
        }

        return MouseRegion(
          onHover: (e) => hitTest(e.localPosition),
          onExit: (_) => setState(() => _hoverBin = null),
          child: GestureDetector(
            onTapDown: (d) => hitTest(d.localPosition),
            onHorizontalDragUpdate: (d) => hitTest(d.localPosition),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                CustomPaint(
                  size: size,
                  painter: _HistogramPainter(
                    palette: p,
                    bins: bins,
                    hoverBin: _hoverBin,
                  ),
                ),
                if (_hoverBin != null &&
                    _hoverBin! < bins.length &&
                    _hoverPos != null)
                  Positioned(
                    left: (_hoverPos!.dx > size.width * 0.55
                            ? _hoverPos!.dx - 165
                            : _hoverPos!.dx + 12)
                        .clamp(8.0, math.max(8.0, size.width - 170)),
                    top: 8,
                    child: IgnorePointer(
                      child: Container(
                        width: 158,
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
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${bins[_hoverBin!].label} ms',
                              style: psMono(size: 10.5, color: p.textSecondary),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${bins[_hoverBin!].count} packets (${((bins[_hoverBin!].count / math.max(1, totalOk)) * 100).toStringAsFixed(1)}%)',
                              style: psMono(
                                size: 11,
                                weight: FontWeight.w700,
                                color: p.textPrimary,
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

class _HistogramPainter extends CustomPainter {
  const _HistogramPainter({
    required this.palette,
    required this.bins,
    required this.hoverBin,
  });

  final PsPalette palette;
  final List<_HistBin> bins;
  final int? hoverBin;

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 38.0;
    const rightPad = 10.0;
    const topPad = 12.0;
    const bottomPad = 24.0;
    final plot = Rect.fromLTRB(
      leftPad,
      topPad,
      size.width - rightPad,
      size.height - bottomPad,
    );
    if (plot.width <= 4 || plot.height <= 4) return;

    var maxCount = 1;
    for (final b in bins) {
      if (b.count > maxCount) maxCount = b.count;
    }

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
      final val = (maxCount * frac).round();
      final tp = TextPainter(
        text: TextSpan(
          text: '$val',
          style: psMono(size: 10, color: palette.textMuted),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(plot.left - tp.width - 6, y - 6));
    }

    // Bars
    final slotW = plot.width / bins.length;
    final barW = math.max(4.0, slotW * 0.78);
    final labelStep = math.max(1, (bins.length / 4).ceil());

    for (var i = 0; i < bins.length; i++) {
      final b = bins[i];
      final ratio = i / math.max(1, bins.length);
      final baseColor = ratio > 0.78
          ? palette.amber
          : ratio > 0.55
              ? palette.sky
              : palette.cyan;
      final color = hoverBin == i
          ? baseColor
          : baseColor.withValues(alpha: hoverBin == null ? 0.9 : 0.65);

      final h = (b.count / maxCount) * plot.height;
      final x = plot.left + i * slotW + (slotW - barW) / 2;
      final barRect = Rect.fromLTWH(x, plot.bottom - h, barW, h);
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          barRect,
          topLeft: const Radius.circular(4),
          topRight: const Radius.circular(4),
        ),
        Paint()..color = color,
      );

      if (i % labelStep == 0 || i == bins.length - 1) {
        final tp = TextPainter(
          text: TextSpan(
            text: b.label,
            style: psMono(size: 9, color: palette.textMuted),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(
          canvas,
          Offset(
            (x + barW / 2 - tp.width / 2)
                .clamp(plot.left, math.max(plot.left, plot.right - tp.width)),
            plot.bottom + 6,
          ),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _HistogramPainter old) => true;
}
