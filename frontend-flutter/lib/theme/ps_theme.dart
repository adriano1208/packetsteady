import 'package:material_ui/material_ui.dart';

/// Exact PacketSteady color palette matching `web-svelte/src/app.css`.
class PsPalette extends ThemeExtension<PsPalette> {
  const PsPalette({
    required this.isDark,
    required this.pageBg,
    required this.headerBg,
    required this.cardBg,
    required this.insetBg,
    required this.elevatedBg,
    required this.border,
    required this.borderStrong,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.cyan,
    required this.sky,
    required this.emerald,
    required this.amber,
    required this.violet,
    required this.fuchsia,
    required this.indigo,
    required this.rose,
    required this.orange,
  });

  final bool isDark;
  final Color pageBg;
  final Color headerBg;
  final Color cardBg;
  final Color insetBg;
  final Color elevatedBg;
  final Color border;
  final Color borderStrong;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color cyan;
  final Color sky;
  final Color emerald;
  final Color amber;
  final Color violet;
  final Color fuchsia;
  final Color indigo;
  final Color rose;
  final Color orange;

  static const dark = PsPalette(
    isDark: true,
    pageBg: Color(0xFF070D19),
    headerBg: Color(0xF70A1120),
    cardBg: Color(0xFF0E1729),
    insetBg: Color(0xFF070D19),
    elevatedBg: Color(0xFF0F172A),
    border: Color(0xE61E293B),
    borderStrong: Color(0xD9334155),
    textPrimary: Color(0xFFF1F5F9),
    textSecondary: Color(0xFFCBD5E1),
    textMuted: Color(0xFF64748B),
    cyan: Color(0xFF22D3EE),
    sky: Color(0xFF38BDF8),
    emerald: Color(0xFF34D399),
    amber: Color(0xFFF59E0B),
    violet: Color(0xFFA78BFA),
    fuchsia: Color(0xFFE879F9),
    indigo: Color(0xFF818CF8),
    rose: Color(0xFFF43F5E),
    orange: Color(0xFFFB923C),
  );

  static const light = PsPalette(
    isDark: false,
    pageBg: Color(0xFFF1F5F9),
    headerBg: Color(0xF7FFFFFF),
    cardBg: Color(0xFFFFFFFF),
    insetBg: Color(0xFFF8FAFC),
    elevatedBg: Color(0xFFF1F5F9),
    border: Color(0xFFE2E8F0),
    borderStrong: Color(0xFFCBD5E1),
    textPrimary: Color(0xFF0F172A),
    textSecondary: Color(0xFF334155),
    textMuted: Color(0xFF64748B),
    cyan: Color(0xFF0891B2),
    sky: Color(0xFF0284C7),
    emerald: Color(0xFF059669),
    amber: Color(0xFFD97706),
    violet: Color(0xFF7C3AED),
    fuchsia: Color(0xFFC026D3),
    indigo: Color(0xFF4F46E5),
    rose: Color(0xFFE11D48),
    orange: Color(0xFFEA580C),
  );

  static PsPalette of(BuildContext context) {
    return Theme.of(context).extension<PsPalette>() ?? dark;
  }

  @override
  PsPalette copyWith({bool? isDark}) => this;

  @override
  PsPalette lerp(ThemeExtension<PsPalette>? other, double t) {
    if (other is! PsPalette) return this;
    return t < 0.5 ? this : other;
  }
}

/// Monospace tabular-nums text style so live telemetry values never jitter horizontally.
TextStyle psMono({
  double size = 12,
  FontWeight weight = FontWeight.w500,
  Color? color,
  double? height,
}) {
  return TextStyle(
    fontFamily: 'JetBrains Mono',
    fontFamilyFallback: const ['Fira Code', 'Liberation Mono', 'DejaVu Sans Mono', 'monospace'],
    fontSize: size,
    fontWeight: weight,
    letterSpacing: -0.25,
    color: color,
    height: height,
    fontFeatures: const [FontFeature.tabularFigures()],
  );
}

ThemeData buildPsTheme(PsPalette p) {
  final base = p.isDark ? ThemeData.dark(useMaterial3: true) : ThemeData.light(useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: p.pageBg,
    colorScheme: ColorScheme.fromSeed(
      seedColor: p.cyan,
      brightness: p.isDark ? Brightness.dark : Brightness.light,
      surface: p.cardBg,
    ),
    dividerColor: p.border,
    extensions: [p],
    cardTheme: CardThemeData(
      color: p.cardBg,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: p.border),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.insetBg,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: p.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: p.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: p.cyan.withValues(alpha: 0.7), width: 1.5),
      ),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbVisibility: WidgetStateProperty.all(false),
      thickness: WidgetStateProperty.all(5),
      radius: const Radius.circular(8),
      thumbColor: WidgetStateProperty.all(
        p.isDark ? const Color(0xFF1E2D4A) : const Color(0xFFCBD5E1),
      ),
    ),
  );
}
