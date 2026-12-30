part of 'workspace.dart';

/// What a saved record is. The older four categories stay readable: a record
/// without `kind` is read through [MemoryRecords.kindOf].
const memoryKinds = <String, String>{
  'profile_fact': 'Confirmed fact',
  'platform_voice': 'Platform voice',
  'preference': 'Preference',
  'temporary': 'Temporary instruction',
  'project_decision': 'Project decision',
  'production_version': 'Production version',
  'approved_fact': 'Approved fact',
  'audience_request': 'Audience request',
  'measurement': 'Measured result',
  'hypothesis': 'Hypothesis',
  'rejected_idea': 'Rejected idea',
  'lesson': 'Lesson',
  'owner_note': 'Owner note',
  'story': 'Publishable story',
  'nickname': 'Nickname',
};

/// One sentence per control, shown beside the control and used in its tooltip.
const memoryActionEffects = <String, String>{
  'why': 'Shows where this came from, when, what it replaced and when it is used.',
  'correct': 'Saves your wording as the current version. The old one stays in history with its dates and is no longer used.',
  'temporary': 'Keeps this in use until the day you pick, then moves it to history.',
  'project': 'Uses this only inside the chosen project. Other projects and Main chat stop using it.',
  'account': 'Uses this only for the chosen account. Other accounts on the same channel stop using it.',
  'private': 'Stops sending this to any AI and leaves it out of exports. It stays on this device.',
  'forget': 'Removes the words for good, hides the chat message it came from and starts AI chats fresh. History keeps only that something was removed.',
  'export': 'Copies your saved memory with sources and dates. Private and forgotten items are left out.',
  'confirm': 'Marks this as confirmed by you, so it is used as your decision and not as a suggestion.',
};

class MemoryHit {
  MemoryHit(this.row, this.score, this.standing, this.why);
  final Data row;
  double score;

  /// current, temporary, history, expired, overridden, unconfirmed or audience.
  String standing;
  String why;

  /// The earlier decision this one replaced, when the question was about it.
  String? replaced;
  String get id => row['id'].toString();
}

class MemoryRetrieval {
  MemoryRetrieval({
    required this.hits,
    required this.insufficient,
    required this.history,
    required this.chars,
    required this.considered,
    this.question,
    this.resolved,
  });
  final List<MemoryHit> hits;

  /// The message asks about something on record and nothing eligible matches.
  final bool insufficient;
  final bool history;
  final int chars;
  final int considered;

  /// One question to ask when two current rules of equal standing disagree.
  final String? question;

  /// What a short follow-up was read as.
  final String? resolved;
  List<String> get ids => [for (final h in hits) h.id];
}

/// Structured long-term memory: what a record is, when it applies, where it
/// came from, and a bounded local lookup. No network, no embedding service
/// and no index to keep in step: records are scored when a message is sent.
extension MemoryRecords on Workspace {
  static const defaultBudget = 2400;
  static const _owners = {'owner', 'your chat', 'creator', 'memory'};
  static final Map<String, String> _canon = () {
    final map = <String, String>{};
    for (final group in creatorThesaurus) {
      for (final word in group) {
        map[stem(word)] = stem(group.first);
      }
    }
    return map;
  }();
  static const _extraStop = {
    'one', 'make', 'made', 'get', 'got', 'thing', 'things', 'here', 'also',
    'does', 'doing', 'done', 'had', 'has', 'its', 'not', 'any', 'all', 'but',
    'they', 'them', 'who', 'why', 'where', 'into', 'than', 'too', 'very',
    'still', 'said', 'say', 'told', 'know', 'think', 'need', 'let',
    'lets', 'keep', 'using', 'used', 'same', 'way', 'these', 'those', 'something',
    'anything', 'ever', 'only', 'more', 'most', 'much', 'many', 'her', 'his',
    'she', 'him', 'out', 'off', 'over', 'back', 'time', 'new', 'old', 'put',
    'see', 'look', 'rule', 'rules', 'decide', 'decided', 'decision', 'agreed',
    'happened', 'after', 'earlier', 'currently', 'current', 'ago', 'week',
    'month', 'yesterday', 'tomorrow', 'while', 'being', 'could', 'might',
    'plan', 'project', 'record', 'saved', 'note', 'previous', 'previously',
    'originally', 'history', 'before', 'past', 'formerly', 'remember', 'recall',
  };
  static const _months = [
    'january', 'february', 'march', 'april', 'may', 'june', 'july',
    'august', 'september', 'october', 'november', 'december',
  ];

  static String stem(String word) {
    var w = word.toLowerCase();
    if (w.length > 5 && w.endsWith('ies')) return '${w.substring(0, w.length - 3)}y';
    for (final s in const ['ations', 'ation', 'ings', 'ing', 'ed', 'ly', 'es', 's']) {
      if (s == 'es' && !RegExp(r'(?:s|x|z|ch|sh)es$').hasMatch(w)) continue;
      if (w.length - s.length >= 3 && w.endsWith(s) && !w.endsWith('ss')) {
        w = w.substring(0, w.length - s.length);
        break;
      }
    }
    if (w.length > 5 && w.endsWith('er')) w = w.substring(0, w.length - 2);
    if (w.length > 3 && w[w.length - 1] == w[w.length - 2] && !'aeiouls'.contains(w[w.length - 1])) {
      w = w.substring(0, w.length - 1);
    }
    if (w.length > 4 && w.endsWith('e')) w = w.substring(0, w.length - 1);
    return w;
  }

  /// Search words of a text: lower-cased, stemmed, with everyday synonyms
  /// folded together so "mornings" finds "early" and "cover" finds "thumbnail".
  static List<String> searchWords(String text) => [
    for (final m in Continuity._words.allMatches(text.toLowerCase()))
      if ((m[0]!.length >= 3 || RegExp(r'\d').hasMatch(m[0]!)) &&
          !Continuity._stop.contains(m[0]) &&
          !_extraStop.contains(m[0]))
        _canon[stem(m[0]!)] ?? stem(m[0]!),
  ];

  static final _channelCues = {
    for (final e in channelAliases.entries) e.key: RegExp(e.value, caseSensitive: false),
  };
  static final _conceptCues = {
    for (final e in valueConcepts.entries)
      e.key: (asked: RegExp(e.value.asked, caseSensitive: false), value: RegExp(e.value.value, caseSensitive: false)),
  };

  static Set<String> channelsIn(String text) => {
    // A capital X on its own is the channel; a lower-case x is a letter.
    if (RegExp(r'(?<![\w@/.])X(?![\w.])').hasMatch(text)) 'X',
    for (final e in _channelCues.entries)
      if (e.value.hasMatch(text)) e.key,
  };

  /// Two search words are the same word in another form.
  static bool sameRoot(String a, String b) {
    if (a == b) return true;
    if (a.length < 5 || b.length < 5) return false;
    var n = 0;
    while (n < a.length && n < b.length && a[n] == b[n]) {
      n++;
    }
    return n >= 5 && n >= max(a.length, b.length) - 3;
  }

  String kindOf(Data m) {
    final kind = m['kind']?.toString();
    if (kind != null && memoryKinds.containsKey(kind)) return kind;
    final temporary = (m['expiresAt']?.toString() ?? '').isNotEmpty;
    return switch (m['category']?.toString()) {
      'fact' => ownerConfirmed(m) ? 'profile_fact' : 'hypothesis',
      'decision' => 'project_decision',
      'lesson' => 'lesson',
      _ => temporary ? 'temporary' : 'preference',
    };
  }

  static String categoryOf(String kind) => switch (kind) {
    'profile_fact' || 'approved_fact' || 'owner_note' || 'story' || 'nickname' => 'fact',
    'project_decision' || 'production_version' || 'rejected_idea' => 'decision',
    'measurement' || 'hypothesis' || 'lesson' || 'audience_request' => 'lesson',
    _ => 'preference',
  };

