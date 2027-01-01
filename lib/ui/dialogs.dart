part of '../main.dart';

extension _AppDialogs on _DeskState {
  String _voiceCredits(Map? data, {bool hidden = false}) {
    if (hidden) return "Credits aren't shown for this key.";
    final used = data?['used'];
    final limit = data?['limit'];
    if (used is! num || limit is! num) {
      return "Credits aren't shown for this key.";
    }
    final difference = (limit - used).toInt();
    final remaining = difference < 0 ? 0 : difference;
    final formatted = remaining.toString().replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => ',',
    );
    return '$formatted characters left this month';
  }

  bool _missingUserRead(String message) =>
      message.toLowerCase().contains('user_read') ||
      message.toLowerCase().contains('user read access');

  Future<T?> panel<T>(
    String title,
    List<Widget> Function(BuildContext, StateSetter) body,
  ) {
    return showDialog<T>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => Dialog(
          backgroundColor: shade,
          insetPadding: const EdgeInsets.all(14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(color: line),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540, maxHeight: 740),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 20,
                            letterSpacing: -0.4,
                          ),
                        ),
                      ),
                      action(Icons.close, 'Close', () => Navigator.pop(ctx)),
                    ],
                  ),
                  gap,
                  Flexible(
                    child: SmoothScroll(
                      builder: (scroll) => SingleChildScrollView(
                        controller: scroll,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: body(ctx, update),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget field(
    String title,
    ValueChanged<String> on, {
    String initial = '',
    int lines = 1,
    Key? key,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      key: key,
      initialValue: initial,
      onChanged: on,
      minLines: lines,
      maxLines: lines == 1 ? 1 : 12,
      decoration: InputDecoration(labelText: title, alignLabelWithHint: true),
    ),
  );

  Future<bool> confirm(String title, String body, String actionLabel) async =>
      await panel<bool>(
        title,
        (c, u) => [
          Text(body),
          gap,
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(actionLabel),
          ),
        ],
      ) ??
      false;

  Widget choose(
    BuildContext c,
    String title,
    String sub,
    IconData icon,
    VoidCallback tap,
  ) => tile(title, sub, icon, () {
    Navigator.pop(c);
    tap();
  });

  void quickMenu() {
    panel<void>(
      'Create & quick actions',
      (c, u) => [
        if (!ctrl.phoneLink.isReader)
          choose(c, 'Releases & results', 'Review, rehearse or record a post', Icons.event_available_outlined, _releases),
        choose(
          c,
          'Attach a file',
          'Add a file to your message',
          Icons.attach_file_rounded,
          () => unawaited(attachFile()),
        ),
        if (project != null)
          choose(
            c,
            'New milestone',
            'Add a step to this project',
            Icons.flag_outlined,
            addStep,
          ),
        choose(
          c,
          'New project',
          'Create a brief and workspace',
          Icons.create_new_folder_outlined,
          newProject,
        ),
        choose(
          c,
          'New task',
          'Add a deadline',
          Icons.add_task,
          () => addTask(project),
        ),
        choose(
          c,
          'Quick capture',
          'Save a private note from typing or dictation',
          Icons.edit_note_outlined,
          () => unawaited(quickCapture()),
        ),
        choose(
          c,
          'Draft a post',
          'One story for X and LinkedIn',
          Icons.edit_note,
          studio,
        ),
        choose(
          c,
          'Approvals',
          '${ws.pendingApprovals.length} pending human decisions',
          Icons.shield_outlined,
          approvalsDialog,
        ),
      ],
    );
  }

  void todayDialog() {
    panel<void>(
      'Today',
      (c, u) => [
        if (ws.pendingApprovals.isNotEmpty)
          choose(
            c,
            'Approvals (${ws.pendingApprovals.length} waiting)',
            'Review actions stopped for your decision',
            Icons.shield_outlined,
            approvalsDialog,
          ),
        choose(c, 'Tasks', 'Review deadlines', Icons.checklist, tasksDialog),
        if (!ctrl.phoneLink.isReader)
          choose(c, 'Releases & results', 'Review, rehearse or record a post', Icons.event_available_outlined, _releases),
        choose(
          c,
          'Private drafts',
          'Review saved versions',
          Icons.edit_note,
          draftLibrary,
        ),
        for (final p in ws.active)
          choose(
            c,
            p['name'],
            Workspace.status(p),
            Icons.folder_outlined,
            () => enter(p),
          ),
      ],
    );
  }

  Future<void> newProject() async {
    String name = '', goal = '';
    int? selected;
    final yes = await panel<bool>('New project', (c, u) {
      final kind = selected ?? Workspace.infer('$name $goal');
      return [
        field('Project name', (s) => u(() => name = s)),
        field('What are we making?', (s) => u(() => goal = s), lines: 2),
        Text('Project type', style: label),
        gap,
        Wrap(
          spacing: 7,
          runSpacing: 4,
          children: [
            for (int i = 0; i < kinds.length; i++)
              ChoiceChip(
                label: Text(kinds[i]),
                selected: i == kind,
                onSelected: (_) => u(() => selected = i),
              ),
          ],
        ),
        gap,
        Text(
          [
            roles[0],
            if (WorkspacePolicy.defaultOptionalResearchForKind(kinds[kind]))
              roles[1],
          ].join(' · '),
          style: small,
        ),
        gap,
        FilledButton(
          onPressed: name.trim().isEmpty ? null : () => Navigator.pop(c, true),
          child: const Text('Create project'),
        ),
      ];
    });
    if (yes != true || !mounted) return;
    final p = setUpProject(
      ws,
      name: name,
      goal: goal,
      kind: selected ?? Workspace.infer('$name $goal'),
      fromChat: false,
    ).project;
    if (p['closed'] == true) {
      reopen(p);
      return;
    }
    enter(p);
  }

  void reopen(Data p) {
    ws.archiveProject(p, closed: false);
    archive = false;
    enter(p);
  }

  void projectSettings() {
    final p = project!;
    String goal = p['goal']?.toString() ?? '';
    panel<void>(
      'Project settings',
      (c, u) => [
        Text(p['name'], style: label),
        gap,
        field('Brief', (s) => goal = s, initial: goal, lines: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Researcher'),
          subtitle: Text(
            'Optional public-evidence specialist. Disabling keeps this chat as read-only history.',
            style: small,
          ),
          value: effectiveProjectRoles(ws, p).activeRoles.contains(1),
          onChanged: (enabled) {
            unawaited(ctrl.setResearcherEnabled(p['id'].toString(), enabled));
            u(() {});
          },
        ),
        FilledButton(
          onPressed: () {
            updateProjectBrief(ws, p, goal);
            refresh();
            Navigator.pop(c);
          },
          child: const Text('Save brief'),
        ),
        gap,
        Row(
          children: [
            Expanded(
              child: Text('Suggest archiving finished projects', style: small),
            ),
            DropdownButton<int>(
              key: const Key('close-after'),
              value: ws.closeAfterDays,
              items: [
                for (final d in const [1, 3, 7, 14])
                  DropdownMenuItem(
                    value: d,
                    child: Text('After $d day${d == 1 ? '' : 's'}'),
                  ),
                const DropdownMenuItem(value: 0, child: Text('Never')),
              ],
              onChanged: (v) {
                ws.data['closeAfterDays'] = v;
                refresh();
                u(() {});
              },
            ),
          ],
        ),
        Text('Applies to all projects.', style: caption),
        gap,
        choose(
          c,
          'Archive project',
          'Pause project routines and keep history',
          Icons.archive_outlined,
          () => unawaited(archiveProjectDialog(p)),
        ),
      ],
    );
  }

  Future<void> addStep() async {
    final p = project;
    if (p == null) return;
    String value = '';
    final ok = await panel<bool>(
      'Add milestone',
      (c, u) => [
        field('What counts as done?', (s) => u(() => value = s)),
        FilledButton(
          onPressed: value.trim().isEmpty ? null : () => Navigator.pop(c, true),
          child: const Text('Add milestone'),
        ),
      ],
    );
    if (ok == true) {
      ws.step(p, value);
      details = true;
      refresh();
    }
  }

  Future<void> addTask([Data? p]) async {
    String value = '';
    DateTime? due;
    final ok = await panel<bool>(
      'New task',
      (c, u) => [
        field('What needs doing?', (s) => u(() => value = s)),
        tile(
          due == null ? 'Choose deadline' : day(due!),
          'Optional · on this device',
          Icons.calendar_month,
          () async {
            final v = await showDatePicker(
              context: c,
              firstDate: DateTime(2020),
              lastDate: DateTime(2100),
              initialDate: due ?? DateTime.now(),
            );
            if (v != null && c.mounted) u(() => due = v);
          },
        ),
        gap,
        FilledButton(
          onPressed: value.trim().isEmpty ? null : () => Navigator.pop(c, true),
          child: const Text('Add task'),
        ),
      ],
    );
    if (ok == true) {
      ws.task(value, due: due, project: p?['id']);
      refresh();
    }
  }

  void tasksDialog() {
    panel<void>(
      'Tasks',
      (c, u) => [
        choose(c, 'New task', '', Icons.add_task, () => addTask()),
        for (final t in ws.tasks) ...[
          checkTask(t, update: () => u(() {})),
          if (t['done'] != true)
            TextButton(
              onPressed: () async {
                final picked = await showDatePicker(
                  context: c,
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2100),
                  initialDate:
                      DateTime.tryParse(t['due']?.toString() ?? '') ??
                      DateTime.now(),
                );
                if (picked == null) return;
                ws.rescheduleTask(t['id'].toString(), picked);
                ws.save();
                refresh();
                u(() {});
              },
              child: Text(
                t['due'] == null ? 'Set deadline' : 'Reschedule ${t["due"]}',
              ),
            ),
        ],
      ],
    );
  }

  void approvalsDialog() {
    panel<void>(
      'Approvals & decisions',
      (c, u) => [
        Text(
          'Publishing, outreach, replies, deletions, sensitive edits, and spending stop here until you decide. Approvals are tied to the exact version.',
          style: small,
        ),
        gap,
        tile(
          'Posting rules',
          '${ws.postingRules.where((r) => r['paused'] == false).length} active · let routine posts go out without asking',
          Icons.rule_rounded,
          postingRulesDialog,
        ),
        gap,
        if (ws.approvals.isEmpty)
          Text('No approval requests recorded yet.', style: small),
        for (final a in ws.approvals)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: pane(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          approvalTitle(a),
                          style: label.copyWith(fontSize: 14.5),
                        ),
                      ),
                      statusBadge(
                        a['status'].toString(),
                        color: a['status'] == 'pending'
                            ? amber
                            : a['status'] == 'approved'
                            ? mint
                            : coral,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SelectableText(a['preview'].toString(), style: small),
                  ?productionLink(ctrl, '${a['projectId']}', '${a['itemId']}', approval: a),
                  if (a['status'] == 'pending') ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        Semantics(
                          button: true,
                          label: 'Approve: ${approvalTitle(a)}',
                          child: FilledButton(
                            onPressed: () {
                              ws.resolveApproval(
                                a['id'].toString(),
                                approve: true,
                              );
                              refresh();
                              u(() {});
                            },
                            child: const Text('Approve'),
                          ),
                        ),
                        Semantics(
                          button: true,
                          label: 'Deny: ${approvalTitle(a)}',
                          child: OutlinedButton(
                            onPressed: () {
                              ws.resolveApproval(
                                a['id'].toString(),
                                approve: false,
                              );
                              refresh();
                              u(() {});
                            },
                            child: const Text('Deny'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
              color: studioCard,
            ),
          ),
      ],
    );
  }

  void _whyMemory(String memoryId) {
    final e = ws.explainMemory(memoryId);
    if (e.isEmpty) return;
    final history = (e['history'] as List).cast<Map>();
    panel<void>(
      'Why this',
      (c, u) => [
        Text(
          e['private'] == true
              ? 'Private. Not sent to any AI.'
              : e['text'].toString(),
        ),
        gap,
        Text(e['summary'].toString(), style: small),
        Text(
          'Type: ${e["type"]} · Source: ${e["source"]} · Date: ${e["date"]}${e["until"] == null ? "" : " · Until: ${e["until"]}"}',
          style: caption,
        ),
        if (e['reason'] != null) Text('Reason: ${e["reason"]}', style: caption),
        if (e['evidence'] != null)
          Text('Evidence: ${e["evidence"]}', style: caption),
        Text(
          e['sourceThread'] == null
              ? 'Saved directly, not taken from a chat message.'
              : e['sourceAvailable'] == true
              ? 'Taken from a chat message that is still available.'
              : 'The chat message it came from is no longer available.',
          style: caption,
        ),
        if (history.length > 1) ...[
          gap,
          Text('Current and history', style: label),
          for (final v in history)
            Text(
              '${v["standing"] == "current"
                  ? "Current"
                  : v["standing"] == "forgotten"
                  ? "Removed"
                  : "Earlier"} · ${v["from"]}${v["until"] == null ? "" : " to ${v["until"]}"} · ${v["standing"] == "forgotten" ? "words removed" : v["text"]}',
              style: small,
            ),
        ],
      ],
    );
  }

  void memoryAndRoutines() {
    var showHistorical = false;
    var query = '';
    panel<void>('Memory & routines', (c, u) {
      final items = ws.searchMemory(
        query: query,
        includeHistorical: showHistorical,
        includePrivate: true,
      );
      return [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            OutlinedButton.icon(
              onPressed: () {
                Navigator.pop(c);
                recallPanel();
              },
              icon: const Icon(Icons.history, size: 18),
              label: const Text('Search chats'),
            ),
            OutlinedButton.icon(
              onPressed: () {
                Navigator.pop(c);
                managerSettings();
              },
              icon: const Icon(Icons.schedule, size: 18),
              label: const Text('Check-ins'),
            ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Conversation recall'),
          subtitle: Text(
            'On: relevant excerpts from earlier shared chats go with new requests. Off: no earlier chat text is sent, not even to a newly connected AI. Your current message and saved memories are still used.',
            style: small,
          ),
          value: ws.recallEnabled,
          onChanged: (v) {
            ws.data['chatRecall'] = v;
            refresh();
            u(() {});
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Learn from my messages'),
          subtitle: Text(
            'On: clear preferences and decisions you state are saved as memories. Off: nothing new is saved from chats. Memories already saved stay until you forget them below.',
            style: small,
          ),
          value: ws.learnEnabled,
          onChanged: (v) {
            ws.data['learnPreferences'] = v;
            refresh();
            u(() {});
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Learn from earlier chats'),
          subtitle: Text(
            'On: chats already on this device are read once, here, for choices you made. Nothing is sent. Off: only new messages count.',
            style: small,
          ),
          value: ws.data['learnFromEarlier'] != false,
          onChanged: !ws.learnEnabled
              ? null
              : (v) {
                  ws.data['learnFromEarlier'] = v;
                  if (v) ws.learnFromHistory();
                  refresh();
                  u(() {});
                },
        ),
        Text(
          'These work on their own. /note saves a line on this device and sends nothing. Starting a message with "off the record" sends it once and keeps it out of recall and learning. Private words block any message or reply that holds them. Hiding an exchange keeps it here for you but out of recall, search, handoffs and exports. Forgetting a memory erases its words everywhere here, including the chat lines that held them, and starts your chats fresh with the AI. Use /remember for a lasting instruction or /recall to look up past conversations. Google or OpenAI may still keep older messages in your account.',
          style: caption,
        ),
        gap,
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            FilledButton.icon(
              onPressed: () async {
                Navigator.pop(c);
                await _addMemoryDialog();
              },
              icon: const Icon(Icons.add, size: 17),
              label: const Text('Add memory'),
            ),
            Tooltip(
              message: memoryActionEffects['export']!,
              child: OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: ws.exportMemory()),
                  );
                  ws.save();
                  tell(
                    'Memory copied. Private and forgotten items were left out.',
                  );
                },
                icon: const Icon(Icons.copy_all_outlined, size: 17),
                label: const Text('Export memory'),
              ),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                Navigator.pop(c);
                await _addRoutineDialog();
              },
              icon: const Icon(Icons.schedule, size: 17),
              label: const Text('Advanced cron'),
            ),
          ],
        ),
        gap,
        field('Filter memory', (s) => u(() => query = s)),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('Include historical decisions'),
          value: showHistorical,
          onChanged: (v) => u(() => showHistorical = v),
        ),
        Text(
          'What I remember uses the current draft. Correct a note here, then reopen that view.',
          style: caption,
        ),
        if (items.isEmpty) Text('No saved memory entries match.', style: small),
        for (final m in items.take(20))
          pane(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    statusBadge(
                      '${memoryKinds[ws.kindOf(m)]}${m["private"] == true ? " · private" : ""}',
                      color: m['status'] == 'active' ? iris : muted,
                    ),
                    if (ws.accountOf(m) != null)
                      statusBadge('${m["account"]} only', color: muted),
                    if (m['series'] != null)
                      statusBadge('${m["series"]} series only', color: muted),
                    if (m['status'] != 'active')
                      statusBadge(m['status'].toString(), color: muted),
                    if (m['status'] == 'active' &&
                        ws.standingAt(m, DateTime.now()) == 'expired')
                      statusBadge('ended', color: muted),
                    if (m['status'] == 'active' &&
                        !ws.ownerConfirmed(m) &&
                        ws.kindOf(m) != 'measurement')
                      statusBadge(
                        m['inferred'] == true
                            ? m['strength'] == 'usual'
                                  ? 'learned from ${m["evidenceCount"]} stories'
                                  : 'suggestion only · ${m["evidenceCount"]} stories'
                            : ws.kindOf(m) == 'audience_request'
                            ? 'from audience'
                            : 'not confirmed by you',
                        color: muted,
                      ),
                    if (m['paused'] == true) statusBadge('paused', color: muted),
                    if (m['status'] == 'active')
                      IconButton(
                        tooltip: m['paused'] == true
                            ? 'Use this again'
                            : 'Pause. Kept, but not used until you resume it',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(m['paused'] == true ? Icons.play_arrow_outlined : Icons.pause_outlined, size: 17),
                        onPressed: () {
                          ws.pauseMemory(m['id'].toString(), paused: m['paused'] != true);
                          ws.save();
                          refresh();
                          u(() {});
                        },
                      ),
                    IconButton(
                      tooltip: 'Why this. ${memoryActionEffects["why"]}',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.info_outline, size: 17),
                      onPressed: () => _whyMemory(m['id'].toString()),
                    ),
                    if (m['status'] == 'active') ...[
                      if (!ws.ownerConfirmed(m) &&
                          ws.kindOf(m) != 'audience_request' &&
                          ws.kindOf(m) != 'measurement')
                        IconButton(
                          tooltip: 'Confirm. ${memoryActionEffects["confirm"]}',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(
                            Icons.check_circle_outline,
                            size: 17,
                          ),
                          onPressed: () {
                            ws.confirmMemory(m['id'].toString());
                            ws.save();
                            refresh();
                            u(() {});
                          },
                        ),
                      IconButton(
                        tooltip:
                            'Use until a date. ${memoryActionEffects["temporary"]}',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.timelapse, size: 17),
                        onPressed: () async {
                          final today = DateTime.now();
                          final picked = await showDatePicker(
                            context: c,
                            firstDate: today,
                            lastDate: today.add(const Duration(days: 730)),
                            initialDate: today.add(const Duration(days: 7)),
                          );
                          if (picked == null) return;
                          ws.makeMemoryTemporary(
                            m['id'].toString(),
                            DateTime(
                              picked.year,
                              picked.month,
                              picked.day,
                              23,
                              59,
                            ),
                          );
                          ws.save();
                          refresh();
                          u(() {});
                        },
                      ),
                      if (m['projectId'] == null && ws.projects.isNotEmpty)
                        PopupMenuButton<String>(
                          tooltip:
                              'Use in one project only. ${memoryActionEffects["project"]}',
                          icon: const Icon(Icons.folder_outlined, size: 17),
                          itemBuilder: (_) => [
                            for (final p in ws.projects)
                              PopupMenuItem(
                                value: p['id'].toString(),
                                child: Text('Only in ${p["name"]}'),
                              ),
                          ],
                          onSelected: (pid) {
                            ws.limitMemoryToProject(m['id'].toString(), pid);
                            ws.save();
                            refresh();
                            u(() {});
                          },
                        ),
                      if (m['status'] == 'active')
                        PopupMenuButton<String>(
                          tooltip:
                              'Use for one account only. ${memoryActionEffects["account"]}',
                          icon: const Icon(Icons.alternate_email, size: 17),
                          itemBuilder: (_) => [
                            for (final a in ws.accountNames)
                              if (a.toLowerCase() != ws.accountOf(m))
                                PopupMenuItem(
                                  value: 'a:$a',
                                  child: Text('Only for $a'),
                                ),
                            const PopupMenuItem(
                              value: 'other',
                              child: Text('Another account…'),
                            ),
                            if (ws.accountOf(m) != null)
                              const PopupMenuItem(
                                value: 'all',
                                child: Text('Every account'),
                              ),
                            for (final s in ws.seriesNames)
                              if (s.toLowerCase() != ws.seriesOf(m))
                                PopupMenuItem(value: 's:$s', child: Text('Only the $s series')),
                            if (m['series'] != null)
                              const PopupMenuItem(value: 's:', child: Text('Every series')),
                          ],
                          onSelected: (v) async {
                            if (v.startsWith('s:')) {
                              ws.limitMemoryToSeries(m['id'].toString(), v.substring(2));
                              ws.save();
                              refresh();
                              u(() {});
                              return;
                            }
                            var name = v == 'all'
                                ? ''
                                : v.startsWith('a:')
                                ? v.substring(2)
                                : null;
                            if (name == null) {
                              var typed = '';
                              name = await panel<String>(
                                'Use for one account only',
                                (c2, u2) => [
                                  field(
                                    'Account name',
                                    (s) => u2(() => typed = s),
                                  ),
                                  FilledButton(
                                    onPressed: typed.trim().isEmpty
                                        ? null
                                        : () => Navigator.pop(c2, typed.trim()),
                                    child: const Text('Save'),
                                  ),
                                ],
                              );
                              if (name == null) return;
                            }
                            ws.limitMemoryToAccount(m['id'].toString(), name);
                            ws.save();
                            refresh();
                            u(() {});
                          },
                        ),
                      IconButton(
                        tooltip: 'Correct. ${memoryActionEffects["correct"]}',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.edit_outlined, size: 17),
                        onPressed: () async {
                          Navigator.pop(c);
                          await _addMemoryDialog(supersedes: m);
                        },
                      ),
                      IconButton(
                        tooltip:
                            'Mark private. ${memoryActionEffects["private"]}',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.lock_outline, size: 17),
                        onPressed: () {
                          ws.markMemoryPrivate(m['id'].toString());
                          ws.save();
                          refresh();
                          u(() {});
                        },
                      ),
                      IconButton(
                        tooltip: 'Exclude from recall',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(
                          Icons.visibility_off_outlined,
                          size: 17,
                        ),
                        onPressed: () {
                          ws.excludeMemory(m['id'].toString());
                          ws.save();
                          refresh();
                          u(() {});
                        },
                      ),
                      IconButton(
                        tooltip: 'Forget. ${memoryActionEffects["forget"]}',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.delete_outline,
                          size: 17,
                          color: coral,
                        ),
                        onPressed: () {
                          ctrl.forgetMemory(m['id'].toString());
                          refresh();
                          u(() {});
                        },
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 5),
                Text(m['text'].toString()),
                Text(
                  '${ws.explainMemory(m["id"].toString())["summary"]}${m["reason"] != null ? " Why: ${m["reason"]}" : ""}${m["excluded"] == true ? " · excluded" : ""}',
                  style: caption,
                ),
              ],
            ),
            color: studioCard,
            padding: const EdgeInsets.all(12),
          ),
        gap,
        const Divider(),
        Text('Advanced routines', style: label),
        Text('Routines run only while Creator Agent is open.', style: caption),
        gap,
        if (ws.routines.isEmpty) Text('No routines configured.', style: small),
        for (final r in ws.routines)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(r['name'].toString()),
            subtitle: Text(
              '${r["schedule"]} · ${r["timeZone"]}${r["pausedReason"] != null ? " · ${r["pausedReason"]}" : ""}',
              style: caption,
            ),
            value: r['enabled'] == true,
            onChanged: (v) async {
              await ctrl.toggleRoutine(r, v);
              u(() {});
            },
          ),
        gap,
        choose(
          c,
          'Copy workspace as JSON',
          'Excludes DPAPI tokens. May include private notes.',
          Icons.copy,
          () async {
            if (await confirm(
              'Copy all local data?',
              'Your clipboard may sync to other devices. Only continue if safe.',
              'Copy data',
            )) {
              await Clipboard.setData(ClipboardData(text: ws.export()));
              tell('Workspace JSON copied.');
            }
          },
        ),
      ];
    });
  }

  Future<void> _addMemoryDialog({Data? supersedes}) async {
    String text = supersedes?['text']?.toString() ?? '';
    String category = supersedes?['category']?.toString() ?? 'preference';
    bool isPrivate = supersedes?['private'] == true;
    final ok = await panel<bool>(
      supersedes == null
          ? 'Add memory'
          : 'Correct memory (keeps old as historical)',
      (c, u) => [
        Wrap(
          spacing: 7,
          children: [
            for (final cat in ['preference', 'decision', 'lesson', 'fact'])
              ChoiceChip(
                label: Text(cat),
                selected: category == cat,
                onSelected: (_) => u(() => category = cat),
              ),
          ],
        ),
        gap,
        field('Memory text', (s) => u(() => text = s), initial: text, lines: 3),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Keep private (exclude from AI model calls)'),
          value: isPrivate,
          onChanged: (v) => u(() => isPrivate = v),
        ),
        FilledButton(
          onPressed: text.trim().isEmpty ? null : () => Navigator.pop(c, true),
          child: const Text('Save'),
        ),
      ],
    );
    if (ok == true) {
      ws.saveMemory(
        category: category,
        text: text,
        isPrivate: isPrivate,
        supersedesId: supersedes?['id']?.toString(),
        projectId: supersedes != null
            ? supersedes['projectId']?.toString()
            : project?['id']?.toString(),
      );
      refresh();
    }
  }

  Future<void> _addRoutineDialog() async {
    String name = 'Daily morning brief';
    String cronExpr = '0 9 * * *';
    String tz = 'This PC';
    String prompt =
        'Prepare a concise creator morning brief using real local data.';
    final ok = await panel<bool>(
      'Schedule routine',
      (c, u) => [
        Text(
          'Sends this prompt to your chosen AI at the set time, in this chat, while Creator Agent is open. Saving allows automatic sends, which use your plan quota.',
          style: caption,
        ),
        gap,
        field('Name', (s) => u(() => name = s), initial: name),
        field(
          'Cron expression (5-field)',
          (s) => u(() => cronExpr = s),
          initial: cronExpr,
        ),
        field(
          'Time zone (this PC, or UTC)',
          (s) => u(() => tz = s),
          initial: tz,
        ),
        field('Prompt', (s) => u(() => prompt = s), initial: prompt, lines: 3),
        FilledButton(
          onPressed: name.trim().isEmpty || cronExpr.trim().isEmpty
              ? null
              : () => Navigator.pop(c, true),
          child: const Text('Save routine'),
        ),
      ],
    );
    if (ok == true) {
      final err = ctrl.addRoutine(
        name: name,
        cronExpr: cronExpr,
        timeZone: tz,
        prompt: prompt,
        projectId: project?['id']?.toString(),
      );
      tell(err ?? 'Routine saved.');
    }
  }

  void search() {
    String q = '';
    panel<void>(
      'Find work',
      (c, u) => [
        field(
          'Search projects and messages',
          (v) => u(() => q = v.toLowerCase()),
        ),
        for (final p in ws.active.where(
          (p) => p['name'].toString().toLowerCase().contains(q),
        ))
          choose(
            c,
            p['name'],
            Workspace.status(p),
            Icons.folder_open,
            () => enter(p),
          ),
        if (q.isNotEmpty)
          for (final k in (ws.data['threads'] as Map).keys.toList()) ...[
            for (final m
                in ws
                    .messages(k.toString())
                    .reversed
                    .where(
                      (m) => m['body'].toString().toLowerCase().contains(q),
                    )
                    .take(3))
              choose(
                c,
                k == 'home'
                    ? 'Main chat'
                    : '${ws.find(k.toString().split("/").first)?["name"]} · ${roles[int.parse(k.toString().split("/").last)]}',
                clip(m['body'].toString(), 85),
                Icons.chat_outlined,
                () {
                  if (k == 'home') {
                    go(Scene.chat);
                  } else {
                    final p = ws.find(k.toString().split('/').first);
                    if (p != null) {
                      enter(p, role: int.parse(k.toString().split('/').last));
                    }
                  }
                },
              ),
          ],
      ],
    );
  }

  Future<void> voiceSettings() async {
    final api = ElevenLabs(
      ctrl.vault,
      baseUrl: ctrl.elevenLabsBaseUrl,
      workspaceData: ws.data,
      transport: ctrl.elevenLabsTransport,
    );
    var account = <String, dynamic>{};
    var voices = <Data>[];
    var error = '';
    var creditsHidden = false;
    if (api.configured) {
      account = await api.account();
      if (account['ok'] != true) {
        error = '${account['error'] ?? ''}';
        if (_missingUserRead(error)) {
          creditsHidden = true;
          error = '';
        }
      }
      try {
        voices = await api.voices();
      } on FormatException catch (e) {
        error = e.message;
      } on ElevenLabsException catch (e) {
        error = e.message;
      } on SocketException {
        error = 'ElevenLabs could not be reached.';
      } on HttpException {
        error = 'ElevenLabs could not be reached.';
      } on TimeoutException {
        error = 'ElevenLabs could not be reached.';
      } on HandshakeException {
        error = 'ElevenLabs could not be reached.';
      } catch (e) {
        error = e.toString();
      }
    }
    final voice = ws.data['voice'] is Map
        ? ws.data['voice'] as Map
        : <String, dynamic>{};
    ws.data['voice'] = voice;
    if (creditsHidden) {
      voice['account'] = null;
      ws.save();
    }
    String creditCaption() => _voiceCredits(
      account['ok'] == true ? account : null,
      hidden:
          creditsHidden ||
          _missingUserRead('${account['error'] ?? ''}') ||
          _missingUserRead(error),
    );
    if (account['ok'] == true) {
      voice['account'] = {
        'tier': account['tier'],
        'used': account['used'],
        'limit': account['limit'],
      };
      if (voice['voiceId'] == null && voices.isNotEmpty) {
        voice['voiceId'] = voices.first['id'];
        voice['voiceName'] = voices.first['name'];
      }
      ws.save();
    }
    await panel<void>(
      'Voice',
      (c, u) => [
        Text(
          api.configured ? 'ElevenLabs connected' : 'Not set up',
          style: label,
        ),
        if (api.configured) Text(creditCaption(), style: caption),
        if (error.isNotEmpty) Text(error, style: caption),
        if (api.configured && voices.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text('Voice', style: label.copyWith(fontSize: 14)),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            key: const ValueKey('elevenlabs-voice-picker'),
            initialValue: voices.any((v) => v['id'] == voice['voiceId'])
                ? '${voice['voiceId']}'
                : '${voices.first['id']}',
            isExpanded: true,
            itemHeight: null,
            menuMaxHeight: 360,
            borderRadius: BorderRadius.circular(14),
            dropdownColor: studioCard,
            decoration: InputDecoration(
              filled: true,
              fillColor: studioCard,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 12,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: studioLine),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: iris),
              ),
            ),
            selectedItemBuilder: (_) => [
              for (final v in voices)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '${v['name'] ?? ''}'.split(' - ').first.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            items: [
              for (final v in voices)
                DropdownMenuItem(
                  value: '${v['id']}',
                  child: Builder(
                    builder: (_) {
                      final name = '${v['name'] ?? ''}';
                      final parts = name.split(' - ');
                      final description = [
                        if (parts.length > 1) parts.skip(1).join(' - ').trim(),
                        if ('${v['accent'] ?? ''}'.trim().isNotEmpty)
                          '${v['accent']}'.trim(),
                      ].where((part) => part.isNotEmpty).join(' · ');
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            parts.first.trim(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: label.copyWith(fontWeight: FontWeight.w700),
                          ),
                          if (description.isNotEmpty)
                            Text(
                              description,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: caption,
                            ),
                        ],
                      );
                    },
                  ),
                ),
            ],
            onChanged: (value) {
              final selected = voices
                  .where((v) => '${v['id']}' == value)
                  .firstOrNull;
              if (selected == null) {
                return;
              }
              voice['voiceId'] = selected['id'];
              voice['voiceName'] = selected['name'];
              ws.save();
              u(() {});
            },
          ),
          const SizedBox(height: 16),
        ],
        if (api.configured) ...[
          Text('Voiceover quality', style: label.copyWith(fontSize: 14)),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            key: const ValueKey('elevenlabs-quality-picker'),
            initialValue:
                const [
                  'eleven_multilingual_v2',
                  'eleven_v3',
                  'eleven_flash_v2_5',
                ].contains(voice['model'])
                ? '${voice['model']}'
                : 'eleven_multilingual_v2',
            isExpanded: true,
            menuMaxHeight: 360,
            borderRadius: BorderRadius.circular(14),
            dropdownColor: studioCard,
            decoration: InputDecoration(
              filled: true,
              fillColor: studioCard,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 12,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: studioLine),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: iris),
              ),
            ),
            items: const [
              DropdownMenuItem(
                value: 'eleven_multilingual_v2',
                child: Text('Natural — Multilingual v2'),
              ),
              DropdownMenuItem(
                value: 'eleven_v3',
                child: Text('Most expressive — v3'),
              ),
              DropdownMenuItem(
                value: 'eleven_flash_v2_5',
                child: Text('Fastest — Flash v2.5'),
              ),
            ],
            onChanged: (value) {
              if (value == null) {
                return;
              }
              voice['model'] = value;
              ws.save();
              u(() {});
            },
          ),
        ],
        const SizedBox(height: 14),
        if (!api.configured)
          FilledButton(
            onPressed: () async {
              var input = '';
              final key = await panel<String>(
                'Add ElevenLabs key',
                (dialog, update) => [
                  const Text(
                    'The key is encrypted in the app vault and is never added to workspace data.',
                  ),
                  TextField(
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      labelText: 'API key (starts with sk_)',
                    ),
                    onChanged: (value) {
                      input = value;
                      update(() {});
                    },
                  ),
                  FilledButton(
                    onPressed: input.trim().isEmpty
                        ? null
                        : () => Navigator.pop(dialog, input.trim()),
                    child: const Text('Validate key'),
                  ),
                ],
              );
              if (key == null || key.isEmpty) {
                return;
              }
              try {
                final validation = await api.validateKey(key);
                if (validation['ok'] != true) {
                  error =
                      '${validation['error'] ?? 'ElevenLabs rejected the key.'}';
                } else {
                  await api.saveKey(key);
                  final accountResult = validation['account'];
                  account = accountResult is Map
                      ? Map<String, dynamic>.from(accountResult)
                      : <String, dynamic>{};
                  voices = (validation['voices'] as List? ?? const [])
                      .whereType<Map>()
                      .map((voice) => Map<String, dynamic>.from(voice))
                      .toList();
                  final note = '${validation['note'] ?? ''}';
                  creditsHidden = _missingUserRead(note);
                  error = creditsHidden ? '' : note;
                  final data = ws.data['voice'] as Map? ?? <String, dynamic>{};
                  data['account'] = account.isEmpty
                      ? null
                      : {
                          'tier': account['tier'],
                          'used': account['used'],
                          'limit': account['limit'],
                        };
                  if (voices.isNotEmpty) {
                    data['voiceId'] ??= voices.first['id'];
                    data['voiceName'] ??= voices.first['name'];
                  }
                  ws.data['voice'] = data;
                  ws.save();
                }
              } on FormatException catch (e) {
                error = e.message;
              } on ElevenLabsException catch (e) {
                error = e.message;
              } on SocketException {
                error = 'ElevenLabs could not be reached.';
              } on HttpException {
                error = 'ElevenLabs could not be reached.';
              } on TimeoutException {
                error = 'ElevenLabs could not be reached.';
              } on HandshakeException {
                error = 'ElevenLabs could not be reached.';
              } catch (e) {
                error = e.toString();
              }
              u(() {});
            },
            child: const Text('Add ElevenLabs key'),
          )
        else
          OutlinedButton(
            onPressed: () async {
              await api.removeKey();
              ws.save();
              account = {};
              voices = [];
              u(() {});
            },
            child: const Text('Remove key'),
          ),
        const SizedBox(height: 8),
        Text(
          'Voice changes apply to new voiceovers and the next call.',
          style: caption,
        ),
      ],
    );
  }

  Future<void> researchSourcesSettings() async {
    var connected =
        ctrl.vault.read(MonidClient.keyName)?.trim().isNotEmpty == true;
    await panel<void>('Research sources', (_, u) {
      Future<void> editKey({required bool replace}) async {
        var input = '';
        final candidate = await panel<String>(
          replace ? 'Replace Monid key' : 'Add Monid key',
          (dialog, update) => [
            const Text('The key is checked before it is saved.'),
            TextField(
              key: const ValueKey('monid-api-key-input'),
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'Monid API key'),
              onChanged: (value) {
                input = value;
                update(() {});
              },
            ),
            FilledButton(
              onPressed: input.trim().isEmpty
                  ? null
                  : () => Navigator.pop(dialog, input.trim()),
              child: const Text('Check and save'),
            ),
          ],
        );
        if (candidate == null || candidate.isEmpty) return;
        final checked = await ctrl.monid.inspect(
          '/free/youtube/search',
          keyOverride: candidate,
          useCache: false,
        );
        if (checked.outcome == MonidOutcome.ok) {
          ctrl.vault.write(MonidClient.keyName, candidate);
          ctrl.monid.setEnabled(true);
          connected = true;
          u(() {});
          tell('Monid key validated and saved.');
        } else {
          tell(checked.reason ?? 'Monid rejected this key.');
        }
      }

      Future<void> checkConnection() async {
        final result = await ctrl.monid.inspect(
          '/free/youtube/search',
          useCache: false,
        );
        u(() {});
        tell(
          result.outcome == MonidOutcome.ok
              ? 'Monid connection checked.'
              : result.reason ?? 'Monid connection could not be checked.',
        );
      }

      return [
        const Text(
          'Monid adds public YouTube, TikTok and Reddit lookups. It uses public research and free lookups only.',
        ),
        const SizedBox(height: 14),
        Text(connected ? 'Connected' : 'Not connected', style: label),
        const SizedBox(height: 14),
        if (!connected)
          FilledButton.icon(
            onPressed: () => unawaited(editKey(replace: false)),
            icon: const Icon(Icons.key_outlined),
            label: const Text('Add key'),
          )
        else ...[
          FilledButton.icon(
            onPressed: () => unawaited(checkConnection()),
            icon: const Icon(Icons.sync),
            label: const Text('Check connection'),
          ),
          OutlinedButton.icon(
            onPressed: () => unawaited(editKey(replace: true)),
            icon: const Icon(Icons.key_outlined),
            label: const Text('Replace key'),
          ),
          OutlinedButton.icon(
            onPressed: () {
              ctrl.monid.disconnect();
              connected = false;
              u(() {});
              tell('Monid disconnected.');
            },
            icon: const Icon(Icons.link_off_outlined),
            label: const Text('Disconnect'),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Use Monid when I ask for research'),
            value: !ctrl.monid.disabled,
            onChanged: (value) {
              ctrl.monid.setEnabled(value);
              u(() {});
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Allow scheduled checks to use Monid'),
            subtitle: Text(
              'Manual research always stays available',
              style: caption,
            ),
            value: ctrl.monid.scheduledEnabled,
            onChanged: (value) {
              ctrl.monid.setScheduledEnabled(value);
              u(() {});
            },
          ),
        ],
        TregSettingsCard(client: ctrl.treg),
      ];
    });
  }

  void settings() {
    Widget groupLabel(String text) => Padding(
      padding: const EdgeInsets.only(left: 4, top: 14, bottom: 6),
      child: Text(
        text.toUpperCase(),
        style: caption.copyWith(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.7,
          color: dim,
        ),
      ),
    );

    Widget groupCard(List<Widget> children) => Material(
      color: studioCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: studioLine),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (int i = 0; i < children.length; i++) ...[
            if (i > 0) Divider(height: 1, indent: 46, color: studioLine),
            children[i],
          ],
        ],
      ),
    );

    panel<void>(
      'Settings',
      (c, u) => [
        groupLabel('Accounts'),
        groupCard([
          choose(
            c,
            'AI accounts',
            'ChatGPT and Google',
            Icons.hub_outlined,
            modelSettings,
          ),
          choose(
            c,
            'Social accounts',
            'YouTube, X, LinkedIn, Instagram',
            Icons.manage_accounts_outlined,
            accountsDialog,
          ),
          choose(
            c,
            'Voice',
            !ElevenLabs(ctrl.vault, workspaceData: ws.data).configured
                ? 'Not set up'
                : (() {
                    final data = ws.data['voice'] as Map? ?? const {};
                    final account = data['account'] as Map? ?? const {};
                    return _voiceCredits(
                      account,
                      hidden:
                          account['used'] == null || account['limit'] == null,
                    );
                  })(),
            Icons.graphic_eq_outlined,
            () => unawaited(voiceSettings()),
          ),
          choose(
            c,
            'Research sources',
            'Monid · ${ctrl.vault.read(MonidClient.keyName)?.trim().isNotEmpty == true ? "Connected" : "Not connected"}',
            Icons.travel_explore,
            () => unawaited(researchSourcesSettings()),
          ),
        ]),
        groupLabel('Phone'),
        groupCard([
          choose(
            c,
            'Connect a phone',
            'Pair your phone with this workspace',
            Icons.phonelink,
            () => unawaited(pairPhone()),
          ),
        ]),
        groupLabel('Project engine'),
        AgyStudioCard(
          controller: ctrl,
          onOpenGoogleSignIn: () => unawaited(modelSettings()),
          onChanged: refresh,
        ),
        groupLabel('Safety'),
        groupCard([
          choose(
            c,
            'Approvals',
            'Publishing, spend, and deletes wait here',
            Icons.lock_outline,
            permissions,
          ),
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            title: const Text('Pause all work'),
            subtitle: Text(
              ctrl.allPaused
                  ? 'All work is paused.'
                  : 'Background work can run.',
              style: caption,
            ),
            value: ctrl.allPaused,
            onChanged: (paused) async {
              if (paused) {
                await ctrl.pauseAll();
              } else {
                ctrl.resumeAll();
              }
              u(() {});
            },
          ),
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            title: const Text('Auto-start private draft jobs'),
            subtitle: Text(
              ctrl.autoPrivateWork
                  ? 'Drafting requests in chat can start background private jobs.'
                  : 'Off: messages go straight to your AI model.',
              style: caption,
            ),
            value: ctrl.autoPrivateWork,
            onChanged: (enabled) {
              ctrl.autoPrivateWork = enabled;
              u(() {});
            },
          ),
        ]),
        groupLabel('App'),
        groupCard([
          choose(
            c,
            ctrl.updates.updateAvailable ? 'Update available' : 'Updates',
            'Version $creatorAgentVersion · Check GitHub Releases',
            Icons.system_update_alt,
            () => unawaited(updatesDialog(manual: true)),
          ),
          choose(
            c,
            'Export & erase',
            'Export without secrets · erase a project or everything',
            Icons.folder_zip_outlined,
            dataDialog,
          ),
        ]),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Creator Agent $creatorAgentVersion', style: caption),
            TextButton.icon(
              onPressed: troubleshootingDialog,
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              icon: const Icon(Icons.build_outlined, size: 14),
              label: const Text('Troubleshooting'),
            ),
          ],
        ),
      ],
    );
  }

  void troubleshootingDialog() {
    panel<void>(
      'Troubleshooting',
      (c, u) => [
        choose(
          c,
          'Restart',
          'Restart the local engine',
          Icons.restart_alt,
          () => unawaited(ctrl.restartEngine()),
        ),
        choose(
          c,
          'Copy logs',
          'Copy recent engine logs',
          Icons.copy_rounded,
          () {
            unawaited(
              Clipboard.setData(ClipboardData(text: ctrl.engineLogs())),
            );
            tell('Engine logs copied.');
          },
        ),
        choose(
          c,
          'Copy sanitized diagnostics',
          'Copy app and engine status without private chat text',
          Icons.bug_report_outlined,
          () {
            final diag = const JsonEncoder.withIndent('  ')
                .convert(ctrl.diagnostics());
            unawaited(Clipboard.setData(ClipboardData(text: diag)));
            tell('Sanitized diagnostics copied.');
          },
        ),
      ],
    );
  }

  void permissions() {
    panel<void>(
      'Permissions & audit log',
      (c, u) => [
        Text(
          'Publishing, replies, outreach, deletions, and spending require your approval every time. Sign-in keys are encrypted on this device and never included in exports.',
          style: small,
        ),
        gap,
        for (final s in [
          'Publishing & replies',
          'Spending & purchases',
          'Browser control',
          'Unrestricted shell / files',
          'Live voice',
          'Cloud computers',
          'Cloud sync',
        ])
          tile(
            s,
            s == 'Live voice'
                ? 'ElevenLabs handles conversation; the app manager handles requests. The API key stays in the vault; approvals never by voice.'
                : s == 'Cloud computers'
                ? 'Planned later · not in this upgrade'
                : s == 'Cloud sync'
                ? 'Gateway pairing · owner setup'
                : 'Off / approval required',
            Icons.lock_outline,
            null,
          ),
        const Divider(),
        Text('Recent audit events', style: label),
        gap,
        for (final a in ws.auditLog.take(15))
          tile(
            '${a["action"]} (${a["outcome"]})',
            '${a["actor"]} · ${clock(a["at"].toString())}${a["detail"] != null ? " · ${a["detail"]}" : ""}',
            Icons.history,
            null,
          ),
      ],
    );
  }

  void tools() {
    showDialog<void>(
      context: context,
      builder: (_) => ToolsHealthDialog(
        controller: ctrl,
        activeAgentId: project == null
            ? 'creator-manager'
            : agentIdForRoleIndex(agent),
        onOpenModels: modelSettings,
      ),
    );
  }

  Future<void> profile() async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => OnboardingDialog(workspace: ws, onSaved: refresh),
    );
  }

  Future<void> shortsPanel(Data p, {int initialTab = 0}) async {
    await showDialog<void>(
      context: context,
      builder: (dialog) => ShortsProductionPanel(
        onOpenUrl: (url) {
          Navigator.of(dialog).pop();
          openUrl(url);
        },
        workspace: ws,
        project: p,
        initialTab: initialTab,
        onChanged: () {
          refresh();
          // A checked source or added clip may be what the work waited for.
          ctrl.work.advance();
        },
        onAssembleVideo: video,
        onRenderHyperframes: () => unawaited(_triggerQuickRoleAction(p, 5)),
        onGenerateVoiceover: () => unawaited(_triggerQuickRoleAction(p, 4)),
        onGenerateCover: () => unawaited(_triggerQuickRoleAction(p, 6)),
        onAskProducer: () {
          enter(p, role: 4);
          unawaited(
            send(
              'Create a crisp 5-shot plan for "${p["name"]}" with visual framing, narration, captions, and durations, and save it using ca_set_shots.',
              true,
            ),
          );
        },
      ),
    );
  }

  Future<void> roleSettings() async {
    final roleIdx = agent;
    String guidance = ws.roleNoteFor(roleIdx);
    String overrideModel = ws.roleModelFor(roleIdx);
    final ok = await panel<bool>(
      '${roles[roleIdx]} settings',
      (c, u) => [
        Text(duties[roleIdx], style: small),
        gap,
        field(
          'Role guidance notes (injected into this role’s scope)',
          (s) => guidance = s,
          initial: guidance,
          lines: 3,
        ),
        field(
          'Preferred model label (optional note)',
          (s) => overrideModel = s,
          initial: overrideModel,
        ),
        Text(
          'Scope: strictly confined to this project’s data, milestones, tasks, and sources. No shell, file deletion, or publishing access.',
          style: caption,
        ),
        gap,
        FilledButton(
          onPressed: () => Navigator.pop(c, true),
          child: const Text('Save role settings'),
        ),
      ],
    );
    if (ok == true) {
      ws.setRoleNote(roleIdx, guidance);
      ws.setRoleModel(roleIdx, overrideModel);
      refresh();
    }
  }

  Future<void> metrics([int tab = 0]) async {
    await showDialog<void>(
      context: context,
      builder: (_) => ChannelReviewPanel(
        workspace: ws,
        initialTab: tab,
        pickPicture: Platform.isWindows
            ? AttachmentService(dataDir: ctrl.dataDir).pickPath
            : null,
        onChanged: refresh,
        onProblem: (r) => unawaited(reportWrongPostDialog(r)),
        onPostSummary: (summary) {
          go(Scene.chat);
          ws.add('home', summary, source: 'Channel review', origin: 'local');
          refresh();
        },
        onDraftReply: (f) {
          go(Scene.chat);
          final fixing = ws.tasks.any(
            (t) => t['id'] == f['taskId'] && t['done'] != true,
          );
          input.text =
              'Draft a short reply to this ${f["channel"]} ${f["kind"]} for me to send myself: "${f["text"]}". '
              '${fixing ? 'It is on my task list, so you may say I am looking into it.' : 'Do not say that I am working on it.'}';
          focus.requestFocus();
        },
      ),
    );
  }

  Future<void> attachFile() async {
    final service = AttachmentService(
      dataDir: ctrl.dataDir,
      toolkit: ctrl.toolkit,
    );
    final path = await service.pickPath();
    if (path == null || path.isEmpty) {
      tell('No file selected.');
      return;
    }
    final ingested = await service.ingest(
      path,
      projectId: project?['id']?.toString(),
    );
    if (ingested['ok'] != true) {
      tell(ingested['error']?.toString() ?? 'Could not attach that file.');
      return;
    }
    ws.recordAttachment(
      name: ingested['name'].toString(),
      path: ingested['path'].toString(),
      projectId: project?['id']?.toString(),
      bytes: (ingested['bytes'] as num?)?.toInt() ?? 0,
    );
    ws.save();
    input.text = AttachmentService.composePrompt(input.text.trim(), ingested);
    tell('Attached ${ingested["name"]}. Review the text, then send.');
    refresh();
  }

  void ideasDialog() {
    ws.refreshIdeas();
    ws.save();
    panel<void>(
      'Ideas',
      (c, u) => [
        Text(ws.capacityNote(), style: small),
        gap,
        if (ws.openIdeas.isEmpty)
          Text(
            'No open ideas yet. The manager will suggest next moves from your goals and work.',
            style: small,
          ),
        for (final idea in ws.openIdeas.take(8))
          pane(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(idea['title'].toString(), style: label),
                Text(idea['reason'].toString(), style: small),
                Wrap(
                  spacing: 6,
                  children: [
                    TextButton(
                      onPressed: () {
                        final refused = ws.acceptIdea(idea).refused;
                        if (refused != null) {
                          tell(refused);
                          u(() {});
                          return;
                        }
                        Navigator.pop(c);
                        refresh();
                      },
                      child: const Text('Accept'),
                    ),
                    TextButton(
                      onPressed: () {
                        input.text =
                            'Adapt this idea: ${idea["title"]}. ${idea["reason"]}';
                        ws.setIdeaStatus(idea['id'].toString(), 'adapted');
                        ws.save();
                        Navigator.pop(c);
                        refresh();
                      },
                      child: const Text('Adapt'),
                    ),
                    TextButton(
                      onPressed: () {
                        ws.setIdeaStatus(idea['id'].toString(), 'saved');
                        ws.save();
                        u(() {});
                      },
                      child: const Text('Save'),
                    ),
                    TextButton(
                      onPressed: () {
                        ws.setIdeaStatus(idea['id'].toString(), 'dismissed');
                        ws.save();
                        u(() {});
                      },
                      child: const Text('Dismiss'),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  void accountsDialog() {
    const names = {
      'youtube': 'YouTube',
      'x': 'X',
      'linkedin': 'LinkedIn',
      'instagram': 'Instagram',
      'tiktok': 'TikTok',
      'threads': 'Threads',
      'facebook': 'Facebook',
    };
    const icons = {
      'youtube': Icons.play_circle_outline,
      'x': Icons.alternate_email,
      'linkedin': Icons.work_outline,
      'instagram': Icons.camera_alt_outlined,
      'tiktok': Icons.music_note_outlined,
      'threads': Icons.forum_outlined,
      'facebook': Icons.people_alt_outlined,
    };
    const browserUrls = {
      'youtube': 'https://www.youtube.com',
      'x': 'https://x.com',
      'linkedin': 'https://www.linkedin.com',
      'instagram': 'https://www.instagram.com/accounts/login/',
      'tiktok': 'https://www.tiktok.com/login',
      'threads': 'https://www.threads.com/login/',
      'facebook': 'https://www.facebook.com/login',
    };
    final waiting = <String>{};
    final browserStatus = <String, bool>{};
    final browserChecks = <String>{};
    var browserSleeping = false;
    panel<void>('Accounts', (c, u) {
      final client = ctrl.bridge?.browser;
      final projectId = project?['id']?.toString() ?? 'home';
      final role = roleAgentIds[agent.clamp(0, roleAgentIds.length - 1)];
      final gateways = PublishingService.providers.toSet();
      final hasApiGateway =
          ctrl.publishing.simulate ||
          (ctrl.gateway.configured && !ctrl.gateway.companionOnly);

      void checkSaved(String provider) {
        if (client == null || !browserChecks.add(provider)) return;
        final ask = {'projectId': projectId, 'role': role, 'site': provider};
        final key = _signInKey(client, ask);
        unawaited(
          client
              .call({
                'projectId': projectId,
                'role': role,
                'fromAgent': false,
                'action': 'signed_in',
                'site': provider,
              }, allowLazyStart: false)
              .then((status) {
                if (status['ok'] != true || !status.containsKey('signedIn')) {
                  if (!client.isRunning && c.mounted) {
                    u(() => browserSleeping = true);
                  }
                  return;
                }
                browserSleeping = false;
                final ok = status['signedIn'] == true;
                final all = Map<String, dynamic>.from(
                  ws.data['signIns'] as Map? ?? const {},
                );
                if (ok && all[key] != true) {
                  all[key] = true;
                  ws.data['signIns'] = all;
                  ws.save();
                } else if (!ok && all.containsKey(key)) {
                  all.remove(key);
                  ws.data['signIns'] = all;
                  ws.save();
                }
                if (c.mounted) u(() => browserStatus[provider] = ok);
              }),
        );
      }

      bool isBrowserSignedIn(String provider) {
        final ask = {'projectId': projectId, 'role': role, 'site': provider};
        final key = client == null ? null : _signInKey(client, ask);
        final saved = key != null && (ws.data['signIns'] as Map?)?[key] == true;
        checkSaved(provider);
        return browserStatus[provider] ?? saved;
      }

      Future<void> startBrowserSignIn(String provider) async {
        final name = names[provider]!;
        if (client == null || !Platform.isWindows) {
          if (c.mounted) Navigator.pop(c);
          _showBrowser(url: browserUrls[provider]);
          return;
        }
        final ask = {'projectId': projectId, 'role': role, 'site': provider};
        if (c.mounted) u(() => waiting.add(provider));
        final saved = await _signInInBrowser(
          client,
          provider,
          name,
          ask,
          projectId: projectId,
          role: role,
          labels: names,
        );
        waiting.remove(provider);
        if (saved != null) browserStatus.addAll(saved);
        if (c.mounted) u(() {});
      }

      String savedHandle(String provider) {
        final handles = ws.profile['handles'];
        if (handles is Map) {
          final v = handles[provider]?.toString().trim() ?? '';
          if (v.isNotEmpty) return v;
        }
        if (provider == 'youtube') {
          return ws.profile['youtube']?.toString().trim() ?? '';
        }
        return '';
      }

      String? openUrlFor(String provider) {
        final raw = savedHandle(provider);
        if (raw.isEmpty) return browserUrls[provider];
        final parsed = Uri.tryParse(raw);
        if (parsed != null &&
            const {'http', 'https'}.contains(parsed.scheme) &&
            parsed.host.isNotEmpty &&
            parsed.userInfo.isEmpty) {
          return parsed.toString();
        }
        final clean = raw.replaceFirst(RegExp(r'^@'), '').trim();
        if (clean.isEmpty || RegExp(r'\s').hasMatch(clean)) {
          return browserUrls[provider];
        }
        return switch (provider) {
          'youtube' => 'https://www.youtube.com/@$clean',
          'x' => 'https://x.com/$clean',
          'linkedin' => 'https://www.linkedin.com/in/$clean',
          'instagram' => 'https://www.instagram.com/$clean/',
          'tiktok' => 'https://www.tiktok.com/@$clean',
          'threads' => 'https://www.threads.com/@$clean',
          'facebook' => 'https://www.facebook.com/$clean',
          _ => browserUrls[provider],
        };
      }

      Future<void> editHandlesDialog(StateSetter updateAccounts) async {
        const order = [
          'youtube',
          'x',
          'linkedin',
          'instagram',
          'tiktok',
          'threads',
          'facebook',
        ];
        const hints = {
          'youtube': 'https://www.youtube.com/@yourchannel or @yourchannel',
          'x': '@yourhandle',
          'linkedin': 'https://www.linkedin.com/in/yourname',
          'instagram': '@yourhandle',
          'tiktok': '@yourhandle',
          'threads': '@yourhandle',
          'facebook': 'https://www.facebook.com/yourpage',
        };
        final fields = {
          for (final p in order) p: TextEditingController(text: savedHandle(p)),
        };
        String? error;
        try {
          final saved = await showDialog<bool>(
            context: c,
            builder: (ctx) => StatefulBuilder(
              builder: (ctx, setDlg) => AlertDialog(
                backgroundColor: shade,
                title: Text('My channels & handles', style: label),
                content: SizedBox(
                  width: 440,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Public profile links or @handles only — never passwords or tokens. Saved once and shared with Main Chat and every Project Manager.',
                          style: small,
                        ),
                        if (error != null) ...[
                          const SizedBox(height: 8),
                          Text(error!, style: caption.copyWith(color: coral)),
                        ],
                        const SizedBox(height: 10),
                        for (final p in order) ...[
                          TextField(
                            controller: fields[p],
                            decoration: InputDecoration(
                              labelText: names[p],
                              hintText: hints[p],
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () {
                      final next = <String, dynamic>{};
                      for (final p in order) {
                        final v = fields[p]!.text.trim();
                        if (v.isEmpty) continue;
                        if (ctrl.isBlockedContent(v)) {
                          setDlg(
                            () => error =
                                '${names[p]} contains a private word or possible secret.',
                          );
                          return;
                        }
                        final parsed = Uri.tryParse(v);
                        if (v.contains('://') &&
                            (parsed == null ||
                                !const {'http', 'https'}.contains(
                                  parsed.scheme,
                                ) ||
                                parsed.host.isEmpty ||
                                parsed.userInfo.isNotEmpty)) {
                          setDlg(
                            () => error =
                                'Enter a valid https:// link or @handle for ${names[p]}.',
                          );
                          return;
                        }
                        next[p] = v;
                      }
                      ws.profile['handles'] = next;
                      if (next.containsKey('youtube')) {
                        ws.profile['youtube'] = next['youtube'];
                      } else {
                        ws.profile.remove('youtube');
                      }
                      ws.save();
                      refresh();
                      Navigator.pop(ctx, true);
                    },
                    child: const Text('Save handles'),
                  ),
                ],
              ),
            ),
          );
          if (saved == true && c.mounted) {
            updateAccounts(() {});
            tell('Public channels saved across Main Chat and all projects.');
          }
        } finally {
          for (final ctrlField in fields.values) {
            ctrlField.dispose();
          }
        }
      }

      Widget handlesCard() {
        final entries = [
          for (final p in const [
            'youtube',
            'x',
            'linkedin',
            'instagram',
            'tiktok',
            'threads',
            'facebook',
          ])
            if (savedHandle(p).isNotEmpty) '${names[p]}: ${savedHandle(p)}',
        ];
        return pane(
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('My channels & handles', style: label),
                    const SizedBox(height: 3),
                    Text(
                      entries.isEmpty
                          ? 'Add your public links or @handles once so Main Chat and every Project Manager know your accounts.'
                          : entries.join(' · '),
                      style: small,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () => unawaited(editHandlesDialog(u)),
                child: Text(entries.isEmpty ? 'Add handles' : 'Edit handles'),
              ),
            ],
          ),
          color: studioCard,
        );
      }

      Widget gatewayRow(String provider) {
        final account = ctrl.publishing.accountFor(provider);
        final connected = account['status'] == 'connected';
        final name = names[provider]!;
        final identity = account['identity']?.toString() ?? '';
        final handle = savedHandle(provider);
        if (!connected && !hasApiGateway) {
          final signedIn = isBrowserSignedIn(provider);
          final liveKnown = browserStatus.containsKey(provider);
          final stateText = signedIn
              ? (liveKnown || !browserSleeping
                    ? 'Signed in · Saved on this PC'
                    : 'Saved on last check · browser sleeping')
              : (liveKnown || !browserSleeping
                    ? 'Not signed in'
                    : 'Not verified · browser sleeping');
          return tile(
            name,
            waiting.contains(provider)
                ? 'Sign in in the browser window, then close it…'
                : handle.isEmpty
                ? stateText
                : '$handle · $stateText',
            icons[provider]!,
            null,
            trailing: OutlinedButton(
              onPressed: waiting.contains(provider)
                  ? null
                  : () {
                      if (signedIn) {
                        Navigator.pop(c);
                        _showBrowser(url: openUrlFor(provider));
                      } else {
                        unawaited(startBrowserSignIn(provider));
                      }
                    },
              child: Text(
                waiting.contains(provider)
                    ? 'Waiting…'
                    : signedIn
                    ? 'Open browser'
                    : 'Sign in',
              ),
            ),
          );
        }
        return tile(
          name,
          waiting.contains(provider)
              ? 'Finish signing in in your browser…'
              : connected
              ? '${identity.isEmpty ? "Connected" : identity} · ${account["canPublish"] == true ? "can publish with approval" : "read only"}'
              : 'Not connected',
          icons[provider]!,
          null,
          trailing: OutlinedButton(
            onPressed: waiting.contains(provider)
                ? null
                : () async {
                    if (connected) {
                      final yes = await confirm(
                        'Disconnect $name?',
                        'Scheduled posts for $name will pause until you connect it again.',
                        'Disconnect',
                      );
                      if (!yes) return;
                      await ctrl.publishing.revoke(provider);
                      tell('$name is disconnected.');
                    } else {
                      u(() => waiting.add(provider));
                      await _connectAccount(provider, name);
                      waiting.remove(provider);
                    }
                    if (c.mounted) u(() {});
                  },
            child: Text(connected ? 'Disconnect' : 'Connect'),
          ),
        );
      }

      Widget browserRow(String provider) {
        final name = names[provider]!;
        final icon = icons[provider]!;
        final signedIn = isBrowserSignedIn(provider);
        final liveKnown = browserStatus.containsKey(provider);
        final handle = savedHandle(provider);
        final stateText = signedIn
            ? (liveKnown || !browserSleeping
                  ? 'Signed in · Saved on this PC'
                  : 'Saved on last check · browser sleeping')
            : (liveKnown || !browserSleeping
                  ? 'Not signed in'
                  : 'Not verified · browser sleeping');
        return tile(
          name,
          waiting.contains(provider)
              ? 'Sign in in the browser window, then close it…'
              : handle.isEmpty
              ? stateText
              : '$handle · $stateText',
          icon,
          null,
          trailing: OutlinedButton(
            onPressed: waiting.contains(provider)
                ? null
                : () {
                    if (signedIn) {
                      Navigator.pop(c);
                      _showBrowser(url: openUrlFor(provider));
                    } else {
                      unawaited(startBrowserSignIn(provider));
                    }
                  },
            child: Text(
              waiting.contains(provider)
                  ? 'Waiting…'
                  : signedIn
                  ? 'Open browser'
                  : 'Sign in through the browser',
            ),
          ),
        );
      }

      Widget sharedSignInsCard() => pane(
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Share across all projects', style: label),
                  const SizedBox(height: 3),
                  Text(
                    client!.shared
                        ? 'Your browser sign-ins on this PC are shared across Main Chat and all projects.'
                        : 'Sign-ins are kept separate per project. Turn this on to reuse them across all projects and enable project uploads.',
                    style: small,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Switch(
              value: client.shared,
              onChanged: (enabled) async {
                await client.useShared(enabled);
                browserStatus.clear();
                browserChecks.clear();
                if (c.mounted) u(() {});
                tell(
                  enabled
                      ? 'Shared browser sign-ins turned on for all projects.'
                      : 'Browser sign-ins are now kept separate per project.',
                );
              },
            ),
          ],
        ),
        color: studioCard,
      );

      Widget gatewayNotice() => pane(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Optional: Direct auto-posting', style: label),
            const SizedBox(height: 4),
            Text(
              'Your browser sign-ins above are saved on this PC (passwords stay in the browser). You do not need a server to use them. Direct one-click posting without opening the browser is optional and needs your own online server with official YouTube, X, or LinkedIn developer keys.',
              style: small,
            ),
            gap,
            OutlinedButton(
              onPressed: () {
                Navigator.pop(c);
                unawaited(pairPhone());
              },
              child: const Text('Set up optional server'),
            ),
          ],
        ),
        color: studioCard,
      );

      List<Widget> accountRows(List<String> providers) => [
        for (final provider in providers)
          if (gateways.contains(provider))
            gatewayRow(provider)
          else
            browserRow(provider),
      ];

      final projectNames = <String, String>{
        for (final p in ws.active)
          if (p['id'] != null)
            p['id'].toString(): p['title']?.toString() ?? p['id'].toString(),
      };
      return [
        const Text(
          'Posting and replies require your approval. Saved stats use local records and imports, not live dashboard access. Public research never uses your personal accounts.',
        ),
        gapLg,
        handlesCard(),
        gapLg,
        if (client != null && Platform.isWindows) ...[
          sharedSignInsCard(),
          gapLg,
        ],
        if (project != null) ...[
          ProjectDestinationSelector(
            store: ctrl.socialAccounts,
            research: ctrl.bridge?.research,
            workspaceId: projectId,
            onChanged: () {
              if (c.mounted) u(() {});
            },
          ),
          gapLg,
        ],
        if (ctrl.socialAccounts.connections.isNotEmpty) ...[
          SocialAccountsArea(
            store: ctrl.socialAccounts,
            projectNames: projectNames,
            currentWorkspaceId: project?['id']?.toString(),
            onOpenDedicatedSignIn: (connection) {
              Navigator.pop(c);
              _showBrowser(url: browserUrls[connection.provider]);
            },
            onChanged: () {
              if (c.mounted) u(() {});
            },
          ),
          gapLg,
        ],
        ...accountRows(const ['youtube', 'x', 'linkedin', 'instagram']),
        gap,
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 6),
          child: Text('More apps', style: label),
        ),
        ...accountRows(const ['tiktok', 'threads', 'facebook']),
        if (client != null && Platform.isWindows) ...[
          gap,
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              Builder(
                builder: (_) {
                  final missing = const [
                    'youtube',
                    'x',
                    'linkedin',
                    'instagram',
                    'tiktok',
                    'threads',
                    'facebook',
                  ].where((p) => !isBrowserSignedIn(p)).toList();
                  if (missing.isEmpty) return const SizedBox.shrink();
                  return FilledButton.icon(
                    onPressed: waiting.isNotEmpty
                        ? null
                        : () {
                            u(() => waiting.addAll(missing));
                            unawaited(
                              _signInInBrowser(
                                client,
                                missing.first,
                                names[missing.first]!,
                                {
                                  'projectId': projectId,
                                  'role': role,
                                  'site': missing.first,
                                },
                                projectId: projectId,
                                role: role,
                                sites: missing,
                                labels: names,
                              ).then((results) {
                                waiting.removeAll(missing);
                                if (results != null) {
                                  browserStatus.addAll(results);
                                }
                                if (c.mounted) u(() {});
                              }),
                            );
                          },
                    icon: const Icon(Icons.login_rounded, size: 16),
                    label: Text(
                      waiting.isNotEmpty
                          ? 'Waiting for browser…'
                          : 'Sign in to ${missing.length} remaining in 1 window',
                    ),
                  );
                },
              ),
              OutlinedButton.icon(
                onPressed: waiting.isNotEmpty
                    ? null
                    : () async {
                        u(() => waiting.add('__check__'));
                        final results = await _syncAllBrowserSignIns(
                          client,
                          projectId: projectId,
                          role: role,
                        );
                        waiting.remove('__check__');
                        if (results != null) {
                          browserSleeping = false;
                          browserStatus.addAll(results);
                        }
                        if (c.mounted) u(() {});
                        if (results != null) {
                          final active = results.entries
                              .where((e) => e.value && names.containsKey(e.key))
                              .map((e) => names[e.key]!)
                              .toList();
                          tell(
                            active.isEmpty
                                ? 'No saved logins found yet.'
                                : 'Saved logins found: ${active.join(', ')}.',
                          );
                        }
                      },
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Check saved logins'),
              ),
              OutlinedButton.icon(
                onPressed: waiting.isNotEmpty
                    ? null
                    : () async {
                        final signedIn = const [
                          'youtube',
                          'x',
                          'linkedin',
                          'instagram',
                          'tiktok',
                          'threads',
                          'facebook',
                        ].where((p) => isBrowserSignedIn(p)).toList();
                        if (signedIn.isEmpty) {
                          tell('Sign in to at least one account first.');
                          return;
                        }
                        u(() => waiting.add('__sync__'));
                        final results = <String,dynamic>{};
                        for (final site in signedIn) {
                          if (!mounted || !c.mounted) return;
                          final response = await client.call({
                            'projectId': client.shared ? 'home' : projectId,
                            'role': client.shared ? 'creator-manager' : role,
                            'fromAgent': false,
                            'action': 'sync_analytics',
                            'sites': [site],
                          }, timeout: const Duration(seconds: 52));
                          results[site] = (response['sites'] as Map?)?[site] ??
                            {'ok':false, 'reason':'Dashboard could not be read. Check the browser.'};
                        }
                        final res = <String,dynamic>{'ok':true,'sites':results};
                        waiting.remove('__sync__');
                        if (c.mounted) u(() {});
                        if (!mounted) return;
                        if (res['ok'] != true || res['sites'] is! Map) {
                          tell(res['error']?.toString() ?? 'Could not read dashboard pages.');
                          return;
                        }
                        final rawSites = res['sites'] as Map;
                        final ready = <String, Map<String, dynamic>>{};
                        final failedNotes = <String>[];
                        for (final p in signedIn) {
                          final entry = rawSites[p];
                          if (entry is! Map) continue;
                          if (entry['ok'] == true && entry['lines'] is List) {
                            final lines = (entry['lines'] as List)
                                .map((l) => l.toString().trim())
                                .where((l) => l.isNotEmpty && !ctrl.isBlockedContent(l))
                                .toList();
                            if (lines.isNotEmpty) {
                              ready[p] = {
                                'capturedAt': entry['capturedAt']?.toString() ?? res['capturedAt']?.toString() ?? '',
                                'title': entry['title']?.toString() ?? names[p] ?? p,
                                'lines': lines,
                              };
                            }
                          } else {
                            failedNotes.add(
                              '${names[p] ?? p}: ${entry['reason']?.toString() ?? 'unavailable'}',
                            );
                          }
                        }
                        if (ready.isEmpty) {
                          tell(
                            failedNotes.isEmpty
                                ? 'No readable dashboard text found.'
                                : failedNotes.join(' · '),
                          );
                          return;
                        }
                        if (!c.mounted) return;
                        final approve = await showDialog<bool>(
                          context: c,
                          builder: (ctx) => AlertDialog(
                            backgroundColor: shade,
                            title: Text('Save analytics snapshot?', style: label),
                            content: SizedBox(
                              width: 480,
                              child: SingleChildScrollView(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Read-only text captured from your signed-in browser (no cookies or passwords). Confirm to share this snapshot with Main Chat and every Project Manager.',
                                      style: small,
                                    ),
                                    if (failedNotes.isNotEmpty) ...[
                                      const SizedBox(height: 8),
                                      Text(
                                        failedNotes.join('\n'),
                                        style: caption.copyWith(color: amber),
                                      ),
                                    ],
                                    for (final entry in ready.entries) ...[
                                      const SizedBox(height: 12),
                                      Text(
                                        '${names[entry.key] ?? entry.key} · ${entry.value['title']}',
                                        style: label,
                                      ),
                                      const SizedBox(height: 4),
                                      SelectableText(
                                        (entry.value['lines'] as List).take(12).join('\n'),
                                        style: caption,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(ctx, false),
                                child: const Text('Discard'),
                              ),
                              FilledButton(
                                onPressed: () => Navigator.pop(ctx, true),
                                child: const Text('Save snapshot for agents'),
                              ),
                            ],
                          ),
                        );
                        if (approve == true) {
                          final existing = Map<String, dynamic>.from(
                            ws.data['analyticsSnapshots'] as Map? ?? const {},
                          );
                          existing.addAll(ready);
                          ws.data['analyticsSnapshots'] = existing;
                          ws.save();
                          refresh();
                          if (c.mounted) u(() {});
                          tell(
                            'Saved analytics snapshot for ${ready.keys.map((k) => names[k] ?? k).join(', ')}.',
                          );
                        }
                      },
                icon: const Icon(Icons.insights_outlined, size: 16),
                label: Text(
                  waiting.contains('__sync__')
                      ? 'Reading dashboards…'
                      : 'Sync analytics (read-only)',
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (browserSleeping && browserStatus.isEmpty) ...[
            Text(
              'Browser is sleeping — showing last saved login state. Click Check saved logins to refresh live.',
              style: caption,
            ),
            const SizedBox(height: 4),
          ],
          Text(
            'Ask Main Chat, a Project Manager or an enabled Researcher to check your analytics. Shared sign-ins let them read the active dashboard on this PC. Only the figures and dates go to your chat model. For a kept draft, choose Post in browser and confirm on the site.',
            style: small,
          ),
          if (ws.data['analyticsSnapshots'] is Map &&
              (ws.data['analyticsSnapshots'] as Map).isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(
                  'Saved dashboard snapshots: '
                  '${(ws.data['analyticsSnapshots'] as Map).keys.map((k) => names[k.toString()] ?? k.toString()).join(', ')}',
                  style: caption,
                ),
                TextButton(
                  onPressed: () {
                    ws.data.remove('analyticsSnapshots');
                    ws.save();
                    refresh();
                    if (c.mounted) u(() {});
                    tell('Saved dashboard snapshots cleared.');
                  },
                  child: const Text('Clear snapshots'),
                ),
              ],
            ),
          ],
        ],
        if ((!ctrl.gateway.configured || ctrl.gateway.companionOnly) &&
            !ctrl.publishing.simulate) ...[
          gapLg,
          gatewayNotice(),
        ],
        gapLg,
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () {
                Navigator.pop(c);
                metrics();
              },
              icon: const Icon(Icons.insights_outlined, size: 16),
              label: const Text('Your channel results'),
            ),
            OutlinedButton.icon(
              onPressed: () {
                Navigator.pop(c);
                postingRulesDialog();
              },
              icon: const Icon(Icons.rule_rounded, size: 16),
              label: const Text('Posting rules'),
            ),
          ],
        ),
      ];
    });
  }

  Future<void> _connectAccount(String provider, String name) async {
    final res = await ctrl.publishing.connect(provider);
    if (res['ok'] != true) {
      tell(res['error']?.toString() ?? 'Could not start the $name sign-in.');
      return;
    }
    final url = res['url']?.toString();
    if (url == null) {
      tell('$name is connected.');
      return;
    }
    // Google refuses sign-in inside controlled browsers, so use the normal one.
    if (Platform.isWindows) {
      unawaited(DesktopShell.openExternal(url));
    } else {
      await Clipboard.setData(ClipboardData(text: url));
      tell('Sign-in link copied. Open it in your browser to connect $name.');
    }
    final state = res['state']?.toString();
    if (state == null) return;
    final done = await ctrl.publishing.finishConnect(provider, state);
    tell(
      done['ok'] == true
          ? '$name is connected.'
          : (done['error']?.toString() ?? '$name sign-in is not finished yet.'),
    );
  }

  Future<Map<String, bool>?> _syncAllBrowserSignIns(
    BrowserServiceClient client, {
    required String projectId,
    required String role,
  }) async {
    final target = {
      'projectId': projectId,
      'role': role,
      'fromAgent': false,
    };
    final check = await client.call({...target, 'action': 'signed_in_all'});
    if (!mounted) return null;
    if (check['ok'] != true || check['sites'] is! Map) {
      tell(check['error']?.toString() ?? 'Could not check saved logins.');
      return null;
    }
    final raw = check['sites'] as Map;
    final results = <String, bool>{
      for (final entry in raw.entries)
        entry.key.toString(): entry.value == true,
    };
    final all = Map<String, dynamic>.from(
      ws.data['signIns'] as Map? ?? const {},
    );
    for (final entry in results.entries) {
      final key = _signInKey(client, {
        'projectId': projectId,
        'role': role,
        'site': entry.key,
      });
      if (entry.value) {
        all[key] = true;
      } else {
        all.remove(key);
      }
    }
    ws.data['signIns'] = all;
    ws.save();
    refresh();
    return results;
  }

  Future<Map<String, bool>?> _signInInBrowser(
    BrowserServiceClient client,
    String provider,
    String name,
    Map<String, dynamic> ask, {
    required String projectId,
    required String role,
    List<String>? sites,
    Map<String, String> labels = const {},
  }) async {
    final target = {
      'projectId': projectId,
      'role': role,
      'fromAgent': false,
    };
    final multi = sites != null && sites.length > 1;
    final res = await client.call({
      ...target,
      'action': 'sign_in',
      if (multi) 'sites': sites else 'site': provider,
    });
    if (!mounted) return null;
    if (res['ok'] != true || res['signInOpen'] != true) {
      tell(
        res['error']?.toString() ?? 'Could not open the $name sign-in window.',
      );
      return null;
    }
    tell(
      multi
          ? 'Sign in to any tabs you want in the browser window, then close it once to save all of them.'
          : 'Sign in to $name in the browser window that opened, then close it to save.',
    );
    for (var i = 0; i < 150 && mounted; i++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted) return null;
      final status = await client.call({...target, 'action': 'status'});
      if (!mounted) return null;
      if (status['ok'] != true || status['signInOpen'] == true) continue;
      final results = await _syncAllBrowserSignIns(
        client,
        projectId: projectId,
        role: role,
      );
      if (!mounted || results == null) return null;
      final savedNames = results.entries
          .where((e) => e.value && labels.containsKey(e.key))
          .map((e) => labels[e.key]!)
          .toList();
      if (multi) {
        tell(
          savedNames.isEmpty
              ? 'No sign-ins were found. Try again and close the window after signing in.'
              : 'Saved on this PC: ${savedNames.join(', ')}.',
        );
      } else {
        final ok = results[provider] == true;
        tell(
          ok
              ? (savedNames.length > 1
                  ? 'Saved on this PC: ${savedNames.join(', ')}.'
                  : '$name sign-in saved on this PC.')
              : 'No $name sign-in was found. Try again and close the window after signing in.',
        );
      }
      return results;
    }
    return null;
  }

  Future<void> dataDialog() async {
    final p = project;
    final danger = OutlinedButton.styleFrom(
      foregroundColor: coral,
      side: BorderSide(color: coral.withValues(alpha: .35)),
    );
    await panel<void>(
      'Export & erase',
      (c, u) => [
        Text('Export', style: label),
        const SizedBox(height: 4),
        Text(
          'Save a copy of your workspace as a file. Sign-in keys are not included.',
          style: small,
        ),
        gap,
        FilledButton(
          onPressed: () async {
            final file = await Operations.exportWorkspace(ws, ctrl.dataDir);
            tell('Exported ${file.path}');
          },
          child: const Text('Export workspace'),
        ),
        gapLg,
        const Divider(),
        gap,
        if (restorePoints(ctrl.dataDir) case final points
            when points.isNotEmpty) ...[
          Text('Restore', style: label),
          const SizedBox(height: 4),
          Text(
            'Go back to a copy the app made before an upgrade. Work added since then is set aside, not deleted.',
            style: small,
          ),
          gap,
          for (final point in points.take(3))
            OutlinedButton(
              onPressed: () async {
                final yes = await confirm(
                  'Restore this backup?',
                  '${restoreLabel(point)}. Creator Agent switches to it the next time it starts. Things you asked it to forget stay forgotten.',
                  'Restore',
                );
                if (!yes) return;
                try {
                  prepareRestore(ctrl.dataDir, point);
                  tell(
                    'Quit Creator Agent from the tray and open it again to finish restoring.',
                  );
                } on UpgradeException catch (e) {
                  tell(e.message);
                }
              },
              child: Text(restoreLabel(point)),
            ),
          gapLg,
          const Divider(),
          gap,
        ],
        Text('Erase', style: label),
        const SizedBox(height: 4),
        Text(
          'Erased work cannot be recovered. Export a copy first if you may need it.',
          style: small,
        ),
        gap,
        if (p != null) ...[
          OutlinedButton(
            style: danger,
            onPressed: () async {
              final yes = await confirm(
                'Erase ${p["name"]}?',
                'This removes the project with its chats, tasks, drafts and memories. Files it made stay in their folders, and backups made earlier still contain it. Google or OpenAI may still keep older messages.',
                'Erase project',
              );
              if (!yes || !c.mounted) return;
              Navigator.pop(c);
              await ctrl.erase(p['id'].toString());
              go(Scene.list);
              tell('Project erased from this device.');
            },
            child: Text('Erase ${clip(p["name"].toString(), 40)}'),
          ),
          gap,
        ],
        OutlinedButton(
          style: danger,
          onPressed: () async {
            final yes = await confirm(
              'Erase everything?',
              'This removes every project, chat, task, draft and memory, and the backups. Saved sign-ins and files you made or exported stay. Google or OpenAI may still keep older messages.',
              'Erase everything',
            );
            if (!yes || !c.mounted) return;
            Navigator.pop(c);
            await ctrl.erase();
            go(Scene.chat);
            tell('Local workspace erased.');
          },
          child: const Text('Erase everything'),
        ),
      ],
    );
  }
}
