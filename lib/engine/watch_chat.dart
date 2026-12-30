part of 'agent_controller.dart';

/// Watches asked for in ordinary words. Only the creator's own message can
/// create, pause or remove one.
extension WatchChat on AgentController {
  static final _create = RegExp(
    r'^(?:(?:please|can you|could you|hey|ok(?:ay)?|also)[,\s]+)*'
    r'(?:keep (?:watching|an eye on|track of|tracking|monitoring)|(?:start )?(?:watching|monitoring|tracking)|monitor|watch|track)\s+(.+)$',
    caseSensitive: false,
    dotAll: true,
  );
  static final _change = RegExp(
    r'^(?:please\s+)?(pause|resume|restart|continue|stop|remove|delete|cancel)\s+'
    r'(?:(?:the|my|all|this|that|those|these)\s+)*(?:(watch|watches|watching|monitor|monitors|monitoring|tracking)\b\s*(?:of|on|for)?\s*(.*)|(.+?)\s+(?:watch|watches|monitor|monitors))[.!]?$',
    caseSensitive: false,
  );
  static final _inspect = RegExp(
    r"^(?:(?:what|which|who)\b.*\b(?:are you|am i|do you|do i)\b.*\b(?:watching|monitoring|tracking|keeping an eye on)\b.*|(?:show|list)\s+(?:me\s+)?(?:(?:the|my|all|your)\s+)*(?:watches|monitors))[?.!]?$",
    caseSensitive: false,
  );
  static final _recurring = RegExp(
    r"\b(?:keep|every (?:day|week|night|morning)|daily|weekly|nightly|overnight|creators?|channels?|competitors?|for me)\b",
    caseSensitive: false,
  );
  static final _handle = RegExp(
    r'(?<![\w@/.])@[\w.\-]{2,60}\w|https?://(?:www\.)?youtube\.com/(?:@[\w.\-]+|channel/UC[\w-]{22})',
  );
  static const _roleNames = {'@manager', '@researcher'};

  List<String> _creatorsIn(String text) => {
    for (final match in _handle.allMatches(text))
      if (!_roleNames.contains(match[0]!.toLowerCase()))
        WatchedChannel.parse(match[0]!).address ?? match[0]!,
  }.toList();

  String _cadenceIn(String text) =>
      RegExp(r'\b(?:weekly|every week|once a week)\b', caseSensitive: false)
          .hasMatch(text)
      ? 'weekly'
      : 'daily';

