import 'dart:async' show unawaited;

import 'package:material_ui/material_ui.dart';

import 'agent_controller.dart';
import 'agent_timeline.dart';
import 'design.dart';
import 'workspace.dart';

/// Top-level Live Working View (`Activity` tab): shows every active OpenClaw run
/// with a ticking elapsed timer, current phase/tool round, active Goal pipelines,
/// specialist delegations, pending approvals, and the recent tool audit log.
class ActivityPanel extends StatefulWidget {
  const ActivityPanel({
    super.key,
    required this.workspace,
    required this.controller,
    required this.onOpenThread,
    required this.onOpenTools,
    required this.onOpenModels,
    required this.onOpenApprovals,
    required this.onChanged,
  });

  final Workspace workspace;
  final AgentController controller;
  final void Function(String threadKey) onOpenThread;
  final VoidCallback onOpenTools;
  final VoidCallback onOpenModels;
  final VoidCallback onOpenApprovals;
  final VoidCallback onChanged;

  @override
  State<ActivityPanel> createState() => _ActivityPanelState();
}

class _ActivityPanelState extends State<ActivityPanel> {
  String _threadLabel(String threadKey) {
    if (threadKey == 'home') return 'Main Chat · Creator manager';
    final parts = threadKey.split('/');
    final p = widget.workspace.find(parts.first);
    final ri = parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0;
    final roleName = roles[ri.clamp(0, roles.length - 1)];
    return p == null ? roleName : '${p["name"]} · $roleName';
  }

