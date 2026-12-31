import 'package:material_ui/material_ui.dart';

import '../charts/stability_timeline_chart.dart';
import '../state/session_controller.dart';
import '../theme/ps_theme.dart';
import 'ps_brand_icon.dart';

class StabilityChartCard extends StatelessWidget {
  const StabilityChartCard({super.key, required this.session});
  final PacketSteadySession session;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    final run = session.selectedRun;
    final hasGw = session.hasGatewaySamples;
    final hasNode = session.hasMeshNodeSamples;
    final hasSig = session.hasWifiSignalSamples;
    final gwSummary = session.analysis?.gateway;
    final attribution = session.analysis?.attribution;

    final faultSegments = <(String, int, int, Color)>[];
    if (attribution != null && attribution.totalSpikes > 0) {
      final total = attribution.totalSpikes;
      final raw = [
        ('Client Wi-Fi', attribution.clientWifiSpikes, p.orange),
        ('Mesh Backhaul', attribution.meshBackhaulSpikes, p.fuchsia),
        ('Local Wi-Fi/Mesh', attribution.localMeshSpikes, p.amber),
        ('ISP / WAN', attribution.ispWanSpikes, p.sky),
        ('Unattributed', attribution.unattributedSpikes, p.textMuted),
      ];
      for (final (label, count, color) in raw) {
        if (count > 0) {
          faultSegments.add((label, count, ((count / total) * 100).round(), color));
        }
      }
    }

