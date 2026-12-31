import 'package:material_ui/material_ui.dart';

import 'state/session_controller.dart';
import 'state/theme_controller.dart';
import 'theme/ps_theme.dart';
import 'widgets/anomaly_feed_card.dart';
import 'widgets/bufferbloat_modal.dart';
import 'widgets/compare_runs_modal.dart';
import 'widgets/confirm_clear_modal.dart';
import 'widgets/connection_settings_modal.dart';
import 'widgets/control_bar.dart';
import 'widgets/header_bar.dart';
import 'widgets/histogram_card.dart';
import 'widgets/history_modal.dart';
import 'widgets/kpi_strip.dart';
import 'widgets/run_history_card.dart';
import 'widgets/stability_chart_card.dart';
import 'widgets/stability_rating_card.dart';
import 'widgets/wifi_radio_strip.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PacketSteadyApp());
}

class PacketSteadyApp extends StatefulWidget {
  const PacketSteadyApp({super.key});

  @override
  State<PacketSteadyApp> createState() => _PacketSteadyAppState();
}

class _PacketSteadyAppState extends State<PacketSteadyApp> {
  final _theme = ThemeController();
  final _session = PacketSteadySession();

  @override
  void initState() {
    super.initState();
    _theme.init();
    _session.init();
  }