  /// Only the owner's own words or the owner's confirmation make a record the
  /// owner's. A role's note and an audience comment never do.
  bool ownerConfirmed(Data m) {
    if (m['confirmed'] is bool) return m['confirmed'] == true;
    if (m['kind'] == 'audience_request') return false;
    return _owners.contains(m['source']?.toString().toLowerCase());
  }

  String saidBy(Data m) => kindOf(m) == 'audience_request'
      ? 'audience'
      : kindOf(m) == 'measurement'
      ? 'measurement'
      : ownerConfirmed(m)
      ? 'owner'
      : m['inferred'] == true
      ? 'choices'
      : 'agent';

  /// The account a record is limited to, lower-cased, or null for every account.
  String? accountOf(Data m) {
    final a = m['account']?.toString().trim().toLowerCase();
    return a == null || a.isEmpty ? null : a;
  }

  /// Accounts the workspace knows: those rules were saved for and those posts
  /// were tracked on. Value is the channel the account belongs to.
  Map<String, String?> get knownAccounts => {
    for (final r in releases)
      if ((r['account']?.toString() ?? '').isNotEmpty) r['account'].toString().toLowerCase(): r['channel']?.toString(),
    for (final m in memoryItems)
      if (accountOf(m) != null && m['status'] != 'forgotten') accountOf(m)!: m['channel']?.toString(),
  };
  /// Account names as written, for the manager to pick from.
  List<String> get accountNames {
    final names = <String, String>{};
    for (final r in releases) {
      final a = r['account']?.toString() ?? '';
      if (a.isNotEmpty) names.putIfAbsent(a.toLowerCase(), () => a);
    }
    for (final m in memoryItems) {
      if (accountOf(m) != null && m['status'] != 'forgotten') names.putIfAbsent(accountOf(m)!, () => m['account'].toString().trim());
    }
    return names.values.toList()..sort();
  }

  String? accountChannel(String account) => knownAccounts[account.toLowerCase()];

  Set<String> accountsNamed(String text) {
    final low = text.toLowerCase();
    return {
      for (final a in knownAccounts.keys)
        if (RegExp('(?<![\\p{L}\\p{N}])${RegExp.escape(a)}(?![\\p{L}\\p{N}])', unicode: true).hasMatch(low)) a,
    };
  }

  String _withoutScopeWords(String text) {
    var out = text;
    for (final cue in _channelCues.values) {
      out = out.replaceAll(cue, ' ');
    }
    for (final a in accountsNamed(text)) {
      out = out.replaceAll(RegExp(RegExp.escape(a), caseSensitive: false), ' ');
    }
    return out;
  }

  String? channelOf(Data m) {
    final own = m['channel']?.toString();
    if (own != null && own.isNotEmpty) return own;
    if (m['virtual'] == true) return null;
    final found = channelsIn('${m["text"]} ${m["reason"] ?? ""}');
    return found.length == 1 ? found.first : null;
  }

  DateTime? _time(Object? value) =>
      value == null ? null : DateTime.tryParse(value.toString());
  DateTime fromOf(Data m) =>
      _time(m['effectiveFrom']) ?? _time(m['createdAt']) ?? DateTime(2000);
  DateTime? untilOf(Data m) =>
      _time(m['replacedAt']) ?? _time(m['effectiveUntil']) ?? _time(m['expiresAt']);

  /// current, upcoming, expired, history, proposed or forgotten at [at].
  String standingAt(Data m, DateTime at) {
    final status = m['status']?.toString() ?? 'active';
    if (status == 'forgotten' || status == 'proposed') return status;
    if (status != 'active') return 'history';
    if (m['paused'] == true) return 'paused';
    final end = _time(m['effectiveUntil']) ?? _time(m['expiresAt']);
    if (end != null && end.isBefore(at)) return 'expired';
    final start = _time(m['effectiveFrom']);
    if (start != null && start.isAfter(at)) return 'upcoming';
    return 'current';
  }

  /// Saves a typed record. [at] dates an imported or seeded record.
  Data remember({
    required String kind,
    required String text,
    String? projectId,
    String? channel,
    String? account,
    String source = 'Owner',
    bool? confirmed,
    DateTime? from,
    DateTime? until,
    String? reason,
    bool isPrivate = false,
    String? supersedesId,
    String? topic,
    String? thread,
    String? messageId,
    String? evidence,
    DateTime? at,
  }) {
    if (!memoryKinds.containsKey(kind)) throw ArgumentError('Unknown kind $kind');
    final saved = saveMemory(
      category: categoryOf(kind),
      text: text,
      source: source,
      projectId: projectId,
      isPrivate: isPrivate,
      supersedesId: supersedesId,
      expiresAt: until?.toIso8601String(),
      reason: reason,
    );
    saved['kind'] = kind;
    if (account != null && clean(account).isNotEmpty) saved['account'] = clean(account);
    if (channel != null) saved['channel'] = channel;
    if (confirmed != null) saved['confirmed'] = confirmed;
    if (topic != null) saved['topic'] = topic;
    if (thread != null) saved['thread'] = thread;
    if (messageId != null) saved['messageId'] = messageId;
    if (evidence != null) saved['evidence'] = clean(evidence);
    if (at != null) saved['createdAt'] = at.toIso8601String();
    if (from != null) saved['effectiveFrom'] = from.toIso8601String();
    final old = supersedesId == null
        ? null
        : memoryItems.where((m) => m['id'] == supersedesId).firstOrNull;
    if (old != null) {
      old['supersededBy'] = saved['id'];
      if (at != null || from != null) {
        old['replacedAt'] = (from ?? at)!.toIso8601String();
      }
      for (final key in const ['kind', 'channel', 'account', 'topic']) {
        if (!saved.containsKey(key) && old[key] != null) saved[key] = old[key];
      }
    }
    return saved;
  }

  // --- Records that already live elsewhere, read as evidence ---------------

  /// Draft revisions, audience feedback, experiments, tracked posts and the
  /// learning cycle are evidence too. They are read where they are stored and
  /// never copied into memory, so removing the original removes the evidence.
  List<Data> derivedRecords() {
    final out = <Data>[];
    for (final post in rows('posts')) {
      for (final r in (post['revisions'] as List? ?? const []).whereType<Map>()) {
        out.add({
          'id': 'revision:${post["id"]}:${r["channel"]}:${r["version"]}',
          'virtual': true,
          'kind': 'production_version',
          'text': '${r["channel"]} draft version ${r["version"]} of “${clip('${post["source"] ?? post["angle"] ?? "draft"}', 80)}”. Change made: ${r["reason"]}',
          'channel': r['channel'],
          'projectId': post['projectId'],
          'source': 'Draft history',
          'confirmed': true,
          'createdAt': r['at'],
          'status': 'active',
          'postId': post['id'],
        });
      }
    }
    for (final f in feedbackItems) {
      out.add({
        'id': 'feedback:${f["id"]}',
        'virtual': true,
        'kind': 'audience_request',
        'text': '${f["channel"]} audience ${f["kind"]}: ${f["text"]}',
        'channel': f['channel'],
        'projectId': f['projectId'],
        'source': 'Audience · ${f["source"]}',
        'confirmed': false,
        'createdAt': f['at'] ?? f['date'],
        'status': 'active',
      });
    }
    for (final e in experiments) {
      if (e['status'] == 'dismissed') continue;
      out.add({
        'id': 'experiment:${e["id"]}',
        'virtual': true,
        'kind': 'hypothesis',
        'text': 'Hypothesis for ${e["channel"]}: ${e["hypothesis"]}. Test: ${e["experiment"]}',
        'channel': e['channel'],
        'projectId': e['projectId'],
        'source': 'Experiment',
        'confirmed': false,
        'createdAt': e['createdAt'],
        'status': 'active',
      });
    }
    for (final r in releases) {
      final point = checks(r).firstOrNull;
      if (point == null) continue;
      out.add({
        'id': 'release:${r["id"]}',
        'virtual': true,
        'kind': 'measurement',
        'text': '${r["channel"]} ${r["format"]} “${r["title"]}”: ${summaryOfPost(r, point)}. ${comparePost(r, point)}',
        'channel': r['channel'],
        'projectId': r['projectId'],
        'source': point['source'] == 'import' ? 'Imported numbers' : 'Numbers you entered',
        'confirmed': true,
        'createdAt': point['at'],
        'status': 'active',
      });
    }
    for (final l in rows('learning')) {
      out.add({
        'id': 'cycle:${l["id"]}',
        'virtual': true,
        'kind': l['decision'] == 'rejected' ? 'rejected_idea' : 'lesson',
        'text': cycleLine(l),
        'channel': l['channel'],
        'projectId': l['projectId'],
        'source': 'Learning cycle',
        'confirmed': l['decision'] != null,
        'createdAt': l['at'],
        'status': 'active',
      });
    }
    return out;
  }

