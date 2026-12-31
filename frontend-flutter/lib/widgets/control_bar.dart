import 'package:material_ui/material_ui.dart';

import '../models/models.dart';
import '../state/session_controller.dart';
import '../theme/ps_theme.dart';
import '../utils/format.dart';
import 'ps_brand_icon.dart';

class ControlBar extends StatefulWidget {
  const ControlBar({super.key, required this.session});
  final PacketSteadySession session;

  @override
  State<ControlBar> createState() => _ControlBarState();
}

class _ControlBarState extends State<ControlBar> {
  final _targetCtrl = TextEditingController(text: '1.1.1.1');
  final _gatewayCtrl = TextEditingController();
  final _meshNodeCtrl = TextEditingController();
  final _customDurCtrl = TextEditingController(text: '120');
  final _tcpPortCtrl = TextEditingController(text: '443');
  final _timeoutCtrl = TextEditingController(text: '1500');
  final _packetSizeCtrl = TextEditingController(text: '32');

  ProbeProtocol _protocol = ProbeProtocol.icmp;
  bool _enableMultiHop = true;
  int? _durationPreset = 60;
  bool _useCustomDuration = false;
  int _intervalMs = 1000;
  bool _showAdvanced = false;
  bool _seededMeshNode = false;

  static const _durations = <(String, int?)>[
    ('30s', 30),
    ('1m', 60),
    ('5m', 300),
    ('15m', 900),
    ('1h', 3600),
    ('Continuous', null),
  ];

  static const _intervals = [250, 500, 1000, 2000];

  @override
  void dispose() {
    _targetCtrl.dispose();
    _gatewayCtrl.dispose();
    _meshNodeCtrl.dispose();
    _customDurCtrl.dispose();
    _tcpPortCtrl.dispose();
    _timeoutCtrl.dispose();
    _packetSizeCtrl.dispose();
    super.dispose();
  }

  void _syncDefaultsFromSession() {
    final gw = widget.session.health?.defaultGateway;
    if (gw != null && gw.isNotEmpty && _gatewayCtrl.text.isEmpty) {
      _gatewayCtrl.text = gw;
    }
    if (!_seededMeshNode && widget.session.savedMeshNodeHost.isNotEmpty) {
      _seededMeshNode = true;
      _meshNodeCtrl.text = widget.session.savedMeshNodeHost;
    }
  }

  int? _resolveDuration() {
    if (_useCustomDuration) {
      final parsed = int.tryParse(_customDurCtrl.text.trim()) ?? 60;
      return parsed.clamp(5, 86400 * 7);
    }
    return _durationPreset;
  }

  Future<void> _submit() async {
    final session = widget.session;
    if (session.isRunning) {
      await session.stopTest();
      return;
    }

    final cleanTarget = _targetCtrl.text.trim();
    if (cleanTarget.isEmpty) return;

    final rawGw = _gatewayCtrl.text.trim();
    final rawNode = _meshNodeCtrl.text.trim();
    await session.saveMeshNodeHost(rawNode);

    final cleanGateway =
        _enableMultiHop && rawGw.isNotEmpty && rawGw != cleanTarget
            ? rawGw
            : null;
    final cleanMeshNode = _enableMultiHop &&
            rawNode.isNotEmpty &&
            rawNode != cleanTarget &&
            rawNode != cleanGateway
        ? rawNode
        : null;

    final tcpPort = (int.tryParse(_tcpPortCtrl.text.trim()) ?? 443).clamp(1, 65535);
    final timeoutMs =
        (int.tryParse(_timeoutCtrl.text.trim()) ?? 1500).clamp(100, 30000);
    final packetSize =
        (int.tryParse(_packetSizeCtrl.text.trim()) ?? 32).clamp(8, 1472);

    await session.startTest(
      TestConfig(
        targetHost: cleanTarget,
        durationSecs: _resolveDuration(),
        intervalMs: _intervalMs,
        timeoutMs: timeoutMs,
        packetSizeBytes: packetSize,
        protocol: _protocol,
        tcpPort: _protocol == ProbeProtocol.tcp ? tcpPort : null,
        gatewayHost: cleanGateway,
        meshNodeHost: cleanMeshNode,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    _syncDefaultsFromSession();
    final p = PsPalette.of(context);
    final session = widget.session;
    final disabled = session.isRunning;
    final gw = session.health?.defaultGateway;

    final presets = <(String, String, bool)>[
      if (gw != null && gw.isNotEmpty) ('Router ($gw)', gw, true),
      ('1.1.1.1', '1.1.1.1', false),
      ('8.8.8.8', '8.8.8.8', false),
      ('9.9.9.9', '9.9.9.9', false),
    ];

    return PsCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top row: Target, Duration, Tune + Run/Stop
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 820;
              final targetField = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.public_rounded, size: 13, color: p.cyan),
                      const SizedBox(width: 5),
                      Text(
                        'Target Host / IP',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: p.textMuted),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  SizedBox(
                    height: 36,
                    child: TextField(
                      controller: _targetCtrl,
                      enabled: !disabled,
                      textAlignVertical: TextAlignVertical.center,
                      style: psMono(size: 12.5, color: p.textPrimary),
                      decoration: const InputDecoration(
                        hintText: '1.1.1.1 or router IP or domain',
                        isCollapsed: true,
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                      ),
                      onSubmitted: (_) => _submit(),
                    ),
                  ),
                ],
              );

