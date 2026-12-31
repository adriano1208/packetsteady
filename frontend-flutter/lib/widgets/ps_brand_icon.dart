import 'package:material_ui/material_ui.dart';
import '../theme/ps_theme.dart';

/// Shared elevated PacketSteady surface card matching `.ps-card`.
class PsCard extends StatelessWidget {
  const PsCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.borderRadius = 16,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: p.cardBg,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: borderColor ?? p.border),
        boxShadow: p.isDark
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.2),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ]
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.03),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: child,
    );
  }
}

/// Shared inset container matching `.ps-inset`.
class PsInset extends StatelessWidget {
  const PsInset({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(10),
    this.borderRadius = 12,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: p.insetBg,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: borderColor ?? p.border),
      ),
      child: child,
    );
  }
}

/// Vector-painted PacketSteady brand mark matching `Header.svelte`.
class PsBrandIcon extends StatelessWidget {
  const PsBrandIcon({super.key, this.size = 36});
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(11),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            const Color(0xFF06B6D4).withValues(alpha: 0.22),
            p.isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
            const Color(0xFFF59E0B).withValues(alpha: 0.22),
          ],
        ),
        border: Border.all(
          color: const Color(0xFF06B6D4).withValues(alpha: 0.35),
        ),
      ),
      child: CustomPaint(painter: _BrandPainter()),
    );
  }
}

class _BrandPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 32.0;
    canvas.save();
    canvas.scale(scale, scale);

    final sky = Paint()..color = const Color(0xFF0EA5E9);
    final amber = Paint()..color = const Color(0xFFF59E0B);
    final cyan = Paint()..color = const Color(0xFF06B6D4);

    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(4, 6, 4, 4), const Radius.circular(1)),
      sky,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(4, 13, 4, 4), const Radius.circular(1)),
      amber,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(4, 20, 4, 4), const Radius.circular(1)),
      sky,
    );

    final line = Paint()
      ..color = const Color(0xFF0EA5E9).withValues(alpha: 0.85)
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final path = Path()
      ..moveTo(8, 8)
      ..lineTo(13, 8)
      ..cubicTo(15, 8, 16, 10, 18, 10)
      ..lineTo(22, 10)
      ..moveTo(8, 15)
      ..lineTo(22, 15)
      ..moveTo(8, 22)
      ..lineTo(12, 22)
      ..cubicTo(14, 22, 15, 19, 17, 19)
      ..lineTo(22, 19);
    canvas.drawPath(path, line);

    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(19, 22, 2.5, 5), const Radius.circular(0.8)),
      sky,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(22.8, 18, 2.5, 9), const Radius.circular(0.8)),
      amber,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(26.6, 14, 2.5, 13), const Radius.circular(0.8)),
      cyan,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
