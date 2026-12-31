import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../models/models.dart';
import '../theme/ps_theme.dart';
import '../utils/format.dart';

/// Full-featured interactive Latency & Stability Timeline chart built with `CustomPainter`.
///
/// Mirrors Apache ECharts in `web-svelte/src/lib/components/StabilityChart.svelte`:
/// - Dual Y-axis (left: ms, right: Wi-Fi dBm -90..-20)
/// - Shaded ±1σ rolling stability band + dashed rolling mean
/// - Primary RTT, Mesh Node RTT, Router RTT, Pure WAN delta, Wi-Fi Signal dBm
/// - Vertical dashed red drop lines + diamond scatter markers
/// - Vertical violet Wi-Fi roam lines with pill badges
/// - Hover/touch crosshair + rich multi-hop diagnostic tooltip
/// - Mouse-wheel zoom + interactive bottom `dataZoom` range slider with sparkline
class StabilityTimelineChart extends StatefulWidget {
  const StabilityTimelineChart({
    super.key,
    required this.samples,
    required this.aliasMap,
    required this.showBand,
    required this.showDrops,
    required this.showGateway,
    required this.showMeshNode,
    required this.showPureWan,
    required this.showWifiSignal,
    required this.showRoams,
  });

  final List<PingSample> samples;
  final Map<String, String> aliasMap;
  final bool showBand;
  final bool showDrops;
  final bool showGateway;
  final bool showMeshNode;
  final bool showPureWan;
  final bool showWifiSignal;
  final bool showRoams;

  @override
  State<StabilityTimelineChart> createState() => _StabilityTimelineChartState();
}

enum _SliderDragMode { none, leftHandle, rightHandle, window }

class _StabilityTimelineChartState extends State<StabilityTimelineChart> {
  double _zoomStart = 0.0;
  double _zoomEnd = 1.0;
  int? _hoverIndex;
  Offset? _hoverPos;

  _SliderDragMode _dragMode = _SliderDragMode.none;
  double _dragStartX = 0;
  double _dragInitStart = 0;
  double _dragInitEnd = 1;

  late _ComputedTimeline _computed;
  int _lastSampleLen = -1;
  int _lastFirstSeq = -1;
  int _lastLastSeq = -1;
  int _lastAliasHash = -1;

  @override
  void initState() {
    super.initState();
    _recomputeIfNeeded(force: true);
  }

  @override
  void didUpdateWidget(covariant StabilityTimelineChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    final runSwitched = widget.samples.isEmpty ||
        (oldWidget.samples.isNotEmpty &&
            widget.samples.first.seq != oldWidget.samples.first.seq &&
            widget.samples.length < oldWidget.samples.length);
    if (runSwitched) {
      _zoomStart = 0.0;
      _zoomEnd = 1.0;
      _hoverIndex = null;
    }
    _recomputeIfNeeded();
  }

  void _recomputeIfNeeded({bool force = false}) {
    final s = widget.samples;
    final len = s.length;
    final firstSeq = len > 0 ? s.first.seq : -1;
    final lastSeq = len > 0 ? s.last.seq : -1;
    final aliasHash = Object.hashAll(
      widget.aliasMap.entries.map((e) => '${e.key}=${e.value}'),
    );
    if (!force &&
        len == _lastSampleLen &&
        firstSeq == _lastFirstSeq &&
        lastSeq == _lastLastSeq &&
        aliasHash == _lastAliasHash) {
      return;
    }
    _lastSampleLen = len;
    _lastFirstSeq = firstSeq;
    _lastLastSeq = lastSeq;
    _lastAliasHash = aliasHash;
    _computed = _computeSeries(s, widget.aliasMap);
  }

  (int startIdx, int endIdx) _visibleBounds() {
    final n = widget.samples.length;
    if (n <= 1) return (0, math.max(0, n - 1));
    final s = (_zoomStart * (n - 1)).floor().clamp(0, n - 1);
    final e = (_zoomEnd * (n - 1)).ceil().clamp(s, n - 1);
    return (s, e);
  }

  void _updateHover(Offset localPos, Size chartSize) {
    final n = widget.samples.length;
    if (n == 0) return;
    const leftPad = 52.0;
    final rightPad = widget.showWifiSignal ? 56.0 : 14.0;
    final plotWidth = (chartSize.width - leftPad - rightPad).clamp(1.0, 1e9);
    if (localPos.dx < leftPad || localPos.dx > chartSize.width - rightPad) {
      if (_hoverIndex != null) setState(() => _hoverIndex = null);
      return;
    }
    final (startIdx, endIdx) = _visibleBounds();
    final span = math.max(1, endIdx - startIdx);
    final frac = ((localPos.dx - leftPad) / plotWidth).clamp(0.0, 1.0);
    final idx = (startIdx + (frac * span).round()).clamp(startIdx, endIdx);
    setState(() {
      _hoverIndex = idx;
      _hoverPos = localPos;
    });
  }

