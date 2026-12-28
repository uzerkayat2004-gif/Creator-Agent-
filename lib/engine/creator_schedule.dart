part of 'agent_controller.dart';

/// Locally scheduled, explicitly authorized AI turns. Reserve a slot
/// before sending and never automatically retry an ambiguous dispatch.
extension CreatorSchedule on AgentController {
  List<Data> get schedules => workspace.rows('creatorSchedules');

  /// Scheduled chat turns. Topic monitors share the list and have no turn,
  /// model or name.
  Iterable<Data> get chatJobs => schedules.where((r) => r['kind'] != 'monitor');

  Data createMonitor({
    required String projectId,
    required String topic,
    required List<String> channels,
    required String cadence,
    required int minute,
    String? itemId,
    int callBudget = 4,
    int quietStart = 22 * 60,
    int quietEnd = 7 * 60,
    String delivery = 'brief',
  }) {
    final project = workspace.find(projectId);
    if (project == null ||
        project['closed'] == true ||
        !effectiveProjectRoles(workspace, project).activeRoles.contains(1)) {
      throw const FormatException(
        'Enable the Researcher before monitoring a topic.',
      );
    }
    final safeChannels = channels
        .map((channel) => clean(channel).trim())
        .where((channel) => channel.isNotEmpty)
        .toList(growable: false);
    if ((topic.trim().isEmpty && safeChannels.isEmpty) ||
        topic.length > 300 ||
        workspace.containsProtectedContent(topic) ||
        workspace.carriesForgotten(topic) ||
        isBlockedContent(topic) ||
        safeChannels.length > 8 ||
        safeChannels.any(
          (channel) =>
              channel.length > 200 ||
              workspace.containsProtectedContent(channel) ||
              workspace.carriesForgotten(channel) ||
              isBlockedContent(channel),
        ) ||
        !['daily', 'weekly', 'check_in'].contains(cadence) ||
        minute < 0 ||
        minute >= 1440 ||
        callBudget < 1 ||
        callBudget > 8 ||
        quietStart < 0 ||
        quietStart >= 1440 ||
        quietEnd < 0 ||
        quietEnd >= 1440 ||
        !['brief', 'notify'].contains(delivery)) {
      throw const FormatException(
        'Check the public topic and monitor schedule.',
      );
    }
    final item = itemId == null ? null : workspace.contentItem(itemId);
    if (itemId != null &&
        (item == null || item.workspaceId != projectId || item.archived)) {
      throw const FormatException('Choose an active item in this project.');
    }
    final row = <String, dynamic>{
      'id': id(),
      'kind': 'monitor',
      'projectId': projectId,
      'itemId': item?.id,
      'topic': clean(topic),
      'channels': safeChannels,
      'cadence': cadence,
      'weekday': workspace.creatorLocal(timeNow()).weekday,
      'minute': minute,
      'callBudget': callBudget,
      'quietStart': quietStart,
      'quietEnd': quietEnd,
      'delivery': delivery,
      'policyGeneration': WorkspacePolicy.fromLegacyProject(project)
          .policyVersion,
      'enabled': true,
      'status': 'Scheduled',
      'createdAt': timeNow().toIso8601String(),
    };
    if (cadence != 'check_in') {
      row['nextRun'] = _nextMonitorRun(
        row,
        workspace.creatorLocal(timeNow()),
      ).toIso8601String();
    }
    schedules.insert(0, row);
    workspace.save();
    _scheduleChanged();
    return row;
  }

  /// Lets a check-in without an answer look up one public topic the creator
  /// chose, with the free search topic monitors use. Null turns it off.
  void setCheckInResearch({String? projectId, String? topic}) {
    final old = schedules.where((r) => r['kind'] == 'monitor' && r['cadence'] == 'check_in').toList();
    if (projectId != null && topic != null) {
      createMonitor(projectId: projectId, topic: topic, channels: const [], cadence: 'check_in', minute: 0, callBudget: 1);
    }
    old.forEach(deleteMonitor);
  }

  Future<void> _researchAfterSilence(DateTime time) async {
    if (workspace.founderCheckIn.remove('lookUp') == null) return;
    final monitor = workspace.checkInResearch;
    final project = workspace.find('${monitor?['projectId']}');
    if (monitor == null ||
        monitor['lastRunDay'] == day(time) ||
        project == null ||
        project['closed'] == true ||
        workspace.carriesForgotten(monitor['topic']) ||
        isBlockedContent('${monitor['topic']}')) {
      workspace.save();
      return;
    }
    await _runTopicMonitor(monitor, time);
    final ok = monitor['status'] == 'Checked';
    workspace.logAutomation(
      'evening',
      occurrence: '${day(time)} research',
      at: time,
      trigger: 'You did not answer the check-in.',
      checked: 'Public videos about “${monitor['topic']}”, with a free search.',
      changed: ok ? 'Saved ${monitor['newResultCount'] ?? 0} new public results privately in ${project['name']}. Nothing was drafted or posted.' : 'Nothing. The search did not finish.',
      outcome: ok ? 'done' : 'failed',
    );
    workspace.save();
  }