  @override
  Widget build(BuildContext context) {
    final runs = widget.controller.activeRuns;
    final goals = widget.workspace.goals;
    final delegations = widget.workspace.delegations;
    final approvals = widget.workspace.pendingApprovals;
    final audit = widget.workspace.auditLog;
    final isDay = widget.workspace.isDayTheme;
    final headingColor = widget.workspace.resolveSkyPhase()=='night'?Colors.white:ink;
    final subColor = widget.workspace.resolveSkyPhase()=='night'?Colors.white70:muted;

    return ListView(
      padding: const EdgeInsets.only(top: 12, bottom: 28),
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Live activity',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.6,
                    color: headingColor,
                  ),
                ),
                Text(
                  'Watch active OpenClaw runs, tools, goals, delegations, and approvals in real time.',
                  style: small.copyWith(color: subColor),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    backgroundColor: isDay ? const Color(0xD9FFFFFF) : glass,
                    foregroundColor: ink,
                    side: BorderSide(color: isDay ? const Color(0x22141824) : line),
                  ),
                  onPressed: widget.onOpenTools,
                  icon: const Icon(Icons.extension_outlined, size: 17),
                  label: const Text('Built-in tools'),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    backgroundColor: isDay ? const Color(0xD9FFFFFF) : glass,
                    foregroundColor: ink,
                    side: BorderSide(color: isDay ? const Color(0x22141824) : line),
                  ),
                  onPressed: widget.onOpenModels,
                  icon: const Icon(Icons.hub_outlined, size: 17),
                  label: const Text('Models'),
                ),
              ],
            ),
          ],
        ),
        gap,
        // Status strip
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _metricPill(
              icon: Icons.bolt_rounded,
              label: 'Running now',
              value: '${runs.length}',
              color: runs.isNotEmpty ? mint : muted,
            ),
            _metricPill(
              icon: Icons.flag_outlined,
              label: 'Goals',
              value: '${goals.length}',
              color: goals.any((g) => g['status'] == 'running') ? amber : iris,
            ),
            _metricPill(
              icon: Icons.swap_horiz_rounded,
              label: 'Delegations',
              value: '${delegations.length}',
              color: delegations.any((d) => d['status'] == 'running') ? amber : iris,
            ),
            InkWell(
              onTap: widget.onOpenApprovals,
              borderRadius: BorderRadius.circular(16),
              child: _metricPill(
                icon: Icons.shield_outlined,
                label: 'Approvals waiting',
                value: '${approvals.length}',
                color: approvals.isNotEmpty ? amber : mint,
              ),
            ),
          ],
        ),
        gapLg,
        // 1. Live active runs
        pane(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        runs.isNotEmpty ? Icons.sensors_rounded : Icons.bedtime_outlined,
                        size: 18,
                        color: runs.isNotEmpty ? mint : muted,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          runs.isEmpty
                              ? 'No active agent runs right now'
                              : '${runs.length} active agent run${runs.length == 1 ? "" : "s"}',
                          style: label,
                        ),
                      ),
                    ],
                  ),
                  statusBadge(
                    widget.controller.isConnected ? 'OpenClaw connected' : 'Gateway offline',
                    color: widget.controller.isConnected ? mint : muted,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (runs.isEmpty)
                const Text(
                  'Agents are standing by. Ask a question in Main Chat, mention @Researcher / @Producer / @Editor / @Designer, or run /goal <topic> to watch every step live here.',
                  style: small,
                )
              else
                for (final r in runs) ...[
                  Container(
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: studioCard,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: mint.withValues(alpha: 0.35)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2, color: mint),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _threadLabel(r.threadKey),
                                style: label.copyWith(fontSize: 14),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            AgentElapsedLabel(
                              start: r.startedAt,
                              style: small.copyWith(
                                color: mint,
                                fontWeight: FontWeight.w700,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            statusBadge(r.currentPhase, color: iris),
                            statusBadge(r.effortLabel, color: mint),
                            statusBadge(clip(r.route, 26), color: muted),
                            if (r.toolRound > 0)
                              statusBadge('Tool round ${r.toolRound}/3', color: amber),
                          ],
                        ),
                        if (r.liveSteps.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          AgentStepTimeline(
                            steps: r.liveSteps,
                            initiallyExpanded: true,
                            phaseLabel: r.currentPhase,
                            toolRound: r.toolRound,
                            startedAt: r.startedAt,
                          ),
                        ],
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          children: [
                            TextButton.icon(
                              onPressed: () => widget.onOpenThread(r.threadKey),
                              icon: const Icon(Icons.open_in_new_rounded, size: 16),
                              label: const Text('Open thread'),
                            ),
                            TextButton.icon(
                              style: TextButton.styleFrom(foregroundColor: coral),
                              onPressed: () => unawaited(widget.controller.cancelRun(r.threadKey)),
                              icon: const Icon(Icons.stop_circle_outlined, size: 16),
                              label: const Text('Stop'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
            ],
          ),
        ),
        if (approvals.isNotEmpty) ...[
          gap,
          pane(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Waiting for your decision', style: label),
                const SizedBox(height: 8),
                for (final a in approvals.take(5))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF6E8),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: amber.withValues(alpha: 0.35)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${a["action"]} · ${a["destination"]} (${a["contentVersion"]})',
                            style: label.copyWith(fontSize: 13.5),
                          ),
                          const SizedBox(height: 3),
                          Text(clip(a['preview']?.toString() ?? '', 180), style: small),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            children: [
                              FilledButton(
                                onPressed: () {
                                  widget.workspace.resolveApproval(a['id'].toString(), approve: true);
                                  widget.onChanged();
                                },
                                child: const Text('Approve'),
                              ),
                              OutlinedButton(
                                onPressed: () {
                                  widget.workspace.resolveApproval(a['id'].toString(), approve: false);
                                  widget.onChanged();
                                },
                                child: const Text('Deny'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (goals.isNotEmpty) ...[
          gap,
          pane(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Goal pipelines', style: label),
                const SizedBox(height: 8),
                for (final g in goals.take(4))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: goalProgressCard(
                      goal: g,
                      onRun: null,
                      onOpen: () => widget.onOpenThread('${g["projectId"]}/0'),
                    ),
                  ),
              ],
            ),
          ),
        ],
        gap,
        pane(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Specialist handoffs (${delegations.length})', style: label),
              const SizedBox(height: 6),
              if (delegations.isEmpty)
                const Text('No agent-to-agent delegations recorded yet.', style: small)
              else
                for (final d in delegations.take(8))
                  tile(
                    '${roles[(d["role"] as int).clamp(0, roles.length - 1)]} · ${d["status"]}',
                    clip(d['summary']?.toString().isNotEmpty == true ? d['summary'].toString() : d['instruction'].toString(), 96),
                    Icons.swap_horiz_rounded,
                    () => widget.onOpenThread('${d["projectId"]}/${d["role"]}'),
                    iconColor: d['status'] == 'completed'
                        ? mint
                        : d['status'] == 'running'
                        ? amber
                        : coral,
                  ),
            ],
          ),
        ),
        gap,
        pane(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Recent tool & action audit (${audit.length})', style: label),
              const SizedBox(height: 6),
              if (audit.isEmpty)
                const Text('No tool executions logged yet.', style: small)
              else
                for (final a in audit.take(20))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Icon(
                          a['outcome'] == 'ok'
                              ? Icons.check_circle_outline
                              : a['outcome'] == 'denied'
                              ? Icons.block_rounded
                              : Icons.error_outline_rounded,
                          size: 15,
                          color: a['outcome'] == 'ok'
                              ? mint
                              : a['outcome'] == 'denied'
                              ? amber
                              : coral,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${humanizeToolName(a["action"].toString(), status: a["outcome"] == "error" ? "error" : "done")} · ${a["actor"]}',
                                style: small.copyWith(color: ink, fontWeight: FontWeight.w500),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (a['detail'] != null && a['detail'].toString().isNotEmpty)
                                Text(
                                  a['detail'].toString(),
                                  style: caption,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                            ],
                          ),
                        ),
                        Text(clock(a['at'].toString()), style: caption),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _metricPill({
    required IconData icon,
    required String label,
    required String value,
    required Color color,
  }) =>
      pane(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: color),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(value, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: ink)),
                Text(label, style: caption),
              ],
            ),
          ],
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        radius: 16,
      );
}