  void _handleWheel(PointerScrollEvent event, Size size) {
    if (widget.samples.length < 6) return;
    final factor = event.scrollDelta.dy > 0 ? 1.18 : 0.84;
    const leftPad = 52.0;
    final rightPad = widget.showWifiSignal ? 56.0 : 14.0;
    final plotW = (size.width - leftPad - rightPad).clamp(1.0, 1e9);
    final cursorFrac =
        ((event.localPosition.dx - leftPad) / plotW).clamp(0.0, 1.0);
    final curSpan = _zoomEnd - _zoomStart;
    final focus = _zoomStart + curSpan * cursorFrac;
    final minSpan = (8.0 / widget.samples.length).clamp(0.02, 1.0);
    final nextSpan = (curSpan * factor).clamp(minSpan, 1.0);
    var nextStart = focus - nextSpan * cursorFrac;
    var nextEnd = nextStart + nextSpan;
    if (nextStart < 0) {
      nextEnd -= nextStart;
      nextStart = 0;
    }
    if (nextEnd > 1) {
      nextStart -= (nextEnd - 1);
      nextEnd = 1;
    }
    setState(() {
      _zoomStart = nextStart.clamp(0.0, 1.0);
      _zoomEnd = nextEnd.clamp(0.0, 1.0);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    final (startIdx, endIdx) = _visibleBounds();

    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = Size(constraints.maxWidth, constraints.maxHeight);
              return Listener(
                onPointerSignal: (signal) {
                  if (signal is PointerScrollEvent) {
                    _handleWheel(signal, size);
                  }
                },
                child: MouseRegion(
                  onHover: (e) => _updateHover(e.localPosition, size),
                  onExit: (_) => setState(() => _hoverIndex = null),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (d) => _updateHover(d.localPosition, size),
                    onHorizontalDragUpdate: (d) =>
                        _updateHover(d.localPosition, size),
                    onDoubleTap: () => setState(() {
                      _zoomStart = 0.0;
                      _zoomEnd = 1.0;
                    }),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        RepaintBoundary(
                          child: CustomPaint(
                            size: size,
                            painter: _TimelinePainter(
                              palette: p,
                              samples: widget.samples,
                              computed: _computed,
                              startIdx: startIdx,
                              endIdx: endIdx,
                              hoverIndex: _hoverIndex,
                              showBand: widget.showBand,
                              showDrops: widget.showDrops,
                              showGateway: widget.showGateway,
                              showMeshNode: widget.showMeshNode,
                              showPureWan: widget.showPureWan,
                              showWifiSignal: widget.showWifiSignal,
                              showRoams: widget.showRoams,
                            ),
                          ),
                        ),
                        if (_hoverIndex != null &&
                            _hoverIndex! < widget.samples.length &&
                            _hoverPos != null)
                          _buildTooltip(p, size, _hoverIndex!, _hoverPos!),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 26,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth.clamp(1.0, 1e9);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onDoubleTap: () => setState(() {
                  _zoomStart = 0.0;
                  _zoomEnd = 1.0;
                }),
                onHorizontalDragStart: (d) {
                  final x = d.localPosition.dx;
                  final leftX = _zoomStart * w;
                  final rightX = _zoomEnd * w;
                  _dragStartX = x;
                  _dragInitStart = _zoomStart;
                  _dragInitEnd = _zoomEnd;
                  if ((x - leftX).abs() <= 14) {
                    _dragMode = _SliderDragMode.leftHandle;
                  } else if ((x - rightX).abs() <= 14) {
                    _dragMode = _SliderDragMode.rightHandle;
                  } else if (x >= leftX && x <= rightX) {
                    _dragMode = _SliderDragMode.window;
                  } else {
                    _dragMode = _SliderDragMode.none;
                  }
                },
                onHorizontalDragUpdate: (d) {
                  if (_dragMode == _SliderDragMode.none) return;
                  final delta = (d.localPosition.dx - _dragStartX) / w;
                  const minSpan = 0.03;
                  setState(() {
                    switch (_dragMode) {
                      case _SliderDragMode.leftHandle:
                        _zoomStart =
                            (_dragInitStart + delta).clamp(0.0, _zoomEnd - minSpan);
                      case _SliderDragMode.rightHandle:
                        _zoomEnd =
                            (_dragInitEnd + delta).clamp(_zoomStart + minSpan, 1.0);
                      case _SliderDragMode.window:
                        final span = _dragInitEnd - _dragInitStart;
                        final ns =
                            (_dragInitStart + delta).clamp(0.0, 1.0 - span);
                        _zoomStart = ns;
                        _zoomEnd = ns + span;
                      case _SliderDragMode.none:
                        break;
                    }
                  });
                },
                onHorizontalDragEnd: (_) => _dragMode = _SliderDragMode.none,
                child: CustomPaint(
                  size: Size(w, 26),
                  painter: _ZoomSliderPainter(
                    palette: p,
                    rttPoints: _computed.rtt,
                    maxRtt: _computed.maxRtt,
                    zoomStart: _zoomStart,
                    zoomEnd: _zoomEnd,
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildTooltip(PsPalette p, Size size, int idx, Offset pos) {
    final s = widget.samples[idx];
    final meanVal = _computed.mean[idx];
    final showOnLeft = pos.dx > size.width * 0.58;
    final left = (showOnLeft
            ? (pos.dx - 224).clamp(8.0, math.max(8.0, size.width - 228))
            : (pos.dx + 14).clamp(8.0, math.max(8.0, size.width - 228)))
        .toDouble();
    final top =
        (pos.dy - 16).clamp(8.0, math.max(8.0, size.height - 150)).toDouble();

    final rows = <Widget>[
      Text(
        'Seq #${s.seq} · ${formatClock(s.timestampMs)}',
        style: psMono(size: 10, color: p.textMuted),
      ),
      const SizedBox(height: 4),
    ];

    if (s.status != SampleStatus.ok || s.rttMs == null) {
      rows.add(
        Text(
          '● PACKET DROPPED (${s.status.wire.toUpperCase()})',
          style: psMono(size: 11, weight: FontWeight.w700, color: p.rose),
        ),
      );
    } else {
      rows.add(_tooltipRow('● Primary', '${s.rttMs!.toStringAsFixed(2)} ms', p.cyan, p.textPrimary, bold: true));
    }

    if (s.meshNodeRttMs != null) {
      rows.add(_tooltipRow('● Mesh Node', '${s.meshNodeRttMs!.toStringAsFixed(2)} ms', p.fuchsia, p.textPrimary, bold: true));
    }

    if (s.gatewayRttMs != null) {
      rows.add(_tooltipRow('● Router', '${s.gatewayRttMs!.toStringAsFixed(2)} ms', p.emerald, p.textPrimary, bold: true));
      if (s.meshNodeRttMs != null) {
        final bh = math.max(0.0, s.gatewayRttMs! - s.meshNodeRttMs!);
        rows.add(_tooltipRow('··· Backhaul', '+${bh.toStringAsFixed(2)} ms', p.fuchsia.withValues(alpha: 0.85), p.textSecondary));
      }
      if (s.rttMs != null) {
        final wan = math.max(0.0, s.rttMs! - s.gatewayRttMs!);
        rows.add(_tooltipRow('··· Pure WAN', '${wan.toStringAsFixed(2)} ms', p.indigo, p.textSecondary));
      }
    }

    if (meanVal != null && widget.showBand) {
      rows.add(_tooltipRow('--- Rolling Avg', '${meanVal.toStringAsFixed(2)} ms', p.amber, p.textSecondary));
    }

    if (s.wifiBssid != null || s.wifiSignalDbm != null) {
      final nodeName = s.wifiBssid != null
          ? (widget.aliasMap[s.wifiBssid!.toUpperCase()] ?? s.wifiBssid!)
          : '';
      final band = s.wifiBand != null ? ' · ${s.wifiBand}' : '';
      final sig = s.wifiSignalDbm != null ? ' (${s.wifiSignalDbm} dBm)' : '';
      rows.add(
        Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Container(
            padding: const EdgeInsets.only(top: 4),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: p.border)),
            ),
            child: Text(
              '$nodeName$band$sig',
              style: psMono(size: 10, color: p.violet),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      );
    }

    return Positioned(
      left: left,
      top: top,
      child: IgnorePointer(
        child: Container(
          width: 212,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: p.isDark
                ? const Color(0xF50B1221)
                : const Color(0xF7FFFFFF),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: p.borderStrong),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: p.isDark ? 0.4 : 0.12),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: rows,
          ),
        ),
      ),
    );
  }

  Widget _tooltipRow(
    String label,
    String value,
    Color labelColor,
    Color valColor, {
    bool bold = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: psMono(size: 10.5, color: labelColor)),
          Text(
            value,
            style: psMono(
              size: 10.5,
              weight: bold ? FontWeight.w700 : FontWeight.w500,
              color: valColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _RoamMarker {
  const _RoamMarker(this.index, this.label);
  final int index;
  final String label;
}

class _ComputedTimeline {
  const _ComputedTimeline({
    required this.rtt,
    required this.gw,
    required this.node,
    required this.wan,
    required this.signal,
    required this.mean,
    required this.bandLow,
    required this.bandHigh,
    required this.dropIndices,
    required this.roams,
    required this.maxRtt,
  });

  final List<double?> rtt;
  final List<double?> gw;
  final List<double?> node;
  final List<double?> wan;
  final List<int?> signal;
  final List<double?> mean;
  final List<double?> bandLow;
  final List<double?> bandHigh;
  final List<int> dropIndices;
  final List<_RoamMarker> roams;
  final double maxRtt;
}

_ComputedTimeline _computeSeries(
  List<PingSample> samples,
  Map<String, String> aliasMap, {
  int windowSize = 15,
}) {
  final n = samples.length;
  final rtt = List<double?>.filled(n, null);
  final gw = List<double?>.filled(n, null);
  final node = List<double?>.filled(n, null);
  final wan = List<double?>.filled(n, null);
  final signal = List<int?>.filled(n, null);
  final mean = List<double?>.filled(n, null);
  final bandLow = List<double?>.filled(n, null);
  final bandHigh = List<double?>.filled(n, null);
  final dropIndices = <int>[];
  final roams = <_RoamMarker>[];

  final winBuf = List<double>.filled(windowSize, 0);
  var winCount = 0;
  var winHead = 0;
  var winSum = 0.0;
  var maxRtt = 10.0;
  String? prevBssid;

  for (var i = 0; i < n; i++) {
    final s = samples[i];
    if (s.status == SampleStatus.ok && s.rttMs != null) {
      final v = s.rttMs!;
      rtt[i] = v;
      if (v > maxRtt) maxRtt = v;
      if (winCount == windowSize) {
        winSum -= winBuf[winHead];
      } else {
        winCount++;
      }
      winBuf[winHead] = v;
      winHead = (winHead + 1) % windowSize;
      winSum += v;
    } else {
      dropIndices.add(i);
    }

    if (s.gatewayStatus == SampleStatus.ok && s.gatewayRttMs != null) {
      final g = s.gatewayRttMs!;
      gw[i] = g;
      if (g > maxRtt) maxRtt = g;
      if (s.status == SampleStatus.ok && s.rttMs != null) {
        wan[i] = math.max(0.0, s.rttMs! - g);
      }
    }

    if (s.meshNodeStatus == SampleStatus.ok && s.meshNodeRttMs != null) {
      final m = s.meshNodeRttMs!;
      node[i] = m;
      if (m > maxRtt) maxRtt = m;
    }

    signal[i] = s.wifiSignalDbm;

    if (s.wifiBssid != null && s.wifiBssid!.isNotEmpty) {
      if (prevBssid != null && prevBssid != s.wifiBssid) {
        final b = s.wifiBssid!;
        final name = aliasMap[b.toUpperCase()] ??
            (b.length >= 5 ? b.substring(b.length - 5) : b);
        roams.add(_RoamMarker(i, 'Roam → $name'));
      }
      prevBssid = s.wifiBssid;
    }

    if (winCount >= 2) {
      final avg = winSum / winCount;
      var sqSum = 0.0;
      for (var j = 0; j < winCount; j++) {
        final d = winBuf[j] - avg;
        sqSum += d * d;
      }
      final sd = math.sqrt(math.max(0.0, sqSum / (winCount - 1)));
      mean[i] = avg;
      bandLow[i] = math.max(0.0, avg - sd);
      bandHigh[i] = avg + sd;
    } else if (winCount == 1) {
      mean[i] = winSum;
      bandLow[i] = winSum;
      bandHigh[i] = winSum;
    }
  }

  return _ComputedTimeline(
    rtt: rtt,
    gw: gw,
    node: node,
    wan: wan,
    signal: signal,
    mean: mean,
    bandLow: bandLow,
    bandHigh: bandHigh,
    dropIndices: dropIndices,
    roams: roams,
    maxRtt: maxRtt,
  );
}

class _TimelinePainter extends CustomPainter {
  const _TimelinePainter({
    required this.palette,
    required this.samples,
    required this.computed,
    required this.startIdx,
    required this.endIdx,
    required this.hoverIndex,
    required this.showBand,
    required this.showDrops,
    required this.showGateway,
    required this.showMeshNode,
    required this.showPureWan,
    required this.showWifiSignal,
    required this.showRoams,
  });

  final PsPalette palette;
  final List<PingSample> samples;
  final _ComputedTimeline computed;
  final int startIdx;
  final int endIdx;
  final int? hoverIndex;
  final bool showBand;
  final bool showDrops;
  final bool showGateway;
  final bool showMeshNode;
  final bool showPureWan;
  final bool showWifiSignal;
  final bool showRoams;

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 52.0;
    final rightPad = showWifiSignal ? 56.0 : 14.0;
    const topPad = 16.0;
    const bottomPad = 24.0;
    final plotRect = Rect.fromLTRB(
      leftPad,
      topPad,
      size.width - rightPad,
      size.height - bottomPad,
    );
    if (plotRect.width <= 4 || plotRect.height <= 4) return;

    // Compute visible Y scale
    var visMax = 10.0;
    if (samples.isNotEmpty) {
      for (var i = startIdx; i <= endIdx && i < samples.length; i++) {
        final v = computed.rtt[i];
        if (v != null && v > visMax) visMax = v;
        if (showBand) {
          final hi = computed.bandHigh[i];
          if (hi != null && hi > visMax) visMax = hi;
        }
        if (showGateway) {
          final g = computed.gw[i];
          if (g != null && g > visMax) visMax = g;
        }
        if (showMeshNode) {
          final m = computed.node[i];
          if (m != null && m > visMax) visMax = m;
        }
      }
    }
    final yMax = _niceCeiling(visMax * 1.14);

    // Horizontal gridlines & left Y-axis labels
    const yTicks = 5;
    final gridPaint = Paint()
      ..color = palette.isDark
          ? const Color(0x8C1E2D4A)
          : const Color(0xCCCBD5E1)
      ..strokeWidth = 1;

    for (var t = 0; t <= yTicks; t++) {
      final frac = t / yTicks;
      final y = plotRect.bottom - frac * plotRect.height;
      _drawDashedLine(
        canvas,
        Offset(plotRect.left, y),
        Offset(plotRect.right, y),
        gridPaint,
        dash: 4,
        gap: 4,
      );
      final val = yMax * frac;
      final label = val >= 100 ? '${val.round()} ms' : '${val.toStringAsFixed(0)} ms';
      _drawText(
        canvas,
        label,
        Offset(plotRect.left - 6, y - 6),
        psMono(size: 10, color: palette.textMuted),
        alignRight: true,
      );
    }

    // Right Y-axis for Wi-Fi Signal dBm (-90..-20)
    if (showWifiSignal) {
      const sigTicks = [-90, -70, -50, -30, -20];
      for (final dbm in sigTicks) {
        final frac = ((dbm + 90) / 70.0).clamp(0.0, 1.0);
        final y = plotRect.bottom - frac * plotRect.height;
        _drawText(
          canvas,
          '$dbm dBm',
          Offset(plotRect.right + 6, y - 6),
          psMono(size: 9.5, color: palette.violet),
        );
      }
    }

    // X-axis baseline
    canvas.drawLine(
      Offset(plotRect.left, plotRect.bottom),
      Offset(plotRect.right, plotRect.bottom),
      Paint()
        ..color = palette.borderStrong
        ..strokeWidth = 1,
    );

    if (samples.isEmpty) return;

    final span = math.max(1, endIdx - startIdx);
    double xFor(int idx) {
      if (endIdx == startIdx) return plotRect.left;
      return plotRect.left + ((idx - startIdx) / span) * plotRect.width;
    }

    double yForMs(double ms) {
      final frac = (ms / yMax).clamp(0.0, 1.0);
      return plotRect.bottom - frac * plotRect.height;
    }

    double yForDbm(int dbm) {
      final frac = ((dbm + 90) / 70.0).clamp(0.0, 1.0);
      return plotRect.bottom - frac * plotRect.height;
    }

    // X-axis time labels (clamped inside plotRect so right edge never clips)
    final xLabelCount = math.max(2, (plotRect.width / 104).floor());
    for (var k = 0; k <= xLabelCount; k++) {
      final idx = (startIdx + (k / xLabelCount) * span).round().clamp(startIdx, endIdx);
      final x = xFor(idx);
      final clock = formatClock(samples[idx].timestampMs);
      final tp = TextPainter(
        text: TextSpan(
          text: clock,
          style: psMono(size: 10, color: palette.textMuted),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final dx = (x - tp.width / 2)
          .clamp(plotRect.left, math.max(plotRect.left, plotRect.right - tp.width))
          .toDouble();
      tp.paint(canvas, Offset(dx, plotRect.bottom + 6));
    }

    canvas.save();
    canvas.clipRect(plotRect.inflate(2));

    // 1. Shaded ±1σ stability band
    if (showBand) {
      _paintStabilityBand(canvas, xFor, yForMs);
    }

    // 2. Vertical drop lines
    if (showDrops) {
      final dropLinePaint = Paint()
        ..color = palette.rose.withValues(alpha: 0.5)
        ..strokeWidth = 1.4;
      for (final idx in computed.dropIndices) {
        if (idx < startIdx || idx > endIdx) continue;
        final x = xFor(idx);
        _drawDashedLine(
          canvas,
          Offset(x, plotRect.top),
          Offset(x, plotRect.bottom),
          dropLinePaint,
          dash: 4,
          gap: 3,
        );
      }
    }

    // 3. Wi-Fi Signal dBm line (dashed purple)
    if (showWifiSignal) {
      _paintNullableLine(
        canvas,
        startIdx,
        endIdx,
        (i) => computed.signal[i]?.toDouble(),
        xFor,
        (v) => yForDbm(v.round()),
        Paint()
          ..color = palette.violet.withValues(alpha: 0.78)
          ..strokeWidth = 1.5
          ..style = PaintingStyle.stroke,
        connectNulls: true,
        dashed: true,
      );
    }

    // 4. Rolling average dashed amber line
    if (showBand) {
      _paintNullableLine(
        canvas,
        startIdx,
        endIdx,
        (i) => computed.mean[i],
        xFor,
        yForMs,
        Paint()
          ..color = palette.amber.withValues(alpha: 0.82)
          ..strokeWidth = 1.5
          ..style = PaintingStyle.stroke,
        dashed: true,
      );
    }

    // 5. Pure WAN delta dotted indigo line
    if (showPureWan) {
      _paintNullableLine(
        canvas,
        startIdx,
        endIdx,
        (i) => computed.wan[i],
        xFor,
        yForMs,
        Paint()
          ..color = palette.indigo
          ..strokeWidth = 1.5
          ..style = PaintingStyle.stroke,
        dashed: true,
        dashLen: 2,
        gapLen: 3,
      );
    }

    // 6. Router RTT (emerald)
    if (showGateway) {
      _paintNullableLine(
        canvas,
        startIdx,
        endIdx,
        (i) => computed.gw[i],
        xFor,
        yForMs,
        Paint()
          ..color = palette.emerald
          ..strokeWidth = 1.8
          ..style = PaintingStyle.stroke,
      );
    }

    // 7. Mesh Node RTT (fuchsia)
    if (showMeshNode) {
      _paintNullableLine(
        canvas,
        startIdx,
        endIdx,
        (i) => computed.node[i],
        xFor,
        yForMs,
        Paint()
          ..color = palette.fuchsia
          ..strokeWidth = 1.8
          ..style = PaintingStyle.stroke,
      );
    }

    // 8. Primary RTT (cyan) + gradient fill when band is hidden
    if (!showBand) {
      _paintPrimaryAreaFill(canvas, plotRect, xFor, yForMs);
    }
    _paintNullableLine(
      canvas,
      startIdx,
      endIdx,
      (i) => computed.rtt[i],
      xFor,
      yForMs,
      Paint()
        ..color = palette.cyan
        ..strokeWidth = 2.0
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke,
    );

    // Small dots when visible sample count is <= 80
    if (endIdx - startIdx <= 80) {
      final dotPaint = Paint()..color = palette.cyan;
      for (var i = startIdx; i <= endIdx; i++) {
        final v = computed.rtt[i];
        if (v != null) {
          canvas.drawCircle(Offset(xFor(i), yForMs(v)), 2.4, dotPaint);
        }
      }
    }

    // 9. Drop diamond markers near top of chart
    if (showDrops) {
      final markerY = plotRect.top + 8;
      final fill = Paint()..color = palette.rose;
      final stroke = Paint()
        ..color = palette.isDark ? const Color(0xFFFFE4E6) : Colors.white
        ..strokeWidth = 1
        ..style = PaintingStyle.stroke;
      for (final idx in computed.dropIndices) {
        if (idx < startIdx || idx > endIdx) continue;
        final x = xFor(idx);
        final path = Path()
          ..moveTo(x, markerY - 5)
          ..lineTo(x + 5, markerY)
          ..lineTo(x, markerY + 5)
          ..lineTo(x - 5, markerY)
          ..close();
        canvas.drawPath(path, fill);
        canvas.drawPath(path, stroke);
      }
    }

    // 10. Wi-Fi roam vertical lines & pill badges
    if (showRoams) {
      final roamPaint = Paint()
        ..color = palette.violet
        ..strokeWidth = 1.8;
      for (final roam in computed.roams) {
        if (roam.index < startIdx || roam.index > endIdx) continue;
        final x = xFor(roam.index);
        canvas.drawLine(
          Offset(x, plotRect.top),
          Offset(x, plotRect.bottom),
          roamPaint,
        );
        _drawPillBadge(
          canvas,
          roam.label,
          Offset(x, plotRect.top + 4),
          plotRect,
        );
      }
    }

    // 11. Hover crosshair
    if (hoverIndex != null &&
        hoverIndex! >= startIdx &&
        hoverIndex! <= endIdx) {
      final hx = xFor(hoverIndex!);
      _drawDashedLine(
        canvas,
        Offset(hx, plotRect.top),
        Offset(hx, plotRect.bottom),
        Paint()
          ..color = palette.textMuted.withValues(alpha: 0.7)
          ..strokeWidth = 1,
        dash: 3,
        gap: 3,
      );
      final hv = computed.rtt[hoverIndex!];
      if (hv != null) {
        final hy = yForMs(hv);
        canvas.drawCircle(
          Offset(hx, hy),
          4.5,
          Paint()..color = palette.cyan,
        );
        canvas.drawCircle(
          Offset(hx, hy),
          4.5,
          Paint()
            ..color = palette.cardBg
            ..strokeWidth = 1.5
            ..style = PaintingStyle.stroke,
        );
      }
    }

    canvas.restore();
  }

  void _paintStabilityBand(
    Canvas canvas,
    double Function(int) xFor,
    double Function(double) yForMs,
  ) {
    final upper = <Offset>[];
    final lower = <Offset>[];
    for (var i = startIdx; i <= endIdx; i++) {
      final lo = computed.bandLow[i];
      final hi = computed.bandHigh[i];
      if (lo != null && hi != null) {
        final x = xFor(i);
        upper.add(Offset(x, yForMs(hi)));
        lower.add(Offset(x, yForMs(lo)));
      }
    }
    if (upper.length < 2) return;
    final path = Path()..moveTo(upper.first.dx, upper.first.dy);
    for (var i = 1; i < upper.length; i++) {
      path.lineTo(upper[i].dx, upper[i].dy);
    }
    for (var i = lower.length - 1; i >= 0; i--) {
      path.lineTo(lower[i].dx, lower[i].dy);
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..color = palette.isDark
            ? const Color(0x1F38BDF8)
            : const Color(0x210EA5E9),
    );
  }

  void _paintPrimaryAreaFill(
    Canvas canvas,
    Rect plotRect,
    double Function(int) xFor,
    double Function(double) yForMs,
  ) {
    final pts = <Offset>[];
    for (var i = startIdx; i <= endIdx; i++) {
      final v = computed.rtt[i];
      if (v != null) pts.add(Offset(xFor(i), yForMs(v)));
    }
    if (pts.length < 2) return;
    final path = Path()
      ..moveTo(pts.first.dx, plotRect.bottom)
      ..lineTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      path.lineTo(pts[i].dx, pts[i].dy);
    }
    path
      ..lineTo(pts.last.dx, plotRect.bottom)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, plotRect.top),
          Offset(0, plotRect.bottom),
          [
            palette.cyan.withValues(alpha: palette.isDark ? 0.24 : 0.18),
            palette.cyan.withValues(alpha: 0.01),
          ],
        ),
    );
  }

  void _paintNullableLine(
    Canvas canvas,
    int start,
    int end,
    double? Function(int) valueAt,
    double Function(int) xFor,
    double Function(double) yFor,
    Paint paint, {
    bool connectNulls = false,
    bool dashed = false,
    double dashLen = 5,
    double gapLen = 4,
  }) {
    final path = Path();
    var hasOpen = false;
    for (var i = start; i <= end; i++) {
      final v = valueAt(i);
      if (v == null) {
        if (!connectNulls) hasOpen = false;
        continue;
      }
      final x = xFor(i);
      final y = yFor(v);
      if (!hasOpen) {
        path.moveTo(x, y);
        hasOpen = true;
      } else {
        path.lineTo(x, y);
      }
    }
    if (!dashed) {
      canvas.drawPath(path, paint);
    } else {
      for (final metric in path.computeMetrics()) {
        var dist = 0.0;
        while (dist < metric.length) {
          final next = math.min(dist + dashLen, metric.length);
          canvas.drawPath(metric.extractPath(dist, next), paint);
          dist += dashLen + gapLen;
        }
      }
    }
  }

  void _drawPillBadge(Canvas canvas, String text, Offset anchor, Rect plotRect) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: psMono(size: 9.5, weight: FontWeight.w600, color: const Color(0xFFF5F3FF)),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final pillW = tp.width + 10;
    final pillH = tp.height + 6;
    final left = (anchor.dx - pillW / 2)
        .clamp(plotRect.left + 2,
            math.max(plotRect.left + 2, plotRect.right - pillW - 2))
        .toDouble();
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, anchor.dy, pillW, pillH),
      const Radius.circular(4),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = palette.isDark
            ? const Color(0xE04C1D95)
            : const Color(0xE66D28D9),
    );
    tp.paint(canvas, Offset(left + 5, anchor.dy + 3));
  }

  @override
  bool shouldRepaint(covariant _TimelinePainter old) => true;
}

class _ZoomSliderPainter extends CustomPainter {
  const _ZoomSliderPainter({
    required this.palette,
    required this.rttPoints,
    required this.maxRtt,
    required this.zoomStart,
    required this.zoomEnd,
  });

