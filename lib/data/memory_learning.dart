part of 'workspace.dart';

/// Learns how the creator likes to work from what they decide.
///
/// Two things are kept apart. `creatorChoices` holds what happened: one row per
/// decision, linked to the story it was about. `memory` holds what is in force:
/// the creator's own rules, and patterns worked out from the choices. A pattern
/// is always rebuilt from the choices, so removing the evidence removes it.
///
/// One story counts once. Edits, retries, renders and copies of it for other
/// platforms are the same story.
extension PreferenceLearning on Workspace {
  static const likelyAfter = 2;
  static const usualAfter = 3;

  List<Data> get creatorStories => rows('creatorStories');
  List<Data> get creatorChoices => rows('creatorChoices');
  Map get _learnedFrom => (data['learnAfter'] ??= <String, dynamic>{}) as Map;

  // --- Whose words, and which story -----------------------------------------

  /// Everything typed or said since the last look, whichever path the message
  /// took: an AI reply, a local shortcut, a draft pair or a call.
  void learnTyped() {
    if (typed.isEmpty) return;
    final waiting = typed.toList();
    typed.clear();
    var changed = false;
    for (final t in waiting) {
      if (t.msg['state'] == 'sending') {
        typed.add(t);
        continue;
      }
      if (t.msg['learnChecked'] == true) continue;
      // Looking a deleted chat up would create it again.
      if ((data['threads'] as Map)[t.key] case final List said when said.contains(t.msg)) {
        learnFromTurn(t.key, t.msg);
        changed = changed || t.msg['learnChecked'] == true;
      }
    }
    if (changed) save();
  }

  static List<String> _marks(String text) => {
    for (final w in MemoryRecords.searchWords(withoutUrls(text))) contentHash('story|$w'),
  }.toList();

  static String? _storyProject(String key) => key == 'home' ? null : key.split('/').first;

  Data? _matchingStory(List<String> marks, String? projectId, {Data? except}) {
    if (marks.length < 3) return null;
    for (final story in creatorStories) {
      if (identical(story, except) || story['projectId'] != projectId) continue;
      final raw = story['marks'];
      if (raw is! List || raw.length < 3) continue;
      // Disk records contain List<dynamic>; compare only the saved word hashes.
      final saved = raw.whereType<String>().toSet();
      final shared = marks.where(saved.contains).length;
      if (shared < 3) continue;
      final shorter = min(marks.length, saved.length);
      final total = marks.length + saved.length - shared;
      if (shared / shorter < 0.8 && shared / total < 0.5) continue;
      // _marks keeps first occurrence order. A common opening alone isn't
      // enough when both accounts go on to tell different events.
      if (shorter - shared >= 2) {
        var prefix = 0;
        while (prefix < shared && marks[prefix] == raw[prefix]) {
          prefix++;
        }
        if (prefix == shared) continue;
      }
      return story;
    }
    return null;
  }

  /// The part of a message that tells the story, without what it asks for.
  String storyIn(String text) {
    final told = segmentsOf(text).where((s) => s.kind == SegmentKind.narrative).map((s) => s.text).join(' ');
    if (MemoryRecords.searchWords(told).length >= 3) return told;
    // "Make a short about Roman bridges": the subject is the story.
    final about = RegExp(
      r'\b(?:about|on how|on why|of how|on)\s+((?:[^.!?\n]){6,200})',
      caseSensitive: false,
    ).allMatches(withoutUrls(text)).map((m) => m[1]!).where((s) => MemoryRecords.searchWords(s).length >= 2).firstOrNull;
    return about ?? told;
  }

  Data? storyById(String? id) =>
      id == null ? null : creatorStories.where((s) => s['id'] == id).firstOrNull;

  /// The saved story this text tells again, if any.
  Data? knownStory(String text, {String? projectId}) => _matchingStory(_marks(storyIn(text)), projectId);

  static String? _low(Object? series) => series?.toString().trim().toLowerCase();

  /// Series the creator has named, as they wrote them.
  Set<String> get seriesNames => {
    for (final r in [...memoryItems.where((m) => m['status'] != 'forgotten'), ...creatorStories])
      if ('${r['series'] ?? ''}'.isNotEmpty) '${r['series']}',
  };

  String? seriesIn(String text) => seriesNamed(text, seriesNames);
  String? seriesOf(Data m) => _low(m['series']);

