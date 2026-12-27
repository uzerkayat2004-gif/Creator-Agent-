part of '../main.dart';

extension _ManagerPanel on _DeskState {
  bool handleManagerCommand(String raw) {
    final low = raw.toLowerCase();
    if (low == '/memory') {
      memoryAndRoutines();
      return true;
    }
    if (low == '/schedule') {
      unawaited(scheduleManager());
      return true;
    }
    if (low == '/recall' || low.startsWith('/recall ')) {
      recallPanel(raw.substring(7).trim());
      return true;
    }
    if (low == '/remember' || low.startsWith('/remember ')) {
      final text = raw.substring(9).trim();
      if (text.isEmpty) {
        unawaited(_addMemoryDialog());
        return true;
      }
      if (ctrl.isBlockedContent(text)) {
        tell('Use /note for private details.');
        return false;
      }
      final pid = project?['id'];
      if (!ws.memoryItems.any(
        (m) =>
            m['status'] == 'active' &&
            m['projectId'] == pid &&
            m['text'] == clean(text),
      )) {
        ws.saveMemory(category: 'preference', text: text, projectId: pid);
      }
      ws.add(
        thread,
        'Remembered for ${project?["name"] ?? "your workspace"} · ${clip(text, 150)}',
        origin: 'local',
        source: 'Memory',
      );
      refresh();
      return true;
    }
    return false;
  }