  final PsPalette palette;
  final List<double?> rttPoints;
  final double maxRtt;
  final double zoomStart;
  final double zoomEnd;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(0, 0, size.width, size.height);
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(6));
    canvas.drawRRect(rrect, Paint()..color = palette.insetBg);
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = palette.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );

    // Mini sparkline preview inside the zoom track
    if (rttPoints.length >= 2) {
      final path = Path();
      var started = false;
      final n = rttPoints.length;
      final step = math.max(1, n ~/ 200);
      for (var i = 0; i < n; i += step) {
        final v = rttPoints[i];
        if (v == null) continue;
        final x = (i / (n - 1)) * size.width;
        final y = size.height - 3 - ((v / maxRtt).clamp(0.0, 1.0) * (size.height - 6));
        if (!started) {
          path.moveTo(x, y);
          started = true;
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = palette.cyan.withValues(alpha: 0.45)
          ..strokeWidth = 1.1
          ..style = PaintingStyle.stroke,
      );
    }

    // Active selected range highlight
    final selLeft = zoomStart * size.width;
    final selRight = zoomEnd * size.width;
    final selRect = Rect.fromLTRB(selLeft, 1, selRight, size.height - 1);
    canvas.drawRect(
      selRect,
      Paint()..color = palette.cyan.withValues(alpha: 0.16),
    );

    // Left & right drag handles
    final handlePaint = Paint()..color = palette.cyan;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(selLeft.clamp(0.0, size.width - 5), 2, 5, size.height - 4),
        const Radius.circular(2),
      ),
      handlePaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH((selRight - 5).clamp(0.0, size.width - 5), 2, 5, size.height - 4),
        const Radius.circular(2),
      ),
      handlePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _ZoomSliderPainter old) =>
      old.zoomStart != zoomStart ||
      old.zoomEnd != zoomEnd ||
      old.rttPoints.length != rttPoints.length ||
      old.palette.isDark != palette.isDark;
}

