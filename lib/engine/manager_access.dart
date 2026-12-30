part of 'agent_controller.dart';

final _projectCommand = RegExp(
  r'^(?:(?:new (?:short|item)|revise item|/new|/revise)[: ]+\S.+|make(?: a)?(?: \d{1,3}[- ]?(?:seconds?|secs?|s))? (?:short|item) (?:about|on|for) .+|(?:allow local metrics for|/metrics allow) (?:youtube|linkedin|x)|review local metrics|revoke local metrics|/metrics(?: revoke)?)$',
  caseSensitive: false,
);
final _mainShortRequest = RegExp(
  r'\bmake(?: a)?(?: \d{1,3}[- ]?(?:seconds?|secs?|s))? short (?:about|on|for) .+',
  caseSensitive: false,
);

Map<String, Data> _pendingIntakeStore(Workspace workspace) {
  final current = workspace.data['pendingIntakes'];
  if (current is Map) {
    return {
      for (final entry in current.entries)
        if (entry.key is String && entry.value is Map)
          entry.key as String: Map<String, dynamic>.from(entry.value as Map),
    };
  }
  return <String, Data>{};
}

String _requestedItemTitle(String text) => text
    .replaceFirst(
      RegExp(
        r'^(?:(?:new (?:short|item)|revise item|/new|/revise)[: ]+|make(?: a)?(?: \d{1,3}[- ]?(?:seconds?|secs?|s))? (?:short|item) (?:about|on|for) )',
        caseSensitive: false,
      ),
      '',
    )
    .replaceFirst(
      RegExp(r'\s+(?:in|for)\s+(?:my\s+|the\s+)?[^.]+\s+(?:project|workspace)\b.*$', caseSensitive: false),
      '',
    )
    .trim();

int? _requestedDuration(String text) {
  final match = RegExp(
    r'(?<!\.)\b(\d{1,5}(?:\.\d+)?)\s*[-–]?\s*(hours?|hrs?|minutes?|mins?|seconds?|secs?|s)\b'
    r'(?!\s+(?:insert|scene|shot|pause|intro|outro|transition)s?\b)',
    caseSensitive: false,
  ).firstMatch(text);
  if (match == null) return null;
  final unit = match[2]!.toLowerCase()[0];
  final scale = switch (unit) {'h' => 3600, 'm' => 60, _ => 1};
  var seconds = (double.parse(match[1]!) * scale).round();
  if (scale > 1) {
    final extra = RegExp(r'^\s*(?:and\s+)?(\d{1,2})\s*(minutes?|mins?|seconds?|secs?|s)\b', caseSensitive: false)
        .firstMatch(text.substring(match.end));
    if (extra != null) {
      final factor = extra[2]!.toLowerCase().startsWith('m') ? 60 : 1;
      if (factor < scale) seconds += int.parse(extra[1]!) * factor;
    }
  }
  return seconds > 0 ? seconds : null;
}

String _bindingKey(String pid) => 'channel-grant-${contentHash(pid)}';

AccountBroker _localBroker(Workspace ws, SecretVault vault, String path) {
  final device = contentHash(Directory(path).absolute.path);
  final broker = AccountBroker(
    ownerId: 'local:$device',
    deviceId: device,
    localRecordsOnly: true,
    localPermissionCurrent: (binding) {
      final project = ws.find(binding.workspaceId);
      return project != null &&
          project['closed'] != true &&
          WorkspacePolicy.fromLegacyProject(project).policyVersion ==
              binding.policyVersion &&
          vault.read(_bindingKey(binding.workspaceId)) ==
              jsonEncode(binding.toJson());
    },
    metrics: (binding, days) {
      final today = DateTime.now();
      final start = DateTime(
        today.year,
        today.month,
        today.day - days.clamp(1, 90) + 1,
      );
      final records = <ResearchMetric>[];
      for (final row in ws.rows('metrics')) {
        if (row['channel'] != binding.channelId ||
            row['count'] is! int ||
            ws.carriesForgotten(row))
          continue;
        final date = DateTime.tryParse('${row["day"]}');
        if (date == null || date.isBefore(start) || date.isAfter(today))
          continue;
        records.add(
          ResearchMetric(
            itemId: binding.channelId,
            format: MetricFormat.channel,
            unit: binding.channelId == 'YouTube'
                ? MetricUnit.views
                : MetricUnit.impressions,
            publishedAt: date,
            observedAt: date,
            value: row['count'] as int,
          ),
        );
      }
      return records..sort((a, b) => a.observedAt.compareTo(b.observedAt));
    },
  );
  for (final project in ws.active) {
    final pid = project['id'] as String;
    final saved = vault.read(_bindingKey(pid));
    if (saved == null) continue;
    try {
      final b = ConnectionBinding.fromJson(jsonDecode(saved) as Data);
      if (b.workspaceId == pid &&
          b.id == 'local-$pid' &&
          b.ownerId == broker.ownerId &&
          channels.contains(b.channelId) &&
          b.provider == b.channelId.toLowerCase() &&
          b.purpose == 'local totals' &&
          b.permittedOperations.length == 1 &&
          b.allowsOperation('analytics') &&
          b.policyVersion ==
              WorkspacePolicy.fromLegacyProject(project).policyVersion)
        broker.bind(b);
    } on Object {
      continue;
    } // Malformed or mismatched grants confer no access.
  }
  return broker;
}

