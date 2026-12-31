import 'package:material_ui/material_ui.dart';

import '../state/session_controller.dart';
import '../theme/ps_theme.dart';
import 'ps_brand_icon.dart';

Future<void> showConfirmClearModal(
  BuildContext context,
  PacketSteadySession session,
) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(16),
      child: _ConfirmClearBody(session: session),
    ),
  );
}

class _ConfirmClearBody extends StatefulWidget {
  const _ConfirmClearBody({required this.session});
  final PacketSteadySession session;

  @override
  State<_ConfirmClearBody> createState() => _ConfirmClearBodyState();
}

class _ConfirmClearBodyState extends State<_ConfirmClearBody> {
  bool _clearAliases = false;
  bool _clearing = false;

  Future<void> _confirm() async {
    setState(() => _clearing = true);
    try {
      await widget.session.clearAllRuns(clearAliases: _clearAliases);
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    final session = widget.session;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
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
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: p.rose.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: p.rose.withValues(alpha: 0.35)),
                    ),
                    child: Icon(Icons.warning_amber_rounded,
                        size: 18, color: p.rose),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Clear All History?',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed:
                        _clearing ? null : () => Navigator.of(context).pop(),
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
                  Text(
                    'This will permanently delete all ${session.runs.length} saved stability test run${session.runs.length == 1 ? '' : 's'} and their recorded ping samples from SQLite so you can start fresh.'
                    '${session.isRunning ? ' Your currently running test will also be stopped.' : ''}',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: p.textSecondary,
                    ),
                  ),
                  if (session.aliases.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    InkWell(
                      onTap: _clearing
                          ? null
                          : () =>
                              setState(() => _clearAliases = !_clearAliases),
                      borderRadius: BorderRadius.circular(10),
                      child: PsInset(
                        padding: const EdgeInsets.all(10),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Checkbox(
                              value: _clearAliases,
                              activeColor: p.rose,
                              visualDensity: VisualDensity.compact,
                              onChanged: _clearing
                                  ? null
                                  : (v) => setState(
                                      () => _clearAliases = v ?? false),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Also reset saved mesh node names (${session.aliases.length})',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Leave unchecked to keep friendly names like "${session.aliases.first.alias}".',
                                    style: TextStyle(
                                        fontSize: 11, color: p.textMuted),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      OutlinedButton(
                        onPressed: _clearing
                            ? null
                            : () => Navigator.of(context).pop(),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: p.textSecondary,
                          side: BorderSide(color: p.border),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10)),
                        ),
                        child: const Text('Cancel',
                            style: TextStyle(fontSize: 12)),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: _clearing ? null : _confirm,
                        icon: _clearing
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.delete_outline_rounded,
                                size: 16),
                        label: Text(
                          _clearing ? 'Clearing…' : 'Delete All & Start Fresh',
                          style: const TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: p.rose,
                          foregroundColor: Colors.white,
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