  void stopMonitor(Data monitor) {
    monitor
      ..['enabled'] = false
      ..['status'] = 'Stopped';
    workspace.save();
    _scheduleChanged();
  }

  void stopProjectMonitors(
    String projectId, {
    String reason = 'Researcher permission changed.',
  }) {
    for (final monitor in schedules.where(
      (row) =>
          row['kind'] == 'monitor' &&
          row['projectId'] == projectId &&
          row['enabled'] == true,
    )) {
      monitor
        ..['enabled'] = false
        ..['status'] = 'Stopped'
        ..['reason'] = reason;
    }
    workspace.save();
    _scheduleChanged();
  }

  void deleteMonitor(Data monitor) {
    if (monitor['kind'] != 'monitor') return;
    monitor['enabled'] = false;
    schedules.remove(monitor);
    workspace.save();
    _scheduleChanged();
  }

  Future<void> runMonitorNow(Data monitor) async {
    if (monitor['kind'] != 'monitor' || monitor['enabled'] != true) return;
    await _runTopicMonitor(
      monitor,
      workspace.creatorLocal(timeNow()),
      manual: true,
    );
  }

  Future<void> _runTopicMonitors(DateTime time) async {
    for (final monitor
        in schedules.where((row) => row['kind'] == 'monitor').toList()) {
      if (_disposed || allPaused) return;
      final project = workspace.find('${monitor['projectId']}');
      if (project == null ||
          project['closed'] == true ||
          !effectiveProjectRoles(workspace, project).activeRoles.contains(1) ||
          monitor['policyGeneration'] !=
              WorkspacePolicy.fromLegacyProject(project).policyVersion) {
        stopMonitor(monitor);
        continue;
      }
      if (monitor['enabled'] != true ||
          !_monitorDue(monitor, time) ||
          _isMonitorQuiet(monitor, time)) {
        continue;
      }
      await _runTopicMonitor(monitor, time);
    }
  }

  bool _monitorDue(Data monitor, DateTime time) {
    if (monitor['cadence'] == 'check_in') return false;
    final currentMinute = time.hour * 60 + time.minute;
    if (currentMinute < (monitor['minute'] as num? ?? 0).toInt()) return false;
    if (monitor['cadence'] == 'daily') {
      return monitor['lastRunDay'] != day(time);
    }
    final plannedWeekday = (monitor['weekday'] as num? ?? DateTime.monday)
        .toInt();
    return time.weekday >= plannedWeekday &&
        monitor['lastRunWeek'] != _monitorWeekKey(time);
  }

  int _monitorWeekKey(DateTime time) {
    final firstDay = DateTime(time.year, 1, 1);
    return time.year * 100 + (time.difference(firstDay).inDays ~/ 7);
  }

  DateTime _nextMonitorRun(Data monitor, DateTime from) {
    final minute = (monitor['minute'] as num? ?? 0).toInt();
    var next = DateTime(
      from.year,
      from.month,
      from.day,
      minute ~/ 60,
      minute % 60,
    );
    if (monitor['cadence'] == 'weekly') {
      final weekday = (monitor['weekday'] as num? ?? from.weekday).toInt();
      next = next.add(Duration(days: (weekday - next.weekday + 7) % 7));
      if (!next.isAfter(from)) next = next.add(const Duration(days: 7));
    } else if (!next.isAfter(from)) {
      next = next.add(const Duration(days: 1));
    }
    return next;
  }

  bool _isMonitorQuiet(Data monitor, DateTime time) {
    final start = (monitor['quietStart'] as num?)?.toInt() ?? 22 * 60;
    final end = (monitor['quietEnd'] as num?)?.toInt() ?? 7 * 60;
    final current = time.hour * 60 + time.minute;
    return start <= end
        ? current >= start && current < end
        : current >= start || current < end;
  }

