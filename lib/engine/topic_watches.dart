part of 'agent_controller.dart';

/// Checks running now, so a manual check and the timer never overlap.
final _checkingWatches = Expando<Set<String>>();

/// Read-only public watches. They use no AI model and share the schedule list
/// with chat turns, but nothing else about them.
extension TopicWatches on AgentController {
  static const _maxAttempts = 3;
  static const _waits = [Duration(minutes: 5), Duration(minutes: 20)];
  static const platforms = {
    ResearchPlatform.youtube: 'YouTube',
    ResearchPlatform.tiktok: 'TikTok',
    ResearchPlatform.reddit: 'Reddit',
    ResearchPlatform.instagram: 'Instagram',
    ResearchPlatform.x: 'X',
    ResearchPlatform.linkedin: 'LinkedIn',
  };

  Set<String> get _watchesInFlight => _checkingWatches[this] ??= {};

  List<Data> monitorsFor([String? projectId]) => schedules
      .where(
        (row) =>
            row['kind'] == 'monitor' &&
            (projectId == null || row['projectId'] == projectId),
      )
      .toList();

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
    String? accountId,
    bool monidOnly = false,
    ResearchPlatform platform = ResearchPlatform.youtube,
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
    if (!_validWatchTarget(platform, topic, safeChannels, monidOnly, cadence)) {
      throw const FormatException(
        'Choose a supported public topic or source for this network.',
      );
    }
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
      'name': _watchLabel(clean(topic), safeChannels),
      'projectId': projectId,
      'itemId': item?.id,
      'accountId': ?accountId,
      'topic': clean(topic),
      'channels': safeChannels,
      if (platform != ResearchPlatform.youtube) 'platform': platform.name,
      'cadence': cadence,
      'weekday': workspace.creatorLocal(timeNow()).weekday,
      'minute': minute,
      'callBudget': callBudget,
      'quietStart': quietStart,
      'quietEnd': quietEnd,
      'delivery': delivery,
      if (monidOnly) 'provider': 'monid',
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

  String _watchLabel(String topic, List channels) => [
    if (topic.trim().isNotEmpty) topic.trim(),
    ...channels.map((channel) => '$channel'),
  ].join(' · ');

  String monitorLabel(Data monitor) => _watchLabel(
    '${monitor['topic'] ?? ''}',
    monitor['channels'] is List ? monitor['channels'] as List : const [],
  );

  ResearchPlatform? _watchPlatform(Data monitor) {
    final value = monitor['platform'];
    return value == null
        ? ResearchPlatform.youtube
        : ResearchPlatform.values.asNameMap()['$value'];
  }

  String? monitorNetwork(Data monitor) => platforms[_watchPlatform(monitor)];

  ResearchNeed? _typedWatchNeed(
    ResearchPlatform platform,
    String query, {
    String? source,
  }) {
    final resource = source == null
        ? null
        : ResearchResource.parse(platform, source);
    final operation = source == null
        ? ResearchOperation.search
        : switch ((platform, resource?.kind)) {
            (ResearchPlatform.tiktok, ResourceKind.account) =>
              ResearchOperation.uploads,
            (ResearchPlatform.reddit, ResourceKind.community) =>
              ResearchOperation.communityPosts,
            (ResearchPlatform.linkedin, ResourceKind.member) =>
              ResearchOperation.memberPosts,
            (ResearchPlatform.linkedin, ResourceKind.company) =>
              ResearchOperation.companyPosts,
            _ => null,
          };
    if (operation == null || providerFor(platform, operation) == null) {
      return null;
    }
    return ResearchNeed(
      platform: platform,
      operation: operation,
      query: source == null ? query.trim() : null,
      resource: resource,
    );
  }

  bool _validWatchTarget(
    ResearchPlatform platform,
    String topic,
    List<String> channels,
    bool monidOnly,
    String cadence,
  ) {
    if (!platforms.containsKey(platform)) return false;
    if (platform == ResearchPlatform.youtube) return true;
    if (cadence == 'check_in') return false;
    if (monidOnly &&
        platform != ResearchPlatform.reddit &&
        platform != ResearchPlatform.tiktok) {
      return false;
    }
    return (topic.trim().isEmpty || _typedWatchNeed(platform, topic) != null) &&
        channels.every(
          (source) => _typedWatchNeed(platform, '', source: source) != null,
        );
  }