  // --- Reading the message --------------------------------------------------

  static final _historyCue = RegExp(
    r"\b(previous(?:ly)?|past|before|originally|history|used to|changed?|last time|earlier|at first|back (?:in|then)|ago|why did we|what happened|did we ever|were we|was (?:the|our|my)|old (?:rule|plan|version))\b",
    caseSensitive: false,
  );
  static final _recordCue = RegExp(
    r"\b(decid\w*|agree\w*|remember\w*|recall\w*|last time|previous\w*|prefer\w*|told you|we said|i said|you said|our (?:rule|plan)|my (?:rule|preference|voice|tone|schedule)|on record|did (?:we|i)|what (?:was|were|is|are) (?:the|our|my)|which .{0,40} did (?:we|i)|(?:who|what|where|when|which|how) (?:is|are|was|were|do|did|does) (?:my|our|i|we))\b",
    caseSensitive: false,
  );
  static final _draftCue = RegExp(
    r'\b(draft|write|rewrite|post|script|caption|tweet|thread|title|plan|schedule|shorten|tighten|edit|revise|prepare|outline)\b',
    caseSensitive: false,
  );
  static final _followCue = RegExp(
    r"\b(it|that|this|them|those|these|same|again|(?:first|second|third|fourth|fifth|last|other|next|previous) (?:one|option|idea|version|draft|title|point)|the (?:first|second|third|fourth|fifth|last))\b",
    caseSensitive: false,
  );