  Future<void> _runTopicMonitor(
    Data monitor,
    DateTime time, {
    bool manual = false,
  }) async {
    final projectId = '${monitor['projectId']}';
    final runKey = 'monitor-${monitor['id']}-${day(time)}';
    monitor
      ..['status'] = 'Checking'
      ..['lastRunDay'] = day(time)
      ..['lastCheckAt'] = time.toIso8601String();
    if (monitor['cadence'] == 'weekly') {
      monitor['lastRunWeek'] = _monitorWeekKey(time);
    }
    workspace.save();
    try {
      final seeds = <String>[
        if ('${monitor['topic'] ?? ''}'.trim().isNotEmpty)
          '${monitor['topic']}'.trim(),
        ...((monitor['channels'] as List? ?? const []).map(
          (channel) => '${monitor['topic'] ?? ''} $channel'.trim(),
        )),
      ].take((monitor['callBudget'] as num? ?? 4).toInt()).toList();
      final results = <Object?>[];
      for (var index = 0; index < seeds.length; index++) {
        if (_disposed || allPaused || monitor['enabled'] != true) return;
        final result = await background.run(DeviceWork.research, () async {
          if (monid.scheduledEnabled) {
            return monid.lookup(
              '/free/youtube/search',
              {'query': seeds[index], 'limit': 10},
              requestId: '$runKey-$index',
              background: !manual,
              allowScheduled: monid.scheduledEnabled,
              workspaceId: projectId,
              itemId: monitor['itemId']?.toString(),
            );
          }
          return toolkit.invoke(
            'youtube_search',
            {'query': seeds[index], 'maxResults': 10},
            projectId: projectId,
            timeout: const Duration(seconds: 45),
          );
        }, interactive: manual);
        if (result is MonidResult &&
            !const {
              MonidOutcome.ok,
              MonidOutcome.empty,
            }.contains(result.outcome)) {
          throw StateError(
            result.reason ?? 'Monid check ${result.outcome.name}.',
          );
        }
        if (result is Map && result['ok'] == false) {
          throw StateError('${result['error'] ?? 'YouTube search failed.'}');
        }
        results.add(result);
      }
      final rows = <Map<String, dynamic>>[];
      for (final result in results) {
        final value = result is MonidResult
            ? result.data
            : result is Map
            ? result['results']
            : null;
        final list = value is Map ? value['untrustedData'] : value;
        if (list is List) {
          rows.addAll(
            list.whereType<Map>().map((row) => Map<String, dynamic>.from(row)),
          );
        }
      }
      final prior = (monitor['lastSeenIds'] as List? ?? const [])
          .map((value) => '$value')
          .toSet();
      final seen = <String>{};
      final newIds = <String>[];
      final newRows = <Map<String, dynamic>>[];
      for (final row in rows) {
        final resultId =
            '${row['platformId'] ?? row['videoId'] ?? row['id'] ?? row['canonicalUrl'] ?? row['url'] ?? ''}'
                .trim();
        if (resultId.isNotEmpty &&
            seen.add(resultId) &&
            !prior.contains(resultId)) {
          newIds.add(resultId);
          newRows.add(row);
        }
      }
      final allSeen = {...prior, ...seen}.toList();
      monitor
        ..['status'] = 'Checked'
        ..['lastSuccessfulCheck'] = time.toIso8601String()
        ..['coverage'] = monid.scheduledEnabled
            ? 'Monid free YouTube search'
            : 'Direct YouTube search'
        ..['lastResultCount'] = rows.length
        ..['newResultCount'] = newIds.length
        ..['lastSeenIds'] = allSeen.length > 300
            ? allSeen.sublist(allSeen.length - 300)
            : allSeen;
      if (monitor['cadence'] != 'check_in') {
        monitor['nextRun'] = _nextMonitorRun(monitor, time).toIso8601String();
      }
      if (newIds.isNotEmpty) {
        final topic = [
          '${monitor['topic'] ?? ''}'.trim(),
          ...((monitor['channels'] as List? ?? const []).map(
            (channel) => '$channel',
          )),
        ].where((value) => value.isNotEmpty).join(' · ');
        final summary =
            'Monitor “$topic” found ${newIds.length} new public result${newIds.length == 1 ? '' : 's'}.';
        if (monitor['delivery'] == 'notify') {
          final recent = newRows.any((row) {
            final rawDate =
                row['publishedAt'] ??
                row['published_at'] ??
                row['postedAt'] ??
                row['createdAt'];
            final published = rawDate is String
                ? DateTime.tryParse(rawDate)
                : null;
            return published != null &&
                !published.isAfter(time.add(const Duration(minutes: 5))) &&
                published.isAfter(time.subtract(const Duration(hours: 24)));
          });
          if (recent && monitor['lastNotificationId'] != runKey) {
            workspace.add(
              'home',
              '$summary Review the evidence in ${workspace.find(projectId)?['name'] ?? 'the project'}.',
              source: 'Topic monitor',
              origin: 'automation',
              state: 'complete',
            );
            monitor['lastNotificationId'] = runKey;
          }
        } else {
          final pending = workspace.data['pendingMonitorBriefs'] as List? ?? [];
          if (!pending.any(
            (row) =>
                row is Map &&
                row['monitorId'] == monitor['id'] &&
                row['runKey'] == runKey,
          )) {
            pending.add({
              'monitorId': monitor['id'],
              'runKey': runKey,
              'projectId': projectId,
              'itemId': monitor['itemId'],
              'summary': summary,
              'createdAt': time.toIso8601String(),
            });
          }
          workspace.data['pendingMonitorBriefs'] = pending;
        }
      }
    } catch (error) {
      if (monitor['enabled'] != true || allPaused || _disposed) {
        monitor['status'] = 'Stopped';
      } else {
        monitor
          ..['status'] = SecretVault.redact('$error')
          ..['nextRun'] = _nextMonitorRun(monitor, time).toIso8601String();
      }
    }
    workspace.save();
  }