double _niceCeiling(double raw) {
  if (raw <= 1) return 1;
  final exp = (math.log(raw) / math.ln10).floor();
  final mag = math.pow(10, exp).toDouble();
  final norm = raw / mag;
  final nice = norm <= 1.2
      ? 1.2
      : norm <= 1.5
          ? 1.5
          : norm <= 2.0
              ? 2.0
              : norm <= 3.0
                  ? 3.0
                  : norm <= 5.0
                      ? 5.0
                      : norm <= 8.0
                          ? 8.0
                          : 10.0;
  return nice * mag;
}

void _drawDashedLine(
  Canvas canvas,
  Offset p1,
  Offset p2,
  Paint paint, {
  double dash = 4,
  double gap = 4,
}) {
  final dx = p2.dx - p1.dx;
  final dy = p2.dy - p1.dy;
  final len = math.sqrt(dx * dx + dy * dy);
  if (len <= 0) return;
  final ux = dx / len;
  final uy = dy / len;
  var cur = 0.0;
  while (cur < len) {
    final next = math.min(cur + dash, len);
    canvas.drawLine(
      Offset(p1.dx + ux * cur, p1.dy + uy * cur),
      Offset(p1.dx + ux * next, p1.dy + uy * next),
      paint,
    );
    cur += dash + gap;
  }
}

void _drawText(
  Canvas canvas,
  String text,
  Offset offset,
  TextStyle style, {
  bool alignRight = false,
}) {
  final tp = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
  )..layout();
  final dx = alignRight ? offset.dx - tp.width : offset.dx;
  tp.paint(canvas, Offset(dx, offset.dy));
}
