part of 'agent_controller.dart';

/// Locally scheduled, explicitly authorized OpenClaw turns. Reserve a slot
/// before sending and never automatically retry an ambiguous dispatch.
extension CreatorSchedule on AgentController {
  List<Data> get schedules => workspace.rows('creatorSchedules');
  Data scheduleTurn({
    required String title,
    required String prompt,
    required int minute,
    required String key,
    required String cadence,
    DateTime? asOf,
  }) {
    final t = asOf ?? DateTime.now();
    if (title.trim().isEmpty ||
        prompt.trim().isEmpty ||
        minute < 0 ||
        minute >= 1440 ||
        !['Every day', 'Weekdays', 'Sundays', 'Once'].contains(cadence) ||
        isBlockedContent(prompt) ||
        isBlockedContent(title)) {
      throw const FormatException(
        'Check the time, title and prompt. Remove protected details.',
      );
    }
    if (activeModel.trim().isEmpty) {
      throw const FormatException(
        'Select a model in Models before scheduling AI work.',
      );
    }
    final item = <String, dynamic>{
      'id': id(),
      'name': clean(title),
      'prompt': prompt.trim(),
      'thread': key,
      'model': activeModel,
      'minute': minute,
      'cadence': cadence,
      'enabled': true,
      'firstDay': day(
        DateTime(
          t.year,
          t.month,
          t.day + (t.hour * 60 + t.minute >= minute ? 1 : 0),
        ),
      ),
      'status': 'Scheduled',
    };
    schedules.insert(0, item);
    workspace.save();
    _scheduleChanged();
    return item;
  }

  bool dueTurn(Data job, DateTime time) {
    if (job['enabled'] != true ||
        job['lastDay'] == day(time) ||
        job['firstDay'].toString().compareTo(day(time)) > 0) {
      return false;
    }
    if (job['minute'] > time.hour * 60 + time.minute) return false;
    return switch (job['cadence']) {
      'Weekdays' => time.weekday <= 5,
      'Sundays' => time.weekday == 7,
      'Every day' || 'Once' => true,
      _ => false,
    };
  }

  void setScheduledStatus(Data job, String status) {
    if (_disposed || job['status'] == status) return;
    job['status'] = status;
    workspace.save();
    _scheduleChanged();
  }

  Future<void> runChecks([DateTime? at]) async {
    if (_disposed || _checking) return;
    _checking = true;
    try {
      final time = at ?? DateTime.now();
      if (!isBusy('home')) {
        // A linked phone gets its brief from the PC's records instead.
        final brief = !phoneLink.isReader && workspace.checkIn(time);
        final alert = workspace.alertIfDue(time);
        final idea = _ideaPromptIfDue(time);
        if (brief || alert || idea) _scheduleChanged();
      }
      for (final job in schedules.toList()) {
        if (_disposed) return;
        if (!schedules.contains(job)) continue;
        final key = job['thread'] as String;
        final p = key == 'home' ? null : workspace.find(key.split('/').first);
        if (key != 'home' && (p == null || p['closed'] == true)) {
          job['enabled'] = false;
          setScheduledStatus(job, 'Paused · project closed');
          continue;
        }
        if (job['replyId'] != null) {
          final reply = workspace.findMessageById(key, job['replyId']);
          final state = reply?['state'];
          if (isBusy(key) && ['sending', 'streaming'].contains(state)) continue;
          job.remove('replyId');
          setScheduledStatus(
            job,
            ['complete', 'recovered'].contains(state)
                ? 'Completed · see chat'
                : 'Interrupted · check chat',
          );
        }
        if (!dueTurn(job, time)) continue;
        if (activeModel != job['model'] || isBlockedContent(job['prompt'])) {
          job['enabled'] = false;
          setScheduledStatus(job, 'Paused · model or privacy changed');
          continue;
        }
        if (!isConnected || isBusy(key)) {
          setScheduledStatus(
            job,
            isConnected ? 'Waiting for this chat' : 'Waiting for OpenClaw',
          );
          continue;
        }
        job['lastDay'] = day(time);
        job['lastAt'] = time.toIso8601String();
        if (job['cadence'] == 'Once') job['enabled'] = false;
        job['status'] = 'Dispatching';
        workspace.save();
        final roleIdx = int.tryParse(key.split('/').last) ?? 0;
        final start = workspace.messages(key).length;
        try {
          final result = await sendMessage(
            rawText: job['prompt'],
            threadKey: key,
            project: p,
            roleIdx: roleIdx,
            forceAi: true,
            automated: true,
          );
          if (_disposed) return;
          final slice = workspace.messages(key).skip(start);
          final reply = slice
              .where((m) => m['origin'] == 'openclaw' && m['me'] != true)
              .firstOrNull;
          if (result.outcome == SendOutcome.sentToOpenClaw && reply != null) {
            job['replyId'] = reply['id'];
            setScheduledStatus(job, 'Running · see chat');
          } else {
            setScheduledStatus(job, 'Not completed · check Models and privacy');
          }
        } catch (_) {
          setScheduledStatus(job, 'Interrupted · check chat before retrying');
        }
      }
    } finally {
      _checking = false;
    }
  }