Future<String> _managerCommand(AgentController ctrl, Data project, String text) async {
  final ws = ctrl.workspace;
  final pid = project['id'] as String;
  final command = text.toLowerCase();
  if (RegExp(r'^(allow |review |revoke |/metrics)').hasMatch(command)) {
    final broker = ctrl.bridge?.accountBroker;
    if (broker == null || !broker.localRecordsOnly)
      return 'This manager uses a separate account connection.';
    final key = _bindingKey(pid);
    if (command.contains('allow') || command.contains('revoke')) {
      final token = 'local-$pid';
      broker.disconnectWorkspace(token, pid);
      try {
        ctrl.vault.delete(key);
        if (command.contains('revoke'))
          return 'Access to saved channel totals revoked for this project.';
        final ch = channels.singleWhere(
          (c) => c.toLowerCase() == command.split(' ').last,
        );
        final b = ConnectionBinding(
          id: token,
          ownerId: broker.ownerId,
          workspaceId: pid,
          channelId: ch,
          provider: ch.toLowerCase(),
          externalAccountId: 'recorded-$ch',
          permittedOperations: ['analytics'],
          purpose: 'local totals',
          active: true,
          policyVersion: WorkspacePolicy.fromLegacyProject(project)
              .policyVersion,
          createdAt: now(),
          expiresAt: DateTime.now()
              .add(const Duration(days: 30))
              .toUtc()
              .toIso8601String(),
        );
        ctrl.vault.write(key, jsonEncode(b.toJson()));
        broker.bind(b);
        return 'This project manager can review saved $ch counts for 30 days. No live account access. Say “Review local metrics” or “Revoke local metrics”.';
      } on Object {
        return 'Access is off for this session. I could not save the permission change. Please retry before restarting.';
      }
    }
    final grant = broker.authorize(
      identity: IdentityKind.platformConnection,
      actor: AccountActor.workspaceManager,
      requestDeviceId: broker.deviceId,
      workspaceId: pid,
      operation: AccountOperation.analytics,
    );
    final binding = grant?.localAnalyticsBinding(broker);
    final service = ctrl.bridge?.research;
    final records = service?.ownerRecords;
    if (binding == null || service == null || records == null) {
      return 'Choose a saved channel first. Say “Allow local metrics for YouTube”, X or LinkedIn.';
    }
    if (records.hasBinding(pid, binding.provider)) {
      return 'Use Saved stats in project Accounts for the selected destination. Local channel totals are not account results.';
    }
    final access = records.authorize(pid, binding.provider);
    if (access == null) return 'Check your saved channel permission.';
    final result = await service.readAccount(
      access,
      ResearchCaller(roleId: 'project-manager', threadKey: '$pid/0', projectId: pid),
    );
    if (!result.status.answered || !records.current(access)) {
      return 'Check your saved channel permission.';
    }
    final rows = result.evidence.where((e) => e.metrics.single.value != null).toList();
    if (rows.isEmpty) {
      return 'No saved counts available for the last seven days. Check the grant or add a daily total.';
    }
    final latest = rows.first.metrics.single;
    final delta = latest.value! - rows.last.metrics.single.value!;
    final source = rows.first.provenance['source'];
    final origin = source == 'owner_import' || source == 'csv_import' ? 'imported' : 'saved';
    return '${binding.channelId} · saved locally, ${rows.length} of 7 days recorded. Latest $origin daily count was ${latest.value} ${latest.name}. '
        '${rows.length > 1 ? "Change from the first recorded day was $delta. Compare individual posts before attributing that change to a specific edit." : "Add a second day before comparing."}';
  }
  final title = _requestedItemTitle(text);
  if (command.startsWith('revise') || command.startsWith('/revise')) {
    final matches = ws
        .itemsForWorkspace(pid)
        .where(
          (i) => i.id == title || i.title.toLowerCase() == title.toLowerCase(),
        )
        .toList();
    if (matches.length != 1)
      return 'Select one matching item in the workspace, or use its exact title or ID.';
    final item = matches.single;
    if (ws.goals.any((g) => g['itemId'] == item.id && g['status'] == 'running'))
      return 'This item is still running. Wait for it to finish before revising.';
    ws.focusContent(pid, item.id);
    if (item.stopPoint != 'research_only')
      ws.updateContentItem(item.copyWith(stage: 'planning'));
    return 'Revising “${item.title}”. Earlier versions are preserved. What should change?';
  }
  String normalizeTopic(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();
  final topic = normalizeTopic(title);
  final similar = ws
      .itemsForWorkspace(pid)
      .map((item) => (
            item: item,
            title: normalizeTopic(item.title),
            objective: normalizeTopic(item.objective),
          ))
      .where((entry) {
        final prior = '${entry.title} ${entry.objective}'.trim();
        return prior.contains(topic) ||
            topic.contains(entry.title) ||
            _topicSimilarity(topic, prior) >= 0.72;
      })
      .firstOrNull;
  if (similar != null) {
    return 'New Short or revise ${similar.item.title}?';
  }
  final item = ws.startBrief(
    project,
    title,
    targetDurationSec: _requestedDuration(text),
  );
  ctrl._savedItem = item;
  return 'Started “${item.title}” as a separate private item.';
}

double _topicSimilarity(String a, String b) {
  final left = a.split(' ').where((word) => word.length > 2).toSet();
  final right = b.split(' ').where((word) => word.length > 2).toSet();
  if (left.isEmpty || right.isEmpty) return 0;
  return left.intersection(right).length / left.union(right).length;
}
