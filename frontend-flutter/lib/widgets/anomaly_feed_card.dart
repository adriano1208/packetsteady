import 'package:material_ui/material_ui.dart';

import '../models/models.dart';
import '../state/session_controller.dart';
import '../theme/ps_theme.dart';
import '../utils/format.dart';
import 'ps_brand_icon.dart';

class AnomalyFeedCard extends StatelessWidget {
  const AnomalyFeedCard({super.key, required this.session});
  final PacketSteadySession session;

  (String, Color) _kindMeta(AnomalyKind kind, PsPalette p) {
    return switch (kind) {
      AnomalyKind.clientWifiSpike => ('Client Wi-Fi', p.orange),
      AnomalyKind.meshBackhaulSpike => ('Mesh Backhaul', p.fuchsia),
      AnomalyKind.meshWifiSpike => ('Mesh / Wi-Fi', p.amber),
      AnomalyKind.ispWanSpike => ('ISP / WAN', p.sky),
      AnomalyKind.wifiRoam => ('Node Roam', p.violet),
      AnomalyKind.bandSwitch => ('Band Switch', p.violet),
      AnomalyKind.weakSignal => ('Weak Signal', p.orange),
      AnomalyKind.dropBurst => ('Drop Burst', p.rose),
      AnomalyKind.packetDrop => ('Drop', p.rose),
      AnomalyKind.latencySpike => ('Spike', p.amber),
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    final analysis = session.analysis;
    final anomalies = analysis?.anomalies ?? const <AnomalyEvent>[];
    final periodicity = analysis?.periodicity;

    return PsCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.bolt_rounded, size: 16, color: p.amber),
                        const SizedBox(width: 6),
                        Text(
                          'Anomaly & Mesh Event Log',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: p.textPrimary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Auto-detected spikes, Mesh vs. ISP attribution, drops & roaming',
                      style: TextStyle(fontSize: 11.5, color: p.textMuted),
                    ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (analysis != null && analysis.uniqueBssids.isNotEmpty) ...[
                    PsInset(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 3),
                      borderRadius: 6,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.wifi_tethering_rounded,
                              size: 12, color: p.violet),
                          const SizedBox(width: 4),
                          Text(
                            '${analysis.uniqueBssids.length} AP${analysis.uniqueBssids.length == 1 ? '' : 's'}',
                            style: psMono(size: 10.5, color: p.violet),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Text(
                    '${anomalies.length} event${anomalies.length == 1 ? '' : 's'}',
                    style: psMono(size: 11, color: p.textMuted),
                  ),
                ],
              ),
            ],
          ),

          if (periodicity != null && periodicity.detected) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: p.amber.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: p.amber.withValues(alpha: 0.4)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.repeat_rounded, size: 16, color: p.amber),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Rhythmic Spike Pattern (~${periodicity.estimatedIntervalSecs?.toStringAsFixed(0) ?? '?'}s cycle)',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: p.amber,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          periodicity.message,
                          style: TextStyle(
                            fontSize: 11,
                            color: p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 12),

          SizedBox(
            height: 256,
            child: anomalies.isEmpty
                ? PsInset(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.check_circle_outline_rounded,
                              size: 22, color: p.emerald),
                          const SizedBox(height: 6),
                          Text(
                            'No stability anomalies detected',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: p.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 300),
                            child: Text(
                              'Spikes (≥ 3× median), packet drops, weak signals, and mesh node roams appear here live.',
                              textAlign: TextAlign.center,
                              style:
                                  TextStyle(fontSize: 11, color: p.textMuted),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    itemCount: anomalies.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (context, index) {
                      final evt = anomalies[index];
                      final (badgeLabel, badgeColor) = _kindMeta(evt.kind, p);
                      final border = switch (evt.severity) {
                        AnomalySeverity.critical =>
                          p.rose.withValues(alpha: 0.45),
                        AnomalySeverity.warning =>
                          p.amber.withValues(alpha: 0.35),
                        AnomalySeverity.info => p.border,
                      };
                      return PsInset(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 11, vertical: 8),
                        borderColor: border,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: badgeColor.withValues(
                                              alpha: 0.15),
                                          borderRadius:
                                              BorderRadius.circular(5),
                                          border: Border.all(
                                              color: badgeColor.withValues(
                                                  alpha: 0.35)),
                                        ),
                                        child: Text(
                                          badgeLabel,
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w600,
                                            color: badgeColor,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        evt.title,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                          color: p.textPrimary,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    evt.detail,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: p.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  formatClock(evt.timestampMs),
                                  style: psMono(size: 10, color: p.textMuted),
                                ),
                                Text(
                                  'seq #${evt.seq}',
                                  style: psMono(size: 10, color: p.textMuted),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
