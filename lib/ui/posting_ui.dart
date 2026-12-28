part of '../main.dart';

extension _PostingUi on _DeskState {
  void postingRulesDialog() {
    panel<void>('Posting rules', (c, u) {
      final rules = ws.postingRules;
      return [
        Text(
          'By default, every post needs your approval. A rule lets routine text posts from the projects you choose go out '
          'without asking each time. Replies, sponsored posts and private words are never covered.',
          style: small,
        ),
        const SizedBox(height: 6),
        Text('Creator Agent cannot post to X or LinkedIn yet, so rules have no effect until you connect an account.', style: caption),
        gap,
        FilledButton.icon(
          onPressed: () async {
            await addPostingRuleDialog();
            if (c.mounted) u(() {});
          },
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Add a rule'),
        ),
        gap,
        if (rules.isEmpty) Text('No rules. Every post waits for you.', style: small),
        for (final r in rules) ...[
          pane(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('${r['channel'] ?? r['provider']}', style: label)),
                    if (r['days'] is List)
                      Switch(
                        value: r['paused'] == false,
                        onChanged: (on) {
                          ws.setRulePaused(r, !on);
                          refresh();
                          u(() {});
                        },
                      ),
                    action(Icons.delete_outline, 'Delete rule', () {
                      ws.removePostingRule(r);
                      refresh();
                      u(() {});
                    }),
                  ],
                ),
                Text(ws.describeRule(r), style: small),
                if (r['days'] is List)
                  TextButton(onPressed: () => ruleCheckDialog(r), child: const Text('Check it against my drafts')),
              ],
            ),
            color: studioCard,
          ),
          gap,
        ],
      ];
    });
  }

  /// Shows what a rule would do with the latest drafts, inside its own hours.
  void ruleCheckDialog(Data rule) {
    final channel = '${rule['channel']}';
    var at = DateTime.now();
    for (var i = 0; i < 7 && !(rule['days'] as List).contains(at.weekday); i++) {
      at = at.add(const Duration(days: 1));
    }
    at = DateTime(at.year, at.month, at.day, 0, rule['from'] as int);
    final drafts = ws.rows('posts').where((p) => FounderDrafts.draftChannels(p).contains(channel)).take(8).toList();
    panel<void>('What this rule covers', (c, u) => [
      Text('Checked as if it is ${day(at)} ${clockLabel(rule['from'] as int)}. Nothing is posted.', style: small),
      gap,
      if (drafts.isEmpty) Text('You have no drafts to check yet.', style: small),
      for (final p in drafts)
        () {
          final body = '${(p[channel] as List).last}';
          final problem = ws.ruleProblem(rule, channel: channel, body: body, projectId: p['projectId']?.toString(), at: at);
          return tile(
            clip(clean(body), 90),
            problem == null ? 'Covered by this rule' : 'Needs you · $problem',
            problem == null ? Icons.check_circle_outline : Icons.pan_tool_outlined,
            null,
            iconColor: problem == null ? mint : amber,
          );
        }(),
    ]);
  }

  Future<void> addPostingRuleDialog() async {
    var channel = 'X', from = 9 * 60, to = 18 * 60, perDay = 1, words = '';
    final days = {1, 2, 3, 4, 5};
    final projects = <String>{};
    var ends = DateTime.now().add(const Duration(days: 30));
    String? error;
    await panel<void>('New posting rule', (c, u) => [
      Text('Channel', style: label),
      Wrap(spacing: 6, children: [
        for (final ch in PostingRules.ruleChannels)
          ChoiceChip(label: Text(ch), selected: channel == ch, onSelected: (_) => u(() => channel = ch)),
      ]),
      gap,
      Text('Only posts from', style: label),
      if (ws.active.isEmpty) Text('Create a project first. A rule needs one.', style: small),
      Wrap(spacing: 6, runSpacing: 4, children: [
        for (final p in ws.active)
          FilterChip(
            label: Text(clip('${p['name']}', 34)),
            selected: projects.contains(p['id']),
            onSelected: (on) => u(() => on ? projects.add('${p['id']}') : projects.remove(p['id'])),
          ),
      ]),
      gap,
      Text('Days and hours', style: label),
      Wrap(spacing: 6, runSpacing: 4, children: [
        for (final (i, name) in const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'].indexed)
          FilterChip(
            label: Text(name),
            selected: days.contains(i + 1),
            onSelected: (on) => u(() => on ? days.add(i + 1) : days.remove(i + 1)),
          ),
      ]),
      const SizedBox(height: 6),
      Wrap(spacing: 8, runSpacing: 6, children: [
        OutlinedButton(
          onPressed: () async {
            final t = await chooseTime(from);
            if (t != null && c.mounted) u(() => from = t);
          },
          child: Text('From ${clockLabel(from)}'),
        ),
        OutlinedButton(
          onPressed: () async {
            final t = await chooseTime(to);
            if (t != null && c.mounted) u(() => to = t);
          },
          child: Text('Until ${clockLabel(to)}'),
        ),
        OutlinedButton(
          onPressed: () async {
            final d = await showDatePicker(
              context: c,
              firstDate: DateTime.now().add(const Duration(days: 1)),
              lastDate: DateTime.now().add(const Duration(days: 365)),
              initialDate: ends,
            );
            if (d != null && c.mounted) u(() => ends = d);
          },
          child: Text('Ends ${day(ends)}'),
        ),
      ]),
      gap,
      Text('At most this many posts a day', style: label),
      Wrap(spacing: 6, children: [
        for (final n in const [1, 2, 3])
          ChoiceChip(label: Text('$n'), selected: perDay == n, onSelected: (_) => u(() => perDay = n)),
      ]),
      gap,
      field('Never post if it mentions (optional, separate with commas)', (s) => words = s),
      if (error != null) Text(error!, style: small.copyWith(color: coral)),
      FilledButton(
        onPressed: () {
          try {
            ws.addPostingRule(
              channel: channel,
              projects: projects.toList(),
              days: days.toList(),
              from: from,
              to: to,
              perDay: perDay,
              expires: ends,
              exclude: words.split(','),
            );
            refresh();
            Navigator.pop(c);
          } on FormatException catch (e) {
            u(() => error = e.message);
          }
        },
        child: const Text('Save rule'),
      ),
    ]);
  }

  Future<void> reportWrongPostDialog(Data release) async {
    final open = ws.openIncidents.where((i) => i['releaseId'] == release['id']).firstOrNull;
    if (open != null) return incidentDialog(open);
    var detail = '';
    var url = '${(release['receipt'] as Map?)?['url'] ?? ''}';
    final ok = await panel<bool>('Report a wrong post', (c, u) => [
      Text('${release['channel']} · ${release['title']}', style: label),
      const SizedBox(height: 6),
      Text(
        'Everything waiting to go to ${release['channel']} is held. The live post is not changed or deleted, and nothing is sent.',
        style: small,
      ),
      gap,
      field('What is wrong? (wrong file, wrong claim…)', (s) => u(() => detail = s), lines: 2),
      field('Link to the post (optional)', (s) => url = s, initial: url),
      FilledButton(
        onPressed: detail.trim().isEmpty ? null : () => Navigator.pop(c, true),
        child: const Text('Report and hold'),
      ),
    ]);
    if (ok != true || !mounted) return;
    final incident = ws.reportWrongPost(release, detail: detail, url: url);
    refresh();
    incidentDialog(incident);
  }

  void incidentDialog(Data incident) {
    final channel = '${incident['channel'] ?? incident['provider']}';
    panel<void>('Problem with a post', (c, u) {
      final held = ws.rows('publications').where((j) => j['incidentId'] == incident['id']).toList();
      final url = '${incident['url'] ?? ''}';
      return [
        Text('$channel · ${incident['title'] ?? ''}', style: label),
        const SizedBox(height: 4),
        Text('${incident['detail']}', style: small),
        gap,
        Text(url.isEmpty ? 'No link was added.' : 'Live post', style: caption),
        if (url.isNotEmpty) SelectableText(url, style: small),
        gap,
        Text(
          held.isEmpty ? 'Nothing else was waiting for $channel.' : '${held.length} waiting post${held.length == 1 ? '' : 's'} held',
          style: small,
        ),
        for (final j in held) tile(clip(clean('${j['body']}'), 80), 'Held', Icons.pause_circle_outline, null),
        gap,
        Text('Deleting or editing the live post is yours to do on $channel.', style: caption),
        gap,
        Wrap(spacing: 8, runSpacing: 6, children: [
          OutlinedButton(
            onPressed: () {
              Navigator.pop(c);
              go(Scene.chat);
              input.text = 'Write a short correction for this $channel post, for me to post myself. '
                  'Post: "${incident['title']}". What is wrong: ${incident['detail']}';
              focus.requestFocus();
            },
            child: const Text('Draft a correction'),
          ),
          OutlinedButton(
            onPressed: incident['taskId'] != null
                ? null
                : () {
                    final t = ws.task('Fix the $channel post: ${clip('${incident['title']}', 80)}', due: DateTime.now());
                    incident['taskId'] = t?['id'];
                    ws.save();
                    refresh();
                    u(() {});
                  },
            child: Text(incident['taskId'] == null ? 'Add a task' : 'Task added'),
          ),
          if (incident['status'] == 'open')
            FilledButton(
              onPressed: () {
                ws.closeIncident(incident);
                refresh();
                u(() {});
              },
              child: const Text('It is fixed'),
            )
          else
            for (final j in held)
              OutlinedButton(
                onPressed: () {
                  ws.releaseHeldPost(j);
                  refresh();
                  u(() {});
                },
                child: Text('Release “${clip(clean('${j['body']}'), 24)}”'),
              ),
        ]),
      ];
    });
  }

  List<Widget> reviewDayControls(StateSetter u) => [
    Row(
      children: [
        Expanded(child: Text('Weekly review', style: small)),
        DropdownButton<int>(
          key: const Key('weekly-day'),
          value: ws.weeklyDay,
          items: [
            for (final (i, name) in const [
              'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday', //
            ].indexed)
              DropdownMenuItem(value: i + 1, child: Text(name)),
          ],
          onChanged: (v) {
            ws.data['weeklyDay'] = v;
            refresh();
            u(() {});
          },
        ),
      ],
    ),
    Row(
      children: [
        Expanded(child: Text('Monthly review', style: small)),
        DropdownButton<int>(
          key: const Key('monthly-day'),
          value: ws.monthlyDay,
          items: [for (var d = 1; d <= 28; d++) DropdownMenuItem(value: d, child: Text('Day $d'))],
          onChanged: (v) {
            ws.data['monthlyDay'] = v;
            refresh();
            u(() {});
          },
        ),
      ],
    ),
    Text('Both arrive with your daily brief. The weekly one covers the last seven full days, the monthly one the month before.', style: caption),
    gap,
  ];

  Future<void> archiveProjectDialog(Data p) async {
    final waiting = ws.pendingApprovals.where((a) => a['projectId'] == p['id']).length;
    if (waiting > 0) {
      tell('Decide the $waiting waiting approval${waiting == 1 ? '' : 's'} for this project in Approvals first.');
      return;
    }
    final posts = ws.rows('publications').where((j) =>
        j['projectId'] == p['id'] && const {'queued', 'sending', 'unknown', 'paused'}.contains(j['status'])).length;
    if (posts > 0) {
      tell('This project still has $posts post${posts == 1 ? '' : 's'} waiting to go out or be checked.');
      return;
    }
    if (await confirm(
          'Archive ${p['name']}?',
          'Project routines will be paused. You can reopen this project from the archive later without auto-restarting schedules.',
          'Archive',
        ) &&
        mounted) {
      await ctrl.pauseProjectRoutines(p['id'].toString());
      ws.archiveProject(p, closed: true);
      go(Scene.list);
    }
  }
}