  /// The local-day range a message points at, if it names one.
  ({DateTime from, DateTime to})? dateRange(String query, DateTime at) {
    final low = query.toLowerCase();
    final today = DateTime(at.year, at.month, at.day);
    DateTime plus(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);
    final iso = RegExp(r'\b(20\d\d)-(\d\d)-(\d\d)\b').firstMatch(low);
    if (iso != null) {
      final d = DateTime(int.parse(iso[1]!), int.parse(iso[2]!), int.parse(iso[3]!));
      return (from: d, to: plus(d, 1));
    }
    if (RegExp(r'\byesterday\b').hasMatch(low)) return (from: plus(today, -1), to: today);
    if (RegExp(r'\blast week\b').hasMatch(low)) {
      final monday = plus(today, -(today.weekday - 1));
      return (from: plus(monday, -7), to: monday);
    }
    if (RegExp(r'\bthis week\b').hasMatch(low)) {
      final monday = plus(today, -(today.weekday - 1));
      return (from: monday, to: plus(monday, 7));
    }
    if (RegExp(r'\blast month\b').hasMatch(low)) {
      return (from: DateTime(at.year, at.month - 1), to: DateTime(at.year, at.month));
    }
    if (RegExp(r'\bthis month\b').hasMatch(low)) {
      return (from: DateTime(at.year, at.month), to: DateTime(at.year, at.month + 1));
    }
    final ago = RegExp(r'\b(\d{1,3}|a|an|one|two|three|four|five|six) (day|week|month)s? ago\b').firstMatch(low);
    if (ago != null) {
      final n = int.tryParse(ago[1]!) ??
          const {'a': 1, 'an': 1, 'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, 'six': 6}[ago[1]]!;
      if (ago[2] == 'month') {
        return (from: DateTime(at.year, at.month - n), to: DateTime(at.year, at.month - n + 1));
      }
      final span = ago[2] == 'week' ? 7 : 1;
      final centre = plus(today, -n * span);
      return (from: plus(centre, ago[2] == 'week' ? -3 : 0), to: plus(centre, ago[2] == 'week' ? 4 : 1));
    }
    final named = RegExp(
      '\\b(?:in|during|since|from|back in|last|of|early|late|mid) (${_months.join("|")})(?: (20\\d\\d))?\\b',
    ).firstMatch(low);
    if (named != null) {
      final month = _months.indexOf(named[1]!) + 1;
      var year = int.tryParse(named[2] ?? '') ?? at.year;
      if (named[2] == null && DateTime(year, month).isAfter(at)) year--;
      return (from: DateTime(year, month), to: DateTime(year, month + 1));
    }
    return null;
  }

  /// Projects a message names, by name or by a saved nickname.
  Set<String> projectsNamed(String query) {
    final low = query.toLowerCase();
    bool has(String name) {
      final n = name.trim().toLowerCase();
      return n.length >= 2 &&
          RegExp('(?<![\\p{L}\\p{N}])${RegExp.escape(n)}(?![\\p{L}\\p{N}])', unicode: true).hasMatch(low);
    }
    return {
      for (final p in projects)
        if (has(p['name'].toString())) p['id'].toString(),
      for (final m in memoryItems)
        if (m['kind'] == 'nickname' &&
            m['status'] == 'active' &&
            m['private'] != true &&
            m['excluded'] != true &&
            m['projectId'] == null &&
            m['targetProject'] != null &&
            has(m['alias']?.toString() ?? ''))
          m['targetProject'].toString(),
    };
  }

  /// A short follow-up borrows its subject from the exchange just before it.
  ({Map<String, double> words, String? resolved}) _carry(String key, String query, int own) {
    if (!_followCue.hasMatch(query) || own > 3) return (words: const {}, resolved: null);
    final thread = recallable(key).where((m) => clean(m['body'].toString()) != clean(query)).toList();
    if (thread.isEmpty) return (words: const {}, resolved: null);
    final reply = thread.lastWhere((m) => m['me'] != true, orElse: () => const {});
    final asked = thread.lastWhere((m) => m['me'] == true, orElse: () => const {});
    final words = <String, double>{};
    String? resolved;
    final ordinal = RegExp(r'\b(first|second|third|fourth|fifth|last)\b', caseSensitive: false)
        .firstMatch(query)?[1]
        ?.toLowerCase();
    if (ordinal != null && reply.isNotEmpty) {
      final items = [
        for (final line in reply['body'].toString().split('\n'))
          if (RegExp(r'^\s*(?:\d+[.)]|[-*•])\s+\S').hasMatch(line))
            line.replaceFirst(RegExp(r'^\s*(?:\d+[.)]|[-*•])\s+'), '').trim(),
      ];
      final index = ordinal == 'last'
          ? items.length - 1
          : const ['first', 'second', 'third', 'fourth', 'fifth'].indexOf(ordinal);
      if (index >= 0 && index < items.length) {
        resolved = items[index];
        for (final w in searchWords(resolved)) {
          words[w] = 1;
        }
      }
    }
    if (resolved == null) {
      for (final m in [asked, reply]) {
        if (m.isEmpty) continue;
        for (final w in searchWords(clip(m['body'].toString(), 400)).take(30)) {
          words[w] = max(words[w] ?? 0, m['me'] == true ? 0.7 : 0.5);
        }
      }
      if (asked.isNotEmpty) resolved = clip(clean(asked['body'].toString()), 120);
    }
    return (words: words, resolved: resolved);
  }

  static const _kindCues = <String, String>{
    'project_decision': r'\b(decid\w*|decision|agree\w*|settled|chose|go with)\b',
    'audience_request': r'\b(audience|viewers?|followers?|subscribers?|people|fans|comments?|commenters?)\b.{0,30}\b(ask\w*|want\w*|request\w*|say\w*|complain\w*)\b|\bask(?:ing|ed)? for\b',
    'measurement': r'\b(perform\w*|views?|impressions?|results?|numbers?|reach|how did)\b',
    'rejected_idea': r"\b(reject\w*|turned? down|ruled out|said no|dropped|scrapp\w*|not doing|didn.t want)\b",
    'production_version': r'\b(version|revision|cut|edit(?:ed)?|shorten\w*|changed the draft)\b',
    'platform_voice': r'\b(voice|tone|sound|register)\b',
    'hypothesis': r'\b(hypothes\w*|theory|guess|test(?:ing)?|experiment)\b',
    'lesson': r'\b(lesson|learn\w*|takeaway)\b',
  };

  // --- Lookup ---------------------------------------------------------------

  /// Picks the few records worth sending with a message.
  ///
  /// Order of authority: what the caller may see comes first and is never
  /// traded against relevance. Inside that, an instruction in force for now
  /// beats a project rule, which beats a channel or account rule, which beats
  /// a general default. Among records about the same thing the latest valid
  /// one is used and the older one is shown only when history is asked for.
  MemoryRetrieval retrieveMemory(
    String key,
    String query, {
    DateTime? now,
    int limit = 6,
    int budget = defaultBudget,
    bool followUps = true,
    String? account,
  }) {
    final at = now ?? DateTime.now();
    final pid = key == 'home' ? null : key.split('/').first;
    final range = dateRange(query, at);
    // A written date says when, not what.
    final own = <String, double>{
      for (final w in searchWords(_withoutScopeWords(range == null ? query : query.replaceAll(RegExp(r'\b20\d\d-\d\d-\d\d\b'), ' ')))) w: 1.0,
    };
    final carried = followUps && recallEnabled
        ? _carry(key, query, own.length)
        : (words: const <String, double>{}, resolved: null);
    final askedConcepts = {
      for (final e in _conceptCues.entries)
        if (e.value.asked.hasMatch(query)) e.key,
    };
    final words = {...carried.words, ...own, for (final c in askedConcepts) c: 1.0};
    final askedAccounts = {?account?.toLowerCase(), ...accountsNamed(query)};
    // Naming an account names its channel.
    final askedChannels = {
      ...channelsIn(query),
      for (final a in askedAccounts) ?accountChannel(a),
    };
    final history = range != null || _historyCue.hasMatch(query);
    final named = pid == null ? projectsNamed(query) : <String>{};
    final wantKinds = {
      for (final e in _kindCues.entries)
        if (RegExp(e.value, caseSensitive: false).hasMatch(query)) e.key,
    };
    // Asking about a rule is not the same as asking for the work.
    final asking = query.trim().endsWith('?') ||
        RegExp(r'^\s*(?:what|when|where|which|who|why|how|do|does|did|can|should|is|are|am)\b', caseSensitive: false).hasMatch(query);
    final drafting = _draftCue.hasMatch(query) && !asking;

    // 1. Permission and privacy. Nothing below can bring a record back.
    final eligible = <Data>[];
    final standing = <String, String>{};
    if (recallEnabled) {
      for (final m in [...memoryItems, ...derivedRecords()]) {
        if (m['private'] == true || m['excluded'] == true) continue;
        final recordProject = m['projectId']?.toString();
        if (pid != null && recordProject != null && recordProject != pid) continue;
        if (recordProject != null && find(recordProject) == null) continue;
        final state = standingAt(m, at);
        if (state == 'forgotten' || state == 'proposed' || state == 'upcoming' || state == 'paused') continue;
        if (state != 'current' && !history) continue;
        if (containsProtectedContent('${m["text"]} ${m["reason"] ?? ""}')) continue;
        final channel = channelOf(m);
        if (channel != null && askedChannels.isNotEmpty && !askedChannels.contains(channel)) continue;
        if (m['kind'] == 'nickname') continue;
        // A rule for one account is not a rule for another account.
        final itsSeries = seriesOf(m);
        if (itsSeries != null && seriesIn(query)?.toLowerCase() != itsSeries) continue;
        final recordAccount = accountOf(m);
        if (recordAccount != null &&
            askedAccounts.isNotEmpty &&
            !askedAccounts.contains(recordAccount) &&
            askedAccounts.any((a) => accountChannel(a) == null || accountChannel(a) == channel)) {
          continue;
        }
        eligible.add(m);
        standing[m['id'].toString()] = state;
      }
    }

    // 2. Relevance: term weight by rarity across what is eligible.
    final docs = <String, List<String>>{};
    final meta = <String, Set<String>>{};
    final subject = <String, Set<String>>{};
    final df = <String, int>{};
    var total = 0;
    for (final m in eligible) {
      final id = m['id'].toString();
      final body = searchWords('${m["text"]} ${m["reason"] ?? ""}');
      final project = m['projectId'] == null ? null : find(m['projectId'].toString());
      final raw = '${m["text"]} ${m["reason"] ?? ""}';
      // What the record is about: its topic, its type and the form of its value.
      final about = {
        ...searchWords('${memoryKinds[kindOf(m)]} ${m["topic"] ?? ""}'),
        for (final e in _conceptCues.entries)
          if (e.value.value.hasMatch(raw)) e.key,
      }..removeAll(body);
      final extra = searchWords('${channelOf(m) ?? ""} ${project?["name"] ?? ""}').toSet()
        ..removeAll(body)
        ..removeAll(about);
      docs[id] = body;
      meta[id] = extra;
      subject[id] = about;
      total += body.length;
      for (final w in {...body, ...extra, ...about}) {
        df[w] = (df[w] ?? 0) + 1;
      }
    }
    final average = eligible.isEmpty ? 1.0 : max(1.0, total / eligible.length);
    double rarity(String w) =>
        log(1 + (eligible.length - (df[w] ?? 0) + 0.5) / ((df[w] ?? 0) + 0.5));
    // A word no record uses counts as an ordinary word, so one filler verb
    // does not outweigh the subject of the question.
    final knownWords = words.keys.where((w) => (df[w] ?? 0) > 0).toList();
    final ordinary = knownWords.isEmpty ? 1.0 : knownWords.fold<double>(0, (sum, w) => sum + rarity(w)) / knownWords.length;
    final weightAll = words.entries.fold<double>(
      0,
      (sum, e) => sum + e.value * ((df[e.key] ?? 0) > 0 ? rarity(e.key) : min(rarity(e.key), ordinary)),
    );

    // A word no record knows is a subject nothing was saved about.
    final unknownSubject = own.keys.any((w) => (df[w] ?? 0) == 0 && !df.keys.any((k) => sameRoot(k, w)));
    final rareAt = max(2, eligible.length ~/ 25);
    final hits = <MemoryHit>[];
    final standingRules = <String>{};
    for (final m in eligible) {
      final id = m['id'].toString();
      final body = docs[id]!;
      var score = 0.0;
      var matched = 0.0;
      var matchedWords = 0;
      var exactWords = 0;
      var rareMatch = false;
      for (final e in words.entries) {
        final tf = body.where((w) => w == e.key).length;
        final inMeta = meta[id]!.contains(e.key);
        final near = tf == 0 && body.any((w) => sameRoot(w, e.key));
        final isAbout = tf == 0 && !near && subject[id]!.contains(e.key);
        if (tf == 0 && !inMeta && !near && !isAbout) continue;
        final idf = rarity(e.key);
        if (tf > 0) {
          score += e.value * idf * tf * 2.2 / (tf + 1.2 * (0.25 + 0.75 * body.length / average));
          matched += e.value * idf;
          matchedWords++;
          exactWords++;
          if ((df[e.key] ?? 0) <= rareAt) rareMatch = true;
        } else if (near || isAbout) {
          score += e.value * idf * 0.7;
          matched += e.value * idf * 0.7;
          matchedWords++;
        } else {
          score += e.value * idf * 0.35;
          matched += e.value * idf * 0.35;
        }
      }
      final kind = kindOf(m);
      final state = standing[id]!;
      final project = m['projectId']?.toString();
      final temporaryNow = state == 'current' && (kind == 'temporary' || untilOf(m) != null);
      // A standing instruction applies to the work in hand even when the
      // message does not repeat its words.
      final applies = drafting &&
          state == 'current' &&
          ownerConfirmed(m) &&
          (kind == 'temporary' || kind == 'platform_voice' || kind == 'preference') &&
          (project == null || project == pid) &&
          (channelOf(m) == null || askedChannels.contains(channelOf(m)));
      // A question about the rules of a channel, account or project gets the
      // rules in force there even when it shares no word with them.
      final namedScope = (channelOf(m) != null && askedChannels.contains(channelOf(m))) ||
          (accountOf(m) != null && askedAccounts.contains(accountOf(m)));
      final inAskedScope = namedScope ||
          (!unknownSubject && project != null && (project == pid || named.contains(project)) && wantKinds.contains(kind));
      final prior = matchedWords == 0 &&
          asking &&
          !history &&
          state == 'current' &&
          ownerConfirmed(m) &&
          ruleKinds.contains(kind) &&
          inAskedScope;
      if (prior) {
        score = 0.4;
      } else if (matchedWords == 0 && !(applies && (kind == 'temporary' || channelOf(m) != null || project != null))) {
        // A dated question also takes what began on those days.
        final began = range != null && !fromOf(m).isBefore(range.from) && fromOf(m).isBefore(range.to);
        if (!began || m['virtual'] == true) continue;
        if (pid == null && project != null && !named.contains(project) && words.isNotEmpty) continue;
        score = 0.5;
      }
      final coverage = weightAll <= 0 ? 0.0 : matched / weightAll;
      // One word that only a few records use is enough in a long message.
      if (matchedWords > 0 && coverage < 0.2 && !applies && !rareMatch) continue;
      if (pid == null && project != null && !named.contains(project) && (exactWords < 2 || coverage < 0.5)) {
        continue;
      }
      if (applies) {
        score += 0.6;
        standingRules.add(id);
      }
      if (wantKinds.contains(kind)) score *= 1.3;
      final tier = temporaryNow ? 5 : project != null ? 4 : accountOf(m) != null ? 3 : channelOf(m) != null ? 2 : 1;
      score *= 1 + 0.06 * tier;
      if (named.isNotEmpty) score *= project != null && named.contains(project) ? 1.5 : project != null ? 0.4 : 1;
      if (!ownerConfirmed(m) && kind != 'measurement') score *= 0.85;
      final start = fromOf(m);
      final end = untilOf(m);
      if (range != null) {
        final began = !start.isBefore(range.from) && start.isBefore(range.to);
        final inForce = start.isBefore(range.to) && (end == null || !end.isBefore(range.from));
        score = score * (began ? 2.0 : inForce ? 1.4 : 0.25);
      } else if (state != 'current') {
        score *= 0.9;
      }
      // Newer wins a near tie.
      score *= 1 + 0.03 * (1 - min(1.0, at.difference(start).inDays.abs() / 365));
      final label = state == 'current'
          ? temporaryNow
                ? 'temporary'
                : kind == 'audience_request'
                ? 'audience'
                : !ownerConfirmed(m) && kind != 'measurement'
                ? 'unconfirmed'
                : 'current'
          : state;
      hits.add(MemoryHit(m, score, label, ''));
    }

    // A question that uses the words of a replaced decision is about what
    // replaced it: the current record answers, and says what it replaced.
    if (!history) {
      final have = {for (final h in hits) h.id};
      final byId = {for (final m in eligible) m['id'].toString(): m};
      for (final old in memoryItems) {
        if (old['status'] != 'historical' || old['supersededBy'] == null) continue;
        if (old['private'] == true || old['excluded'] == true) continue;
        if (containsProtectedContent('${old["text"]} ${old["reason"] ?? ""}')) continue;
        var head = old;
        final walked = <Object?>{};
        while (head['supersededBy'] != null && walked.add(head['id'])) {
          final next = memoryById(head['supersededBy'].toString());
          if (next == null) break;
          head = next;
        }
        final current = byId[head['id'].toString()];
        if (current == null || have.contains(current['id'].toString())) continue;
        final project = current['projectId']?.toString();
        if (pid == null && project != null && !named.contains(project)) continue;
        // Only a word the current records do not use points at the old one.
        final body = searchWords(old['text'].toString()).toSet();
        final told = own.keys.where((w) => (df[w] ?? 0) == 0 && body.contains(w)).length;
        if (told == 0) continue;
        have.add(current['id'].toString());
        hits.add(MemoryHit(current, 1.0 + told, standing[current['id'].toString()]!, '')..replaced = old['text'].toString());
      }
    }

    // 3. Same subject: the narrowest rule in force wins, then the latest.
    int tierOf(MemoryHit h) => h.standing == 'temporary'
        ? 5
        : h.row['projectId'] != null
        ? 4
        : accountOf(h.row) != null
        ? 3
        : channelOf(h.row) != null
        ? 2
        : 1;
    String? question;
    final byTopic = <String, List<MemoryHit>>{};
    for (final h in hits) {
      final topic = h.row['topic']?.toString();
      if (topic == null || topic.isEmpty || h.standing == 'history' || h.standing == 'expired') continue;
      // Another project's rule is not a narrower rule for this message.
      final project = h.row['projectId']?.toString();
      if (project != null && project != pid && !named.contains(project)) continue;
      // Rules for two accounts stand side by side unless one account was named.
      final acct = askedAccounts.isEmpty ? accountOf(h.row) ?? '' : '';
      byTopic.putIfAbsent('$topic|${channelOf(h.row) == null ? "" : acct}', () => []).add(h);
    }
    for (final group in byTopic.values) {
      if (group.length < 2) continue;
      group.sort((a, b) {
        final t = tierOf(b).compareTo(tierOf(a));
        return t != 0 ? t : fromOf(b.row).compareTo(fromOf(a.row));
      });
      final lead = group.first;
      for (final other in group.skip(1)) {
        final sameStanding = tierOf(other) == tierOf(lead) &&
            other.row['projectId'] == lead.row['projectId'] &&
            accountOf(other.row) == accountOf(lead.row) &&
            channelOf(other.row) == channelOf(lead.row);
        if (sameStanding &&
            ownerConfirmed(lead.row) &&
            ownerConfirmed(other.row) &&
            day(fromOf(other.row)) == day(fromOf(lead.row)) &&
            other.row['text'] != lead.row['text']) {
          question ??=
              'Two current rules disagree: “${clip(lead.row["text"].toString(), 110)}” and “${clip(other.row["text"].toString(), 110)}”. Ask the creator which one applies before relying on either.';
          continue;
        }
        if (sameStanding && !history) {
          other.score = -1;
          continue;
        }
        if (other.score > lead.score) lead.score = other.score * 1.05;
        other.standing = 'overridden';
        other.score *= 0.5;
      }
    }
    hits.removeWhere((h) => h.score <= 0);
    // A standing instruction for this work is sent even when another record
    // shares more words with the message.
    final best = hits.fold<double>(0, (v, h) => max(v, h.score));
    for (final h in hits) {
      if (standingRules.contains(h.id) && h.standing != 'overridden') h.score = max(h.score, best * 0.8);
    }
    hits.sort((a, b) {
      final s = b.score.compareTo(a.score);
      return s != 0 ? s : fromOf(b.row).compareTo(fromOf(a.row));
    });
    if (hits.isNotEmpty) {
      final floor = hits.first.score * 0.4;
      hits.removeWhere((h) => h.score < floor && h.standing != 'overridden');
    }

    // 4. A history question gets the change, not one half of it.
    if (history) {
      final have = {for (final h in hits) h.id};
      final byId = {for (final m in eligible) m['id'].toString(): m};
      for (final h in hits.take(3).toList()) {
        for (final linked in [h.row['supersedesId'], h.row['supersededBy']]) {
          final other = byId[linked?.toString()];
          if (other == null || !have.add(other['id'].toString())) continue;
          hits.insert(
            hits.indexOf(h) + 1,
            MemoryHit(other, h.score * 0.95, standing[other['id'].toString()]!, ''),
          );
        }
      }
    }

    // 5. The budget is on what is sent, counted in characters.
    final kept = <MemoryHit>[];
    var used = 0;
    for (final h in hits) {
      if (kept.length >= limit) break;
      h.why = whyThis(h, at: at, named: named, pid: pid);
      final size = memoryLine(h).length + 1;
      if (used + size > budget) continue;
      used += size;
      kept.add(h);
    }
    return MemoryRetrieval(
      hits: kept,
      insufficient: kept.isEmpty && (_recordCue.hasMatch(query) || history),
      history: history,
      chars: used,
      considered: eligible.length,
      question: question,
      resolved: carried.resolved,
    );
  }

  String _scopeLabel(Data m) {
    final projectId = m['projectId']?.toString();
    final project = projectId == null ? null : find(projectId);
    final scope = projectId == null
        ? 'Creator (all projects)'
        : project == null
        ? 'Creator'
        : '${project['name']}${project['closed'] == true ? ' (archived, read only)' : ''}';
    final channel = channelOf(m);
    return [scope, ?channel, ?m['account']?.toString(), if (m['series'] != null) '${m['series']} series'].join(' · ');
  }

  String whyThis(MemoryHit h, {DateTime? at, Set<String> named = const {}, String? pid}) {
    final m = h.row;
    final since = day(fromOf(m));
    final until = untilOf(m);
    final who = switch (saidBy(m)) {
      'owner' => 'You said this',
      'audience' => 'Your audience said this. It is not your decision',
      'measurement' => 'Measured',
      'choices' => 'Worked out from ${m["evidenceCount"]} separate stories you chose this for. Not a rule you stated. First seen',
      _ => 'Suggested by ${m["source"]}. Not confirmed by you',
    };
    final where = m['projectId'] != null
        ? 'for ${find(m["projectId"].toString())?["name"] ?? "this project"}'
        : accountOf(m) != null
        ? 'for the ${m["account"]} account${channelOf(m) == null ? "" : " on ${channelOf(m)}"}'
        : channelOf(m) != null
        ? 'for ${channelOf(m)}'
        : 'for all your work';
    final state = switch (h.standing) {
      'temporary' => 'In force until ${until == null ? "you change it" : day(until)}, ahead of standing rules',
      'history' => 'No longer used${until == null ? "" : ". Replaced on ${day(until)}"}',
      'paused' => 'Paused. Not used until you turn it back on',
      'expired' => 'Ended on ${until == null ? "an earlier day" : day(until)}',
      'overridden' => 'A narrower rule applies here first',
      _ => 'Current',
    };
    final only = m['series'] == null ? '' : ', only in the ${m['series']} series';
    final result = resultNote(m);
    return '$who on $since $where$only. $state.${result == null ? '' : ' $result'}';
  }

  /// One evidence line as it is sent to a model.
  String memoryLine(MemoryHit h) {
    final m = h.row;
    final until = untilOf(m);
    final next = m['supersededBy'] == null
        ? null
        : memoryItems.where((x) => x['id'] == m['supersededBy']).firstOrNull;
    final nextVisible = next != null &&
        next['status'] != 'forgotten' &&
        next['private'] != true &&
        next['excluded'] != true;
    return jsonEncode({
      'scope': _scopeLabel(m),
      'status': h.standing == 'current' || h.standing == 'temporary' || h.standing == 'overridden'
          ? 'active'
          : h.standing == 'history' || h.standing == 'expired'
          ? 'historical'
          : h.standing,
      'kind': m['category'] ?? categoryOf(kindOf(m)),
      'type': memoryKinds[kindOf(m)],
      'from': saidBy(m) == 'owner'
          ? 'creator'
          : saidBy(m) == 'agent'
          ? 'agent suggestion, unconfirmed'
          : saidBy(m) == 'choices'
          ? 'worked out from the creator’s own choices'
          : saidBy(m),
      'since': day(fromOf(m)),
      if (until != null) 'until': day(until),
      if (h.standing == 'temporary') 'applies': 'now only',
      if (h.standing == 'overridden') 'applies': 'general rule, a narrower one comes first',
      if (h.standing == 'history' || h.standing == 'expired') 'applies': 'no longer in force',
      if ((m['reason']?.toString() ?? '').isNotEmpty) 'why': clip(m['reason'].toString(), 140),
      if (nextVisible) 'replaced_by': clip(next['text'].toString(), 120),
      if (h.replaced != null) 'replaced': clip(h.replaced!, 120),
      'note': clip(m['text'].toString(), 300),
    });
  }

  // --- Chat excerpts ----------------------------------------------------------

  /// Earlier messages that bear on this one. An unrelated recent exchange is
  /// left out; a short follow-up keeps the exchange it refers to.
  List<Data> recallExcerpts(String key, String query, {int limit = 6, int budget = 1600}) {
    if (!recallEnabled) return [];
    final main = key == 'home';
    final pid = key.split('/').first;
    final own = searchWords(query).toSet();
    final follow = _followCue.hasMatch(query) && own.length <= 3;
    final named = projectsNamed(query);
    final pool = <({Data m, String thread, String title, int index, List<String> words, bool same})>[];
    final df = <String, int>{};
    for (final k in (data['threads'] as Map).keys.cast<String>()) {
      final same = k == key;
      if (!main && !same && !k.startsWith('$pid/')) continue;
      final p = k == 'home' ? null : find(k.split('/').first);
      if (!same && p == null) continue;
      final role = int.tryParse(k.split('/').last) ?? 0;
      final title = k == 'home'
          ? 'Main chat'
          : '${p?["name"] ?? "Project"}${p?['closed'] == true ? ' (archived, read only)' : ''} · ${roles[role.clamp(0, roles.length - 1)]}';
      final list = recallable(k);
      for (final (i, m) in list.indexed) {
        final body = m['body'].toString();
        if (same && clean(body) == clean(query) && i == list.length - 1) continue;
        final w = searchWords(body);
        pool.add((m: m, thread: k, title: title, index: i, words: w, same: same));
        for (final t in w.toSet()) {
          df[t] = (df[t] ?? 0) + 1;
        }
      }
    }
    if (pool.isEmpty) return [];
    double rarity(String w) => log(1 + (pool.length - (df[w] ?? 0) + 0.5) / ((df[w] ?? 0) + 0.5));
    final all = own.fold<double>(0, (s, w) => s + rarity(w));
    final scored = <({double score, int at})>[];
    final picked = <int, double>{};
    for (final (i, e) in pool.indexed) {
      final hit = own.where(e.words.contains).toList();
      var score = hit.fold<double>(0, (s, w) => s + rarity(w));
      final project = e.thread == 'home' ? null : e.thread.split('/').first;
      final projectNamed = project != null && named.contains(project);
      final coverage = all <= 0 ? 0.0 : score / all;
      if (hit.isEmpty && !projectNamed) continue;
      if (hit.isNotEmpty && coverage < 0.25) continue;
      if (!e.same && main && !projectNamed && hit.length < 2) continue;
      if (hit.isEmpty) score = 0.2;
      if (e.same) score *= 1.15;
      if (projectNamed) score *= 1.4;
      if (e.m['me'] == true) score *= 1.1;
      picked[i] = score;
    }
    // A matched question brings its answer and a matched answer its question.
    for (final i in picked.keys.toList()) {
      final e = pool[i];
      final j = e.m['me'] == true ? i + 1 : i - 1;
      if (j < 0 || j >= pool.length || picked.containsKey(j)) continue;
      final other = pool[j];
      if (other.thread != e.thread || other.m['me'] == e.m['me']) continue;
      picked[j] = picked[i]! * 0.6;
    }
    if (follow) {
      final mine = [for (final (i, e) in pool.indexed) if (e.same) i];
      for (final i in mine.reversed.take(2)) {
        picked[i] = max(picked[i] ?? 0, 1e6);
      }
    }
    final order = picked.keys.toList()
      ..sort((a, b) {
        final s = picked[b]!.compareTo(picked[a]!);
        return s != 0 ? s : pool[b].m['at'].toString().compareTo(pool[a].m['at'].toString());
      });
    scored.clear();
    final out = <Data>[];
    var used = 0;
    for (final i in order) {
      if (out.length >= limit) break;
      final e = pool[i];
      final text = clip(clean(e.m['body'].toString()), 360);
      if (used + text.length > budget) continue;
      used += text.length;
      out.add({
        'thread': e.thread,
        'id': e.m['id'],
        'at': e.m['at'],
        'speaker': e.m['me'] == true ? 'You' : 'Agent',
        'title': e.title,
        'text': text,
        'score': picked[i],
      });
    }
    return out;
  }

  // --- Controls ---------------------------------------------------------------

  Data? memoryById(String id) => memoryItems.where((m) => m['id'] == id).firstOrNull;

  void _memoryChanged(Data m, String action, {bool narrows = false}) {
    m['updatedAt'] = now();
    if (narrows) {
      data['privacyEdits'] = ((data['privacyEdits'] as num?)?.toInt() ?? 0) + 1;
    }
    recordAudit(
      actor: 'creator',
      projectId: m['projectId']?.toString(),
      action: action,
      outcome: 'ok',
      detail: m['id'].toString(),
    );
  }

  /// Every version of one record, oldest first. Forgotten versions keep their
  /// place and dates but not their words.
  List<Data> memoryChain(String id) {
    var first = memoryById(id);
    if (first == null) return [];
    final seen = <String>{};
    while (first!['supersedesId'] != null && seen.add(first['id'].toString())) {
      final older = memoryById(first['supersedesId'].toString());
      if (older == null) break;
      first = older;
    }
    final chain = <Data>[first];
    while (true) {
      final next = memoryItems.where((m) => m['supersedesId'] == chain.last['id']).firstOrNull;
      if (next == null || chain.contains(next)) break;
      chain.add(next);
    }
    return chain;
  }

  /// "Why this?": source, date, scope, period, standing and history, in the
  /// creator's words.
  Data explainMemory(String id, {DateTime? at}) {
    final m = memoryById(id);
    if (m == null) return {};
    final time = at ?? DateTime.now();
    final state = standingAt(m, time);
    final thread = m['thread']?.toString();
    final message = thread == null || m['messageId'] == null
        ? null
        : findMessageById(thread, m['messageId'].toString());
    final until = untilOf(m);
    return {
      'id': id,
      'type': memoryKinds[kindOf(m)],
      'text': m['text'],
      'saidBy': saidBy(m),
      'source': m['source'],
      'date': day(fromOf(m)),
      'scope': _scopeLabel(m),
      'standing': state,
      'private': m['private'] == true || m['excluded'] == true,
      if (until != null) 'until': day(until),
      if ((m['reason']?.toString() ?? '').isNotEmpty) 'reason': m['reason'],
      if (m['evidence'] != null) 'evidence': m['evidence'],
      if (thread != null) 'sourceThread': thread,
      if (message != null) 'sourceMessage': message['id'],
      'sourceAvailable': message != null && message['noRecall'] != true,
      'summary': whyThis(
        MemoryHit(m, 0, state == 'current' && (kindOf(m) == 'temporary' || until != null) ? 'temporary' : state, ''),
        at: time,
      ),
      'history': [
        for (final v in memoryChain(id).reversed)
          {
            'id': v['id'],
            'text': v['text'],
            'from': day(fromOf(v)),
            if (untilOf(v) != null) 'until': day(untilOf(v)!),
            'standing': standingAt(v, time),
          },
      ],
    };
  }

  Data? correctMemory(String id, String text, {String? reason}) {
    final old = memoryById(id);
    if (old == null || old['status'] != 'active' || clean(text).isEmpty) return null;
    final saved = saveMemory(
      category: old['category'].toString(),
      text: text,
      source: 'Owner',
      projectId: old['projectId']?.toString(),
      isPrivate: old['private'] == true,
      supersedesId: id,
      expiresAt: old['expiresAt']?.toString(),
      reason: reason ?? 'Corrected by you on ${day(DateTime.now())}',
    );
    for (final key in const ['kind', 'channel', 'topic', 'field', 'alias', 'targetProject']) {
      if (old[key] != null) saved[key] = old[key];
    }
    saved['confirmed'] = true;
    old['supersededBy'] = saved['id'];
    if (old['account'] != null) saved['account'] = old['account'];
    if (old['series'] != null) saved['series'] ??= old['series'];
    if (old['slot'] != null) _learnedFrom['${old['slot']}'] = readClock().toIso8601String();
    structureRule(saved);
    if (old['storyClass'] != null) saved['storyClass'] ??= old['storyClass'];
    recheckWorkUsing(id);
    _memoryChanged(saved, 'memory_corrected', narrows: true);
    return saved;
  }

  void makeMemoryTemporary(String id, DateTime until) {
    final m = memoryById(id);
    if (m == null || m['status'] != 'active') return;
    m['expiresAt'] = until.toIso8601String();
    _memoryChanged(m, 'memory_made_temporary');
  }

  void limitMemoryToProject(String id, String projectId) {
    final m = memoryById(id);
    if (m == null || m['status'] != 'active' || find(projectId) == null) return;
    m['projectId'] = projectId;
    m['scope'] = 'project';
    _memoryChanged(m, 'memory_limited_to_project', narrows: true);
  }

  /// Limits a rule to one account of its channel. An empty [account] lifts
  /// the limit.
  void limitMemoryToAccount(String id, String account, {String? channel}) {
    final m = memoryById(id);
    if (m == null || m['status'] != 'active') return;
    final name = clean(account);
    if (name.isEmpty) {
      m.remove('account');
      _memoryChanged(m, 'memory_account_limit_lifted');
      return;
    }
    m['account'] = name;
    if (channel != null && channels.contains(channel)) m['channel'] = channel;
    _memoryChanged(m, 'memory_limited_to_account', narrows: true);
  }

  /// Limits a rule to one series. An empty [series] lifts the limit.
  void limitMemoryToSeries(String id, String series) {
    final m = memoryById(id);
    if (m == null || m['status'] != 'active') return;
    final name = clean(series);
    if (name.isEmpty) {
      m.remove('series');
      _memoryChanged(m, 'memory_series_limit_lifted');
      return;
    }
    m['series'] = name;
    _memoryChanged(m, 'memory_limited_to_series', narrows: true);
  }

  void setMemoryPrivate(String id, {bool private = true}) {
    final m = memoryById(id);
    if (m == null || m['status'] == 'forgotten') return;
    markMemoryPrivate(id, private: private);
    _memoryChanged(m, private ? 'memory_marked_private' : 'memory_shared', narrows: private);
  }

  void confirmMemory(String id) {
    final m = memoryById(id);
    if (m == null || m['status'] == 'forgotten') return;
    m['confirmed'] = true;
    if (m['status'] == 'proposed') m['status'] = 'active';
    if (m['kind'] == 'hypothesis' && m['category'] == 'fact') m['kind'] = 'profile_fact';
    m['confirmedAt'] = now();
    _memoryChanged(m, 'memory_confirmed');
  }

  void dismissProposedMemory(String id) {
    final m = memoryById(id);
    if (m == null || m['status'] != 'proposed') return;
    memoryItems.remove(m);
  }

  /// A readable copy of what is remembered. Private and forgotten items are
  /// counted, never included.
  String exportMemory({DateTime? at}) {
    final time = at ?? DateTime.now();
    var withheld = 0, forgotten = 0;
    final items = <Data>[];
    for (final m in memoryItems.reversed) {
      if (m['status'] == 'forgotten') {
        forgotten++;
        continue;
      }
      if (m['status'] == 'proposed') continue;
      if (m['private'] == true || m['excluded'] == true || containsProtectedContent('${m["text"]} ${m["reason"] ?? ""}')) {
        withheld++;
        continue;
      }
      final until = untilOf(m);
      items.add({
        'id': m['id'],
        'type': memoryKinds[kindOf(m)],
        'text': m['text'],
        'scope': _scopeLabel(m),
        'standing': standingAt(m, time),
        'saidBy': saidBy(m),
        'source': m['source'],
        'date': day(fromOf(m)),
        if (until != null) 'until': day(until),
        if (m['reason'] != null) 'reason': m['reason'],
        if (m['supersedesId'] != null) 'replaces': m['supersedesId'],
        if (m['supersededBy'] != null) 'replacedBy': m['supersededBy'],
        if (m['inferred'] == true) 'workedOutFrom': m['evidence'],
      });
    }
    recordAudit(actor: 'creator', action: 'memory_exported', outcome: 'ok', detail: '${items.length} items');
    return const JsonEncoder.withIndent('  ').convert({
      'exported': day(time),
      'items': items,
      'privateItemsLeftOut': withheld,
      'forgottenItemsLeftOut': forgotten,
    });
  }

  /// Ranked evidence for a tool caller, with the same scope and privacy rules
  /// as the prompt.
  Data memoryEvidence(String key, String query, {DateTime? now}) {
    final found = retrieveMemory(key, query, now: now, followUps: false);
    return {
      'evidence': [
        for (final h in found.hits) {...jsonDecode(memoryLine(h)) as Map, 'id': h.id, 'why': h.why},
      ],
      'insufficient': found.insufficient,
      if (found.question != null) 'askCreator': found.question,
    };
  }

  /// A role's save is a note from that role. It can name what kind of record
  /// it is, but it cannot make it the creator's fact or approval.
  void tagAgentMemory(Data rec, {String? kind, String? channel, String? account}) {
    const allowed = {
      'preference', 'platform_voice', 'temporary', 'project_decision', 'production_version',
      'audience_request', 'measurement', 'hypothesis', 'rejected_idea', 'lesson',
    };
    if (kind != null && allowed.contains(kind)) rec['kind'] = kind;
    if (channel != null && channels.contains(channel)) rec['channel'] = channel;
    if (account != null && clean(account).isNotEmpty) rec['account'] = clip(clean(account), 80);
    rec['confirmed'] = false;
  }

  static final _lasting = RegExp(
    r"^(?:please )?(?:from now on|going forward|as a rule|always|never|don'?t ever|do not ever|stop (?:using|adding|writing|posting|suggesting|making))\b[, ]+(.{6,})$",
    caseSensitive: false,
  );
  static final _forNow = RegExp(
    r"\b(?:for|during|through) (?:the )?(?:this|next) (week|month)\b|\bthis (week|month)\b|\buntil (monday|tuesday|wednesday|thursday|friday|saturday|sunday|tomorrow|(20\d\d-\d\d-\d\d))\b",
    caseSensitive: false,
  );
  /// When a "for now" instruction stops applying.
  DateTime? endOfSpan(String text, DateTime at) {
    final m = _forNow.firstMatch(text);
    if (m == null) return null;
    final today = DateTime(at.year, at.month, at.day, 23, 59);
    final unit = (m[1] ?? m[2])?.toLowerCase();
    final next = RegExp(r'\bnext (week|month)\b', caseSensitive: false).hasMatch(m[0]!);
    if (unit == 'week') return today.add(Duration(days: 7 - at.weekday + (next ? 7 : 0)));
    if (unit == 'month') return DateTime(at.year, at.month + (next ? 2 : 1), 0, 23, 59);
    if (m[4] != null) return DateTime.parse(m[4]!).add(const Duration(hours: 23, minutes: 59));
    final name = m[3]!.toLowerCase();
    if (name == 'tomorrow') return today.add(const Duration(days: 1));
    const names = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];
    var ahead = (names.indexOf(name) + 1 - at.weekday) % 7;
    if (ahead == 0) ahead = 7;
    return today.add(Duration(days: ahead));
  }

