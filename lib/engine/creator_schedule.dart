part of 'agent_controller.dart';

/// Locally scheduled, explicitly authorized AI turns. Reserve a slot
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
        // Travelling west can bring back a day that already ran.
        (job['lastDay']?.toString() ?? '').compareTo(day(time)) >= 0 ||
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
      // Pause All holds briefs, alerts, ideas, routines and retries alike.
      // What was due stays listed and is settled when the creator resumes.
      if (allPaused) return;
      if (!isBusy('home')) {
        // A linked phone gets its brief from the PC's records instead.
        final brief = !phoneLink.isReader && workspace.checkIn(time);
        final alert = workspace.alertIfDue(time);
        final idea = _ideaPromptIfDue(time);
        if (brief || alert || idea) _scheduleChanged();
      }
      await runRoutines(time);
      if (allPaused) return;
      if (isConnected) await runWaitingRetries(time);
      for (final job in schedules.toList()) {
        if (_disposed || allPaused) return;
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
            isConnected ? 'Waiting for this chat' : 'Waiting for your AI',
          );
          continue;
        }
        // One fixed id per occurrence: if the app closes between this save and
        // the request, startup sees no request and makes the turn due again;
        // if the request exists, sending it twice still gives one run.
        final occurrence = 'sched-${job['id']}-${day(time)}';
        job['lastDay'] = day(time);
        job['lastAt'] = time.toIso8601String();
        job['occurrence'] = occurrence;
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
            messageId: occurrence,
          );
          if (_disposed) return;
          final slice = workspace.messages(key).skip(start);
          final reply = slice
              .where((m) => m['origin'] == 'openclaw' && m['me'] != true)
              .firstOrNull;
          if (result.outcome == SendOutcome.sentToAi && reply != null) {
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

  /// After a restart: a scheduled turn marked as started whose request was
  /// never saved did not happen, so it becomes due again instead of being lost.
  void reconcileSchedules() {
    for (final job in schedules) {
      final occurrence = job['occurrence']?.toString();
      if (job['status'] != 'Dispatching' || occurrence == null) continue;
      final made = runs.latest(occurrence) != null ||
          workspace.findMessageById(job['thread'].toString(), occurrence) != null;
      if (made) {
        job['status'] = 'Interrupted · check chat';
      } else {
        job.remove('lastDay');
        if (job['cadence'] == 'Once') job['enabled'] = true;
        job['status'] = 'Scheduled';
      }
      job.remove('occurrence');
    }
  }

  bool get allPaused => workspace.data['allPaused'] == true;

  /// Stops running replies and holds everything scheduled. Finished work stays.
  Future<void> pauseAll() async {
    workspace.data['allPaused'] = true;
    workspace.recordAudit(actor: 'creator', action: 'all_work_paused', outcome: 'ok');
    for (final thread in busyThreads.toList()) {
      await cancelRun(thread);
    }
    workspace.save();
    _scheduleChanged();
  }

  /// Work that came due during the pause is skipped, not run late.
  void resumeAll([DateTime? at]) {
    final time = at ?? DateTime.now();
    bool missed(Data j) =>
        dueTurn(j, time) ||
        j['enabled'] == true && j['cadence'] == 'Once' && '${j["firstDay"]}'.compareTo(day(time)) < 0;
    for (final job in schedules.where(missed).toList()) {
      job['lastDay'] = day(time);
      if (job['cadence'] == 'Once') job['enabled'] = false;
      setScheduledStatus(job, 'Skipped while paused');
    }
    workspace.data.remove('allPaused');
    workspace.recordAudit(actor: 'creator', action: 'all_work_resumed', outcome: 'ok');
    workspace.save();
    _scheduleChanged();
  }

  bool _ideaPromptIfDue(DateTime time) {
    if (workspace.data['ideaPrompt'] == false) return false;
    if (time.hour < 17) return false;
    final today = day(time);
    if ((workspace.data['ideaPromptShownDate'] ?? '').toString() == today) {
      return false;
    }
    workspace.refreshIdeas(at: time);
    workspace.data['ideaPromptShownDate'] = today;
    // The profile says what the creator is aiming for. It is not something
    // that happened today, so no draft is written from it.
    final idea = workspace.openIdeas.firstOrNull;
    final goal = (workspace.profile['founder'] ?? '').toString().trim();
    if (idea == null && goal.isEmpty) return false;
    workspace.add(
      'home',
      idea != null
          ? '**Idea for today:** ${idea["title"]}\n\n${idea["reason"]}\n\nNothing was drafted or posted. Say skip or pause to stop these ideas.'
          : 'What is one real thing from today worth sharing? Tell me in a line and I will draft X and LinkedIn posts from it. '
              'Nothing was drafted or posted. Say skip or pause to stop this prompt.',
      source: 'Creator manager',
      origin: 'local',
      state: 'local',
    );
    workspace.save();
    return true;
  }

  void startChecks() {
    if (_disposed || _checkTimer != null) return;
    unawaited(runChecks());
    unawaited(syncPhone());
    _checkTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) {
        unawaited(runChecks());
        unawaited(syncPhone());
      },
    );
  }

  /// Runs routines due this minute. A routine missed while the app was closed
  /// waits for its next time instead of running late.
  Future<void> runRoutines(DateTime time) async {
    final minute = DateTime(time.year, time.month, time.day, time.hour, time.minute);
    for (final r in workspace.routines.toList()) {
      if (_disposed) return;
      if (r['enabled'] != true || r['lastMinute'] == minute.toIso8601String()) continue;
      final at = r['timeZone'] == 'UTC' ? minute.toUtc() : minute;
      if (CronTime.parse(r['schedule']?.toString() ?? '')?.matches(at) != true) continue;
      final pid = r['projectId']?.toString();
      final project = pid == null ? null : workspace.find(pid);
      if (pid != null && (project == null || project['closed'] == true)) {
        r['enabled'] = false;
        r['pausedReason'] = 'Project archived';
        continue;
      }
      r['lastMinute'] = minute.toIso8601String();
      r['lastRunAt'] = now();
      final role = (r['role'] as num?)?.toInt() ?? 0;
      final result = await sendMessage(
        rawText: r['prompt'].toString(),
        threadKey: pid == null ? 'home' : '$pid/$role',
        project: project,
        roleIdx: role,
        forceAi: true,
        automated: true,
      );
      r['lastStatus'] = result.outcome == SendOutcome.sentToAi ? 'sent' : 'failed';
      if (result.message != null) r['lastProblem'] = result.message;
      workspace.save();
      _scheduleChanged();
    }
  }
}

