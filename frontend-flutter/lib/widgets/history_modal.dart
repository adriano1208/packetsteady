import 'package:material_ui/material_ui.dart';

import '../models/models.dart';
import '../state/session_controller.dart';
import '../theme/ps_theme.dart';
import '../utils/format.dart';
import 'ps_brand_icon.dart';

Future<void> showHistoryModal(
  BuildContext context,
  PacketSteadySession session, {
  required VoidCallback onConfirmClear,
  required void Function(String runId) onExportRun,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(16),
      child: _HistoryDialogBody(
        session: session,
        onConfirmClear: onConfirmClear,
        onExportRun: onExportRun,
      ),
    ),
  );
}

class _HistoryDialogBody extends StatefulWidget {
  const _HistoryDialogBody({
    required this.session,
    required this.onConfirmClear,
    required this.onExportRun,
  });

  final PacketSteadySession session;
  final VoidCallback onConfirmClear;
  final void Function(String runId) onExportRun;

  @override
  State<_HistoryDialogBody> createState() => _HistoryDialogBodyState();
}

class _HistoryDialogBodyState extends State<_HistoryDialogBody> {
  List<TestRun> _allRuns = [];
  bool _loading = true;
  String _search = '';
  String _statusFilter = 'all';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final t = widget.session.transport;
    if (t == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      final list = await t.listRuns(limit: 200);
      if (mounted) setState(() => _allRuns = list);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<TestRun> get _filtered {
    final q = _search.trim().toLowerCase();
    return _allRuns.where((r) {
      if (_statusFilter != 'all' && r.status.wire != _statusFilter) {
        return false;
      }
      if (q.isEmpty) return true;
      return r.config.targetHost.toLowerCase().contains(q) ||
          (r.config.gatewayHost?.toLowerCase().contains(q) ?? false) ||
          (r.wifiSsid?.toLowerCase().contains(q) ?? false) ||
          r.config.protocol.wire.toLowerCase().contains(q);
    }).toList();
  }

  Future<void> _remove(String id) async {
    await widget.session.deleteRun(id);
    if (mounted) {
      setState(() => _allRuns = _allRuns.where((r) => r.id != id).toList());
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    final list = _filtered;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1020, maxHeight: 720),
      child: PsCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
              child: Row(
                children: [
                  Icon(Icons.history_rounded, size: 20, color: p.cyan),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'All Saved Stability Runs',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: p.textPrimary,
                          ),
                        ),
                        Text(
                          'Showing ${list.length} of ${_allRuns.length} persisted SQLite test runs',
                          style: TextStyle(fontSize: 11, color: p.textMuted),
                        ),
                      ],
                    ),
                  ),
                  if (_allRuns.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.of(context).pop();
                        widget.onConfirmClear();
                      },
                      icon: Icon(Icons.delete_outline_rounded,
                          size: 15, color: p.rose),
                      label: Text('Delete All',
                          style: TextStyle(fontSize: 12, color: p.rose)),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: p.rose.withValues(alpha: 0.12),
                        side: BorderSide(color: p.rose.withValues(alpha: 0.35)),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  const SizedBox(width: 6),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded, color: p.textMuted),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: p.border),

            // Search + Status filter
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              child: Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 300,
                    height: 36,
                    child: TextField(
                      onChanged: (v) => setState(() => _search = v),
                      style: TextStyle(fontSize: 12, color: p.textPrimary),
                      decoration: InputDecoration(
                        hintText:
                            'Filter by target IP, host, protocol, or Wi-Fi SSID…',
                        prefixIcon:
                            Icon(Icons.search_rounded, size: 16, color: p.textMuted),
                      ),
                    ),
                  ),
                  Wrap(
                    spacing: 5,
                    children: [
                      for (final st in ['all', 'completed', 'stopped', 'running'])
                        InkWell(
                          onTap: () => setState(() => _statusFilter = st),
                          borderRadius: BorderRadius.circular(7),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: _statusFilter == st
                                  ? p.cyan.withValues(alpha: 0.15)
                                  : p.insetBg,
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(
                                color: _statusFilter == st
                                    ? p.cyan.withValues(alpha: 0.5)
                                    : p.border,
                              ),
                            ),
                            child: Text(
                              st[0].toUpperCase() + st.substring(1),
                              style: TextStyle(
                                fontSize: 11.5,
                                color: _statusFilter == st
                                    ? p.cyan
                                    : p.textSecondary,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: p.border),

            // List
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : list.isEmpty
                      ? Center(
                          child: Text(
                            'No saved runs match your filter.',
                            style: TextStyle(fontSize: 12, color: p.textMuted),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(14),
                          itemCount: list.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final run = list[index];
                            final gm = gradeMeta(run.summary.grade, p.isDark);
                            final isSel =
                                widget.session.selectedRun?.id == run.id;
                            return Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 10),
                              decoration: BoxDecoration(
                                color: isSel
                                    ? p.cyan.withValues(alpha: 0.09)
                                    : p.insetBg,
                                borderRadius: BorderRadius.circular(11),
                                border: Border.all(
                                  color: isSel
                                      ? p.cyan.withValues(alpha: 0.45)
                                      : p.border,
                                ),
                              ),
                              child: Wrap(
                                spacing: 14,
                                runSpacing: 8,
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  // Target + meta
                                  SizedBox(
                                    width: 240,
                                    child: Row(
                                      children: [
                                        Container(
                                          width: 8,
                                          height: 8,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: gm.color,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Flexible(
                                                    child: Text(
                                                      run.config.targetHost,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: psMono(
                                                        size: 12.5,
                                                        weight: FontWeight.w700,
                                                        color: p.textPrimary,
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 6),
                                                  Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                        horizontal: 5,
                                                        vertical: 1),
                                                    decoration: BoxDecoration(
                                                      color: p.elevatedBg,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              4),
                                                    ),
                                                    child: Text(
                                                      run.config.protocol.label,
                                                      style: psMono(
                                                          size: 9.5,
                                                          color:
                                                              p.textSecondary),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              Text(
                                                '${formatShortDate(run.startedAtMs)} · ${run.summary.sent} pings${run.wifiSsid != null ? ' · ${run.wifiSsid}' : ''}',
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                    fontSize: 10.5,
                                                    color: p.textMuted),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),

                                  // Metrics strip
                                  Wrap(
                                    spacing: 12,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      if (run.summary.sent > 0)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 7, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: gm.bgColor,
                                            borderRadius:
                                                BorderRadius.circular(6),
                                            border: Border.all(
                                                color: gm.borderColor),
                                          ),
                                          child: Text(
                                            '${run.summary.rating.tier} · ${run.summary.rating.score.toStringAsFixed(0)}',
                                            style: psMono(
                                              size: 11,
                                              weight: FontWeight.w700,
                                              color: gm.color,
                                            ),
                                          ),
                                        ),
                                      _CellStat(
                                        'Avg',
                                        '${formatMs(run.summary.meanRttMs)}ms',
                                        p.textPrimary,
                                      ),
                                      _CellStat(
                                        'SD',
                                        '${formatMs(run.summary.stdDevMs)}ms',
                                        p.violet,
                                      ),
                                      _CellStat(
                                        'Jit',
                                        '${formatMs(run.summary.jitterMs)}ms',
                                        p.amber,
                                      ),
                                      _CellStat(
                                        'P99',
                                        '${formatMs(run.summary.p99RttMs)}ms',
                                        p.textSecondary,
                                      ),
                                      _CellStat(
                                        'Loss',
                                        formatPct(run.summary.packetLossPct),
                                        run.summary.dropped > 0
                                            ? p.rose
                                            : p.emerald,
                                      ),
                                    ],
                                  ),

                                  // Actions
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      FilledButton.tonalIcon(
                                        onPressed: () {
                                          Navigator.of(context).pop();
                                          widget.session.selectRun(run.id);
                                        },
                                        icon: const Icon(
                                            Icons.open_in_new_rounded,
                                            size: 13),
                                        label: const Text('Inspect',
                                            style: TextStyle(fontSize: 11)),
                                        style: FilledButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 6),
                                          visualDensity: VisualDensity.compact,
                                        ),
                                      ),
                                      IconButton(
                                        onPressed: () =>
                                            widget.onExportRun(run.id),
                                        icon: Icon(Icons.download_rounded,
                                            size: 16, color: p.textMuted),
                                        tooltip: 'Export CSV',
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      IconButton(
                                        onPressed: () => _remove(run.id),
                                        icon: Icon(Icons.delete_outline_rounded,
                                            size: 16, color: p.textMuted),
                                        tooltip: 'Delete run',
                                        visualDensity: VisualDensity.compact,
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
      ),
    );
  }
}

class _CellStat extends StatelessWidget {
  const _CellStat(this.label, this.val, this.color);
  final String label;
  final String val;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final p = PsPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(label, style: psMono(size: 9, color: p.textMuted)),
        Text(val, style: psMono(size: 11, color: color)),
      ],
    );
  }
}