  /// Finds or starts the story a decision is about.
  Data? noteStory(
    String text, {
    required String key,
    required DateTime at,
    String? messageId,
    String? storyClass,
    String? account,
  }) {
    final told = storyIn(text);
    final marks = _marks(told);
    if (marks.length < 2) return null;
    final projectId = _storyProject(key);
    var story = _matchingStory(marks, projectId);
    if (story == null) {
      story = <String, dynamic>{
        'id': id(),
        'at': at.toIso8601String(),
        'key': key,
        'projectId': ?projectId,
        'class': storyClass ?? storyClassOf(text),
        'account': ?account,
        'series': ?seriesIn(text),
        'marks': marks,
        'messageIds': <String>[],
      };
      creatorStories.insert(0, story);
      if (creatorStories.length > 600) creatorStories.removeRange(600, creatorStories.length);
    }
    if (story['readBy'] == null) story['class'] ??= storyClass ?? storyClassOf(text);
    final ids = story['messageIds'] as List;
    if (messageId != null && !ids.contains(messageId)) ids.add(messageId);
    return story;
  }

  /// The story a short follow-up is about: the latest one here, or the latest
  /// one in another thread of the same project.
  Data? currentStory(String key, DateTime at, {Duration within = const Duration(days: 14)}) {
    final pid = _storyProject(key);
    bool near(Data s) {
      final last = _time(s['usedAt']) ?? _time(s['at']);
      return last != null && !last.isAfter(at.add(const Duration(minutes: 1))) && at.difference(last) <= within;
    }
    int newer(Data a, Data b) => '${b['usedAt'] ?? b['at']}'.compareTo('${a['usedAt'] ?? a['at']}');
    final seen = creatorStories.where((s) => s['projectId'] == pid && near(s)).toList()..sort(newer);
    return seen.where((s) => s['key'] == key).firstOrNull ?? seen.firstOrNull;
  }

  Data? storyOfPost(Data post) {
    final story = storyById(post['storyId']?.toString());
    if (story != null && story['projectId'] == post['projectId']) return story;
    return creatorStories.where((s) => s['projectId'] == post['projectId'] &&
        (s['postIds'] as List? ?? const []).contains(post['id'])).firstOrNull;
  }

  void linkStory(Data story, Data post) {
    if (story['projectId'] != post['projectId']) return;
    post['storyId'] = story['id'];
    final ids = (story['postIds'] ??= <dynamic>[]) as List;
    if (!ids.contains(post['id'])) ids.add(post['id']);
  }

  // --- Decisions ------------------------------------------------------------

  /// Records one decision the creator made. [kind] is `asked`, `corrected`,
  /// `kept`, `approved`, `exported`, `edited` or `rejected`. An agent's own
  /// suggestion, a delivery or a render is never recorded here.
  Data? recordChoice({
    required Data story,
    required String kind,
    required List<CreativePick> picks,
    required String key,
    required DateTime at,
    String? messageId,
    String? postId,
    String? account,
    bool oneOff = false,
  }) {
    if (!learnEnabled || picks.isEmpty) return null;
    final digest = contentHash('${story['id']}|$kind|$messageId|$postId|$picks');
    final same = creatorChoices.where((c) => c['digest'] == digest).firstOrNull;
    if (same != null) return same;
    final row = <String, dynamic>{
      'id': id(),
      'digest': digest,
      'at': at.toIso8601String(),
      'owner': 'creator',
      'storyId': story['id'],
      'storyClass': story['class'],
      'kind': kind,
      'key': key,
      'projectId': ?(key == 'home' ? story['projectId'] : key.split('/').first),
      'account': ?(account?.toLowerCase() ?? story['account']?.toString().toLowerCase()),
      'series': ?_low(story['series']),
      'messageId': ?messageId,
      'postId': ?postId,
      if (oneOff) 'oneOff': true,
      'picks': [for (final p in picks) p.toJson()],
    };
    creatorChoices.insert(0, row);
    if (creatorChoices.length > 3000) creatorChoices.removeRange(3000, creatorChoices.length);
    story['usedAt'] = at.toIso8601String();
    rebuildLearned(at: at);
    return row;
  }

  static List<CreativePick> _picksOf(Data choice) => [
    for (final p in (choice['picks'] as List? ?? const []).whereType<Map>()) CreativePick.fromJson(p),
  ];

  static bool _sameValue(String dimension, Object a, Object b) =>
      dimension == 'duration' && a is num && b is num
      ? (a - b).abs() <= max(3, 0.1 * max(a, b))
      : '$a' == '$b';