  int _minuteIn(String text) {
    final match = RegExp(
      r'\bat (\d{1,2})(?::(\d{2}))?\s*(am|pm)?\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (match == null) return 3 * 60;
    var hour = int.parse(match[1]!);
    final half = match[3]?.toLowerCase();
    if (half != null) hour = hour % 12 + (half == 'pm' ? 12 : 0);
    final minute = int.tryParse(match[2] ?? '0')!;
    return hour < 24 && minute < 60 ? hour * 60 + minute : 3 * 60;
  }

  List<Data> _projectsNamedIn(String text) {
    final named = workspace.active
        .where(
          (p) =>
              '${p['name']}'.trim().isNotEmpty &&
              RegExp(
                '\\b${RegExp.escape('${p['name']}'.trim())}\\b',
                caseSensitive: false,
              ).hasMatch(text),
        )
        .toList();
    final longest = named.fold(
      0,
      (n, p) => '${p['name']}'.trim().length > n
          ? '${p['name']}'.trim().length
          : n,
    );
    return named
        .where((p) => '${p['name']}'.trim().length == longest)
        .toList();
  }

  /// The saved scope, times, limit and state, exactly as they are stored.
  String describeMonitor(Data monitor) {
    final next = DateTime.tryParse('${monitor['nextRun']}');
    final network = monitorNetwork(monitor);
    final social = network != null && network != 'YouTube';
    final when = monitor['cadence'] == 'weekly'
        ? 'every ${const ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'][((monitor['weekday'] as num?)?.toInt() ?? 1) - 1]}'
        : 'every day';
    return [
      '**${monitorLabel(monitor)}**${social ? ' · $network' : ''} · ${workspace.find('${monitor['projectId']}')?['name'] ?? 'closed project'}',
      'Checks $when at ${clockLabel((monitor['minute'] as num? ?? 0).toInt())} while the app is open, with at most ${monitor['callBudget'] ?? 4} public lookups each time.',
      monitor['delivery'] == 'notify'
          ? 'Recent results are told to you once; the rest wait for your brief.'
          : social
          ? 'New public results go into your next brief.'
          : 'New videos go into your next brief.',
      monitor['enabled'] == true
          ? 'On${next == null ? '' : ' · next check ${day(next)} ${clockLabel(next.hour * 60 + next.minute)}'}'
          : '${monitor['status'] ?? 'Off'}${monitor['reason'] == null ? '' : ' · ${monitor['reason']}'}',
      if (monitor['lastSuccessfulCheck'] != null)
        'Last checked ${'${monitor['lastSuccessfulCheck']}'.split('T').first}: ${monitor['newResultCount'] ?? 0} new.',
    ].join('\n');
  }

  String? _watchReply(String text, String threadKey, Data? project) {
    final pending = workspace.data['pendingWatch'];
    final waiting = pending is Map && pending['thread'] == threadKey
        ? Map<String, dynamic>.from(pending)
        : null;
    if (waiting != null) {
      // One question, one answer: anything else is a new subject.
      workspace.data.remove('pendingWatch');
      final asked = waiting['asked'];
      if (asked == 'creators') {
        final names = _creatorsIn(text);
        if (names.isNotEmpty) {
          return _startWatch(
            '${waiting['text']} ${names.join(' ')}',
            threadKey,
            workspace.find('${waiting['projectId'] ?? ''}') ?? project,
          );
        }
      } else if (asked == 'project') {
        final chosen = _projectsNamedIn(text);
        if (chosen.length == 1) {
          return _startWatch('${waiting['text']}', threadKey, chosen.single);
        }
      } else if (asked == 'researcher' &&
          RegExp(
            r'^(?:yes|yep|yeah|sure|ok(?:ay)?|do it|go ahead|please do|turn it on)\b',
            caseSensitive: false,
          ).hasMatch(text)) {
        final target = workspace.find('${waiting['projectId']}');
        if (target != null) {
          workspace.setResearcherEnabled(target, true);
          return _startWatch('${waiting['text']}', threadKey, target);
        }
      }
    }
    if (_inspect.hasMatch(text)) {
      final rows = monitorsFor(project?['id'] as String?);
      return rows.isEmpty
          ? 'I am not watching anything${project == null ? '' : ' for this project'}. Tell me which creators or topic to watch.'
          : rows.map(describeMonitor).join('\n\n');
    }
    final change = _change.firstMatch(text);
    if (change != null) return _changeWatch(text, change, project);
    final create = _create.firstMatch(text);
    if (create == null ||
        _creatorsIn(text).isEmpty && !_recurring.hasMatch(text)) {
      return null;
    }
    return _startWatch(text, threadKey, project);
  }

  String? _changeWatch(String text, RegExpMatch match, Data? project) {
    final verb = match[1]!.toLowerCase();
    final named = (match[3] ?? match[4] ?? '')
        .replaceAll(RegExp(r'[.!]$'), '')
        .trim()
        .toLowerCase();
    final all = monitorsFor(project?['id'] as String?);
    final everything =
        RegExp(r'\b(?:all|everything)\b', caseSensitive: false)
            .hasMatch(text) ||
        RegExp(r'\b(?:watches|monitors)\b', caseSensitive: false)
                .hasMatch(text) &&
            named.isEmpty;
    final words = RegExp(r'[a-z0-9]{3,}')
        .allMatches(named)
        .map((m) => m[0]!)
        .where((w) => !const {'the', 'for', 'and', 'project'}.contains(w));
    final chosen = everything
        ? all
        : words.isEmpty
        ? all
        : all.where((m) {
            final label =
                '${monitorLabel(m)} ${workspace.find('${m['projectId']}')?['name'] ?? ''}'
                    .toLowerCase();
            return words.every(label.contains);
          }).toList();
    if (all.isEmpty) return 'There is no watch to change.';
    if (chosen.isEmpty) {
      return 'I found no watch by that name.\n\n${all.map(describeMonitor).join('\n\n')}';
    }
    if (chosen.length > 1 && !everything) {
      return 'Which one do you mean?\n${chosen.map((m) => '- ${monitorLabel(m)}').join('\n')}';
    }
    final done = <String>[];
    for (final monitor in chosen) {
      final label = monitorLabel(monitor);
      if (const {'pause', 'stop', 'cancel'}.contains(verb)) {
        pauseMonitor(monitor);
        done.add(
          'Paused the watch on $label. Its findings are kept. Say “resume” to turn it on or “remove” to delete it.',
        );
      } else if (const {'remove', 'delete'}.contains(verb)) {
        deleteMonitor(monitor);
        done.add('Removed the watch on $label.');
      } else {
        final refusal = resumeMonitor(monitor);
        done.add(
          refusal == null
              ? describeMonitor(monitor)
              : 'The watch on $label stays off. $refusal',
        );
      }
    }
    return done.join('\n\n');
  }

  String _startWatch(String text, String threadKey, Data? given) {
    String ask(String what, String question, [Data? target]) {
      workspace.data['pendingWatch'] = {
        'thread': threadKey,
        'asked': what,
        'text': text,
        'projectId': ?target?['id'],
      };
      return question;
    }

    var project = given;
    if (project == null) {
      final named = _projectsNamedIn(text);
      final open = named.isNotEmpty ? named : workspace.active.toList();
      if (open.isEmpty) {
        return 'A watch needs a project to save what it finds. Create one first, then tell me what to watch.';
      }
      if (open.length > 1) {
        return ask(
          'project',
          'Which project should this watch belong to? ${open.map((p) => '“${p['name']}”').join(', ')}',
        );
      }
      project = open.single;
    }
    var creators = _creatorsIn(text);
    final pointed = RegExp(
      r'\b(?:these|those|them|they|the same|our|my)\b(?:\s+\w+){0,2}?\s*(?:creators?|channels?|competitors?|accounts?|people)?',
      caseSensitive: false,
    ).hasMatch(text);
    var topic = (_create.firstMatch(text)?[1] ?? '')
        .replaceAll(_handle, ' ')
        .replaceAll(
          RegExp(
            r'\b(?:these|those|them|the|our|my|same|creators?|channels?|competitors?|accounts?|people|daily|weekly|nightly|overnight|every (?:day|week|night|morning)|once a week|for me|please|and|videos? (?:about|on)|new videos?|what .* (?:post|upload)s?|at \d{1,2}(?::\d{2})?\s*(?:am|pm)?|(?:for|in) (?:my |the )?' +
                RegExp.escape('${project['name']}') +
                r'(?: project)?)\b',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(RegExp(r'^[\s,:;.\-]+|[\s,:;.\-!?]+$'), '')
        .replaceAll(RegExp(r'\s*,\s*(?:,\s*)*'), ', ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (creators.isEmpty && pointed) {
      for (final message in workspace.messages(threadKey).reversed.take(12)) {
        if (message['noRecall'] == true) continue;
        creators = _creatorsIn('${message['body']}');
        if (creators.isNotEmpty) break;
      }
      if (creators.isEmpty) {
        return ask(
          'creators',
          'Which creators? Send their YouTube handles, such as @name.',
          project,
        );
      }
      topic = '';
    }
    if (creators.isNotEmpty) topic = '';
    if (creators.isEmpty && topic.length < 3) {
      return ask(
        'creators',
        'Which creators? Send their YouTube handles, such as @name.',
        project,
      );
    }
    if (creators.length > 8) {
      return 'One watch covers up to eight creators. Which eight matter most?';
    }
    if (!effectiveProjectRoles(workspace, project).activeRoles.contains(1)) {
      return ask(
        'researcher',
        'Watching needs the Researcher in ${project['name']}, which is off. Shall I turn it on?',
        project,
      );
    }
    final cadence = _cadenceIn(text), minute = _minuteIn(text);
    final same = monitorsFor(project['id'] as String)
        .where(
          (m) =>
              _watchPlatform(m) == ResearchPlatform.youtube &&
              '${m['topic']}'.toLowerCase() == topic.toLowerCase() &&
              ((m['channels'] as List?) ?? const [])
                  .map((c) => '$c'.toLowerCase())
                  .toSet()
                  .containsAll(creators.map((c) => c.toLowerCase())) &&
              ((m['channels'] as List?) ?? const []).length == creators.length,
        )
        .firstOrNull;
    if (same != null) {
      final refusal = same['enabled'] == true ? null : resumeMonitor(same);
      return refusal == null
          ? 'Already watching.\n\n${describeMonitor(same)}'
          : 'That watch is off. $refusal';
    }
    try {
      final monitor = createMonitor(
        projectId: project['id'] as String,
        topic: topic,
        channels: creators,
        cadence: cadence,
        minute: minute,
        callBudget: creators.isEmpty ? 2 : creators.length.clamp(2, 8),
      );
      return 'Watching.\n\n${describeMonitor(monitor)}\n\nSay “pause” or “remove the watch” at any time.';
    } on FormatException {
      return 'I could not start that watch. Use a public topic or public YouTube handles without private details.';
    }
  }
}