    return PsCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header + Series toggles
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'Live Latency & Stability Timeline',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: p.textPrimary,
                        ),
                      ),
                      if (session.isRunning)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: p.cyan.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(
                                color: p.cyan.withValues(alpha: 0.35)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                    shape: BoxShape.circle, color: p.cyan),
                              ),
                              const SizedBox(width: 5),
                              Text('STREAMING',
                                  style: psMono(size: 9.5, color: p.cyan)),
                            ],
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  if (run != null)
                    RichText(
                      text: TextSpan(
                        style: TextStyle(fontSize: 11.5, color: p.textMuted),
                        children: [
                          TextSpan(
                            text: run.config.targetHost,
                            style: psMono(size: 11.5, color: p.textPrimary),
                          ),
                          if (run.config.gatewayHost != null)
                            TextSpan(
                              text: ' vs Router (${run.config.gatewayHost})',
                              style: TextStyle(color: p.emerald),
                            ),
                          TextSpan(text: ' · ${session.sampleCount} samples'),
                        ],
                      ),
                    )
                  else
                    Text(
                      'Start a stability test above to stream real-time latency telemetry',
                      style: TextStyle(fontSize: 11.5, color: p.textMuted),
                    ),
                ],
              ),
              Wrap(
                spacing: 5,
                runSpacing: 5,
                children: [
                  _SeriesToggle(
                    icon: Icons.layers_outlined,
                    label: 'Normal Range',
                    active: session.showStabilityBand,
                    color: p.cyan,
                    onTap: session.toggleStabilityBand,
                  ),
                  if (hasNode)
                    _SeriesToggle(
                      icon: Icons.cell_tower_rounded,
                      label: 'Mesh Node',
                      active: session.showMeshNodeSeries,
                      color: p.fuchsia,
                      onTap: session.toggleMeshNodeSeries,
                    ),
                  if (hasGw) ...[
                    _SeriesToggle(
                      icon: Icons.router_rounded,
                      label: 'Router RTT',
                      active: session.showGatewaySeries,
                      color: p.emerald,
                      onTap: session.toggleGatewaySeries,
                    ),
                    _SeriesToggle(
                      icon: Icons.call_split_rounded,
                      label: 'Pure WAN',
                      active: session.showPureWanSeries,
                      color: p.indigo,
                      onTap: session.togglePureWanSeries,
                    ),
                  ],
                  if (hasSig) ...[
                    _SeriesToggle(
                      icon: Icons.signal_cellular_alt_rounded,
                      label: 'Signal dBm',
                      active: session.showWifiSignal,
                      color: p.violet,
                      onTap: session.toggleWifiSignal,
                    ),
                    _SeriesToggle(
                      icon: Icons.swap_horiz_rounded,
                      label: 'Roams',
                      active: session.showRoamMarkers,
                      color: p.violet,
                      onTap: session.toggleRoamMarkers,
                    ),
                  ],
                  _SeriesToggle(
                    icon: Icons.warning_amber_rounded,
                    label: 'Drops',
                    active: session.showDropMarkers,
                    color: p.rose,
                    onTap: session.toggleDropMarkers,
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 10),

          // Explicit inline legend
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              _LegendItem(
                color: p.cyan,
                label: 'Primary (${run?.config.targetHost ?? 'Target'})',
              ),
              if (session.showStabilityBand)
                _LegendItem(color: p.amber, label: 'Avg & Spread', dashed: true),
              if (hasNode && session.showMeshNodeSeries)
                _LegendItem(
                  color: p.fuchsia,
                  label: 'Mesh Node (${run?.config.meshNodeHost ?? 'Node'})',
                ),
              if (hasGw && session.showGatewaySeries)
                _LegendItem(
                  color: p.emerald,
                  label: 'Router (${run?.config.gatewayHost ?? 'Gateway'})',
                ),
              if (hasGw && session.showPureWanSeries)
                _LegendItem(color: p.indigo, label: 'Pure WAN', dashed: true),
              if (hasSig && session.showWifiSignal)
                _LegendItem(color: p.violet, label: 'Signal dBm', dashed: true),
              if (session.showDropMarkers)
                _LegendItem(color: p.rose, label: 'Drops', diamond: true),
            ],
          ),

          // 1-Glance Fault Attribution & Hop Isolation Bar
          if (attribution != null &&
              (gwSummary != null || attribution.totalSpikes > 0)) ...[
            const SizedBox(height: 10),
            PsInset(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _CulpritPill(culprit: attribution.primaryCulprit),
                          Text(
                            attribution.verdict,
                            style:
                                TextStyle(fontSize: 11.5, color: p.textSecondary),
                          ),
                        ],
                      ),
                      if (gwSummary != null)
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (gwSummary.meshNodeMeanRttMs != null) ...[
                              _HopMetric(
                                label: 'Node',
                                val:
                                    '${gwSummary.meshNodeMeanRttMs!.toStringAsFixed(1)}ms',
                                color: p.fuchsia,
                              ),
                              Text('→',
                                  style:
                                      psMono(size: 10.5, color: p.textMuted)),
                              _HopMetric(
                                label: 'Backhaul',
                                val:
                                    '+${(gwSummary.backhaulDeltaMeanMs ?? 0).toStringAsFixed(1)}ms',
                                color: p.amber,
                              ),
                              Text('→',
                                  style:
                                      psMono(size: 10.5, color: p.textMuted)),
                            ],
                            _HopMetric(
                              label: 'Router',
                              val: gwSummary.meanRttMs != null
                                  ? '${gwSummary.meanRttMs!.toStringAsFixed(1)}ms'
                                  : '—',
                              color: p.emerald,
                            ),
                            Text('→',
                                style: psMono(size: 10.5, color: p.textMuted)),
                            _HopMetric(
                              label: 'WAN',
                              val: gwSummary.pureWanMeanMs != null
                                  ? '+${gwSummary.pureWanMeanMs!.toStringAsFixed(1)}ms'
                                  : '—',
                              color: p.indigo,
                            ),
                          ],
                        ),
                    ],
                  ),
                  if (faultSegments.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: SizedBox(
                        height: 6,
                        child: Row(
                          children: [
                            for (final (_, count, _, color) in faultSegments)
                              Expanded(
                                flex: count,
                                child: Container(color: color),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        for (final (label, count, pct, color) in faultSegments)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                    shape: BoxShape.circle, color: color),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                '$label: $pct% ($count)',
                                style: psMono(size: 10.5, color: color),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],

          const SizedBox(height: 12),

          // Main interactive timeline chart
          SizedBox(
            height: 340,
            child: Stack(
              children: [
                StabilityTimelineChart(
                  samples: session.samples,
                  aliasMap: session.aliasMap,
                  showBand: session.showStabilityBand,
                  showDrops: session.showDropMarkers,
                  showGateway: session.showGatewaySeries && hasGw,
                  showMeshNode: session.showMeshNodeSeries && hasNode,
                  showPureWan: session.showPureWanSeries && hasGw,
                  showWifiSignal: session.showWifiSignal && hasSig,
                  showRoams: session.showRoamMarkers,
                ),
                if (session.sampleCount == 0)
                  Center(
                    child: IgnorePointer(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PsInset(
                              padding: const EdgeInsets.all(12),
                              borderRadius: 14,
                              child: Icon(Icons.layers_outlined,
                                  size: 24, color: p.cyan),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              session.isRunning
                                  ? 'Waiting for first probe reply…'
                                  : 'Ready to audit mesh & network stability',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                                color: p.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 400),
                              child: Text(
                                'Enable Multi-Hop to ping your router, mesh node, and internet side-by-side to isolate local Wi-Fi jitter from ISP spikes.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    fontSize: 11.5, color: p.textMuted),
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
        ],
      ),
    );
  }
}

class _SeriesToggle extends StatelessWidget {
  const _SeriesToggle({
    required this.icon,
    required this.label,
    required this.active,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: active ? color.withValues(alpha: 0.14) : p.insetBg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: active ? color.withValues(alpha: 0.45) : p.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: active ? color : p.textMuted),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: active ? color : p.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({
    required this.color,
    required this.label,
    this.dashed = false,
    this.diamond = false,
  });

  final Color color;
  final String label;
  final bool dashed;
  final bool diamond;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (diamond)
          Transform.rotate(
            angle: 0.785,
            child: Container(width: 7, height: 7, color: color),
          )
        else
          Container(
            width: 12,
            height: 2,
            decoration: BoxDecoration(
              color: dashed ? null : color,
              border: dashed
                  ? Border(top: BorderSide(color: color, width: 2))
                  : null,
            ),
          ),
        const SizedBox(width: 5),
        Text(label, style: psMono(size: 10.5, color: color)),
      ],
    );
  }
}

class _CulpritPill extends StatelessWidget {
  const _CulpritPill({required this.culprit});
  final String culprit;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    final Color color;
    if (culprit == 'Healthy') {
      color = p.emerald;
    } else if (culprit == 'ISP / WAN') {
      color = p.sky;
    } else if (culprit == 'Mesh Backhaul') {
      color = p.fuchsia;
    } else {
      color = p.amber;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        culprit.toUpperCase(),
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
          color: color,
        ),
      ),
    );
  }
}

class _HopMetric extends StatelessWidget {
  const _HopMetric({
    required this.label,
    required this.val,
    required this.color,
  });

  final String label;
  final String val;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    return RichText(
      text: TextSpan(
        style: psMono(size: 10.5, color: p.textMuted),
        children: [
          TextSpan(text: '$label '),
          TextSpan(
            text: val,
            style: psMono(size: 10.5, weight: FontWeight.w700, color: color),
          ),
        ],
      ),
    );
  }
}