  /// What one story ended with for a dimension: what was chosen and what was
  /// turned down. Later decisions about the same story replace earlier ones.
  static ({List<Object> chosen, List<Object> refused})? _settled(
    List<Data> decisions,
    String dimension,
    String? destination,
  ) {
    final chosen = <Object>[], refused = <Object>[];
    var touched = false;
    for (final d in decisions) {
      if (d['oneOff'] == true) continue;
      final here = _picksOf(d).where((p) => p.dimension == dimension && p.destination == destination).toList();
      if (here.isEmpty) continue;
      touched = true;
      final yes = [for (final p in here) if (!p.exclude) p.value];
      final no = [for (final p in here) if (p.exclude) p.value];
      final adds = !const {'asked', 'corrected'}.contains(d['kind']) && manyValued.contains(dimension) || d['adds'] == true;
      if (yes.isNotEmpty) {
        if (!adds) chosen.clear();
        chosen.addAll(yes.where((v) => !chosen.any((c) => _sameValue(dimension, c, v))));
        refused.removeWhere((r) => yes.any((v) => _sameValue(dimension, v, r)));
      }
      for (final v in no) {
        chosen.removeWhere((c) => _sameValue(dimension, c, v));
        if (!refused.any((r) => _sameValue(dimension, r, v))) refused.add(v);
      }
    }
    return touched ? (chosen: chosen, refused: refused) : null;
  }

  String _slot(String? projectId, String? account, String? storyClass, String dimension, String? destination, [String? series]) =>
      [projectId ?? '', account ?? '', storyClass ?? '', dimension, destination ?? '', ?series].join('|');

  /// Works the patterns out again from the choices that are left.
  void rebuildLearned({DateTime? at}) {
    final time = at ?? readClock();
    final live = <String>{};
    final slots = <String, ({String? pid, String? account, String? series, String cls, String dimension, String? destination})>{};
    final byStory = <String, List<Data>>{};
    for (final c in creatorChoices.reversed) {
      if (c['oneOff'] == true || c['storyClass'] == null) continue;
      if (_time(c['at'])?.isAfter(time) == true) continue;
      (byStory['${c['storyId']}'] ??= []).add(c);
      final pid = c['projectId']?.toString();
      if (pid != null && find(pid) == null) continue;
      for (final p in _picksOf(c)) {
        final cls = '${c['storyClass']}', account = c['account']?.toString(), series = _low(c['series']);
        slots[_slot(pid, account, cls, p.dimension, p.destination, series)] =
            (pid: pid, account: account, series: series, cls: cls, dimension: p.dimension, destination: p.destination);
      }
    }
    for (final e in slots.entries) {
      final s = e.value;
      final since = _time(_learnedFrom[e.key]);
      final outcomes = <({Data story, DateTime at, List<Object> chosen, List<Object> refused})>[];
      for (final d in byStory.entries) {
        final decisions = [
          for (final c in d.value)
            if (c['storyClass'] == s.cls &&
                c['projectId'] == s.pid &&
                c['account'] == s.account &&
                _low(c['series']) == s.series &&
                (since == null || _time(c['at'])!.isAfter(since)))
              c,
        ]..sort((a, b) => '${a['at']}'.compareTo('${b['at']}'));
        if (decisions.isEmpty) continue;
        final settled = _settled(decisions, s.dimension, s.destination);
        final story = storyById(d.key);
        if (settled == null || story == null) continue;
        outcomes.add((story: story, at: _time(decisions.last['at'])!, chosen: settled.chosen, refused: settled.refused));
      }
      outcomes.sort((a, b) => a.at.compareTo(b.at));
      final values = <Object>[];
      for (final o in outcomes.reversed) {
        for (final v in o.chosen) {
          if (!values.any((x) => _sameValue(s.dimension, x, v))) values.add(v);
        }
      }
      for (final value in values) {
        bool has(List<Object> l) => l.any((v) => _sameValue(s.dimension, v, value));
        final backing = outcomes.where((o) => has(o.chosen)).toList();
        var streak = 0;
        for (final o in outcomes.reversed) {
          if (!has(o.chosen)) break;
          streak++;
        }
        final against = outcomes.length - backing.length;
        if (backing.length < likelyAfter) continue;
        final strength = backing.length >= usualAfter && (against == 0 || streak >= 2)
            ? 'usual'
            : streak >= 1
            ? 'likely'
            : 'weak';
        final recordId = 'learned-${contentHash('${e.key}|${s.dimension == 'duration' ? 'length' : value}')}';
        live.add(recordId);
        _keepPattern(
          recordId,
          slot: e.key,
          scope: s,
          value: value,
          strength: strength,
          backing: [for (final b in backing) b.story],
          against: against,
          first: backing.first.at,
          last: backing.last.at,
        );
      }
    }
    for (final m in memoryItems.where((m) => m['inferred'] == true && m['status'] == 'active').toList()) {
      if (live.contains(m['id'])) continue;
      if (m['confirmed'] == true) continue;
      m['status'] = 'historical';
      m['replacedAt'] = time.toIso8601String();
    }
  }

