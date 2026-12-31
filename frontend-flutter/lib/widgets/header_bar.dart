import 'package:material_ui/material_ui.dart';

import '../models/models.dart';
import '../state/session_controller.dart';
import '../state/theme_controller.dart';
import '../theme/ps_theme.dart';
import '../transport/transport.dart';
import 'ps_brand_icon.dart';

class HeaderBar extends StatelessWidget {
  const HeaderBar({
    super.key,
    required this.session,
    required this.themeController,
    required this.onOpenBufferbloat,
    required this.onOpenCompare,
    required this.onOpenConnection,
    required this.onExport,
  });

  final PacketSteadySession session;
  final ThemeController themeController;
  final VoidCallback onOpenBufferbloat;
  final VoidCallback onOpenCompare;
  final VoidCallback onOpenConnection;
  final void Function(String format) onExport;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final isCompact = width < 720;
    final isWide = width >= 1120;

    return Container(
      decoration: BoxDecoration(
        color: p.headerBg,
        border: Border(bottom: BorderSide(color: p.border)),
      ),
      child: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1600),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: isCompact ? 12 : 20,
                vertical: 9,
              ),
              child: Row(
                children: [
                  const PsBrandIcon(size: 36),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'PacketSteady',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                            color: p.textPrimary,
                          ),
                        ),
                        if (!isCompact)
                          Text(
                            'Deep network stability, mesh roaming & latency auditing',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: p.textMuted),
                          ),
                      ],
                    ),
                  ),

                  // Action buttons
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _HeaderActionButton(
                        icon: Icons.speed_rounded,
                        iconColor: p.amber,
                        label: isCompact ? null : 'Bufferbloat',
                        tooltip: 'Run ~11s Idle vs. Loaded Bufferbloat test',
                        enabled: session.backendOnline,
                        onTap: onOpenBufferbloat,
                      ),
                      _HeaderActionButton(
                        icon: Icons.compare_arrows_rounded,
                        iconColor: p.violet,
                        label: isCompact ? null : 'Compare',
                        tooltip: session.runs.length < 2
                            ? 'Save at least 2 runs to compare A/B'
                            : 'Compare 2 saved runs side-by-side',
                        enabled: session.runs.length >= 2,
                        onTap: onOpenCompare,
                      ),
                      if (isWide &&
                          session.selectedRun != null &&
                          session.sampleCount > 0) ...[
                        _HeaderActionButton(
                          icon: Icons.download_rounded,
                          iconColor: p.cyan,
                          label: 'CSV',
                          tooltip: 'Export current run as CSV',
                          onTap: () => onExport('csv'),
                        ),
                        _HeaderActionButton(
                          icon: Icons.download_rounded,
                          iconColor: p.amber,
                          label: 'JSON',
                          tooltip: 'Export current run as JSON',
                          onTap: () => onExport('json'),
                        ),
                      ],
                      if (!isCompact) _ThemeToggle(controller: themeController),
                      _EngineStatusPill(
                        session: session,
                        compact: isCompact,
                        onTap: onOpenConnection,
                      ),
                      if (isCompact)
                        PopupMenuButton<String>(
                          icon: Icon(Icons.more_vert_rounded,
                              size: 20, color: p.textSecondary),
                          onSelected: (v) {
                            if (v == 'csv' || v == 'json') onExport(v);
                            if (v == 'theme_system') {
                              themeController.setMode(ThemeMode.system);
                            }
                            if (v == 'theme_light') {
                              themeController.setMode(ThemeMode.light);
                            }
                            if (v == 'theme_dark') {
                              themeController.setMode(ThemeMode.dark);
                            }
                            if (v == 'conn') onOpenConnection();
                          },
                          itemBuilder: (_) => [
                            if (session.selectedRun != null &&
                                session.sampleCount > 0) ...[
                              const PopupMenuItem(
                                  value: 'csv', child: Text('Export CSV')),
                              const PopupMenuItem(
                                  value: 'json', child: Text('Export JSON')),
                              const PopupMenuDivider(),
                            ],
                            const PopupMenuItem(
                                value: 'theme_system',
                                child: Text('Theme: System')),
                            const PopupMenuItem(
                                value: 'theme_light',
                                child: Text('Theme: Light')),
                            const PopupMenuItem(
                                value: 'theme_dark',
                                child: Text('Theme: Dark')),
                            const PopupMenuDivider(),
                            const PopupMenuItem(
                                value: 'conn',
                                child: Text('Engine & Server Settings')),
                          ],
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HeaderActionButton extends StatelessWidget {
  const _HeaderActionButton({
    required this.icon,
    required this.iconColor,
    required this.tooltip,
    required this.onTap,
    this.label,
    this.enabled = true,
  });

  final IconData icon;
  final Color iconColor;
  final String? label;
  final String tooltip;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    return Tooltip(
      message: tooltip,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.42,
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: label == null ? 8 : 10,
              vertical: 7,
            ),
            decoration: BoxDecoration(
              color: p.elevatedBg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: p.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: iconColor),
                if (label != null) ...[
                  const SizedBox(width: 5),
                  Text(
                    label!,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: p.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ThemeToggle extends StatelessWidget {
  const _ThemeToggle({required this.controller});
  final ThemeController controller;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    final options = [
      (ThemeMode.system, Icons.desktop_windows_rounded, 'System'),
      (ThemeMode.light, Icons.light_mode_rounded, 'Light'),
      (ThemeMode.dark, Icons.dark_mode_rounded, 'Dark'),
    ];
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: p.insetBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: p.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (mode, icon, label) in options)
            Tooltip(
              message: 'Theme: $label',
              child: InkWell(
                onTap: () => controller.setMode(mode),
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
                  decoration: BoxDecoration(
                    color: controller.mode == mode
                        ? (p.isDark ? const Color(0xFF1E293B) : Colors.white)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Icon(
                    icon,
                    size: 14,
                    color: controller.mode == mode ? p.textPrimary : p.textMuted,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _EngineStatusPill extends StatelessWidget {
  const _EngineStatusPill({
    required this.session,
    required this.compact,
    required this.onTap,
  });

  final PacketSteadySession session;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    final online = session.backendOnline && session.health != null;
    final isEmbedded = session.transport?.mode == BackendMode.embeddedFfi;
    final probeText = session.health?.probeMode == ProbeMode.nativeIcmp
        ? 'Native ICMP'
        : 'System Ping';

    return Tooltip(
      message: online
          ? '${isEmbedded ? "Embedded Rust Core" : "Remote API"} (${session.transport?.endpointDescription}) — Tap to configure'
          : 'Backend offline — Tap to configure connection',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: online ? p.insetBg : p.rose.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: online ? p.border : p.rose.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: online ? p.emerald : p.rose,
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                isEmbedded ? Icons.memory_rounded : Icons.cloud_outlined,
                size: 14,
                color: online ? p.cyan : p.rose,
              ),
              if (!compact) ...[
                const SizedBox(width: 5),
                Text(
                  online
                      ? '${isEmbedded ? "Core" : "HTTP"} · $probeText'
                      : 'Offline',
                  style: psMono(
                    size: 11,
                    color: online ? p.textSecondary : p.rose,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
