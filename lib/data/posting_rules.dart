part of 'workspace.dart';

/// Rules for routine text posts, and reports about a post that went out wrong.
/// A rule only ever narrows what may happen. It never overrides a pause, a
/// private word or a rejection.
extension PostingRules on Workspace {
  static const ruleChannels = ['X', 'LinkedIn'];
  static const _counted = {'queued', 'sending', 'unknown', 'published'};
  static final _sponsored = RegExp(
    r'#ad\b|\b(sponsor(ed|ship)?|paid partnership|affiliate|promo code|discount code)\b',
    caseSensitive: false,
  );

  List<Data> get postingRules => rows('standingRules');
  List<Data> get incidents => rows('incidents');
  List<Data> get openIncidents => incidents.where((i) => i['status'] == 'open').toList();

  Data addPostingRule({
    required String channel,
    required List<String> projects,
    required List<int> days,
    required int from,
    required int to,
    required int perDay,
    required DateTime expires,
    List<String> exclude = const [],
  }) {
    if (!ruleChannels.contains(channel)) throw const FormatException('Choose X or LinkedIn.');
    if (projects.isEmpty) throw const FormatException('Choose at least one project.');
    if (days.isEmpty) throw const FormatException('Choose at least one day.');
    if (from >= to) throw const FormatException('The end time must be after the start time.');
    if (perDay < 1 || perDay > 5) throw const FormatException('Allow between 1 and 5 posts a day.');
    if (!expires.isAfter(DateTime.now())) throw const FormatException('Choose an end date in the future.');
    final rule = <String, dynamic>{
      'id': id(),
      'provider': channel.toLowerCase(),
      'channel': channel,
      'projects': [...projects],
      'days': [...days]..sort(),
      'from': from,
      'to': to,
      'perDay': perDay,
      'exclude': [for (final w in exclude) if (clean(w).isNotEmpty) clean(w).toLowerCase()],
      'expires': expires.toIso8601String(),
      'paused': false,
      'createdAt': now(),
    };
    postingRules.insert(0, rule);
    recordAudit(actor: 'creator', action: 'posting_rule_added', destination: channel, outcome: 'ok');
    save();
    return rule;
  }

  void setRulePaused(Data rule, bool paused) {
    rule['paused'] = paused;
    recordAudit(
      actor: 'creator',
      action: paused ? 'posting_rule_paused' : 'posting_rule_resumed',
      destination: '${rule['channel']}',
      outcome: 'ok',
    );
    save();
  }

  void removePostingRule(Data rule) {
    postingRules.remove(rule);
    recordAudit(actor: 'creator', action: 'posting_rule_removed', destination: '${rule['channel']}', outcome: 'ok');
    save();
  }

  /// Why [rule] does not cover this post, or null when it does.
  String? ruleProblem(
    Data rule, {
    required String channel,
    required String body,
    required String? projectId,
    required DateTime at,
    String kind = 'post',
    String? exceptJob,
  }) {
    if (rule['paused'] != false || rule['days'] is! List) return 'The rule is paused.';
    if (data['publishPaused'] == true || data['allPaused'] == true || data['quotaPaused'] == true) return 'All work is paused.';
    if (openIncidents.any((i) => i['provider'] == rule['provider'])) return 'A wrong post on this channel is still open.';
    if (channel != rule['channel']) return 'The rule is only for ${rule['channel']}.';
    if (kind != 'post') return 'The rule covers new posts only, not replies or messages.';
    final ends = DateTime.tryParse('${rule['expires']}');
    if (ends == null || !at.isBefore(ends)) return 'The rule has ended.';
    if (!(rule['days'] as List).contains(at.weekday)) return 'Not on one of its days.';
    final minute = at.hour * 60 + at.minute;
    if (minute < (rule['from'] as int) || minute >= (rule['to'] as int)) return 'Outside its hours.';
    final project = projectId == null ? null : find(projectId);
    if (project == null || !(rule['projects'] as List).contains(projectId)) return 'Not from a project you chose.';
    if (project['closed'] == true) return 'The project is archived.';
    if (publishBlocked(project)) return 'The project is not ready to publish.';
    if (clean(body).isEmpty) return 'The post is empty.';
    if (containsProtectedContent(body)) return 'It contains one of your private words.';
    if (_sponsored.hasMatch(body)) return 'Sponsored posts always need you.';
    final word = (rule['exclude'] as List).where((w) => body.toLowerCase().contains('$w')).firstOrNull;
    if (word != null) return 'It contains “$word”, which you excluded.';
    if (approvals.any((a) => const {'denied', 'rejected'}.contains(a['status']) && a['preview'] == body)) return 'You rejected this post before.';
    final sameDay = rows('publications').where((j) {
      final made = DateTime.tryParse('${j['createdAt']}');
      return j['id'] != exceptJob &&
          j['provider'] == rule['provider'] &&
          _counted.contains(j['status']) &&
          made != null &&
          day(made) == day(at);
    }).length;
    if (sameDay >= (rule['perDay'] as int)) return 'Its daily limit is reached.';
    return null;
  }