  void _keepPattern(
    String recordId, {
    required String slot,
    required ({String? pid, String? account, String? series, String cls, String dimension, String? destination}) scope,
    required Object value,
    required String strength,
    required List<Data> backing,
    required int against,
    required DateTime first,
    required DateTime last,
  }) {
    final cls = storyClassName(scope.cls);
    final where = scope.destination == null ? '' : ' on ${destinationLabel(scope.destination!)}';
    final name = scope.series == null ? null : seriesNames.where((s) => _low(s) == scope.series).firstOrNull ?? scope.series!;
    final text = 'For $cls${name == null ? '' : ' in $name'}$where, you ${strength == 'usual' ? 'usually choose' : 'have chosen'} ${pickLabel(scope.dimension, value)}.';
    if (carriesForgotten(text)) return;
    final row = memoryById(recordId) ??
        () {
          final made = <String, dynamic>{
            'id': recordId,
            'category': 'preference',
            'kind': 'preference',
            'source': 'Your choices',
            'inferred': true,
            'confirmed': false,
            'private': false,
            'consent': 'learning_on',
            'sensitivity': 'creative_preference',
            'projectId': ?scope.pid,
            'account': ?scope.account,
            'series': ?name,
            'scope': scope.pid == null ? 'global' : 'project',
            'status': 'active',
            'createdAt': first.toIso8601String(),
            'effectiveFrom': first.toIso8601String(),
          };
          memoryItems.insert(0, made);
          return made;
        }();
    if (row['status'] == 'forgotten') return;
    if (row['status'] == 'historical') {
      row['status'] = 'active';
      row.remove('replacedAt');
      row.remove('supersededBy');
    }
    final days = [for (final s in backing) day(_time(s['at'])!)]..sort();
    row
      ..['slot'] = slot
      ..['text'] = text
      ..['storyClass'] = scope.cls
      ..['choices'] = [CreativePick(scope.dimension, value, destination: scope.destination).toJson()]
      ..['strength'] = row['confirmed'] == true ? 'usual' : strength
      ..['evidenceIds'] = [for (final s in backing) s['id']]
      ..['evidenceCount'] = backing.length
      ..['against'] = against
      ..['evidence'] = 'Chosen for ${backing.length} separate ${backing.length == 1 ? 'story' : 'stories'}: ${days.toSet().join(', ')}'
      ..['reason'] = '${backing.length} separate ${backing.length == 1 ? 'story' : 'stories'} you chose this for'
          '${against == 0 ? '' : ', $against where you chose something else'}'
      ..['updatedAt'] = last.toIso8601String();
    if (scope.destination != null) row['channel'] = destinationLabel(scope.destination!);
  }

  // --- The creator's own rules ---------------------------------------------

  /// The structured reading of a rule in the creator's own words. Rules saved
  /// by older versions are read the same way when they are used.
  List<CreativePick> choicesOf(Data m) {
    if (m['choices'] is List) {
      return [for (final p in (m['choices'] as List).whereType<Map>()) CreativePick.fromJson(p)];
    }
    if (!ruleKinds.contains(kindOf(m)) && kindOf(m) != 'temporary') return const [];
    return picksIn('${m['text']}');
  }

  String? storyClassOfRule(Data m) => m.containsKey('storyClass') ? m['storyClass']?.toString() : storyClassNamed('${m['text']}');

