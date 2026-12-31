import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../state/session_controller.dart';
import '../theme/ps_theme.dart';
import '../transport/transport.dart';
import 'ps_brand_icon.dart';

Future<void> showConnectionSettingsModal(
  BuildContext context,
  PacketSteadySession session,
) {
  return showDialog<void>(
    context: context,
    builder: (_) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(16),
      child: _ConnectionSettingsBody(session: session),
    ),
  );
}

class _ConnectionSettingsBody extends StatefulWidget {
  const _ConnectionSettingsBody({required this.session});
  final PacketSteadySession session;

  @override
  State<_ConnectionSettingsBody> createState() =>
      _ConnectionSettingsBodyState();
}

class _ConnectionSettingsBodyState extends State<_ConnectionSettingsBody> {
  late BackendMode _mode;
  late TextEditingController _urlCtrl;

  @override
  void initState() {
    super.initState();
    _mode = widget.session.preferredMode;
    _urlCtrl = TextEditingController(text: widget.session.remoteServerUrl);
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    await widget.session.connectBackend(
      mode: _mode,
      remoteUrl: _urlCtrl.text,
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    final session = widget.session;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 500),
      child: PsCard(
        padding: EdgeInsets.zero,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 10, 14),
              child: Row(
                children: [
                  Icon(Icons.hub_outlined, size: 19, color: p.cyan),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Engine & Backend Connection',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: p.textPrimary,
                          ),
                        ),
                        Text(
                          'Switch between in-process Rust FFI core or remote HTTP/SSE API',
                          style: TextStyle(fontSize: 11, color: p.textMuted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded, color: p.textMuted),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: p.border),
            Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Embedded option
                  _ModeOption(
                    selected: _mode == BackendMode.embeddedFfi,
                    icon: Icons.memory_rounded,
                    title: 'Embedded Rust Core (Native FFI)',
                    subtitle:
                        'Runs packetsteady-core directly in-process with bundled WAL SQLite & zero open ports. Probes originate from this device.',
                    onTap: () =>
                        setState(() => _mode = BackendMode.embeddedFfi),
                  ),
                  const SizedBox(height: 10),
                  // Remote HTTP/SSE option
                  _ModeOption(
                    selected: _mode == BackendMode.remoteHttp,
                    icon: Icons.cloud_outlined,
                    title: 'Remote / Local HTTP + SSE Server',
                    subtitle:
                        'Connects to backend-rust or backend-csharp on :3001 (great for LAN monitoring or fast UI testing without FFI builds).',
                    onTap: () => setState(() => _mode = BackendMode.remoteHttp),
                  ),

                  const SizedBox(height: 12),
                  Text(
                    'HTTP/SSE Server URL',
                    style: TextStyle(fontSize: 11.5, color: p.textMuted),
                  ),
                  const SizedBox(height: 5),
                  TextField(
                    controller: _urlCtrl,
                    style: psMono(size: 12, color: p.textPrimary),
                    decoration: const InputDecoration(
                      hintText: 'http://127.0.0.1:3001 or http://192.168.1.50:3001',
                    ),
                  ),

                  const SizedBox(height: 14),
                  PsInset(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Active Transport: ${session.transport?.mode.label ?? 'None'}',
                          style: psMono(
                            size: 11,
                            weight: FontWeight.w600,
                            color: p.cyan,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          session.transport?.endpointDescription ?? 'Disconnected',
                          style: psMono(size: 10.5, color: p.textMuted),
                        ),
                        if (session.health != null) ...[
                          const SizedBox(height: 3),
                          Text(
                            'Probe Mode: ${session.health!.probeMode.wire} · Gateway: ${session.health!.defaultGateway ?? 'auto'}',
                            style: psMono(size: 10.5, color: p.textSecondary),
                          ),
                        ],
                      ],
                    ),
                  ),

                  if (Platform.isAndroid) ...[
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Android Wi-Fi Telemetry Permission',
                          style:
                              TextStyle(fontSize: 11.5, color: p.textSecondary),
                        ),
                        TextButton(
                          onPressed: session.requestNativeWifiPermission,
                          child: Text(
                            session.androidWifiPermissionGranted
                                ? 'Granted'
                                : 'Request Access',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: session.androidWifiPermissionGranted
                                  ? p.emerald
                                  : p.amber,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],

                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: p.textSecondary,
                          side: BorderSide(color: p.border),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10)),
                        ),
                        child: const Text('Close',
                            style: TextStyle(fontSize: 12)),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: session.isConnecting ? null : _apply,
                        icon: const Icon(Icons.check_rounded, size: 16),
                        label: const Text('Apply & Reconnect',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w600)),
                        style: FilledButton.styleFrom(
                          backgroundColor: p.cyan,
                          foregroundColor: p.isDark
                              ? const Color(0xFF020617)
                              : Colors.white,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeOption extends StatelessWidget {
  const _ModeOption({
    required this.selected,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final bool selected;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected ? p.cyan.withValues(alpha: 0.1) : p.insetBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? p.cyan.withValues(alpha: 0.55) : p.border,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: selected ? p.cyan : p.textMuted),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 11, color: p.textMuted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
