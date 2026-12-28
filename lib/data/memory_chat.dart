import 'founder_checkin.dart';
import 'memory_meaning.dart';
import 'workspace.dart';

/// Memory and check-in controls in ordinary words. Returns the reply, or null
/// when the message is not about them. Works without an AI.
String? answerMemoryControl(Workspace ws, String key, String raw, DateTime time) {
  final text = raw.trim().replaceAll('’', "'");
  if (text.isEmpty || text.length > 240) return null;
  bool has(String s) => RegExp(s, caseSensitive: false).hasMatch(text);
  final pid = key == 'home' ? null : key.split('/').first;

  // The check-in's own "skip" and "pause" count only as an answer to it.
  final before = ws.messages(key).lastOrNull;
  final prompted = key == 'home' && before?['source'] == 'Creator manager' && '${before?['body']}'.contains('Say skip or pause');
  final checkIn = has(r'\bcheck[- ]?in\b|\bevening prompt\b');
  if (prompted || checkIn) {
    if (has(checkIn ? r'\bskip\b.*\bthis week\b' : r'^skip this week[.!]?$')) {
      final monday = DateTime(time.year, time.month, time.day + 8 - time.weekday);
      ws.pauseCheckIn(until: monday);
      return 'Skipped for this week. The next check-in comes on ${day(monday)} or later.';
    }
    if (has(checkIn ? r'\bskip\b' : r'^skip(?: (?:it|today|this(?: one)?))?[.!]?$')) {
      ws.skipCheckIn(time);
      return 'Skipped. The next check-in comes at its usual time.';
    }
    if (has(checkIn ? r'^(?:please )?(?:pause|hold)\b' : r'^pause(?: (?:it|these|this))?[.!]?$')) {
      ws.pauseCheckIn();
      return 'The check-in is paused until you resume it.';
    }
  }
  if (checkIn && !text.endsWith('?')) {
    if (has(r'\b(?:turn off|stop|disable|cancel)\b')) {
      ws.setCheckIn(on: false);
      return 'The check-in is off.';
    }
    final at = RegExp(r'\bat (\d{1,2})(?::(\d{2}))?\s*(am|pm)?\b', caseSensitive: false).firstMatch(text);
    if (at != null || has(r'\b(?:resume|turn on|start|enable)\b')) {
      int? minute;
      if (at != null) {
        var h = int.parse(at[1]!);
        final half = at[3]?.toLowerCase();
        if (half != null) h = h % 12 + (half == 'pm' ? 12 : 0);
        final m = int.parse(at[2] ?? '0');
        if (h > 23 || m > 59) return 'That is not a time of day. Try “check-in at 18:30”.';
        minute = h * 60 + m;
      }
      ws.resumeCheckIn();
      ws.setCheckIn(on: true, time: minute);
      return 'The check-in is on at ${clockLabel(ws.checkInTime)}. It asks at most once ${ws.checkInEvery == 1 ? 'a day' : 'every ${ws.checkInEvery} days'} and never posts.';
    }
  }

  bool visible(Data m) =>
      m['status'] == 'active' && (m['projectId'] == null || m['projectId'] == pid) && m['private'] != true && m['excluded'] != true;
  final rules = [for (final m in ws.memoryItems) if (visible(m) && (m['inferred'] == true || ws.choicesOf(m).isNotEmpty)) m];

  if (has(r'^why (?:did you|have you|are you) (?:choose|chosen|choosing|pick|picked|use|using|make it|do it)\b|^why this\b')) {
    final brief = (ws.data['briefs'] as Map?)?[key] as Map?;
    if (brief == null) return null;
    final why = '${brief['explanation'] ?? ''}';
    return why.isEmpty ? 'I used only what you asked for in that message.' : why;
  }
  if (has(r'^(?:what (?:have you|did you) (?:learn(?:ed|t)?|remember(?:ed)?) about (?:how i|my)|show (?:me )?(?:my|what you) (?:learned )?(?:preferences|learned)|what are my (?:learned )?preferences)\b')) {
    if (rules.isEmpty) return 'I have no preferences saved for this chat yet.';
    return [
      for (final m in rules.take(12))
        '- ${m['text']}${m['inferred'] == true ? ' (worked out from ${m['evidenceCount']} stories${m['strength'] == 'usual' ? '' : ', not used without asking'})' : ' (your rule)'}${m['paused'] == true ? ' · paused' : ''}',
      'You can say pause, resume, confirm or forget, followed by the preference.',
    ].join('\n');
  }
  final learning = RegExp(r'^(?:please )?(?:(stop|pause|turn off)|(start|resume|turn on)) (?:learning|(?:learning )?(?:from )?my (?:choices|preferences|chats))[.!]?$', caseSensitive: false).firstMatch(text);
  if (learning != null) {
    ws.data['learnPreferences'] = learning[2] != null;
    ws.save();
    return learning[2] != null ? 'I will learn from your choices again.' : 'I stopped learning from new messages. What you already saved is still used.';
  }
  final using = RegExp(r'^(?:please )?(?:(stop|pause|turn off)|(start|resume|turn on)) (?:using )?(?:my )?(?:memory|recall)[.!]?$', caseSensitive: false).firstMatch(text);
  if (using != null) {
    ws.data['chatRecall'] = using[2] != null;
    ws.save();
    return using[2] != null ? 'I will use what I remember again.' : 'I will not use saved preferences until you turn this back on. Nothing was deleted.';
  }

  final act = RegExp(
    r'^(?:please )?(pause|resume|confirm|forget|explain|keep|limit) (?:the |my |your )?(.+?)(?: (?:preference|rule|pattern|habit))(?: (?:to|for|only for|only in) (this project|@[\w.]+|(?:my |the )?.{2,40}? series))?[.!]?$',
    caseSensitive: false,
  ).firstMatch(text);
  if (act == null) return null;
  final verb = act[1]!.toLowerCase(), wanted = picksIn(act[2]!), words = ws.terms(act[2]!);
  final found = [
    for (final m in rules)
      if (wanted.isNotEmpty
          ? ws.choicesOf(m).any((c) => wanted.any((w) => w.dimension == c.dimension && '${w.value}' == '${c.value}'))
          : words.isNotEmpty && ws.terms('${m['text']}').containsAll(words))
        m,
  ];
  if (found.isEmpty) return 'I have no saved preference that matches “${act[2]}”.';
  if (found.length > 1) {
    return 'More than one matches. Which one?\n${[for (final m in found.take(6)) '- ${m['text']}'].join('\n')}';
  }
  final m = found.single, id = '${m['id']}', said = '${m['text']}';
  switch (verb) {
    case 'pause':
      ws.pauseMemory(id);
      return 'Paused: $said';
    case 'resume':
      ws.pauseMemory(id, paused: false);
      return 'In use again: $said';
    case 'confirm' || 'keep':
      ws.confirmMemory(id);
      return 'Saved as your own rule: $said';
    case 'forget':
      ws.forgetMemory(id);
      return 'Forgotten. Work planned with it is marked to be checked again.';
    case 'limit':
      final to = act[3]?.toLowerCase();
      if (to == null || to == 'this project' && pid == null) return 'Say which account, like @name, which series, or do this inside the project.';
      if (to.endsWith(' series')) {
        final name = act[3]!.replaceFirst(RegExp(r'^(?:my|the) ', caseSensitive: false), '').replaceFirst(RegExp(r' series$', caseSensitive: false), '');
        ws.limitMemoryToSeries(id, name);
        return 'Now used only in the $name series: $said';
      }
      to.startsWith('@') ? ws.limitMemoryToAccount(id, to) : ws.limitMemoryToProject(id, pid!);
      return 'Now used only for ${to.startsWith('@') ? to : 'this project'}: $said';
    default:
      return '$said\n${m['reason'] ?? ''}'.trim();
  }
}