  /// Reads the structure into a rule the creator just stated and retires what
  /// it replaces in the same scope.
  void structureRule(Data m, {DateTime? at}) {
    if (m['inferred'] == true || !ownerConfirmed(m)) return;
    final time = at ?? _time(m['createdAt']) ?? readClock();
    final text = '${m['text']}';
    final picks = picksIn(text);
    m['storyClass'] = storyClassNamed(text);
    if (!m.containsKey('series')) {
      final here = RegExp(r'\b(?:this|the) series\b', caseSensitive: false).hasMatch(text) && m['thread'] is String;
      final told = here ? currentStory(m['thread'], time) : null;
      final named = seriesIn(text) ?? told?['series'];
      if (named != null) m['series'] = named;
    }
    if (isPreparationRule(text)) {
      m['preparesPrivately'] = true;
      if (RegExp(r'\bhere\b', caseSensitive: false).hasMatch(text) && m['thread'] != null) m['place'] = m['thread'];
    }
    if (picks.isEmpty) return;
    m['choices'] = [for (final p in picks) p.toJson()];
    if (kindOf(m) == 'temporary') return;
    final dims = {for (final p in picks) '${p.dimension}|${p.destination ?? ''}'};
    bool sameScope(Data o) =>
        o['projectId'] == m['projectId'] &&
        accountOf(o) == accountOf(m) &&
        seriesOf(o) == seriesOf(m) &&
        storyClassOfRule(o) == m['storyClass'] &&
        o['private'] != true;
    for (final o in memoryItems.toList()) {
      if (identical(o, m) || o['status'] != 'active' || !sameScope(o) || !ruleKinds.contains(kindOf(o)) || kindOf(o) == 'temporary') continue;
      if (_time(o['createdAt'])?.isAfter(time) == true) continue;
      final theirs = {for (final p in choicesOf(o)) '${p.dimension}|${p.destination ?? ''}'};
      if (theirs.isEmpty || !dims.containsAll(theirs)) continue;
      // Adding one more thing to avoid does not cancel the last one.
      if (picks.every((p) => p.exclude) && choicesOf(o).every((p) => p.exclude)) continue;
      if (o['preparesPrivately'] == true && m['preparesPrivately'] != true) continue;
      o['status'] = 'historical';
      o['replacedAt'] = time.toIso8601String();
      o['supersededBy'] = m['id'];
      if (o['inferred'] == true) _learnedFrom['${o['slot']}'] = time.toIso8601String();
    }
    data['privacyEdits'] = ((data['privacyEdits'] as num?)?.toInt() ?? 0) + 1;
  }

  // --- One message ----------------------------------------------------------

  static final _secretive = RegExp(
    r'\b(private|secret|password|passcode|pin code|token|confidential|do not share|off the record)\b',
    caseSensitive: false,
  );

  /// "Prepare my private package" says where work stays, not that it is secret.
  static final _privateDraft = RegExp(
    r'\bprivate(?:ly)?(?= (?:\w+ )?(?:package|drafts?|versions?|posts?|content|set|bundle|video|copies|review)\b)|\bprivately\b',
    caseSensitive: false,
  );

  /// Takes what a message decides, sentence by sentence, whatever its length
  /// and whatever else it holds. Only the creator's own sentences are read; the
  /// rest of the message is never stored.
  void learnChoices(String key, Data msg, {required String text, DateTime? now, bool history = false}) {
    final at = now ?? readClock();
    if (keepPrivateCue.hasMatch(text)) return;
    final pid = key == 'home' ? null : key.split('/').first;
    final messageId = msg['id']?.toString();
    final once = isOneOffRequest(text);
    final segments = segmentsOf(text);
    final account = accountsNamed(text).length == 1 ? accountsNamed(text).single : null;

    final asked = <CreativePick>[];
    var exception = once;
    for (final s in segments) {
      if (!s.own || containsProtectedContent(s.text) || carriesForgotten(s.text)) continue;
      final picks = picksIn(s.text);
      final oneOff = isOneOffRequest(s.text);
      final standing = !oneOff && (standingCue.hasMatch(s.text) || isPreparationRule(s.text));
      final stated = !oneOff && s.kind == SegmentKind.statement && _states.hasMatch(s.text);
      if ((standing || stated) && (picks.isNotEmpty || isPreparationRule(s.text)) && !_secretive.hasMatch(s.text.replaceAll(_privateDraft, ' '))) {
        final kept = _keepRule(key, s.text, messageId: messageId, at: at, pid: pid, account: account, history: history);
        if (kept != null) structureRule(kept, at: at);
        continue;
      }
      exception = exception || oneOff;
      asked.addAll(picks);
    }
    final story = segments.any((s) => s.kind == SegmentKind.narrative) || storyIn(text).isNotEmpty
        ? noteStory(text, key: key, at: at, messageId: messageId, account: account)
        : null;
    if (asked.isEmpty) return;
    final about = story ?? currentStory(key, at);
    if (about == null) return;
    final seen = <String>{};
    final adding = RegExp(r"\b(?:also|as well|too|plus|in addition|add)\b", caseSensitive: false).hasMatch(text) && story == null;
    final row = recordChoice(
      story: about,
      kind: story == null ? 'corrected' : 'asked',
      picks: [for (final p in asked) if (seen.add('$p')) p],
      key: key,
      at: at,
      messageId: messageId,
      account: account,
      oneOff: exception,
    );
    if (row != null && adding) {
      row['adds'] = true;
      rebuildLearned(at: at);
    }
  }