  /// Standing rules, "for now" instructions and nicknames said in the
  /// creator's own message. Returns true when it kept something.
  bool learnInstruction(String key, Data msg, {DateTime? now}) {
    final raw = clean(msg['body']);
    if (raw.length > 380 || raw.contains('?') || raw.contains('://')) return false;
    if (isOneOffRequest(raw) || containsProtectedContent(raw)) return false;
    final pid = key == 'home' ? null : key.split('/').first;
    final at = now ?? DateTime.tryParse(msg['at']?.toString() ?? '')?.toLocal() ?? DateTime.now();
    Data keep(Data saved) {
      saved['thread'] = key;
      saved['messageId'] = msg['id'];
      return saved;
    }

    if (pid == null) {
      for (final project in projects) {
        final n = RegExp.escape(project['name'].toString());
        final m = RegExp(
          '^(?:please )?(?:call (?:the )?$n(?: project)? ["“]?(.{2,30}?)["”]?(?: for short| from now on)?|(?:when|if) i say ["“]?(.{2,30}?)["”]?,? i mean (?:the )?$n(?: project)?)\\.?\$',
          caseSensitive: false,
        ).firstMatch(raw);
        final name = (m?[1] ?? m?[2])?.trim();
        if (name == null) continue;
        final old = memoryItems
            .where((x) => x['kind'] == 'nickname' && x['status'] == 'active' && x['alias'].toString().toLowerCase() == name.toLowerCase())
            .firstOrNull;
        final saved = keep(remember(
          kind: 'nickname',
          text: '“$name” means the ${project["name"]} project',
          source: 'Your chat',
          supersedesId: old?['id'],
          reason: 'Explicit statement on ${day(at)}',
        ));
        saved['alias'] = name;
        saved['targetProject'] = project['id'];
        return true;
      }
    }
    final lasting = _lasting.firstMatch(raw);
    final until = endOfSpan(raw, at);
    if (lasting == null && until == null) return false;
    if (lasting == null &&
        !RegExp(r"^(?:please )?(?:for|during|through|this|until|no |keep|use|don'?t|do not|only|skip|hold|pause)\b", caseSensitive: false).hasMatch(raw)) {
      return false;
    }
    if (memoryItems.any((m) => m['projectId'] == pid && m['status'] == 'active' && m['text'].toString().toLowerCase() == raw.toLowerCase())) {
      return true;
    }
    final named = channelsIn(raw);
    keep(remember(
      kind: until != null
          ? 'temporary'
          : named.length == 1 && RegExp(r'\b(voice|tone|sound|write|wording|emoji)\b', caseSensitive: false).hasMatch(raw)
          ? 'platform_voice'
          : 'preference',
      text: raw,
      projectId: pid,
      channel: named.length == 1 ? named.first : null,
      source: 'Your chat',
      until: until,
      reason: 'Explicit statement on ${day(at)}',
    ));
    return true;
  }

