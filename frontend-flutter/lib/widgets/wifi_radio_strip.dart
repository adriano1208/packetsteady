import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../state/session_controller.dart';
import '../theme/ps_theme.dart';
import 'ps_brand_icon.dart';

class WifiRadioStrip extends StatefulWidget {
  const WifiRadioStrip({super.key, required this.session});
  final PacketSteadySession session;

  @override
  State<WifiRadioStrip> createState() => _WifiRadioStripState();
}

class _WifiRadioStripState extends State<WifiRadioStrip> {
  bool _editingAlias = false;
  bool _savingAlias = false;
  final _aliasCtrl = TextEditingController();

  @override
  void dispose() {
    _aliasCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveAlias() async {
    final bssid = widget.session.wifi?.bssid;
    if (bssid == null) return;
    setState(() => _savingAlias = true);
    try {
      final trimmed = _aliasCtrl.text.trim();
      if (trimmed.isNotEmpty) {
        await widget.session.saveAlias(bssid, trimmed);
      } else {
        await widget.session.removeAlias(bssid);
      }
      if (mounted) setState(() => _editingAlias = false);
    } finally {
      if (mounted) setState(() => _savingAlias = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    final session = widget.session;
    final wifi = session.wifi;

    // On Android, if permission is not yet granted and we don't have Wi-Fi telemetry yet,
    // offer a 1-tap button to grant Location / Nearby Wi-Fi permission.
    if ((wifi == null || !wifi.connected) &&
        Platform.isAndroid &&
        !session.androidWifiPermissionGranted) {
      return PsCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              children: [
                Icon(Icons.wifi_find_rounded, size: 16, color: p.amber),
                const SizedBox(width: 6),
                Text(
                  'Enable Wi-Fi Mesh Telemetry',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Android requires Location / Nearby Wi-Fi access to read SSID, BSSID roams, and signal dBm.',
              style: TextStyle(fontSize: 11, color: p.textMuted),
            ),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              onPressed: session.requestNativeWifiPermission,
              icon: const Icon(Icons.verified_user_outlined, size: 14),
              label:
                  const Text('Grant Access', style: TextStyle(fontSize: 11.5)),
            ),
          ],
        ),
      );
    }

    if (wifi == null || !wifi.connected) return const SizedBox.shrink();

    final currentAlias = wifi.bssid != null
        ? (session.aliasMap[wifi.bssid!.toUpperCase()] ?? wifi.nodeAlias)
        : null;

    final dbm = wifi.signalDbm;
    final double sigPct;
    final String sigLabel;
    final Color sigColor;
    final bool warn;
    if (dbm == null) {
      sigPct = 0;
      sigLabel = '—';
      sigColor = p.textMuted;
      warn = false;
    } else {
      sigPct = ((dbm + 90) / 60.0).clamp(0.08, 1.0);
      if (dbm >= -55) {
        sigLabel = 'Excellent';
        sigColor = p.emerald;
        warn = false;
      } else if (dbm >= -67) {
        sigLabel = 'Good';
        sigColor = p.cyan;
        warn = false;
      } else if (dbm >= -74) {
        sigLabel = 'Fair';
        sigColor = p.amber;
        warn = false;
      } else {
        sigLabel = 'Weak / Sticky';
        sigColor = p.rose;
        warn = true;
      }
    }

    final roamCount = session.analysis?.roamCount ?? 0;

    return PsCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header: SSID + Band/Channel + Roams/Interface
          Row(
            children: [
              Icon(Icons.wifi_rounded, size: 15, color: p.cyan),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  wifi.ssid ?? wifi.interfaceName,
                  overflow: TextOverflow.ellipsis,
                  style: psMono(
                      size: 12, weight: FontWeight.w700, color: p.textPrimary),
                ),
              ),
              if (wifi.band != null) ...[
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: p.cyan.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: p.cyan.withValues(alpha: 0.3)),
                  ),
                  child: Text(
                    '${wifi.band}${wifi.channel != null ? ' · Ch ${wifi.channel}' : ''}',
                    style: psMono(size: 10, color: p.cyan),
                  ),
                ),
              ],
              const SizedBox(width: 6),
              if (roamCount > 0)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: p.violet.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: p.violet.withValues(alpha: 0.35)),
                  ),
                  child: Text(
                    '$roamCount roam${roamCount == 1 ? '' : 's'}',
                    style: psMono(size: 10, color: p.violet),
                  ),
                )
              else
                Text(
                  wifi.interfaceName,
                  style: psMono(size: 10, color: p.textMuted),
                ),
            ],
          ),

          const SizedBox(height: 10),

          // Mesh node alias inset
          PsInset(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: _editingAlias
                ? Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 30,
                          child: TextField(
                            controller: _aliasCtrl,
                            autofocus: true,
                            style: TextStyle(fontSize: 12, color: p.textPrimary),
                            decoration: const InputDecoration(
                              hintText: 'e.g. Guest bedroom',
                              contentPadding: EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4),
                            ),
                            onSubmitted: (_) => _saveAlias(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        onPressed: _savingAlias ? null : _saveAlias,
                        icon: Icon(Icons.check_rounded, size: 16, color: p.cyan),
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Save node name',
                      ),
                      IconButton(
                        onPressed: () => setState(() => _editingAlias = false),
                        icon:
                            Icon(Icons.close_rounded, size: 16, color: p.textMuted),
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Cancel',
                      ),
                    ],
                  )
                : Row(
                    children: [
                      Icon(Icons.cell_tower_rounded, size: 15, color: p.violet),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              currentAlias ?? 'Unnamed Mesh Node',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: p.textPrimary,
                              ),
                            ),
                            if (wifi.bssid != null)
                              Text(
                                wifi.bssid!,
                                overflow: TextOverflow.ellipsis,
                                style: psMono(size: 10, color: p.textMuted),
                              ),
                          ],
                        ),
                      ),
                      if (wifi.bssid != null)
                        InkWell(
                          onTap: () {
                            _aliasCtrl.text = currentAlias ?? '';
                            setState(() => _editingAlias = true);
                          },
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: p.elevatedBg,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: p.border),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.edit_rounded,
                                    size: 11, color: p.textSecondary),
                                const SizedBox(width: 4),
                                Text(
                                  currentAlias != null ? 'Rename' : 'Name',
                                  style: TextStyle(
                                      fontSize: 10.5, color: p.textSecondary),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
          ),

          const SizedBox(height: 10),

          // Signal strength & link bitrate
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.signal_cellular_alt_rounded,
                      size: 13, color: sigColor),
                  const SizedBox(width: 4),
                  Text(
                    dbm != null ? '$dbm dBm' : '—',
                    style: psMono(
                        size: 11, weight: FontWeight.w700, color: sigColor),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '($sigLabel)',
                    style: psMono(size: 10.5, color: p.textMuted),
                  ),
                  if (warn) ...[
                    const SizedBox(width: 4),
                    Icon(Icons.warning_amber_rounded, size: 13, color: p.rose),
                  ],
                ],
              ),
              Text(
                '${wifi.rxBitrateMbps?.toStringAsFixed(0) ?? '—'}/${wifi.txBitrateMbps?.toStringAsFixed(0) ?? '—'} Mbps',
                style: psMono(size: 11, color: p.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: sigPct,
              minHeight: 4,
              backgroundColor: p.insetBg,
              valueColor: AlwaysStoppedAnimation(sigColor),
            ),
          ),
        ],
      ),
    );
  }
}