  static final _states = RegExp(
    r"\b(?:i (?:prefer|always|never|usually|no longer)|i (?:don'?t|do not) (?:want|like)|i (?:love|hate) (?:using|doing)|my (?:usual|preferred|default|favou?rite|style)|we (?:decided|agreed|always))\b",
    caseSensitive: false,
  );

  Data? _keepRule(
    String key,
    String text, {
    required String? messageId,
    required DateTime at,
    required String? pid,
    String? account,
    bool history = false,
  }) {
    final low = clean(text).toLowerCase();
    bool matches(Data m) => m['projectId'] == pid && '${m['text']}'.toLowerCase().replaceAll(RegExp(r'[.!\s]+$'), '') == low.replaceAll(RegExp(r'[.!\s]+$'), '');
    final same = memoryItems.where((m) => m['status'] == 'active' && matches(m) && ownerConfirmed(m)).firstOrNull;
    if (same != null) return same;
    // A rule the creator later replaced or removed is not brought back.
    if (history && memoryItems.any((m) => matches(m) || m['messageId'] == messageId)) return null;
    final named = MemoryRecords.channelsIn(text);
    final until = endOfSpan(text, at);
    if (history && until != null && until.isBefore(at)) return null;
    return remember(
      kind: until != null ? 'temporary' : 'preference',
      text: clip(clean(text), 300),
      projectId: pid,
      channel: named.length == 1 && picksIn(text).any((p) => p.destination != null) ? named.first : null,
      account: account,
      source: 'Your chat',
      until: until,
      reason: 'Explicit statement on ${day(at)}',
      thread: key,
      messageId: messageId,
      at: at,
    )..['consent'] = 'learning_on';
  }

  /// Looks once through earlier chats, on this device, for decisions made
  /// before this version could learn from them. Turning off learning or
  /// "earlier chats" skips it. Returns how many messages were read.
  int learnFromHistory({bool force = false}) {
    if (!learnEnabled || !recallEnabled || data['learnFromEarlier'] == false) return 0;
    if (data['earlierLearned'] == 1 && !force) return 0;
    data['earlierLearned'] = 1;
    final first = [for (final k in (data['threads'] as Map).keys.cast<String>()) ...messages(k).take(1)].map((m) => _time(m['at'])).nonNulls.toList()..sort();
    learnFromProfile(at: first.firstOrNull);
    final all = <({String key, Data msg, DateTime at})>[];
    for (final key in (data['threads'] as Map).keys.cast<String>()) {
      if (key != 'home' && find(key.split('/').first) == null) continue;
      if (isHistoricalSpecialistThread(this, key)) continue;
      for (final m in recallable(key)) {
        final at = _time(m['at']);
        if (m['me'] == true && at != null && m['choicesRead'] != true) all.add((key: key, msg: m, at: at));
      }
    }
    all.sort((a, b) => a.at.compareTo(b.at));
    for (final e in all) {
      e.msg['choicesRead'] = true;
      final body = '${e.msg['body']}';
      if (carriesForgotten(body) || containsProtectedContent(body)) continue;
      learnChoices(e.key, e.msg, text: body, now: e.at, history: true);
    }
    if (all.isNotEmpty) {
      recordAudit(actor: 'creator', action: 'earlier_chats_read', outcome: 'ok', detail: '${all.length} messages');
    }
    save();
    return all.length;
  }