  Data scheduleTurn({
    required String title,
    required String prompt,
    required int minute,
    required String key,
    required String cadence,
    DateTime? asOf,
  }) {
    final t = asOf ?? DateTime.now();
    if (key != 'home') {
      final parts = key.split('/');
      final project = parts.length == 2 ? workspace.find(parts.first) : null;
      final role = parts.length == 2 ? int.tryParse(parts.last) : null;
      if (project == null ||
          project['closed'] == true ||
          role == null ||
          !effectiveProjectRoles(
            workspace,
            project,
          ).activeRoles.contains(role)) {
        throw const FormatException(
          'Choose an active project chat to schedule.',
        );
      }
      if (workspace.itemForThread(key) == null) {
        throw const FormatException('Choose an active item to schedule.');
      }
    }
    final pinnedItem = key == 'home' ? null : workspace.itemForThread(key);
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
    final duplicate = schedules
        .where(
          (job) =>
              job['enabled'] == true &&
              job['prompt'] == prompt.trim() &&
              job['minute'] == minute &&
              job['thread'] == key &&
              job['cadence'] == cadence &&
              job['model'] == activeModel &&
              job['itemId'] == pinnedItem?.id &&
              job['revisionId'] == pinnedItem?.currentRevisionId,
        )
        .firstOrNull;
    if (duplicate != null) return duplicate;
    final scheduled = <String, dynamic>{
      'id': id(),
      'name': clean(title),
      'prompt': prompt.trim(),
      'thread': key,
      'itemId': pinnedItem?.id,
      'revisionId': pinnedItem?.currentRevisionId,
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
    schedules.insert(0, scheduled);
    workspace.save();
    _scheduleChanged();
    return scheduled;
  }

  bool dueTurn(Data job, DateTime time) {
    if (job['status'] == 'paused_migration' ||
        job['enabled'] != true ||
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

  /// One pass over everything that may act without the creator. Each part is
  /// gated by its own automation, and Pause All is read again after every wait.
  Future<void> runChecks([DateTime? at]) async {
    if (_disposed || _checking) return;
    _checking = true;
    try {
      final instant = at ?? timeNow();
      // Times and days are the creator's own, also while travelling.
      final time = workspace.creatorLocal(instant);
      final cause = _lastCheck == null
          ? 'startup'
          : instant.difference(_lastCheck!).abs() > const Duration(minutes: 5)
          ? 'resume'
          : isConnected && !_wasOnline
          ? 'network'
          : null;
      final since =
          _lastCheck ??
          DateTime.tryParse('${workspace.data["lastCheckAt"] ?? ""}');
      _lastCheck = instant;
      _wasOnline = isConnected;
      workspace.data['lastCheckAt'] = instant.toIso8601String();
      // Reconciling only corrects records, so it also runs while paused.
      if (cause != null) {
        reconcile(
          time,
          cause,
          since: since == null ? null : workspace.creatorLocal(since),
        );
      }
      // Pause All holds briefs, alerts, ideas, routines and retries alike.
      // What was due stays listed and is settled when the creator resumes.
      if (allPaused) {
        for (final monitor
            in schedules.where((row) => row['kind'] == 'monitor').toList()) {
          stopMonitor(monitor);
        }
        return;
      }
      if (!isBusy('home')) {
        final alert =
            workspace.heldReason('alerts', time) == null &&
            workspace.alertIfDue(time);
        final idea =
            workspace.heldReason('evening', time) == null &&
            (workspace.checkInIfDue(time) || workspace.draftAfterSilence(time));
        final due = workspace.heldReason('alerts', time) == null && workspace.remindDraftsDue(time);
        if (alert || idea || due) _scheduleChanged();
        await _researchAfterSilence(time);
        if (_disposed || allPaused) return;
      }
      await runRoutines(time);
      if (_disposed || allPaused) return;
      await _runTopicMonitors(time);
      if (_disposed || allPaused) return;
      if (isConnected &&
          workspace.heldReason('retry', time, quiet: false) == null) {
        await runWaitingRetries(instant);
      }
      for (final job in chatJobs.toList()) {
        if (_disposed || allPaused) return;
        if (!schedules.contains(job) || job['status'] == 'paused_migration') {
          continue;
        }
        final key = job['thread'] as String;
        final p = key == 'home' ? null : workspace.find(key.split('/').first);
        if (key != 'home' && (p == null || p['closed'] == true)) {
          job['enabled'] = false;
          setScheduledStatus(job, 'Paused · project closed');
          continue;
        }
        if (p != null) {
          final role = int.tryParse(key.split('/').last);
          if (role == null ||
              !effectiveProjectRoles(workspace, p).activeRoles.contains(role)) {
            job['enabled'] = false;
            setScheduledStatus(job, 'Paused · role disabled');
            continue;
          }
        }
        if (job['replyId'] != null) {
          final reply = workspace.findMessageById(key, job['replyId']);
          final state = reply?['state'];
          if (isBusy(key) && ['sending', 'streaming'].contains(state)) continue;
          job.remove('replyId');
          final done = ['complete', 'recovered'].contains(state);
          setScheduledStatus(
            job,
            done ? 'Completed · see chat' : 'Interrupted · check chat',
          );
          // Recorded under the day it was sent, not the day it was noticed.
          _record(
            job,
            'schedule',
            DateTime.tryParse('${job["lastAt"]}') ?? time,
            done ? 'done' : 'interrupted',
            changed: done
                ? 'One AI turn finished in the chat.'
                : 'The turn stopped before it finished.',
            owner: done ? '' : 'Check the chat before running it again.',
          );
        }
        if (!dueTurn(job, time)) continue;
        final mark = engine.accountMark(activeModel);
        if (activeModel != job['model'] ||
            isBlockedContent(job['prompt']) ||
            (job['account'] ??= mark) != mark) {
          job['enabled'] = false;
          if (!isBlockedContent(job['prompt'])) job['decision'] = 'account';
          setScheduledStatus(
            job,
            activeModel != job['model'] || isBlockedContent(job['prompt'])
                ? 'Paused · model or privacy changed'
                : 'Paused · account changed',
          );
          _record(
            job,
            'schedule',
            time,
            'paused',
            changed: 'Nothing was sent. The schedule is paused.',
            owner: 'It was approved for another model, account or privacy setting.',
          );
          continue;
        }
        final late = Duration(
          minutes:
              time.hour * 60 + time.minute - (job['minute'] as num).toInt(),
        );
        if (late > Automations.lateLimit ||
            '${job["firstDay"]}'.compareTo(day(time)) < 0 &&
                job['cadence'] == 'Once') {
          // Too late to be what the creator asked for: it waits for a decision.
          job['lastDay'] = day(time);
          job['missedDay'] = day(time);
          job['decision'] = 'missed';
          if (job['cadence'] == 'Once') job['enabled'] = false;
          setScheduledStatus(job, 'Missed · run now or skip');
          _record(
            job,
            'schedule',
            time,
            'missed',
            changed: 'Nothing was sent.',
            remains: 'The turn was not run.',
            owner: 'Running it late needs your say.',
          );
          continue;
        }
        if (!isConnected || isBusy(key)) {
          setScheduledStatus(
            job,
            isConnected ? 'Waiting for this chat' : 'Waiting for your AI',
          );
          continue;
        }
        await _dispatch(job, time);
      }
    } finally {
      _checking = false;
    }
  }

  /// Sends one occurrence of a schedule, once.
  Future<void> _dispatch(Data job, DateTime time) async {
    final key = job['thread'] as String;
    final p = key == 'home' ? null : workspace.find(key.split('/').first);
    // One fixed id per occurrence: if the app closes between this save and
    // the request, startup sees no request and makes the turn due again;
    // if the request exists, sending it twice still gives one run.
    final occurrence = 'sched-${job['id']}-${day(time)}';
    job['lastDay'] = day(time);
    job['lastAt'] = time.toIso8601String();
    job['occurrence'] = occurrence;
    job.remove('decision');
    if (job['cadence'] == 'Once') job['enabled'] = false;
    job['status'] = 'Dispatching';
    workspace.save();
    final roleIdx = int.tryParse(key.split('/').last) ?? 0;
    if (p != null &&
        !effectiveProjectRoles(workspace, p).activeRoles.contains(roleIdx)) {
      job['enabled'] = false;
      setScheduledStatus(job, 'Paused · role disabled');
      return;
    }
    if (p != null) {
      final item = workspace.contentItem(job['itemId']?.toString() ?? '');
      if (item == null ||
          item.archived ||
          item.workspaceId != p['id'] ||
          item.currentRevisionId != job['revisionId']) {
        job['enabled'] = false;
        setScheduledStatus(job, 'Paused · item changed');
        return;
      }
    }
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
        assignedItemId: job['itemId']?.toString(),
        assignedRevisionId: job['revisionId']?.toString(),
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
        setScheduledStatus(
          job,
          allPaused
              ? 'Stopped · all work paused'
              : 'Not completed · check Models and privacy',
        );
        _record(
          job,
          'schedule',
          time,
          'failed',
          changed: 'The turn was not completed.',
          owner: result.message ?? '',
        );
      }
    } catch (_) {
      setScheduledStatus(job, 'Interrupted · check chat before retrying');
    }
  }

  void _record(
    Data job,
    String kind,
    DateTime time,
    String outcome, {
    required String changed,
    String remains = '',
    String owner = '',
  }) {
    workspace.logAutomation(
      '$kind:${job["id"]}',
      occurrence:
          '${job["id"]}-${day(time)}-${kind == "routine" ? time.hour * 60 + time.minute : ""}',
      at: time,
      trigger: kind == 'routine'
          ? 'Its schedule ${job["schedule"]} matched.'
          : 'Its time ${clockLabel((job["minute"] as num).toInt())} was reached.',
      checked: 'Pause, model, account, privacy, project and connection.',
      changed: changed,
      remains: remains,
      owner: owner,
      outcome: outcome,
    );
  }

  /// After a restart: a scheduled turn marked as started whose request was
  /// never saved did not happen, so it becomes due again instead of being lost.
  void reconcileSchedules() {
    for (final job in schedules) {
      final occurrence = job['occurrence']?.toString();
      if (job['status'] != 'Dispatching' || occurrence == null) continue;
      final made =
          runs.latest(occurrence) != null ||
          workspace.findMessageById(job['thread'].toString(), occurrence) !=
              null;
      if (made) {
        job['status'] = 'Interrupted · check chat';
        job['decision'] = 'interrupted';
      } else {
        job.remove('lastDay');
        if (job['cadence'] == 'Once') job['enabled'] = true;
        job['status'] = 'Scheduled';
      }
      job.remove('occurrence');
    }
    // A routine that was sending when the app closed may or may not have run.
    for (final r in workspace.routines.where(
      (r) => r['lastStatus'] == 'sending',
    )) {
      r['lastStatus'] = 'interrupted';
      r['decision'] = 'interrupted';
    }
  }

  /// Runs at startup, after the app or device was away, and when the
  /// connection returns. It only corrects records: nothing is sent, and jobs
  /// that share a cause become one decision for the creator.
  void reconcile(DateTime time, String cause, {DateTime? since}) {
    reconcileSchedules();
    final mark = engine.accountMark(activeModel);
    var held = 0, missed = 0;
    for (final r in workspace.routines.where((r) => r['enabled'] == true)) {
      if (r['model'] != null &&
          (r['model'] != activeModel || (r['account'] ?? mark) != mark)) {
        r['enabled'] = false;
        r['pausedReason'] = 'Model or account changed';
        r['decision'] = 'account';
        held++;
        continue;
      }
      // A time that passed while the app was away is noted, never run late.
      if (since == null) continue;
      final cron = CronTime.parse('${r["schedule"]}');
      final from = time.difference(since) > const Duration(days: 1)
          ? time.subtract(const Duration(days: 1))
          : since;
      for (
        var m = DateTime(
          from.year,
          from.month,
          from.day,
          from.hour,
          from.minute + 1,
        );
        m.isBefore(
          DateTime(time.year, time.month, time.day, time.hour, time.minute),
        );
        m = m.add(const Duration(minutes: 1))
      ) {
        if (cron?.matches(r['timeZone'] == 'UTC' ? m.toUtc() : m) != true) {
          continue;
        }
        r['lastStatus'] = 'missed · not run late';
        r['missedAt'] = m.toIso8601String();
        missed++;
        break;
      }
    }
    for (final job in chatJobs.where((j) => j['enabled'] == true)) {
      if (job['model'] == activeModel && (job['account'] ?? mark) == mark) {
        continue;
      }
      job['enabled'] = false;
      job['decision'] = 'account';
      job['status'] = job['model'] != activeModel
          ? 'Paused · model or privacy changed'
          : 'Paused · account changed';
      held++;
    }
    final open = workspace
        .attention(time, includeSnoozed: true)
        .where((a) => a.key.startsWith('decision-'))
        .length;
    if (held + missed + open > 0) {
      workspace.logAutomation(
        'reconcile',
        occurrence: '$cause-${time.toIso8601String()}',
        at: time,
        trigger: switch (cause) {
          'startup' => 'The app started.',
          'network' => 'Your AI connection returned.',
          _ => 'The app was away for a while.',
        },
        checked: 'Schedules, routines and retries against pause, model, account and what was already sent.',
        changed: [
          if (held > 0) '$held paused because the model or account changed.',
          if (missed > 0)
            '$missed routine time${missed == 1 ? "" : "s"} passed and will not run late.',
          if (held + missed == 0) 'Nothing.',
        ].join(' '),
        remains: open == 0
            ? ''
            : '$open decision${open == 1 ? "" : "s"} in Needs you.',
        owner: open == 0 ? '' : 'Only you can say whether work that stopped or was missed should run.',
        outcome: 'reconciled',
      );
    }
    workspace.save();
  }

  /// The creator's answer to one decision. Running sends each job once, now,
  /// after the same checks as any scheduled turn; skipping only clears it.
  Future<void> settleDecision(
    String cause, {
    required bool run,
    DateTime? at,
  }) async {
    final time = workspace.creatorLocal(at ?? timeNow());
    final mark = engine.accountMark(activeModel);
    for (final job in workspace.decisionJobs(cause)) {
      if (job['status'] == 'paused_migration') continue;
      job.remove('decision');
      final routine = workspace.routines.contains(job);
      if (!run) {
        if (!routine) {
          setScheduledStatus(
            job,
            cause == 'account' ? 'Paused by you' : 'Skipped by you',
          );
        }
        continue;
      }
      if (cause == 'account') {
        // Approving again binds the job to the model and account in use now.
        job['model'] = activeModel;
        job['account'] = mark;
        job['enabled'] = true;
        job.remove('pausedReason');
        if (!routine) setScheduledStatus(job, 'Scheduled');
        continue;
      }
      if (allPaused || routine) continue;
      if (activeModel != job['model'] ||
          (job['account'] ?? mark) != mark ||
          !isConnected ||
          isBusy('${job["thread"]}')) {
        job['decision'] = cause;
        continue;
      }
      await _dispatch(job, time);
      if (_disposed) return;
    }
    workspace.recordAudit(
      actor: 'creator',
      action: 'decision_settled',
      outcome: run ? 'run' : 'skipped',
      detail: cause,
    );
    workspace.save();
    _scheduleChanged();
  }

  bool get allPaused =>
      workspace.data['allPaused'] == true ||
      (workspace.data['migrationState'] as Map?)?['status'] == 'in_progress';

  /// Stops running replies and holds everything scheduled. Finished work stays.
  Future<void> pauseAll() async {
    workspace.data['allPaused'] = true;
    for (final monitor
        in schedules.where((row) => row['kind'] == 'monitor').toList()) {
      stopMonitor(monitor);
    }
    background.invalidate();
    _interruptResearch(ResearchState.paused);
    workspace.recordAudit(
      actor: 'creator',
      action: 'all_work_paused',
      outcome: 'ok',
    );
    workspace.save();
    for (final thread in busyThreads.toList()) {
      await cancelRun(thread);
    }
    workspace.save();
    _scheduleChanged();
  }

  /// Scheduled turns and prompts that came due during the pause are skipped,
  /// not run late. A brief waits for the next eligible home message.
  void resumeAll([DateTime? at]) {
    final time = workspace.creatorLocal(at ?? timeNow());
    bool missed(Data j) =>
        dueTurn(j, time) ||
        j['enabled'] == true &&
            j['cadence'] == 'Once' &&
            '${j["firstDay"]}'.compareTo(day(time)) < 0;
    for (final job in chatJobs.where(missed).toList()) {
      job['lastDay'] = day(time);
      if (job['cadence'] == 'Once') job['enabled'] = false;
      setScheduledStatus(job, 'Skipped while paused');
      _record(
        job,
        'schedule',
        time,
        'skipped',
        changed: 'Nothing was sent. Its time passed while all work was paused.',
      );
    }
    workspace.passCheckIn(time);
    for (final thread in Map.of(_waitingRetries).keys) {
      final wait = _waitingRetries[thread] as Map;
      final due = DateTime.tryParse('${wait["at"]}');
      if (due == null || !due.isAfter(at ?? timeNow())) {
        _waitingRetries.remove(thread);
      }
    }
    workspace.data.remove('allPaused');
    background.wake();
    workspace.recordAudit(
      actor: 'creator',
      action: 'all_work_resumed',
      outcome: 'ok',
    );
    workspace.save();
    _scheduleChanged();
  }

  void startChecks() {
    if (_disposed || _checkTimer != null) return;
    unawaited(runChecks());
    unawaited(syncPhone());
    _checkTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(runChecks());
      unawaited(syncPhone());
    });
  }

  /// Runs routines due this minute. A routine missed while the app was closed
  /// waits for its next time instead of running late.
  Future<void> runRoutines(DateTime time) async {
    final minute = DateTime(
      time.year,
      time.month,
      time.day,
      time.hour,
      time.minute,
    );
    final stamp = minute.toIso8601String();
    for (final r in workspace.routines.toList()) {
      if (_disposed || allPaused) return;
      if (r['enabled'] != true || r['lastMinute'] == stamp) continue;
      // A clock set back an hour repeats its minutes; each runs once.
      final ran = r['ranDay'] == day(time)
          ? (r['ranMinutes'] as List? ?? [])
          : [];
      if (ran.contains(stamp)) continue;
      final at = r['timeZone'] == 'UTC' ? minute.toUtc() : minute;
      if (CronTime.parse(r['schedule']?.toString() ?? '')?.matches(at) !=
          true) {
        continue;
      }
      final pid = r['projectId']?.toString();
      final project = pid == null ? null : workspace.find(pid);
      if (pid != null && (project == null || project['closed'] == true)) {
        r['enabled'] = false;
        r['pausedReason'] = 'Project archived';
        continue;
      }
      if ('${r["until"] ?? ""}'.isNotEmpty &&
          day(time).compareTo('${r["until"]}') > 0) {
        r['enabled'] = false;
        r['pausedReason'] = 'Ended on ${r["until"]}';
        continue;
      }
      final mark = engine.accountMark(activeModel);
      if (activeModel != (r['model'] ??= activeModel) ||
          (r['account'] ??= mark) != mark) {
        r['enabled'] = false;
        r['pausedReason'] = 'Model or account changed';
        r['decision'] = 'account';
        _record(
          r,
          'routine',
          time,
          'paused',
          changed: 'Nothing was sent. The routine is paused.',
          owner: 'It first ran with another model or account.',
        );
        continue;
      }
      r['lastMinute'] = stamp;
      r['ranDay'] = day(time);
      r['ranMinutes'] = [...ran, stamp];
      if (ran.length >= Automations.routineBudget(r)) {
        r['lastStatus'] = 'daily limit reached';
        _record(
          r,
          'routine',
          time,
          'skipped',
          changed:
              'Nothing was sent. Today\'s limit of ${Automations.routineBudget(r)} turns is used.',
        );
        continue;
      }
      if (!isConnected) {
        r['lastStatus'] = 'skipped · AI offline';
        _record(
          r,
          'routine',
          time,
          'skipped',
          changed: 'Nothing was sent. Your AI was not connected.',
          remains: 'It runs at its next time.',
        );
        continue;
      }
      r['lastRunAt'] = time.toIso8601String();
      r['lastStatus'] = 'sending';
      workspace.save();
      final role = (r['role'] as num?)?.toInt() ?? 0;
      final result = await sendMessage(
        rawText: r['prompt'].toString(),
        threadKey: pid == null ? 'home' : '$pid/$role',
        project: project,
        roleIdx: role,
        forceAi: true,
        automated: true,
        messageId: 'routine-${r["id"]}-$stamp',
      );
      if (_disposed) return;
      r['lastStatus'] = result.outcome == SendOutcome.sentToAi
          ? 'sent'
          : allPaused
          ? 'stopped · all work paused'
          : 'failed';
      if (result.message != null) r['lastProblem'] = result.message;
      _record(
        r,
        'routine',
        time,
        result.outcome == SendOutcome.sentToAi ? 'done' : 'failed',
        changed: result.outcome == SendOutcome.sentToAi
            ? 'Sent one AI turn to its chat.'
            : 'The turn was not completed.',
        owner: result.message ?? '',
      );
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
      final m = RegExp(r'^(?:\*|(\d+)(?:-(\d+))?)(?:/(\d+))?$')
          .firstMatch(part);
      if (m == null) return null;
      final start = m[1] == null ? low : int.parse(m[1]!);
      final end = m[2] != null
          ? int.parse(m[2]!)
          : m[1] == null || m[3] != null
          ? high
          : start;
      final step = m[3] == null ? 1 : int.parse(m[3]!);
      if (step < 1 || start < low || end > high || start > end) return null;
      for (var n = start; n <= end; n += step) {
        out.add(n);
      }
    }
    return out;
  }

  bool matches(DateTime t) {
    if (!_fields[0].contains(t.minute) ||
        !_fields[1].contains(t.hour) ||
        !_fields[3].contains(t.month)) {
      return false;
    }
    final day = _fields[2].contains(t.day);
    final weekday = _fields[4].contains(t.weekday % 7);
    // Cron runs on either match when both day fields are set.
    return _anyDay || _anyWeekday ? day && weekday : day || weekday;
  }
}