              final durationPicker = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.timer_outlined, size: 13, color: p.amber),
                      const SizedBox(width: 5),
                      Text(
                        'Run Time',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: p.textMuted),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 5,
                    runSpacing: 5,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final (label, val) in _durations)
                        _ChipButton(
                          label: label,
                          selected: !_useCustomDuration && _durationPreset == val,
                          disabled: disabled,
                          accent: p.cyan,
                          onTap: () => setState(() {
                            _useCustomDuration = false;
                            _durationPreset = val;
                          }),
                        ),
                      _ChipButton(
                        label: 'Custom',
                        selected: _useCustomDuration,
                        disabled: disabled,
                        accent: p.cyan,
                        onTap: () => setState(() => _useCustomDuration = true),
                      ),
                      if (_useCustomDuration)
                        SizedBox(
                          width: 68,
                          height: 34,
                          child: TextField(
                            controller: _customDurCtrl,
                            enabled: !disabled,
                            keyboardType: TextInputType.number,
                            style: psMono(size: 12, color: p.textPrimary),
                            decoration: const InputDecoration(
                              suffixText: 's',
                              contentPadding: EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 6),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              );

              final actions = Row(
                mainAxisSize: wide ? MainAxisSize.min : MainAxisSize.max,
                children: [
                  OutlinedButton.icon(
                    onPressed: () =>
                        setState(() => _showAdvanced = !_showAdvanced),
                    icon: const Icon(Icons.tune_rounded, size: 15),
                    label: const Text('Tune', style: TextStyle(fontSize: 12)),
                    style: OutlinedButton.styleFrom(
                      foregroundColor:
                          _showAdvanced ? p.textPrimary : p.textSecondary,
                      backgroundColor:
                          _showAdvanced ? p.elevatedBg : p.insetBg,
                      side: BorderSide(
                          color: _showAdvanced ? p.borderStrong : p.border),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 11, vertical: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: wide ? 0 : 1,
                    child: FilledButton.icon(
                      onPressed: (session.isStarting ||
                              session.isStopping ||
                              (!session.isRunning && !session.backendOnline))
                          ? null
                          : _submit,
                      icon: Icon(
                        session.isRunning
                            ? Icons.stop_rounded
                            : Icons.play_arrow_rounded,
                        size: 17,
                      ),
                      label: Text(
                        session.isRunning
                            ? (session.isStopping ? 'Stopping…' : 'Stop Test')
                            : (session.isStarting ? 'Starting…' : 'Run Test'),
                        style: const TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: session.isRunning ? p.rose : p.cyan,
                        foregroundColor:
                            p.isDark ? const Color(0xFF020617) : Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 11),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                ],
              );

              if (wide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(flex: 4, child: targetField),
                    const SizedBox(width: 12),
                    Expanded(flex: 6, child: durationPicker),
                    const SizedBox(width: 12),
                    actions,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  targetField,
                  const SizedBox(height: 10),
                  durationPicker,
                  const SizedBox(height: 10),
                  actions,
                ],
              );
            },
          ),

          const SizedBox(height: 10),
          Divider(height: 1, color: p.border),
          const SizedBox(height: 10),

          // Second row: Quick target presets, Protocol selector, Multi-Hop inputs
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              // Target presets
              Wrap(
                spacing: 5,
                runSpacing: 5,
                children: [
                  for (final (label, host, isRouter) in presets)
                    _MiniChip(
                      label: label,
                      icon: isRouter ? Icons.router_rounded : null,
                      iconColor: p.amber,
                      selected: _targetCtrl.text.trim() == host,
                      disabled: disabled,
                      accent: p.cyan,
                      onTap: () => setState(() => _targetCtrl.text = host),
                    ),
                ],
              ),

              // Protocol + Multi-Hop
              Wrap(
                spacing: 10,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Wrap(
                    spacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final proto in ProbeProtocol.values)
                        _MiniChip(
                          label: proto.label,
                          selected: _protocol == proto,
                          disabled: disabled,
                          accent: p.sky,
                          onTap: () => setState(() => _protocol = proto),
                        ),
                      if (_protocol == ProbeProtocol.tcp)
                        SizedBox(
                          width: 58,
                          height: 28,
                          child: TextField(
                            controller: _tcpPortCtrl,
                            enabled: !disabled,
                            keyboardType: TextInputType.number,
                            style: psMono(size: 11, color: p.textPrimary),
                            decoration: const InputDecoration(
                              contentPadding: EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 4),
                            ),
                          ),
                        ),
                    ],
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      InkWell(
                        onTap: disabled
                            ? null
                            : () => setState(
                                () => _enableMultiHop = !_enableMultiHop),
                        borderRadius: BorderRadius.circular(6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: _enableMultiHop
                                ? p.emerald.withValues(alpha: 0.14)
                                : p.insetBg,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: _enableMultiHop
                                  ? p.emerald.withValues(alpha: 0.45)
                                  : p.border,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _enableMultiHop
                                    ? Icons.check_box_rounded
                                    : Icons.check_box_outline_blank_rounded,
                                size: 14,
                                color: _enableMultiHop
                                    ? p.emerald
                                    : p.textMuted,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Multi-Hop',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  color: _enableMultiHop
                                      ? p.emerald
                                      : p.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_enableMultiHop) ...[
                        SizedBox(
                          width: 118,
                          height: 28,
                          child: TextField(
                            controller: _gatewayCtrl,
                            enabled: !disabled,
                            textAlignVertical: TextAlignVertical.center,
                            style: psMono(size: 11, color: p.emerald),
                            decoration: InputDecoration(
                              hintText: 'Router IP',
                              hintStyle: psMono(size: 10.5, color: p.textMuted),
                              isCollapsed: true,
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 7),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(6),
                                borderSide: BorderSide(
                                    color: p.emerald.withValues(alpha: 0.4)),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 138,
                          height: 28,
                          child: TextField(
                            controller: _meshNodeCtrl,
                            enabled: !disabled,
                            textAlignVertical: TextAlignVertical.center,
                            style: psMono(size: 11, color: p.fuchsia),
                            decoration: InputDecoration(
                              hintText: 'Mesh Node (opt)',
                              hintStyle: psMono(size: 10.5, color: p.textMuted),
                              isCollapsed: true,
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 7),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(6),
                                borderSide: BorderSide(
                                    color: p.fuchsia.withValues(alpha: 0.4)),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ],
          ),

          // Advanced tuning drawer
          if (_showAdvanced) ...[
            const SizedBox(height: 10),
            Divider(height: 1, color: p.border),
            const SizedBox(height: 10),
            Wrap(
              spacing: 14,
              runSpacing: 10,
              children: [
                SizedBox(
                  width: 240,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Ping Interval',
                          style: TextStyle(fontSize: 11, color: p.textMuted)),
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          for (final ms in _intervals) ...[
                            Expanded(
                              child: _MiniChip(
                                label: ms >= 1000 ? '${ms ~/ 1000}s' : '${ms}ms',
                                selected: _intervalMs == ms,
                                disabled: disabled,
                                accent: p.cyan,
                                onTap: () => setState(() => _intervalMs = ms),
                              ),
                            ),
                            if (ms != _intervals.last) const SizedBox(width: 4),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: 140,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Timeout (ms)',
                          style: TextStyle(fontSize: 11, color: p.textMuted)),
                      const SizedBox(height: 5),
                      SizedBox(
                        height: 32,
                        child: TextField(
                          controller: _timeoutCtrl,
                          enabled: !disabled,
                          keyboardType: TextInputType.number,
                          style: psMono(size: 12, color: p.textPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: 150,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('ICMP Payload (bytes)',
                          style: TextStyle(fontSize: 11, color: p.textMuted)),
                      const SizedBox(height: 5),
                      SizedBox(
                        height: 32,
                        child: TextField(
                          controller: _packetSizeCtrl,
                          enabled: !disabled && _protocol == ProbeProtocol.icmp,
                          keyboardType: TextInputType.number,
                          style: psMono(size: 12, color: p.textPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],

          // Active run progress bar
          if (session.isRunning && session.selectedRun != null) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration:
                            BoxDecoration(shape: BoxShape.circle, color: p.cyan),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: p.elevatedBg,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          session.selectedRun!.config.protocol.label,
                          style: psMono(size: 10, color: p.sky),
                        ),
                      ),
                      Text(
                        session.selectedRun!.config.targetHost,
                        style: psMono(
                            size: 11.5,
                            weight: FontWeight.w700,
                            color: p.textPrimary),
                      ),
                      if (session.selectedRun!.config.meshNodeHost != null)
                        Text(
                          '+ Node (${session.selectedRun!.config.meshNodeHost})',
                          style: psMono(size: 11, color: p.fuchsia),
                        ),
                      if (session.selectedRun!.config.gatewayHost != null)
                        Text(
                          '+ Router (${session.selectedRun!.config.gatewayHost})',
                          style: psMono(size: 11, color: p.emerald),
                        ),
                    ],
                  ),
                ),
                Text(
                  session.remainingMs != null
                      ? '${formatDurationMs(session.elapsedMs)} / -${formatDurationMs(session.remainingMs)}'
                      : '${formatDurationMs(session.elapsedMs)} · Continuous',
                  style: psMono(size: 11, color: p.textSecondary),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: session.progressPct != null
                    ? session.progressPct! / 100.0
                    : null,
                minHeight: 4,
                backgroundColor: p.elevatedBg,
                valueColor: AlwaysStoppedAnimation(p.cyan),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ChipButton extends StatelessWidget {
  const _ChipButton({
    required this.label,
    required this.selected,
    required this.disabled,
    required this.accent,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool disabled;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    return Opacity(
      opacity: disabled ? 0.5 : 1.0,
      child: InkWell(
        onTap: disabled ? null : onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
            color: selected ? accent.withValues(alpha: 0.15) : p.insetBg,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: selected ? accent.withValues(alpha: 0.6) : p.border,
            ),
          ),
          child: Center(
            widthFactor: 1.0,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: selected ? accent : p.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniChip extends StatelessWidget {
  const _MiniChip({
    required this.label,
    required this.selected,
    required this.disabled,
    required this.accent,
    required this.onTap,
    this.icon,
    this.iconColor,
  });

  final String label;
  final bool selected;
  final bool disabled;
  final Color accent;
  final VoidCallback onTap;
  final IconData? icon;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    return Opacity(
      opacity: disabled ? 0.5 : 1.0,
      child: InkWell(
        onTap: disabled ? null : onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: selected ? accent.withValues(alpha: 0.15) : p.insetBg,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: selected ? accent.withValues(alpha: 0.55) : p.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 12, color: iconColor ?? accent),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: psMono(
                  size: 11,
                  color: selected ? accent : p.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