  bool _ideaPromptIfDue(DateTime time) {
    if (workspace.data['ideaPrompt'] == false) return false;
    if (time.hour < 17) return false;
    final today = day(time);
    if ((workspace.data['ideaPromptShownDate'] ?? '').toString() == today) {
      return false;
    }
    workspace.refreshIdeas(at: time);
    final story = (workspace.profile['founder'] ?? workspace.profile['youtube'] ?? '')
        .toString()
        .trim();
    workspace.data['ideaPromptShownDate'] = today;
    if (story.isEmpty) {
      final idea = workspace.openIdeas.firstOrNull;
      if (idea == null) return false;
      workspace.add(
        'home',
        'Idea for today · ${idea["title"]}\n${idea["reason"]}\nReview only. No post was created. Say skip or pause to stop this check-in.',
        source: 'Creator manager',
        origin: 'local',
        state: 'local',
      );
    } else {
      final post = workspace.draftFounderPair(
        story: story,
        origin: 'Daily founder prompt',
      );
      workspace.add(
        'home',
        'Private drafts for today. Nothing was posted.\n\nX\n${(post["X"] as List).last}\n\nLinkedIn\n${(post["LinkedIn"] as List).last}\n\nEdit either draft, or say skip or pause.',
        source: 'Creator manager',
        origin: 'local',
        state: 'local',
        post: post['id'],
      );
    }
    workspace.save();
    return true;
  }

  void startChecks() {
    if (_disposed || _checkTimer != null) return;
    unawaited(runChecks());
    unawaited(phoneLink.sync());
    _checkTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) {
        unawaited(runChecks());
        unawaited(phoneLink.sync());
      },
    );
  }

  void reportCron(Data evt) {
    if (_disposed || evt['action'] != 'finished' || evt['jobId'] == null) {
      return;
    }
    final r = workspace.routines
        .where((r) => r['cronJobId'] == evt['jobId'])
        .firstOrNull;
    if (r == null) return;
    final stamp = evt['runAtMs'] ?? evt['ts'] ?? evt['sessionId'];
    if (stamp != null && r['eventStamp'] == stamp) return;
    r['eventStamp'] = stamp;
    r['lastStatus'] = evt['status'];
    r['lastRunAt'] = now();
    final summary = evt['summary']?.toString().trim() ?? '';
    final pid = r['projectId'];
    final k = pid == null ? 'home' : '$pid/${r["role"] ?? 0}';
    workspace.add(
      k,
      '${r["name"]} · ${evt["status"] ?? "finished"}${summary.isEmpty || isBlockedContent(summary) ? "" : "\n${clip(summary, 2400)}"}',
      source: 'Scheduled routine',
      origin: 'local',
    );
    workspace.save();
    _scheduleChanged();
  }
}