/// A five-field schedule: minute, hour, day of month, month, day of week.
class CronTime {
  CronTime._(this._fields, this._anyDay, this._anyWeekday);

  final List<Set<int>> _fields;
  final bool _anyDay, _anyWeekday;

  static const _ranges = [(0, 59), (0, 23), (1, 31), (1, 12), (0, 7)];

  static CronTime? parse(String text) {
    final parts = text.trim().split(RegExp(r'\s+'));
    if (parts.length != 5) return null;
    final fields = <Set<int>>[];
    for (var i = 0; i < 5; i++) {
      final field = _field(parts[i], _ranges[i].$1, _ranges[i].$2);
      if (field == null) return null;
      fields.add(field);
    }
    if (fields[4].contains(7)) fields[4].add(0);
    return CronTime._(fields, parts[2] == '*', parts[4] == '*');
  }

  static Set<int>? _field(String text, int low, int high) {
    final out = <int>{};
    for (final part in text.split(',')) {
      final m = RegExp(r'^(?:\*|(\d+)(?:-(\d+))?)(?:/(\d+))?$').firstMatch(part);
      if (m == null) return null;
      final start = m[1] == null ? low : int.parse(m[1]!);
      final end = m[2] != null
          ? int.parse(m[2]!)
          : m[1] == null || m[3] != null ? high : start;
      final step = m[3] == null ? 1 : int.parse(m[3]!);
      if (step < 1 || start < low || end > high || start > end) return null;
      for (var n = start; n <= end; n += step) {
        out.add(n);
      }
    }
    return out;
  }

  bool matches(DateTime t) {
    if (!_fields[0].contains(t.minute) || !_fields[1].contains(t.hour) || !_fields[3].contains(t.month)) {
      return false;
    }
    final day = _fields[2].contains(t.day);
    final weekday = _fields[4].contains(t.weekday % 7);
    // Cron runs on either match when both day fields are set.
    return _anyDay || _anyWeekday ? day && weekday : day || weekday;
  }
}