  /// What an owner's own edit says about how they like it written.
  List<CreativePick> picksFromEdit(String channel, String before, String after) {
    final dest = destinationId(channel.split(' · ').first);
    final emoji = RegExp(r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]', unicode: true);
    final tag = RegExp(r'(?<!\w)#\w+');
    final link = RegExp(r'https?://\S+');
    return [
      if (emoji.hasMatch(before) && !emoji.hasMatch(after)) CreativePick('emoji', 'none', destination: dest),
      if (tag.hasMatch(before) && !tag.hasMatch(after)) CreativePick('hashtags', 'none', destination: dest),
      if (link.hasMatch(before) && !link.hasMatch(after)) CreativePick('links', 'none', destination: dest),
      if (before.length > 60 && after.length < before.length * 0.7) CreativePick('length', 'short', destination: dest),
    ];
  }

  // --- Taking it back -------------------------------------------------------

  /// Removes what was learned from a message that was hidden or erased.
  void unlearnMessage(String messageId) {
    final gone = {for (final s in creatorStories) if ((s['messageIds'] as List? ?? const []).contains(messageId)) s};
    var changed = creatorChoices.length;
    creatorChoices.removeWhere((c) => c['messageId'] == messageId);
    changed -= creatorChoices.length;
    for (final s in gone) {
      final left = (s['messageIds'] as List)..remove(messageId);
      if (left.isEmpty) {
        final before = creatorChoices.length;
        creatorChoices.removeWhere((c) => c['storyId'] == s['id']);
        changed += before - creatorChoices.length;
        creatorStories.remove(s);
      }
    }
    if (changed > 0) rebuildLearned();
  }

  /// Forgets a pattern: its evidence for this choice goes, and older choices
  /// cannot bring it back. Returns false when [m] is not a pattern.
  bool forgetPattern(Data m, {DateTime? at}) {
    if (m['inferred'] != true) return false;
    final time = at ?? readClock();
    _learnedFrom['${m['slot']}'] = time.toIso8601String();
    _keepForgotten({'slot': '${m['slot']}', 'after': time.toIso8601String()});
    final picks = choicesOf(m);
    final stories = {...(m['evidenceIds'] as List? ?? const [])};
    for (final c in creatorChoices) {
      if (!stories.contains(c['storyId'])) continue;
      (c['picks'] as List).removeWhere(
        (p) => picks.any((q) => q.dimension == p['dimension'] && q.destination == p['destination'] && _sameValue(q.dimension, q.value, p['value'] as Object)),
      );
    }
    creatorChoices.removeWhere((c) => (c['picks'] as List).isEmpty);
    m
      ..['status'] = 'forgotten'
      ..['text'] = Forgetting.removed
      ..['forgottenAt'] = time.toIso8601String()
      // A fresh pattern later is a new record, not this one again.
      ..['id'] = '${m['id']}-removed-${id()}';
    for (final k in const ['choices', 'evidence', 'evidenceIds', 'reason', 'slot', 'storyClass', 'series']) {
      m.remove(k);
    }
    rebuildLearned(at: time);
    return true;
  }

  /// Marks work that was planned with a rule that no longer stands, so it is
  /// looked at again instead of being carried on or deleted.
  int recheckWorkUsing(String recordId) {
    var n = 0;
    for (final list in const ['goals', 'researchAssignments', 'contentItems', 'posts', 'creatorSchedules', 'privateWork']) {
      for (final row in rows(list)) {
        if (!jsonEncode(row).contains('"$recordId"')) continue;
        row['needsRecheck'] = true;
        n++;
      }
    }
    for (final e in ((data['briefs'] as Map?) ?? const {}).entries.toList()) {
      if (jsonEncode(e.value).contains('"$recordId"')) (data['briefs'] as Map).remove(e.key);
    }
    return n;
  }

  /// Stops using one record without losing it, or starts again.
  void pauseMemory(String memoryId, {bool paused = true}) {
    final m = memoryById(memoryId);
    if (m == null || m['status'] != 'active') return;
    paused ? m['paused'] = true : m.remove('paused');
    if (paused) recheckWorkUsing(memoryId);
    _memoryChanged(m, paused ? 'memory_paused' : 'memory_resumed', narrows: true);
  }
}

/// Saved private work for a story that was told before.
extension StoryWork on Workspace {
  Data? workForStory(Data story) => rows('posts')
      .where((p) =>
          p['discarded'] != true &&
          p['projectId'] == story['projectId'] &&
          (p['storyId'] == story['id'] || (story['postIds'] as List? ?? const []).contains(p['id'])))
      .firstOrNull;
}