  void _haltMonitor(Data monitor, String status, {String? reason, String? by}) {
    monitor
      ..['enabled'] = false
      ..['status'] = status
      ..remove('nextAction');
    if (reason != null) monitor['reason'] = reason;
    if (by == null) {
      monitor.remove('pausedBy');
    } else {
      monitor['pausedBy'] = by;
    }
  }

  void stopMonitor(Data monitor, {String? reason}) {
    _haltMonitor(monitor, 'Stopped', reason: reason);
    workspace.save();
    _scheduleChanged();
  }

  void pauseMonitor(Data monitor) {
    if (monitor['kind'] != 'monitor') return;
    _haltMonitor(monitor, 'Paused by you', by: 'creator');
    workspace.save();
    _scheduleChanged();
  }

  /// Turning a watch on again is a new approval, checked like a new watch.
  /// The times that passed meanwhile are not made up.
  String? resumeMonitor(Data monitor) {
    if (monitor['kind'] != 'monitor') return 'That is not a watch.';
    final project = workspace.find('${monitor['projectId']}');
    if (project != null) {
      monitor['policyGeneration'] = WorkspacePolicy.fromLegacyProject(project)
          .policyVersion;
    }
    final refusal = _watchRefusal(monitor);
    if (refusal != null) return refusal;
    _enableMonitor(monitor, workspace.creatorLocal(timeNow()));
    workspace.save();
    _scheduleChanged();
    return null;
  }

  void _enableMonitor(Data monitor, DateTime time) {
    final slot = _monitorSlot(monitor, time);
    if (slot != null) monitor['lastRunDay'] = day(slot);
    monitor
      ..['enabled'] = true
      ..['status'] = 'Scheduled'
      ..['nextRun'] = _nextMonitorRun(monitor, time).toIso8601String()
      ..remove('pausedBy')
      ..remove('reason')
      ..remove('nextAction')
      ..remove('run');
  }

  /// Pause All keeps which watches were running, so resuming restores those
  /// and leaves the ones the creator had stopped.
  void _holdMonitors() {
    final running = monitorsFor().where((row) => row['enabled'] == true);
    if (running.isEmpty) return;
    for (final monitor in running.toList()) {
      _haltMonitor(monitor, 'Stopped', by: 'all');
    }
    workspace.save();
    _scheduleChanged();
  }

  void _releaseMonitors(DateTime time) {
    for (final monitor in monitorsFor()) {
      if (monitor['pausedBy'] != 'all') continue;
      final refusal = _watchRefusal(monitor);
      if (refusal == null) {
        _enableMonitor(monitor, time);
      } else {
        _haltMonitor(monitor, 'Stopped', reason: refusal);
      }
    }
  }