  Widget managerCard() {
    final scheduled = ctrl.schedules.where((j) => j['enabled'] == true).length;
    final topTask = ws.tasks.where((t) => t['done'] != true).firstOrNull;
    // The card shows the step that ranks first, with the reason it does.
    final step = ws.rankedSteps(DateTime.now()).firstOrNull;
    final focus = (step?.say ?? ws.pendingFocus).trim();
    final why = step?.why.firstOrNull ?? '';
    final duplicatesTopTask = topTask != null &&
        focus.toLowerCase().contains(
          clip(topTask['text'].toString(), 24).replaceAll('…', '').toLowerCase(),
        );
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Material(
        color: glassTile,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: managerSettings,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.schedule_rounded,
                      size: 15,
                      color: iris,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        duplicatesTopTask ? 'Check-ins' : 'Up next',
                        style: label.copyWith(fontSize: 13.5),
                      ),
                    ),
                    Icon(Icons.tune_rounded, size: 16, color: muted),
                  ],
                ),
                if (!duplicatesTopTask && focus.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    focus,
                    style: small,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (why.isNotEmpty)
                    Text('Why · $why', style: caption, maxLines: 2, overflow: TextOverflow.ellipsis),
                ],
                const SizedBox(height: 5),
                Text(
                  [
                    if (ws.dailyEnabled) 'Brief · ${ws.dailyTime}',
                    if (scheduled > 0) '$scheduled scheduled',
                    if (!ws.dailyEnabled && scheduled == 0) 'Set up check-ins',
                  ].join('  ·  '),
                  style: caption.copyWith(color: iris),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<int?> chooseTime(int minute) async {
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
    );
    return t == null ? null : t.hour * 60 + t.minute;
  }

  void contextPanel() {
    final query = input.text.trim();
    final hits = ws.recall(thread, query);
    final memories = ws.rankedMemories(query, project?['id']);
    panel<void>(
      'What I remember',
      (c, u) => [
        Text(
          '${_chatTitle(thread)} · ${memories.length} saved notes · ${hits.length} excerpts',
          style: label,
        ),
        gap,
        Text(
          'Selected for your current draft. Messages can also use your creator profile, project details and the provider’s own session.',
          style: small,
        ),
        gap,
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            FilledButton(
              onPressed: () {
                Navigator.pop(c);
                memoryAndRoutines();
              },
              child: const Text('Manage memory'),
            ),
            OutlinedButton(
              onPressed: () {
                Navigator.pop(c);
                recallPanel();
              },
              child: const Text('Search chats'),
            ),
            OutlinedButton(
              onPressed: () {
                Navigator.pop(c);
                managerSettings();
              },
              child: const Text('Check-ins'),
            ),
          ],
        ),
        gap,
        if (memories.isEmpty && hits.isEmpty)
          Text(
            'Use /remember to save a preference. Shared conversation excerpts appear after a successful send.',
            style: small,
          ),
        for (final m in memories) ...[
          Text('${m["category"]} · ${m["status"]}', style: caption),
          Text(clip(m['text'], 320)),
          gap,
        ],
        for (final r in hits.reversed) ...[
          Text(
            '${r["speaker"]} · ${r["title"]} · ${r["at"].toString().split('T').first}',
            style: caption,
          ),
          Text(r['text'], style: small),
          gap,
        ],
      ],
    );
  }

  void managerSettings() {
    panel<void>(
      'Check-ins & scheduled work',
      (c, u) => [
        pane(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Your next action', style: label.copyWith(color: iris)),
              gap,
              Text(ws.pendingFocus, style: small),
            ],
          ),
          color: studioCard,
        ),
        gap,
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Deadline and post reminders'),
          subtitle: Text(
            'Flag due work in Main Chat without calling a model.',
            style: small,
          ),
          value: ws.localAlerts,
          onChanged: (v) {
            ws.data['localAlerts'] = v;
            refresh();
            u(() {});
          },
        ),
        for (final (key, name, fallback) in const [
          ('quietHoursStart', 'Quiet from', 22 * 60),
          ('quietHoursEnd', 'Quiet until', 8 * 60),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: OutlinedButton.icon(
              icon: const Icon(Icons.bedtime_outlined, size: 18),
              label: Text('$name · ${clockLabel((ws.data[key] as int?) ?? fallback)}'),
              onPressed: () async {
                final t = await chooseTime((ws.data[key] as int?) ?? fallback);
                if (t == null || !c.mounted) return;
                ws.data[key] = t;
                refresh();
                u(() {});
              },
            ),
          ),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.event_busy_outlined, size: 18),
                label: Text(
                  ws.planningWindowNote().isEmpty
                      ? 'Set time off'
                      : 'Time off until ${ws.data["availability"]["until"]}',
                ),
                onPressed: () async {
                  final today = DateTime.now();
                  final until = await showDatePicker(
                    context: c,
                    initialDate: today.add(const Duration(days: 7)),
                    firstDate: today,
                    lastDate: today.add(const Duration(days: 365)),
                    helpText: 'Plan lighter work until',
                  );
                  if (until == null || !c.mounted) return;
                  ws.setAvailability(publicReason: '', until: until);
                  refresh();
                  u(() {});
                },
              ),
            ),
            if (ws.planningWindowNote().isNotEmpty)
              TextButton(
                onPressed: () {
                  ws.data.remove('availability');
                  refresh();
                  u(() {});
                },
                child: const Text('Clear'),
              ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Daily brief in Main Chat'),
          subtitle: Text(
            'Local data only. Includes your weekly and monthly reviews.',
            style: small,
          ),
          value: ws.dailyEnabled,
          onChanged: (v) {
            ws.data['offerDailyBrief'] = v;
            refresh();
            u(() {});
            if (v) unawaited(ctrl.runChecks());
          },
        ),
        OutlinedButton.icon(
          icon: const Icon(Icons.access_time, size: 18),
          label: Text('Brief time · ${ws.dailyTime} local'),
          onPressed: () async {
            final t = await chooseTime(ws.dailyMinute);
            if (t == null || !c.mounted) return;
            ws.data['dailyMinute'] = t;
            refresh();
            u(() {});
          },
        ),
        gap,
        ...reviewDayControls(u),
        Text(
          'Checks run while the app is open or in the Windows tray. If you miss the time, the app checks again later that day.',
          style: caption,
        ),
        gap,
        const Divider(),
        gap,
        if (Platform.isWindows) ...[
          Text('Scheduled AI work', style: label),
          gap,
          FilledButton.icon(
            onPressed: () {
              Navigator.pop(c);
              unawaited(scheduleManager());
            },
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Schedule a chat task'),
          ),
          for (final job in ctrl.schedules) ...[
            gap,
            pane(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(job['name']),
                    subtitle: Text(
                      job['status'] == 'paused_migration'
                          ? 'Paused after upgrade · Create a new schedule with an explicit scope.'
                          : '${job["cadence"]} · ${_time(job["minute"])}\n${job["status"]}',
                      style: caption,
                    ),
                    value: job['enabled'] == true,
                    onChanged:
                        job['status'] == 'paused_migration' ||
                            job['cadence'] == 'Once' && job['lastDay'] != null ||
                            job['model'] != ctrl.activeModel
                        ? null
                        : (v) {
                            job['enabled'] = v;
                            job['status'] = v ? 'Scheduled' : 'Paused';
                            refresh();
                            u(() {});
                          },
                  ),
                  Text(job['prompt'], style: small),
                  Text(
                    '${job["model"]} · ${_chatTitle(job["thread"])}',
                    style: caption,
                  ),
                  if (job['lastAt'] != null)
                    Text(
                      'Last attempt · ${job["lastAt"].toString().substring(0, 16).replaceFirst("T", " ")}',
                      style: caption,
                    ),
                  TextButton(
                    onPressed: () {
                      ctrl.schedules.remove(job);
                      refresh();
                      u(() {});
                    },
                    child: const Text('Remove schedule'),
                  ),
                ],
              ),
              color: studioCard,
            ),
          ],
        ],
      ],
    );
  }

  String _chatTitle(String key) {
    if (key == 'home') return 'Main Chat';
    final i = int.tryParse(key.split('/').last) ?? 0;
    return '${ws.find(key.split("/").first)?["name"] ?? "Archived"} · ${roles[i.clamp(0, roles.length - 1)]}';
  }

  String _time(int minute) =>
      '${(minute ~/ 60).toString().padLeft(2, "0")}:${(minute % 60).toString().padLeft(2, "0")}';
  Future<void> scheduleManager() async {
    if (!Platform.isWindows || ctrl.activeModel.isEmpty) {
      tell('Select a model in the Windows app first.');
      return;
    }
    final key = thread;
    final model = ctrl.activeModel;
    var minute = 1020;
    var cadence = 'Every day';
    var title = 'Plan the next post';
    var prompt =
        'Review recent post results and audience feedback. Recommend one distinct, achievable next idea. State what evidence is missing. Draft only.';
    var approved = false;
    final yes = await panel<bool>(
      'Schedule a chat task',
      (c, u) => [
        Text('${_chatTitle(key)} · $model', style: small),
        gap,
        field('Name', (v) => title = v, initial: title),
        gap,
        field(
          'What should the agent do?',
          (v) => prompt = v,
          initial: prompt,
          lines: 4,
        ),
        gap,
        Wrap(
          spacing: 6,
          children: [
            for (final option in ['Once', 'Every day', 'Weekdays', 'Sundays'])
              ChoiceChip(
                label: Text(option),
                selected: cadence == option,
                onSelected: (_) => u(() => cadence = option),
              ),
          ],
        ),
        gap,
        OutlinedButton(
          onPressed: () async {
            final t = await chooseTime(minute);
            if (t != null && c.mounted) u(() => minute = t);
          },
          child: Text('${_time(minute)} · local time'),
        ),
        gap,
        Text(
          'Starts at the next selected time. The result appears in this chat. The app must be running. A model change pauses scheduled work.',
          style: small,
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: approved,
          onChanged: (v) => u(() => approved = v == true),
          title: Text(
            'Allow automatic sends for this task',
            style: label,
          ),
          subtitle: Text(
            'Includes the usual conversation context and allowed tools. Uses your model quota without another send prompt.',
            style: small,
          ),
        ),
        FilledButton(
          onPressed: approved ? () => Navigator.pop(c, true) : null,
          child: const Text('Save schedule'),
        ),
      ],
    );
    if (!mounted || yes != true) return;
    if (model != ctrl.activeModel) {
      tell('Model changed. Review the schedule again.');
      return;
    }
    try {
      ctrl.scheduleTurn(
        title: title,
        prompt: prompt,
        minute: minute,
        key: key,
        cadence: cadence,
      );
      managerSettings();
    } on FormatException catch (e) {
      tell(e.message);
    }
  }

  void recallPanel([String initial = '']) {
    var q = initial;
    final key = thread;
    panel<void>('Conversation recall', (c, u) {
      final results = ws.recall(key, q, searchOnly: true, limit: 20);
      return [
        Text(
          '${_chatTitle(key)} · Search locally. Excluding an exchange keeps it in chat and removes it from future app recall. Provider history is separate.',
          style: small,
        ),
        gap,
        field(
          'Search prior conversations',
          (s) => u(() => q = s),
          initial: initial,
        ),
        gap,
        if (results.isEmpty)
          Text(
            ws.recallEnabled
                ? 'No matching shared conversations yet.'
                : 'Turn on conversation recall in Memory & routines.',
            style: small,
          ),
        for (final r in results) ...[
          pane(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${r["speaker"]} · ${r["title"]} · ${r["at"].toString().split("T").first}',
                  style: caption,
                ),
                const SizedBox(height: 6),
                SelectableText(r['text'], style: small),
                Wrap(
                  children: [
                    if (isHistoricalSpecialistThread(ws, r['thread'] as String))
                      TextButton(
                        onPressed: () {
                          Navigator.pop(c);
                          _openThreadKey(r['thread'] as String);
                        },
                        child: const Text('Open read-only history'),
                      )
                    else TextButton(
                      onPressed: () {
                        Navigator.pop(c);
                        input.text = [
                          if (input.text.trim().isNotEmpty) input.text,
                          r['text'],
                        ].join('\n');
                        focus.requestFocus();
                      },
                      child: const Text('Use in draft'),
                    ),
                    TextButton(
                      onPressed: () {
                        ws.hideExchange(r['thread'], r['id']);
                        refresh();
                        u(() {});
                      },
                      child: const Text('Exclude exchange'),
                    ),
                  ],
                ),
              ],
            ),
            color: studioCard,
            padding: const EdgeInsets.all(13),
          ),
          gap,
        ],
      ];
    });
  }
}