  static const _dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  String describeRule(Data rule) {
    if (rule['days'] is! List) return '${rule['rule'] ?? 'Older rule'} · paused';
    final names = [for (final p in rule['projects'] as List) '${find('$p')?['name'] ?? 'Deleted project'}'];
    final words = (rule['exclude'] as List).join(', ');
    return '${[for (final d in rule['days'] as List) _dayNames[(d as int) - 1]].join(', ')}, '
        '${clockLabel(rule['from'] as int)}–${clockLabel(rule['to'] as int)} · at most ${rule['perDay']} a day'
        '\nOnly from ${names.join(', ')}'
        '${words.isEmpty ? '' : '\nNever if it mentions: $words'}'
        '\nEnds ${'${rule['expires']}'.substring(0, 10)}';
  }

  /// Records a wrong post and holds everything else waiting for that channel.
  /// It never touches the live post.
  Data reportWrongPost(Data release, {required String detail, String url = ''}) {
    if (clean(detail).isEmpty) throw const FormatException('Say what is wrong with the post.');
    final channel = '${release['channel']}';
    final provider = channel.toLowerCase();
    final already = openIncidents.where((i) => i['releaseId'] == release['id']).firstOrNull;
    if (already != null) return already;
    final incident = <String, dynamic>{
      'id': id(),
      'releaseId': release['id'],
      'provider': provider,
      'channel': channel,
      'title': release['title'],
      'url': url.trim(),
      'detail': clean(detail),
      'status': 'open',
      'at': now(),
    };
    final held = <String>[];
    for (final job in rows('publications').where((j) => j['provider'] == provider && j['status'] == 'queued')) {
      job['status'] = 'paused';
      job['incidentId'] = incident['id'];
      job['pauseReason'] = 'Held because of a wrong post.';
      held.add('${job['id']}');
    }
    incident['held'] = held;
    incidents.insert(0, incident);
    recordAudit(
      actor: 'creator',
      action: 'wrong_post_reported',
      destination: channel,
      outcome: 'paused',
      detail: '${release['title']}: ${clean(detail)}',
    );
    save();
    return incident;
  }

  void closeIncident(Data incident) {
    incident['status'] = 'resolved';
    incident['resolvedAt'] = now();
    // Held posts stay held. Each needs the creator to look at it again.
    recordAudit(
      actor: 'creator',
      action: 'wrong_post_closed',
      destination: '${incident['channel'] ?? incident['provider']}',
      outcome: 'ok',
    );
    save();
  }

  void releaseHeldPost(Data job) {
    if (openIncidents.any((i) => i['id'] == job['incidentId'])) {
      throw StateError('Close the report first.');
    }
    job['status'] = 'queued';
    job.remove('incidentId');
    job.remove('pauseReason');
    save();
  }
}