  void stopProjectMonitors(
    String projectId, {
    String reason = 'Researcher permission changed.',
  }) {
    for (final monitor in monitorsFor(projectId)) {
      if (monitor['enabled'] == true) {
        _haltMonitor(monitor, 'Stopped', reason: reason);
      }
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
    final time = workspace.creatorLocal(timeNow());
    final refusal = _watchRefusal(monitor);
    if (refusal != null) return stopMonitor(monitor, reason: refusal);
    await _checkMonitor(monitor, time, manual: true);
  }

  /// Why this watch may not run now, from the records as they are now.
  String? _watchRefusal(Data monitor) {
    final project = workspace.find('${monitor['projectId']}');
    if (project == null || project['closed'] == true) {
      return 'The project is closed.';
    }
    if (!effectiveProjectRoles(workspace, project).activeRoles.contains(1) ||
        monitor['policyGeneration'] !=
            WorkspacePolicy.fromLegacyProject(project).policyVersion) {
      return 'Researcher permission changed.';
    }
    final accountId = monitor['accountId'];
    if (accountId != null &&
        !workspace
            .rows('accounts')
            .any(
              (a) =>
                  (a['id'] == accountId || a['provider'] == accountId) &&
                  a['status'] == 'connected' &&
                  a['canRead'] == true,
            )) {
      return 'Access to its account was removed.';
    }
    if (monitor['topic'] is! String? ||
        monitor['channels'] is! List? ||
        monitor['minute'] is! num ||
        !const {'daily', 'weekly', 'check_in'}.contains(monitor['cadence']) ||
        monitorLabel(monitor).isEmpty) {
      return 'Its saved settings are incomplete.';
    }
    final label = monitorLabel(monitor);
    final platform = _watchPlatform(monitor);
    if (platform == null ||
        !_validWatchTarget(
          platform,
          '${monitor['topic'] ?? ''}',
          (monitor['channels'] as List? ?? const []).map((value) => '$value').toList(),
          monitor['provider'] == 'monid',
          '${monitor['cadence']}',
        )) {
      return 'Its saved public source does not match the selected network.';
    }
    if (isBlockedContent(label) || workspace.carriesForgotten(label)) {
      return 'It names something you made private or removed.';
    }
    return null;
  }

  /// A check that was under way when the app closed becomes due again. The
  /// attempt it used stays counted, so a crash cannot repeat it forever.
  /// Older builds also paused watches as if they had an AI model; the app did
  /// that, never the creator, so only those are restored.
  void _reconcileMonitors() {
    for (final monitor in monitorsFor()) {
      if (monitor['status'] == 'Checking') {
        monitor['status'] = 'Scheduled';
        final run = monitor['run'];
        if (run is Map) run.remove('retryAt');
      }
      final status = '${monitor['status']}';
      if (monitor['decision'] == 'account' &&
          (status == 'Paused · model or privacy changed' ||
              status == 'Paused · account changed')) {
        monitor
          ..['enabled'] = true
          ..['status'] = 'Scheduled';
      }
      monitor
        ..remove('decision')
        ..remove('model')
        ..remove('account');
    }
  }

  Future<void> _runTopicMonitors(DateTime time) async {
    for (final monitor in monitorsFor()) {
      if (_disposed || allPaused) return;
      try {
        if (monitor['status'] == 'paused_migration') continue;
        _deliverMonitor(monitor, time);
        if (monitor['enabled'] != true) continue;
        final refusal = _watchRefusal(monitor);
        if (refusal != null) {
          stopMonitor(monitor, reason: refusal);
          continue;
        }
        if (!_monitorDue(monitor, time)) continue;
        await _checkMonitor(monitor, time);
      } catch (error) {
        // One broken watch never holds up the next.
        monitor['status'] = 'Could not check · trying again later';
        workspace.save();
      }
    }
  }

  /// The latest planned time at or before [time], unless the watch is newer.
  DateTime? _monitorSlot(Data monitor, DateTime time) {
    final minute = (monitor['minute'] as num? ?? 0).toInt();
    var slot = DateTime(
      time.year,
      time.month,
      time.day,
      minute ~/ 60,
      minute % 60,
    );
    if (monitor['cadence'] == 'weekly') {
      final weekday = (monitor['weekday'] as num? ?? DateTime.monday).toInt();
      slot = DateTime(
        slot.year,
        slot.month,
        slot.day - (slot.weekday - weekday + 7) % 7,
        slot.hour,
        slot.minute,
      );
    }
    if (slot.isAfter(time)) {
      slot = DateTime(
        slot.year,
        slot.month,
        slot.day - (monitor['cadence'] == 'weekly' ? 7 : 1),
        slot.hour,
        slot.minute,
      );
    }
    final created = DateTime.tryParse('${monitor['createdAt'] ?? ''}');
    if (created != null && slot.isBefore(workspace.creatorLocal(created))) {
      return null;
    }
    return slot;
  }

  bool _monitorDue(Data monitor, DateTime time) {
    // Looked up only after a check-in without an answer.
    if (monitor['cadence'] == 'check_in') return false;
    final slot = _monitorSlot(monitor, time);
    if (slot == null) return false;
    // Travelling west can bring back a day that was already checked.
    if ('${monitor['lastRunDay'] ?? ''}'.compareTo(day(slot)) >= 0) {
      return false;
    }
    final run = monitor['run'];
    if (run is! Map || run['slot'] != day(slot)) return true;
    final retry = DateTime.tryParse('${run['retryAt'] ?? ''}');
    return retry == null || !retry.isAfter(timeNow());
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
    final weekly = monitor['cadence'] == 'weekly';
    if (weekly) {
      final weekday = (monitor['weekday'] as num? ?? from.weekday).toInt();
      next = DateTime(
        next.year,
        next.month,
        next.day + (weekday - next.weekday + 7) % 7,
        next.hour,
        next.minute,
      );
    }
    if (!next.isAfter(from)) {
      next = DateTime(
        next.year,
        next.month,
        next.day + (weekly ? 7 : 1),
        next.hour,
        next.minute,
      );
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

  Future<VideoLookup> _lookUpWatch(
    Data monitor,
    ({String key, String query, WatchedChannel? channel, String? source}) seed,
    String requestId, {
    required bool manual,
    required bool viaMonid,
  }) => background.run(DeviceWork.research, () async {
    final address = seed.channel?.address;
    final projectId = '${monitor['projectId']}';
    final platform = _watchPlatform(monitor)!;
    final research = bridge?.research;
    final itemId = monitor['itemId']?.toString();
    final origin = manual ? ResearchOrigin.manual : ResearchOrigin.scheduled;
    final caller = ResearchCaller(
      roleId: ResearchCaller.ownerRole,
      threadKey: 'home',
      projectId: projectId,
    );

    Future<VideoLookup> dispatch(
      ResearchRequest request, {
      required bool allowFallback,
    }) async {
      final dispatcher = research!.dispatcher;
      final answer = await dispatcher.dispatch(request);
      final result = VideoLookup.research(
        answer,
        allowFallback: allowFallback && dispatcher.gate.check(request) == null,
      );
      if (result == null) throw const DeviceWorkStopped();
      return result;
    }

    if (platform != ResearchPlatform.youtube) {
      final need = _typedWatchNeed(platform, seed.query, source: seed.source);
      if (research == null || need == null) {
        return VideoLookup(
          LookupStatus.denied,
          platforms[platform]!,
          reason: 'The selected public research source is not available.',
          allowFallback: false,
        );
      }
      return dispatch(
        ResearchRequest(
          operationId: requestId,
          purpose: ResearchPurpose.watch,
          caller: caller,
          projectId: projectId,
          itemId: itemId,
          origin: origin,
          maxAge: ResearchRequest.freshMaxAge,
          need: need,
        ),
        allowFallback: false,
      );
    }
    if (viaMonid) {
      final channel = address == null
          ? null
          : ResearchResource.parse(ResearchPlatform.youtube, address);
      if (research != null && (address == null || channel != null)) {
        return dispatch(
          watchlistRequest(
            operationId: requestId,
            caller: caller,
            projectId: projectId,
            itemId: itemId,
            channel: channel,
            query: address == null ? seed.query : null,
            origin: origin,
          ),
          allowFallback: true,
        );
      }
      final result = await monid.lookup(
        address == null
            ? '/free/youtube/search'
            : '/free/youtube/channel-videos',
        address == null
            ? {'query': seed.query, 'limit': 10}
            : {'channel': address, 'limit': 10},
        requestId: requestId,
        background: !manual,
        allowScheduled: monid.scheduledEnabled,
        workspaceId: projectId,
        itemId: itemId,
      );
      return VideoLookup.monid(result, timeNow());
    }
    final result = await toolkit.invoke(
      address == null ? 'youtube_search' : 'youtube_channel',
      address == null
          ? {'query': seed.query, 'maxResults': 10}
          : {
              address.startsWith('@') ? 'handle' : 'channelUrl': address,
              'maxResults': 10,
              'shorts': false,
            },
      projectId: projectId,
      timeout: const Duration(seconds: 45),
    );
    return VideoLookup.direct(result, timeNow());
  }, interactive: manual);

  Future<void> _checkMonitor(
    Data monitor,
    DateTime time, {
    bool manual = false,
  }) async {
    final key = '${monitor['id']}';
    if (!_watchesInFlight.add(key)) return;
    try {
      await _runTopicMonitor(monitor, time, manual: manual);
    } finally {
      _watchesInFlight.remove(key);
    }
  }

  Future<void> _runTopicMonitor(
    Data monitor,
    DateTime time, {
    required bool manual,
  }) async {
    final slotDay = manual
        ? 'now-${timeNow().millisecondsSinceEpoch}'
        : day(_monitorSlot(monitor, time)!);
    final earlier = monitor['run'];
    final run = earlier is Map && earlier['slot'] == slotDay
        ? Map<String, dynamic>.from(earlier)
        : <String, dynamic>{
            'slot': slotDay,
            'attempts': 0,
            'calls': 0,
            'done': <String>[],
            // Findings of an unfinished earlier check are still news.
            'found': [
              if (earlier is Map && earlier['found'] is List)
                ...earlier['found'] as List,
            ],
            'count': 0,
          };
    final runKey = 'monitor-${monitor['id']}-$slotDay';
    final attempt = (run['attempts'] as num).toInt() + 1;
    run
      ..['attempts'] = attempt
      ..remove('retryAt');
    monitor
      ..['run'] = run
      ..['status'] = 'Checking'
      ..['lastAttemptAt'] = time.toIso8601String()
      ..remove('nextAction');
    workspace.save();

    final topic = '${monitor['topic'] ?? ''}'.trim();
    final platform = _watchPlatform(monitor)!;
    final youtube = platform == ResearchPlatform.youtube;
    final seeds = [
      if (topic.isNotEmpty)
        (key: youtube ? topic : 'topic:$topic', query: topic, channel: null, source: null),
      for (final raw in monitor['channels'] as List? ?? const [])
        if (!youtube)
          (key: 'source:$raw', query: '', channel: null, source: '$raw')
        else if (WatchedChannel.parse('$raw') case final channel)
          (
            key: '@${channel.name}',
            query: '$topic ${channel.name}'.trim(),
            channel: channel,
            source: null,
          ),
    ];
    final budget = (monitor['callBudget'] as num? ?? 4).toInt();
    final monidOnly = monitor['provider'] == 'monid';
    final done = (run['done'] as List).map((v) => '$v').toSet();
    final found = (run['found'] as List).whereType<Map>().toList();
    final prior = (monitor['lastSeenIds'] as List? ?? const [])
        .map((value) => '$value')
        .toSet();
    final fresh = {for (final row in found) '${row['id']}'};
    final unidentified = Map<String, dynamic>.from(run['unidentified'] as Map? ?? const {});
    final problems = <VideoLookup>[];
    final sources = <String>{...?(run['sources'] as List?)?.map((v) => '$v')};
    var spent = false, incomplete = run['incomplete'] == true;
    var calls = (run['calls'] as num).toInt();
    try {
      for (final (index, seed) in seeds.indexed) {
        if (done.contains(seed.key)) continue;
        VideoLookup? result;
        for (final viaMonid in [true, if (youtube) false]) {
          if (youtube && viaMonid && !(monid.scheduledEnabled && monid.ready)) {
            if (monidOnly) {
              result = VideoLookup(
                LookupStatus.denied,
                VideoLookup.monidProvider,
                reason: 'This watch may only use Monid, which is not connected for scheduled research.',
                nextAction: !monid.ready
                    ? 'Check Monid in Settings.'
                    : 'Turn on scheduled checks for Monid in Settings.',
              );
              break;
            }
            continue;
          }
          if (!viaMonid && monidOnly) break;
          if (calls >= budget) {
            spent = true;
            break;
          }
          if (_disposed || allPaused || monitor['enabled'] != true) {
            throw const DeviceWorkStopped();
          }
          calls++;
          run['calls'] = calls;
          workspace.save();
          result = await _lookUpWatch(
            monitor,
            seed,
            // The same question keeps its request ID, so one that may have
            // started is never sent twice.
            '$runKey-$index',
            manual: manual,
            viaMonid: viaMonid,
          );
          if (result.answered || !result.allowFallback) break;
        }
        if (_disposed || allPaused || monitor['enabled'] != true) {
          throw const DeviceWorkStopped();
        }
        final refusal = _watchRefusal(monitor);
        if (refusal != null) {
          stopMonitor(monitor, reason: refusal);
          return;
        }
        if (result == null) continue;
        if (!youtube) {
          unidentified[seed.key] = result.unidentifiedCount;
          run['unidentified'] = unidentified;
        }
        if (!result.answered) {
          problems.add(result);
          continue;
        }
        final own = youtube
            ? [
                for (final video in result.videos)
                  if (seed.channel?.matches(video) ?? true) video.toJson(),
              ]
            : result.researchRows;
        for (final row in own) {
          final id = row['id'] as String;
          if (!prior.contains(id) && fresh.add(id)) {
            found.add(row);
          }
        }
        sources.add(result.provider);
        incomplete = incomplete || result.status == LookupStatus.partial;
        done.add(seed.key);
        run
          ..['done'] = done.toList()
          ..['found'] = found
          ..['sources'] = sources.toList()
          ..['incomplete'] = incomplete
          ..['count'] = (run['count'] as num).toInt() + own.length;
        workspace.save();
      }
    } on DeviceWorkStopped {
      // Stopping is not a failed attempt and nothing is marked as checked.
      run['attempts'] = attempt - 1;
      if (monitor['enabled'] == true) monitor['status'] = 'Scheduled';
      if (!_disposed) workspace.save();
      return;
    } catch (error) {
      problems.add(
        const VideoLookup(
          LookupStatus.unavailable,
          VideoLookup.directProvider,
          reason: 'The public lookup could not run.',
        ),
      );
    }

    final complete = problems.isEmpty && !spent;
    final permanent =
        problems.isNotEmpty &&
        problems.every((p) => p.status == LookupStatus.denied);
    if (!complete &&
        !manual &&
        !spent &&
        !permanent &&
        attempt < _maxAttempts) {
      final asked = problems
          .map((p) => p.retryAfter)
          .whereType<Duration>()
          .fold(Duration.zero, (a, b) => a > b ? a : b);
      final wait = _waits[(attempt - 1).clamp(0, _waits.length - 1)];
      run['retryAt'] = timeNow()
          .add(asked > wait ? asked : wait)
          .toIso8601String();
      monitor['status'] = 'Could not check yet · trying again soon';
      _recordCheck(monitor, runKey, time, attempt, 'retrying', problems, run);
      workspace.save();
      return;
    }
    _closeMonitorRun(
      monitor,
      run,
      runKey,
      time,
      problems,
      manual: manual,
      spent: spent,
    );
  }

  void _closeMonitorRun(
    Data monitor,
    Data run,
    String runKey,
    DateTime time,
    List<VideoLookup> problems, {
    required bool manual,
    required bool spent,
  }) {
    final answered = (run['done'] as List).isNotEmpty;
    final found = (run['found'] as List).cast<Map>();
    final platform = _watchPlatform(monitor)!;
    final network = platforms[platform]!;
    final youtube = platform == ResearchPlatform.youtube;
    final unidentified = _watchUnidentifiedCount(run);
    final outcome = !answered
        ? (problems.firstOrNull?.status ?? LookupStatus.unavailable)
        : problems.isNotEmpty || spent || run['incomplete'] == true
        ? LookupStatus.partial
        : (run['count'] as num) == 0
        ? LookupStatus.empty
        : LookupStatus.ok;
    if (!manual) monitor['lastRunDay'] = run['slot'];
    monitor
      ..remove('run')
      ..['lastOutcome'] = outcome.name
      ..['nextRun'] = _nextMonitorRun(monitor, time).toIso8601String();
    if (!youtube) monitor['lastUnidentifiedResultCount'] = unidentified;
    if (answered) {
      final seen = {
        ...?(monitor['lastSeenIds'] as List?)?.map((v) => '$v'),
        for (final row in found) '${row['id']}',
      }.toList();
      final sources = (run['sources'] as List? ?? const []).toSet();
      monitor
        ..['status'] = outcome == LookupStatus.partial
            ? 'Checked · some sources did not answer'
            : 'Checked'
        ..['lastSuccessfulCheck'] = time.toIso8601String()
        ..['coverage'] = !youtube
            ? '${sources.join(', ')} · $network'
            : sources.length > 1
            ? 'Monid and direct YouTube lookups'
            : sources.contains(VideoLookup.monidProvider)
            ? 'Monid free YouTube search'
            : 'Direct YouTube search'
        ..['lastResultCount'] = run['count']
        ..['newResultCount'] = found.length
        ..['lastSeenIds'] = seen.length > 300
            ? seen.sublist(seen.length - 300)
            : seen;
      if (monitor['cadence'] == 'check_in') monitor.remove('nextRun');
    } else {
      monitor['status'] =
          'Not checked · ${problems.firstOrNull?.reason ?? 'no source answered.'}';
    }
    if (found.isNotEmpty) {
      final waiting = monitor['outbox'];
      if (waiting is Map && waiting['items'] is List) {
        found.insertAll(0, (waiting['items'] as List).whereType<Map>());
      }
      final count = found.length;
      final coverage = youtube ? '' : ' on $network';
      final unidentifiedNote = unidentified == 0
          ? ''
          : ' $unidentified returned row${unidentified == 1 ? ' was' : 's were'} unidentified.';
      // One outbox entry per check. Delivery removes it in the same save.
      monitor['outbox'] = {
        'runKey': runKey,
        'at': time.toIso8601String(),
        'summary':
            'Monitor “${monitorLabel(monitor)}” found $count new public result${count == 1 ? '' : 's'}$coverage.$unidentifiedNote',
        'items': found.take(20).toList(),
      };
    }
    _recordCheck(
      monitor,
      runKey,
      time,
      (run['attempts'] as num).toInt(),
      outcome.name,
      problems,
      run,
    );
    _deliverMonitor(monitor, time);
    workspace.save();
    _scheduleChanged();
  }

  int _watchUnidentifiedCount(Data run) =>
      (run['unidentified'] as Map? ?? const {}).values.whereType<int>().fold(0, (sum, n) => sum + n);

  void _recordCheck(
    Data monitor,
    String runKey,
    DateTime time,
    int attempt,
    String outcome,
    List<VideoLookup> problems,
    Data run,
  ) {
    final history = (monitor['history'] ??= <dynamic>[]) as List;
    final nextAction = problems.firstOrNull?.nextAction;
    if (nextAction == null) {
      monitor.remove('nextAction');
    } else {
      monitor['nextAction'] = nextAction;
    }
    history.insert(0, {
      'runKey': runKey,
      'attempt': attempt,
      'at': time.toIso8601String(),
      'outcome': outcome,
      'results': run['count'],
      'new': (run['found'] as List).length,
      'calls': run['calls'],
      if (_watchUnidentifiedCount(run) case final count when count > 0)
        'unidentified': count,
      if (problems.isNotEmpty) 'reason': problems.first.reason,
      'nextAction': ?nextAction,
    });
    if (history.length > 20) history.removeRange(20, history.length);
    workspace.logAutomation(
      'schedule:${monitor['id']}',
      occurrence: '$runKey-$attempt',
      at: time,
      trigger: runKey.contains('-now-')
          ? 'You asked for a check now.'
          : 'Its time ${clockLabel((monitor["minute"] as num).toInt())} was reached.',
      checked: 'Pause, project, permission, privacy and public sources.',
      changed: outcome == 'retrying'
          ? 'Nothing yet.'
          : 'Saved ${(run['found'] as List).length} new public results.',
      remains: outcome == 'retrying' ? 'It tries again soon.' : '',
      owner: '',
      outcome: outcome == 'retrying' ? 'waiting' : 'done',
    );
  }

  /// Hands findings on once. Quiet hours hold back a notice, never the
  /// research itself; anything not urgent waits for the next brief.
  void _deliverMonitor(Data monitor, DateTime time) {
    final out = monitor['outbox'];
    if (out is! Map) return;
    final runKey = '${out['runKey']}';
    final projectId = '${monitor['projectId']}';
    final items = (out['items'] as List? ?? const []).whereType<Map>().toList();
    final urgent =
        monitor['delivery'] == 'notify' &&
        items.any((row) {
          final published = DateTime.tryParse('${row['publishedAt'] ?? ''}');
          final at = DateTime.tryParse('${out['at']}') ?? time;
          return published != null &&
              !published.isAfter(at.add(const Duration(minutes: 5))) &&
              published.isAfter(at.subtract(const Duration(hours: 24)));
        });
    if (urgent) {
      if (_isMonitorQuiet(monitor, time)) return;
      if (monitor['lastNotificationId'] != runKey) {
        workspace.add(
          'home',
          '${out['summary']} Review the evidence in ${workspace.find(projectId)?['name'] ?? 'the project'}.',
          source: 'Topic monitor',
          origin: 'automation',
          state: 'complete',
        );
        monitor['lastNotificationId'] = runKey;
      }
    } else {
      final pending = workspace.data['pendingMonitorBriefs'] as List? ?? [];
      if (!pending.any((row) => row is Map && row['runKey'] == runKey)) {
        pending.add({
          'monitorId': monitor['id'],
          'runKey': runKey,
          'projectId': projectId,
          'itemId': monitor['itemId'],
          'summary': out['summary'],
          'items': items,
          'createdAt': out['at'],
        });
      }
      workspace.data['pendingMonitorBriefs'] = pending;
    }
    monitor.remove('outbox');
    workspace.save();
  }
}