  @override
  void dispose() {
    _theme.dispose();
    _session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _theme,
      builder: (context, _) {
        return MaterialApp(
          title: 'PacketSteady',
          debugShowCheckedModeBanner: false,
          themeMode: _theme.mode,
          theme: buildPsTheme(PsPalette.light),
          darkTheme: buildPsTheme(PsPalette.dark),
          home: DashboardScreen(
            session: _session,
            themeController: _theme,
          ),
        );
      },
    );
  }
}

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.session,
    required this.themeController,
  });

  final PacketSteadySession session;
  final ThemeController themeController;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  int _mobileTab = 0;

  Future<void> _export(String format, {String? runId}) async {
    final msg = await widget.session.exportRun(format, runId: runId);
    if (!mounted || msg == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final isMobile = width < 720;
    final isDesktopCockpit = width >= 1120;

    return ListenableBuilder(
      listenable: widget.session,
      builder: (context, _) {
        final session = widget.session;
        final showWifi = session.wifi?.connected == true ||
            !session.androidWifiPermissionGranted;

        return Scaffold(
          backgroundColor: p.pageBg,
          bottomNavigationBar: isMobile
              ? NavigationBar(
                  selectedIndex: _mobileTab,
                  onDestinationSelected: (i) => setState(() => _mobileTab = i),
                  backgroundColor: p.headerBg,
                  indicatorColor: p.cyan.withValues(alpha: 0.16),
                  height: 62,
                  destinations: const [
                    NavigationDestination(
                      icon: Icon(Icons.radar_rounded),
                      label: 'Live',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.insights_rounded),
                      label: 'Diagnostics',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.history_rounded),
                      label: 'History',
                    ),
                  ],
                )
              : null,
          body: Column(
            children: [
              HeaderBar(
                session: session,
                themeController: widget.themeController,
                onOpenBufferbloat: () =>
                    showBufferbloatModal(context, session),
                onOpenCompare: () => showCompareRunsModal(context, session),
                onOpenConnection: () =>
                    showConnectionSettingsModal(context, session),
                onExport: (fmt) => _export(fmt),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.symmetric(
                    horizontal: isMobile ? 12 : 20,
                    vertical: 14,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1600),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (session.fallbackNotice != null) ...[
                            _Banner(
                              icon: Icons.info_outline_rounded,
                              color: p.amber,
                              text: session.fallbackNotice!,
                              onDismiss: session.clearFallbackNotice,
                              actionLabel: 'Settings',
                              onAction: () =>
                                  showConnectionSettingsModal(context, session),
                            ),
                            const SizedBox(height: 10),
                          ],
                          if (session.error != null) ...[
                            _Banner(
                              icon: Icons.error_outline_rounded,
                              color: p.rose,
                              text: session.error!,
                              onDismiss: session.clearError,
                            ),
                            const SizedBox(height: 10),
                          ],
                          if (isMobile)
                            _buildMobileBody(session, showWifi)
                          else if (isDesktopCockpit)
                            _buildDesktopCockpit(session, showWifi)
                          else
                            _buildTabletLayout(session, showWifi),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Wide Desktop Bento Cockpit matching `web-svelte/src/App.svelte` (12-col grid).
  Widget _buildDesktopCockpit(PacketSteadySession session, bool showWifi) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top row: ControlBar (9) + WifiRadioStrip (3)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: showWifi ? 9 : 12,
              child: ControlBar(session: session),
            ),
            if (showWifi) ...[
              const SizedBox(width: 14),
              Expanded(
                flex: 3,
                child: WifiRadioStrip(session: session),
              ),
            ],
          ],
        ),
        const SizedBox(height: 14),

        // Main Bento: Left 9 (KPIs + Timeline + Histogram/Anomalies) | Right 3 (Rating + History)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 9,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  KpiStrip(session: session),
                  const SizedBox(height: 14),
                  StabilityChartCard(session: session),
                  const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: HistogramCard(session: session)),
                      const SizedBox(width: 14),
                      Expanded(child: AnomalyFeedCard(session: session)),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  StabilityRatingCard(session: session),
                  const SizedBox(height: 14),
                  RunHistoryCard(
                    session: session,
                    onBrowseAll: () => showHistoryModal(
                      context,
                      session,
                      onConfirmClear: () =>
                          showConfirmClearModal(context, session),
                      onExportRun: (id) => _export('csv', runId: id),
                    ),
                    onConfirmClear: () =>
                        showConfirmClearModal(context, session),
                    onExportRun: (id) => _export('csv', runId: id),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Medium Tablet / Narrow Desktop layout.
  Widget _buildTabletLayout(PacketSteadySession session, bool showWifi) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ControlBar(session: session),
        if (showWifi) ...[
          const SizedBox(height: 12),
          WifiRadioStrip(session: session),
        ],
        const SizedBox(height: 12),
        KpiStrip(session: session),
        const SizedBox(height: 12),
        StabilityChartCard(session: session),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: StabilityRatingCard(session: session)),
            const SizedBox(width: 12),
            Expanded(
              child: RunHistoryCard(
                session: session,
                onBrowseAll: () => showHistoryModal(
                  context,
                  session,
                  onConfirmClear: () =>
                      showConfirmClearModal(context, session),
                  onExportRun: (id) => _export('csv', runId: id),
                ),
                onConfirmClear: () => showConfirmClearModal(context, session),
                onExportRun: (id) => _export('csv', runId: id),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        HistogramCard(session: session),
        const SizedBox(height: 12),
        AnomalyFeedCard(session: session),
      ],
    );
  }

  /// Native Android / Mobile tabbed layout so phones stay fast and uncluttered.
  Widget _buildMobileBody(PacketSteadySession session, bool showWifi) {
    switch (_mobileTab) {
      case 0:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ControlBar(session: session),
            if (showWifi) ...[
              const SizedBox(height: 12),
              WifiRadioStrip(session: session),
            ],
            const SizedBox(height: 12),
            KpiStrip(session: session),
            const SizedBox(height: 12),
            StabilityChartCard(session: session),
          ],
        );
      case 1:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StabilityRatingCard(session: session),
            const SizedBox(height: 12),
            HistogramCard(session: session),
            const SizedBox(height: 12),
            AnomalyFeedCard(session: session),
          ],
        );
      default:
        return RunHistoryCard(
          session: session,
          onBrowseAll: () => showHistoryModal(
            context,
            session,
            onConfirmClear: () => showConfirmClearModal(context, session),
            onExportRun: (id) => _export('csv', runId: id),
          ),
          onConfirmClear: () => showConfirmClearModal(context, session),
          onExportRun: (id) => _export('csv', runId: id),
        );
    }
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.icon,
    required this.color,
    required this.text,
    required this.onDismiss,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final Color color;
  final String text;
  final VoidCallback onDismiss;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 17, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 12, color: color),
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(
              onPressed: onAction,
              child: Text(actionLabel!, style: TextStyle(fontSize: 12, color: color)),
            ),
          TextButton(
            onPressed: onDismiss,
            child: Text('Dismiss', style: TextStyle(fontSize: 12, color: color)),
          ),
        ],
      ),
    );
  }
}
