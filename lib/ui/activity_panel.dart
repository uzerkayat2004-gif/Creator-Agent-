import 'dart:async' show unawaited;

import 'package:material_ui/material_ui.dart';

import '../engine/agent_controller.dart';
import 'agent_timeline.dart';
import 'design.dart';
import '../data/workspace.dart';
import 'smooth_scroll.dart';

/// Top-level Live Working View (`Activity` tab): shows every active reply
/// with a ticking elapsed timer, current phase/tool round, active Goal pipelines,
/// specialist delegations, pending approvals, and the recent tool audit log.
class ActivityPanel extends StatefulWidget {
  const ActivityPanel({
    super.key,
    required this.workspace,
    required this.controller,
    required this.onOpenThread,
    this.onOpenItem,
    this.onOpenLink,
    required this.onOpenTools,
    required this.onOpenModels,
    required this.onOpenApprovals,
    required this.onChanged,
    this.onRetryDelegation,
  });

  final Workspace workspace;
  final AgentController controller;
  final void Function(String threadKey) onOpenThread;
  final ValueChanged<String>? onOpenItem;
  final void Function(String link)? onOpenLink;
  final VoidCallback onOpenTools;
  final VoidCallback onOpenModels;
  final VoidCallback onOpenApprovals;
  final VoidCallback onChanged;
  final Future<void> Function(String delegationId)? onRetryDelegation;

  @override
  State<ActivityPanel> createState() => _ActivityPanelState();
}

class _ActivityPanelState extends State<ActivityPanel> {
  String _find = '';
  int _shown = 20;

  String _threadLabel(String threadKey) {
    if (threadKey == 'home') return 'Main Chat · Creator manager';
    final parts = threadKey.split('/');
    final p = widget.workspace.find(parts.first);
    final ri = parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0;
    final roleName = roles[ri.clamp(0, roles.length - 1)];
    return p == null ? roleName : '${p["name"]} · $roleName';
  }