  // --- A plain answer from the records ---------------------------------------

  /// What the records say about a question, with source and date, or that
  /// nothing is on record. Used on screen and by tests of answer behaviour
  /// that must not depend on a model.
  String memoryAnswer(String key, String query, {DateTime? now}) {
    final found = retrieveMemory(key, query, now: now);
    if (found.question != null) return found.question!;
    if (found.hits.isEmpty) {
      return 'Nothing on record about that. Tell me the decision and I will keep it.';
    }
    final lines = <String>[];
    for (final h in found.hits.take(found.history ? 4 : 3)) {
      final m = h.row;
      final reason = (m['reason']?.toString() ?? '').isEmpty ? '' : ' Reason: ${m["reason"]}.';
      final label = switch (h.standing) {
        'history' || 'expired' => 'Earlier',
        'temporary' => 'For now',
        'unconfirmed' => 'Suggested, not confirmed by you',
        'audience' => 'From your audience, not your decision',
        'overridden' => 'General rule',
        _ => 'Current',
      };
      lines.add('$label · ${m["text"]} (${_scopeLabel(m)}, ${m["source"]}, ${day(fromOf(m))}'
          '${untilOf(m) == null ? "" : " to ${day(untilOf(m)!)}"}).$reason');
    }
    return lines.join('\n');
  }
}
