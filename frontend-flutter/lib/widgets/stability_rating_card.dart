import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/models.dart';
import '../state/session_controller.dart';
import '../theme/ps_theme.dart';
import 'ps_brand_icon.dart';

class StabilityRatingCard extends StatelessWidget {
  const StabilityRatingCard({super.key, required this.session});
  final PacketSteadySession session;

  Color _scoreColor(double score, bool hasData, PsPalette p) {
    if (!hasData) return p.textMuted;
    if (score >= 88) return p.emerald;
    if (score >= 78) return p.cyan;
    if (score >= 60) return p.amber;
    if (score >= 40) return p.orange;
    return p.rose;
  }

  Color _barColor(double score, PsPalette p) {
    if (score >= 88) return p.emerald;
    if (score >= 75) return p.cyan;
    if (score >= 55) return p.amber;
    if (score >= 35) return p.orange;
    return p.rose;
  }

  (String, Color) _workloadMeta(WorkloadStatus s, PsPalette p) {
    return switch (s) {
      WorkloadStatus.excellent => ('Great', p.emerald),
      WorkloadStatus.good => ('Good', p.cyan),
      WorkloadStatus.fair => ('Fair', p.amber),
      WorkloadStatus.poor => ('Poor', p.rose),
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    final summary = session.selectedRun?.summary;
    final rating = summary?.rating;
    final hasData = (summary?.sent ?? 0) > 0 && rating != null;
    final score = hasData ? rating.score.clamp(0.0, 100.0) : 0.0;
    final toneColor = _scoreColor(score, hasData, p);

    return PsCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.workspace_premium_rounded,
                      size: 16, color: p.cyan),
                  const SizedBox(width: 6),
                  Text(
                    'Stability Rating',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                ],
              ),
              if (session.isRunning)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: p.cyan.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: p.cyan.withValues(alpha: 0.3)),
                  ),
                  child: Text(
                    'LIVE · ${rating?.sampleCount ?? 0} pings',
                    style: psMono(size: 10, color: p.cyan),
                  ),
                )
              else
                Text(
                  hasData ? '${rating.sampleCount} pings scored' : 'Weighted 0–100',
                  style: psMono(size: 10, color: p.textMuted),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Divider(height: 1, color: p.border),
          const SizedBox(height: 14),

          // Hero Gauge + Tier + Trend + Sparkline
          Row(
            children: [
              SizedBox(
                width: 92,
                height: 92,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CustomPaint(
                      size: const Size(92, 92),
                      painter: _RingGaugePainter(
                        progress: score / 100.0,
                        trackColor: p.isDark
                            ? const Color(0xFF16223A)
                            : const Color(0xFFE2E8F0),
                        strokeColor: toneColor,
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          hasData ? rating.score.toStringAsFixed(0) : '—',
                          style: psMono(
                            size: 23,
                            weight: FontWeight.w700,
                            color: p.textPrimary,
                            height: 1.0,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text('/ 100',
                            style: psMono(size: 9.5, color: p.textMuted)),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: toneColor.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                                color: toneColor.withValues(alpha: 0.35)),
                          ),
                          child: Text(
                            hasData ? rating.tier : '—',
                            style: psMono(
                              size: 12,
                              weight: FontWeight.w700,
                              color: toneColor,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            hasData ? rating.label : 'Waiting',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: toneColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (hasData) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (rating.trend == RatingTrend.improving)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.trending_up_rounded,
                                    size: 13, color: p.emerald),
                                const SizedBox(width: 2),
                                Text(
                                  '+${rating.trendDelta.abs().toStringAsFixed(1)}',
                                  style: psMono(size: 11, color: p.emerald),
                                ),
                              ],
                            )
                          else if (rating.trend == RatingTrend.declining)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.trending_down_rounded,
                                    size: 13, color: p.rose),
                                const SizedBox(width: 2),
                                Text(
                                  '-${rating.trendDelta.abs().toStringAsFixed(1)}',
                                  style: psMono(size: 11, color: p.rose),
                                ),
                              ],
                            )
                          else
                            Text('— Steady',
                                style: psMono(size: 11, color: p.textMuted)),
                          Text('·', style: psMono(size: 11, color: p.textMuted)),
                          Text(
                            'Recent ${rating.windowSize}: ${rating.recentScore.toStringAsFixed(0)}',
                            style: psMono(size: 11, color: p.textSecondary),
                          ),
                        ],
                      ),
                      if (session.ratingHistory.length >= 2) ...[
                        const SizedBox(height: 6),
                        SizedBox(
                          width: 140,
                          height: 24,
                          child: CustomPaint(
                            painter: _SparklinePainter(
                              points: session.ratingHistory,
                              color: toneColor,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 14),

          // Weighted Factor Breakdown Bars
          if (hasData && rating.factors.isNotEmpty)
            Column(
              children: [
                for (final f in rating.factors) ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          '${f.label} (${f.weightPct}%)',
                          overflow: TextOverflow.ellipsis,
                          style:
                              TextStyle(fontSize: 11, color: p.textSecondary),
                        ),
                      ),
                      const SizedBox(width: 6),
                      RichText(
                        text: TextSpan(
                          style: psMono(size: 10, color: p.textMuted),
                          children: [
                            TextSpan(text: '${f.metricDisplay} · '),
                            TextSpan(
                              text: f.score.toStringAsFixed(0),
                              style: psMono(
                                size: 11,
                                weight: FontWeight.w700,
                                color: p.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(
                      value: (f.score / 100.0).clamp(0.02, 1.0),
                      minHeight: 5,
                      backgroundColor: p.insetBg,
                      valueColor: AlwaysStoppedAnimation(_barColor(f.score, p)),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ],
            )
          else
            PsInset(
              padding: const EdgeInsets.all(12),
              child: Text(
                'Weighted factors stream live once a test starts.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: p.textMuted),
              ),
            ),

          // 3-Up Workload Readiness
          if (hasData) ...[
            const SizedBox(height: 4),
            Divider(height: 1, color: p.border),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _WorkloadTile(
                    icon: Icons.videocam_outlined,
                    iconColor: p.sky,
                    label: 'Calls',
                    badge: _workloadMeta(rating.readiness.videoCalls, p),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _WorkloadTile(
                    icon: Icons.sports_esports_outlined,
                    iconColor: p.violet,
                    label: 'Gaming',
                    badge: _workloadMeta(rating.readiness.gaming, p),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _WorkloadTile(
                    icon: Icons.tv_rounded,
                    iconColor: p.amber,
                    label: 'Stream',
                    badge: _workloadMeta(rating.readiness.streaming, p),
                  ),
                ),
              ],
            ),
          ],

          const SizedBox(height: 12),

          // Insight box
          PsInset(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded, size: 15, color: p.cyan),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    hasData && rating.insight.isNotEmpty
                        ? rating.insight
                        : 'Start a test to evaluate stability factors and live connection readiness.',
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.35,
                      color: p.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _WorkloadTile extends StatelessWidget {
  const _WorkloadTile({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.badge,
  });

  final IconData icon;
  final Color iconColor;
  final String label;
  final (String, Color) badge;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    final (text, color) = badge;
    return PsInset(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      borderRadius: 10,
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 12, color: iconColor),
              const SizedBox(width: 4),
              Text(label, style: TextStyle(fontSize: 10, color: p.textMuted)),
            ],
          ),
          const SizedBox(height: 5),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: color.withValues(alpha: 0.3)),
            ),
            child: Text(
              text,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RingGaugePainter extends CustomPainter {
  const _RingGaugePainter({
    required this.progress,
    required this.trackColor,
    required this.strokeColor,
  });

  final double progress;
  final Color trackColor;
  final Color strokeColor;

  @override
  void paint(Canvas canvas, Size size) {
    const strokeW = 7.5;
    final rect = Offset.zero & size;
    final arcRect = rect.deflate(strokeW / 2);

    canvas.drawArc(
      arcRect,
      0,
      math.pi * 2,
      false,
      Paint()
        ..color = trackColor
        ..strokeWidth = strokeW
        ..style = PaintingStyle.stroke,
    );

    if (progress > 0) {
      canvas.drawArc(
        arcRect,
        -math.pi / 2,
        math.pi * 2 * progress.clamp(0.0, 1.0),
        false,
        Paint()
          ..color = strokeColor
          ..strokeWidth = strokeW
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingGaugePainter old) =>
      old.progress != progress || old.strokeColor != strokeColor;
}

class _SparklinePainter extends CustomPainter {
  const _SparklinePainter({required this.points, required this.color});
  final List<double> points;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    var minV = points.first;
    var maxV = points.first;
    for (final v in points) {
      if (v < minV) minV = v;
      if (v > maxV) maxV = v;
    }
    minV = math.max(0.0, minV - 5);
    maxV = math.min(100.0, maxV + 5);
    final range = math.max(10.0, maxV - minV);

    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final x = (i / (points.length - 1)) * size.width;
      final y = size.height - ((points[i] - minV) / range) * (size.height - 4) - 2;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter old) => true;
}