  Future<void> reportCutProblem(Data approval) async {
    final project = widget.workspace.find(approval['projectId']?.toString());
    if (project == null) return;
    final field = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('What is wrong with this cut?'),
        content: TextField(
          controller: field,
          autofocus: true,
          maxLength: 200,
          decoration: const InputDecoration(hintText: 'Bad audio in the opening'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(c, field.text.trim()),
            child: const Text('Hold this cut'),
          ),
        ],
      ),
    );
    if (reason == null || reason.isEmpty) return;
    widget.workspace.flagCutUnready(project, reason);
    widget.workspace.save();
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final runs = widget.controller.activeRuns;
    final goals = widget.workspace.goals;
    final delegations = widget.workspace.delegations;
    final approvals = widget.workspace.pendingApprovals;
    final words = _find.toLowerCase().split(' ').where((w) => w.isNotEmpty);
    final audit = _find.trim().isEmpty
        ? widget.workspace.auditLog
        : widget.workspace.auditLog.where((a) {
            final text = '${_auditLines(a).join(' ')} ${a['action']}'.toLowerCase();
            return words.every(text.contains);
          }).toList();
    final headingColor = ink;
    final subColor = muted;

    return SmoothScroll(builder: (scroll) => ListView(controller: scroll, 
      key: const ValueKey('activity-list'),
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
                  'See work in progress, completed steps and what needs your approval.',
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
                    backgroundColor: glassStrong,
                    foregroundColor: ink,
                    side: BorderSide(color: line),
                  ),
                  onPressed: widget.onOpenTools,
                  icon: const Icon(Icons.extension_outlined, size: 17),
                  label: const Text('Built-in tools'),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    backgroundColor: glassStrong,
                    foregroundColor: ink,
                    side: BorderSide(color: line),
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
        ..._needsYou(),
        Align(
          alignment: Alignment.centerLeft,
          child: widget.controller.allPaused
              ? FilledButton.icon(
                  onPressed: () {
                    widget.controller.resumeAll();
                    widget.onChanged();
                  },
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('Resume scheduled work'),
                )
              : OutlinedButton.icon(
                  onPressed: () async {
                    await widget.controller.pauseAll();
                    widget.onChanged();
                  },
                  icon: const Icon(Icons.pause_rounded, size: 18),
                  label: const Text('Pause all work'),
                ),
        ),
        if (widget.onOpenItem case final openItem?)
          for (final job in goals.where((job) =>
              job['status'] == 'needs_input' && job['itemId'] is String).take(4))
            ListTile(
              title: Text('${job['reason'] ?? 'This item needs your input'}'),
              subtitle: Text('${job['title'] ?? 'Workspace item'}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openItem(job['itemId'] as String),
            ),
        gap,
        _automations(),
        gap,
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
                    widget.controller.isConnected ? 'Engine ready' : 'Engine offline',
                    color: widget.controller.isConnected ? mint : muted,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (runs.isEmpty)
                Text(
                  'Ask something in Chat, mention a specialist such as @Researcher, or type /goal and a topic. Each step will show here.',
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
                            SizedBox(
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
                              statusBadge('Tool step ${r.toolRound} of ${AgentController.maxToolCalls}', color: amber),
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
                Text('Waiting for your decision', style: label),
                const SizedBox(height: 8),
                for (final a in approvals.take(5))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: tone(0xFFFFF6E8, 0xFF3A2E1C),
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
                              if (a['action'] == 'review_cut')
                                TextButton(
                                  onPressed: () => unawaited(reportCutProblem(a)),
                                  child: const Text('Report a problem'),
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
                Text('Goal pipelines', style: label),
                const SizedBox(height: 8),
                for (final g in goals.take(4))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: goalProgressCard(
                      goal: g,
                      onRun: null,
                      onStop: widget.controller.work.canStop(g)
                          ? () => widget.controller.work.stop(g)
                          : null,
                      onContinue: widget.controller.work.canContinue(g)
                          ? () => widget.controller.work.resume(g)
                          : null,
                      openLabel: g['itemId'] is String && widget.onOpenItem != null ? 'Open item' : 'Open',
                      onOpen: () {
                        final itemId = g['itemId'];
                        if (itemId is String && widget.onOpenItem != null) {
                          widget.onOpenItem!(itemId);
                        } else {
                          widget.onOpenThread('${g["projectId"]}/0');
                        }
                      },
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
                Text('No work has been handed to a specialist yet.', style: small)
              else
                for (final d in delegations.take(8))
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      tile(
                        '${roles[(d["role"] as int).clamp(0, roles.length - 1)]} · ${d["status"]}',
                        clip(d['summary']?.toString().isNotEmpty == true ? d['summary'].toString() : d['instruction'].toString(), 96),
                        Icons.swap_horiz_rounded,
                        () => widget.onOpenThread(
                          d['toThread']?.toString() ??
                              '${d["projectId"]}/${d["role"]}',
                        ),
                        iconColor: const ['complete', 'completed']
                                .contains(d['status'])
                            ? mint
                            : const ['queued', 'running', 'waiting']
                                    .contains(d['status'])
                                ? amber
                                : coral,
                      ),
                      Padding(
                        padding: const EdgeInsets.only(left: 10, bottom: 5),
                        child: Wrap(
                          spacing: 4,
                          children: [
                            TextButton(
                              onPressed: () => widget.onOpenThread(
                                d['toThread']?.toString() ??
                                    '${d["projectId"]}/${d["role"]}',
                              ),
                              child: const Text('Review'),
                            ),
                            if (const [
                              'failed',
                              'cancelled',
                              'interrupted',
                              'stale',
                              'timeout',
                            ].contains(d['status']))
                              TextButton(
                                onPressed: widget.onRetryDelegation == null
                                    ? null
                                    : () => unawaited(
                                          widget.onRetryDelegation!(
                                            d['id'].toString(),
                                          ),
                                        ),
                                child: const Text('Retry'),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
            ],
          ),
        ),
        gap,
        pane(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Recent actions', style: label),
              const SizedBox(height: 6),
              TextField(
                key: const Key('find-action'),
                decoration: const InputDecoration(
                  hintText: 'Search by agent, project, action or result',
                  prefixIcon: Icon(Icons.search_rounded, size: 18),
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _find = v),
              ),
              const SizedBox(height: 6),
              if (audit.isEmpty)
                Text(_find.trim().isEmpty ? 'Nothing has happened yet.' : 'No action matches.', style: small)
              else
                for (final a in audit.take(_shown))
                  InkWell(
                    onTap: () => _auditDetails(a),
                    child: Padding(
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
                  )),
              if (audit.length > _shown)
                TextButton(onPressed: () => setState(() => _shown += 40), child: const Text('Show more')),
            ],
          ),
        ),
      ],
    ));
  }

  /// Who did it, for what, under whose permission, how it ended and its cost.
  List<String> _auditLines(Data a) {
    final project = widget.workspace.find(a['projectId']?.toString())?['name'];
    final actor = '${a['actor']}';
    final decided = switch (a['outcome']) {
      _ when actor == 'creator' => 'You did this.',
      _ when actor.startsWith('posting rule') => 'One of your posting rules allowed this.',
      'denied' => 'The app blocked this.',
      'pending' => 'Waiting for your decision.',
      'error' => 'This failed.',
      _ => 'Done by an agent within its permissions.',
    };
    return [
      humanizeToolName('${a['action']}', status: a['outcome'] == 'error' ? 'error' : 'done'),
      'Who: $actor',
      if (project != null) 'Project: $project',
      if (a['destination'] != null) 'Where: ${a['destination']}',
      if (a['version'] != null) 'Version: ${a['version']}',
      'When: ${a['at'].toString().substring(0, 16).replaceFirst('T', ' ')}',
      'Result: ${a['outcome']}. $decided',
      'Cost: ${a['cost'] ?? (actor == 'creator' ? 'None.' : 'No separate charge. Any AI use is listed under its AI reply.')}',
      if ('${a['detail'] ?? ''}'.isNotEmpty) '${a['detail']}',
    ];
  }

  void _auditDetails(Data a) {
    final lines = _auditLines(a);
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: shade,
        title: Text(lines.first),
        content: SelectableText(lines.skip(1).join('\n'), style: small.copyWith(color: ink, height: 1.6)),
        actions: [
          if (!widget.controller.allPaused)
            TextButton(
              onPressed: () {
                unawaited(widget.controller.pauseAll());
                Navigator.pop(c);
              },
              child: const Text('Pause all work'),
            ),
          FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Close')),
        ],
      ),
    );
  }

  List<Widget> _needsYou() {
    final time = DateTime.now();
    final waiting = widget.workspace.attention(time);
    final later = widget.workspace.attention(time, includeSnoozed: true).length - waiting.length;
    if (waiting.isEmpty && later == 0) return const [];
    void snooze(String key, DateTime until) {
      widget.workspace.snooze(key, until);
      setState(() {});
      widget.onChanged();
    }

    return [
      pane(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Needs you', style: label),
            for (final a in waiting.take(8))
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () => widget.onOpenLink?.call(a.link),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Text(a.title, style: small.copyWith(color: ink)),
                      ),
                    ),
                  ),
                  if (a.key.startsWith('decision-')) ...[
                    if (a.key != 'decision-interrupted')
                      TextButton(
                        onPressed: () async {
                          await widget.controller.settleDecision(a.key.substring(9), run: true);
                          widget.onChanged();
                        },
                        child: Text(a.key == 'decision-account' ? 'Allow' : 'Run now'),
                      ),
                    TextButton(
                      onPressed: () async {
                        await widget.controller.settleDecision(a.key.substring(9), run: false);
                        widget.onChanged();
                      },
                      child: Text(a.key == 'decision-interrupted' ? 'Checked' : a.key == 'decision-account' ? 'Keep paused' : 'Skip'),
                    ),
                  ],
                  PopupMenuButton<DateTime>(
                    tooltip: 'Remind me later',
                    icon: Icon(Icons.snooze_rounded, size: 18, color: muted),
                    onSelected: (until) => snooze(a.key, until),
                    itemBuilder: (_) => [
                      PopupMenuItem(value: time.add(const Duration(hours: 1)), child: const Text('In 1 hour')),
                      PopupMenuItem(
                        value: DateTime(time.year, time.month, time.day + 1, 9),
                        child: const Text('Tomorrow at 09:00'),
                      ),
                    ],
                  ),
                ],
              ),
            if (waiting.length > 8) Text('${waiting.length - 8} more', style: caption),
            if (later > 0) Text('$later snoozed', style: caption),
          ],
        ),
      ),
      gapLg,
    ];
  }

  /// Every automation with what it may do, its last result and its own pause.
  Widget _automations() {
    final ws = widget.workspace;
    final time = DateTime.now();
    final all = ws.automations();
    final on = all.where((a) => a.on).length;
    return pane(
      Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          title: Text('Automations', style: label),
          subtitle: Text(ws.paused ? 'All paused' : '$on of ${all.length} on', style: caption),
          children: [
            for (final a in all)
              Builder(builder: (_) {
                final held = ws.heldReason(a.id, time, quiet: false);
                final last = ws.lastRun(a.id);
                final builtIn = !a.id.contains(':');
                final stopped = held != null && held != 'Paused with all work';
                return ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(a.name, style: small.copyWith(color: ink)),
                  subtitle: Text(held ?? 'On', style: caption),
                  trailing: a.id == 'retry' || builtIn && !a.on
                      ? null
                      : TextButton(
                          onPressed: () {
                            stopped ? ws.resumeAutomation(a.id) : ws.pauseAutomation(a.id);
                            setState(() {});
                            widget.onChanged();
                          },
                          child: Text(stopped ? 'Resume' : 'Pause'),
                        ),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  childrenPadding: const EdgeInsets.only(bottom: 10),
                  children: [
                    for (final line in [
                      'Purpose · ${a.purpose}',
                      'Trigger · ${a.trigger}',
                      'Scope · ${a.scope}',
                      'Needs · ${a.prerequisites}',
                      'May do · ${a.actions}',
                      'Budget · ${a.budget}',
                      'Repeats · ${a.recurrence}',
                      if (last == null) 'Last result · has not run yet',
                      if (last != null) ...[
                        'Last result · ${last["outcome"]} · ${day(DateTime.parse(last["at"]))} ${clock(last["at"])}',
                        'Triggered by · ${last["trigger"]}',
                        'Checked · ${last["checked"]}',
                        'Changed · ${last["changed"]}',
                        if ('${last["remains"]}'.isNotEmpty) 'Remains · ${last["remains"]}',
                        if ('${last["owner"]}'.isNotEmpty) 'Why you are needed · ${last["owner"]}',
                      ],
                    ])
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(padding: const EdgeInsets.only(top: 3), child: Text(line, style: caption)),
                      ),
                  ],
                );
              }),
          ],
        ),
      ),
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
