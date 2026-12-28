import '../data/workspace.dart';
import 'phase1_contracts.dart';
import 'read_intent.dart';
import 'turn_evidence.dart';

/// The editable brief a project starts from. It is kept as labelled lines in
/// the project's own brief text, so what the creator reads and corrects is
/// what future work uses.
class ProjectBrief {
  const ProjectBrief(this.fields);

  static const labels = {
    'platform': 'Platform',
    'format': 'Format',
    'audience': 'Audience',
    'niche': 'Niche',
    'goal': 'Goal',
    'voice': 'Voice',
    'cadence': 'Cadence',
    'concept': 'First piece',
    'candidates': 'Other ideas discussed',
    'decisions': 'Decided',
    'exclusions': 'Avoid',
    'sources': 'Sources',
    'metric': 'Success measure',
    'preferences': 'Your preferences used',
    'account': 'Account',
    'limits': 'Not possible here',
    'open': 'Still open',
  };

  final Map<String, String> fields;

  String operator [](String key) => fields[key] ?? '';

  List<String> get platforms => namedDestinations(this['platform']);

  /// The subject a public search may use. Never decisions, goals or voice.
  String get topicForSearch => publicTopic(this['niche']);

  String get text => [
    for (final e in labels.entries)
      if (this[e.key].isNotEmpty) '${e.value}: ${this[e.key]}',
  ].join('\n');

  static ProjectBrief of(Data project) {
    final goal = '${project['goal'] ?? ''}';
    final fields = <String, String>{};
    final byLabel = {for (final e in labels.entries) e.value.toLowerCase(): e.key};
    final loose = <String>[];
    for (final line in goal.split('\n')) {
      final at = line.indexOf(':');
      final key = at < 1 ? null : byLabel[line.substring(0, at).trim().toLowerCase()];
      if (key != null) {
        fields[key] = line.substring(at + 1).trim();
      } else if (line.trim().isNotEmpty) {
        loose.add(line.trim());
      }
    }
    // A brief written before labels, or in the creator's own words.
    if (fields.isEmpty) {
      final said = '${project['name'] ?? ''}. ${loose.join(' ')}';
      return ProjectBrief({
        'niche': publicTopic(said),
        if (loose.isNotEmpty) 'goal': loose.join(' '),
        'platform': [for (final d in namedDestinations(said)) platformNames[d] ?? d].join(', '),
      });
    }
    return ProjectBrief(fields);
  }
}

const platformNames = {
  'x': 'X',
  'linkedin': 'LinkedIn',
  'instagram': 'Instagram',
  'youtube': 'YouTube',
  'tiktok': 'TikTok',
  'threads': 'Threads',
  'facebook': 'Facebook',
  'newsletter': 'Newsletter',
  'podcast': 'Podcast',
  'blog': 'Blog',
};

const _formatNames = {
  'short_video': 'Short vertical video',
  'long_video': 'Long video',
  'carousel': 'Carousel',
  'thread': 'Thread',
  'article': 'Article',
  'image': 'Image',
  'audio': 'Audio',
  'text': 'Text posts',
};

/// Personal matters stay out of a project even when not marked private.
final _personal = RegExp(
  r"\b(?:divorce|wife|husband|girlfriend|boyfriend|partner is|my (?:mum|mom|dad|mother|father|sister|brother|son|daughter|kids?|family|doctor|therapist|landlord|bank|salary|rent|debt|health)|surgery|hospital|diagnos\w+|medication|pregnan\w+|depress\w+|anxiety|salary|mortgage|lawsuit|password|passcode|bank balance|in debt)\b",
  caseSensitive: false,
);

const _people =
    r'(?:founders?|owners?|creators?|students?|beginners?|parents?|developers?|marketers?|teachers?|people|women|men|teams?|designers?|freelancers?|fans?|learners?|professionals?|coaches|entrepreneurs?|makers?|engineers?|startups?|agencies|teens?|adults?|gamers?|readers?|travell?ers?|homeowners?|nurses?|writers?|artists?|musicians?|cooks?|gardeners?|runners?|buffs?|enthusiasts?|newbies|hobbyists?)';
const _count = r'(?:\d+|one|two|three|four|five|six|seven|once|twice|thrice|every)';

/// Works out the brief from what the creator said in Main Chat since the last
/// project was set up. Only recognised parts are carried; everything else said
/// there stays there.
ProjectBrief planFromChat(Workspace ws, {String latest = '', String? account, bool fromChat = true}) {
  final all = fromChat ? ws.recallable('home') : const <Data>[];
  var from = all.lastIndexWhere((m) => m['setupProject'] != null) + 1;
  // A week of silence starts a new subject.
  for (var i = all.length - 1; i > from; i--) {
    final a = DateTime.tryParse('${all[i - 1]['at']}'), b = DateTime.tryParse('${all[i]['at']}');
    if (a != null && b != null && b.difference(a).inDays >= 7) {
      from = i;
      break;
    }
  }
  final talk = all.sublist(from);
  final said = <String>[
    for (final m in talk)
      if (m['me'] == true && m['automated'] != true) '${m['body']}',
    if (latest.isNotEmpty && !talk.any((m) => m['me'] == true && m['body'] == latest)) latest,
  ];
  final f = <String, String>{};
  final hidden = <String>{for (final s in said) ...confidences(s)};
  final sentences = <String>[
    for (final s in said)
      for (final line in normalizeCreatorText(s).split(RegExp(r'(?<=[.!?])\s+|\n+')))
        if (line.trim().isNotEmpty && !hidden.contains(line) && !_personal.hasMatch(line)) line.trim(),
  ];
  String tidy(String s) => clip(s.trim().replaceAll(RegExp(r'[.!?,;:\s]+$'), ''), 160);
  String? first(RegExp r, String s) => r.firstMatch(s)?[1];
  RegExp re(String p) => RegExp(p, caseSensitive: false);

  final decisions = <String>[], avoid = <String>[];
  for (final s in sentences) {
    final asks = s.endsWith('?');
    final where = namedDestinations(s), format = namedFormat(s);
    if (where.isNotEmpty) f['platform'] = [for (final d in where) platformNames[d]!].join(', ');
    if (format != null && !(format == 'image' && f.containsKey('format'))) {
      f['format'] = _formatNames[format]!;
      if (where.isNotEmpty && RegExp(r'\breels?\b', caseSensitive: false).hasMatch(s)) f['format'] = 'Reels (short vertical video)';
    } else if (where.contains('instagram') && RegExp(r'\bdemos?\b', caseSensitive: false).hasMatch(s) && !f.containsKey('format')) {
      f['format'] = 'Reels (short vertical video)';
    }
    final who =
        first(re(r'\b(?:aimed at|targeting|target audience is|audience (?:is|would be|should be)|speak(?:ing)? to|to reach|made for|meant for)\s+([^.,;!?]+)'), s) ??
        first(re("\\bfor ((?:[\\w-]+ ){0,3}$_people(?: (?:who|in|with|on|at) [^.,;!?]+)?)\\b"), s);
    if (who != null && !asks) f['audience'] = tidy(who.replaceFirst(re(r'^(?:the|my|our)\s+'), ''));
    final often = RegExp(
      "\\b($_count(?: times)?(?:[- ](?:\\w+ ){0,3}?)?(?:a|per|each|every)? ?(?:day|week|month|monday|tuesday|wednesday|thursday|friday|saturday|sunday)|(?:twice|once|two|three)[- ](?:weekly|daily|monthly)|daily|weekly|every (?:other )?\\w*day|(?:mondays|tuesdays|wednesdays|thursdays|fridays|weekends)(?: and \\w+days)?)\\b",
      caseSensitive: false,
    ).firstMatch(s)?[1];
    if (often != null && !asks && !re(r'\b(?:this|last|past) (?:day|week|month)\b').hasMatch(often)) f['cadence'] = tidy(often);
    final niche =
        first(re(r'\b(?:niche|topic|subject|theme)(?: (?:is|would be|will be)|:)\s+([^.,;!?]+)'), s) ??
        first(re(r'\b(?:reels?|shorts?|videos?|vids?|posts?|clips?|tik ?toks?|threads?|articles?|podcasts?|newsletters?|documentar(?:y|ies)|series|channel|demos?|content|episodes?|carousels?)\s+(?:about|on|covering|showing|explaining|around)\s+((?!instagram|tiktok|youtube|linkedin|x\b)[^.,;!?]+)'), s);
    if (niche != null && !asks) f['niche'] = tidy(niche.replaceFirst(re("\\s+for (?:[\\w-]+ ){0,3}$_people\\b.*\$"), ''));
    final goal = first(re(r'\b(?:the goal is|goal is|the aim is|aim is|i want (?:it|them|this|these) to|so that|in order to|hoping to|the point is to)\s+([^.;!?]+)'), s);
    if (goal != null) f['goal'] = tidy(goal.replaceFirst(re(r'^to\s+'), ''));
    final voice =
        first(re(r'\b(?:tone|voice|style|feel|vibe)(?: (?:is|should be|to be|would be)|:)\s+([^.;!?]+)'), s) ??
        first(re(r'\b(?:keep (?:it|them|the tone)|make them)\s+((?:\w+ )?(?:calm|casual|friendly|funny|serious|direct|plain|simple|warm|playful|formal|honest|dry|energetic|conversational|no-nonsense)[^.;!?]*)'), s);
    if (voice != null && !asks) f['voice'] = tidy(voice);
    final metric = first(re(r'\b(?:measure (?:it |this |success )?(?:by|on|with)|success (?:is|means|looks like)|track|metric is|judge (?:it|this) by)\s+([^.;!?]+)'), s);
    if (metric != null) f['metric'] = tidy(metric);
    final no = re(r"\b(?:no|never|avoid|without|don't (?:use|show|do|want|include|add)|do not (?:use|show|do|want|include|add))\s+([^.,;!?]+)").firstMatch(s);
    if (no != null && !asks && !re(r"\b(?:idea|problem|worries|rush|clue|project|yet)\b").hasMatch(no[1]!) && re(r'\b(?:music|talking|heads?|face|voice\w*|captions?|text|emoji\w*|hashtags?|jargon|hype|stock|footage|ai|clickbait|logos?|memes?|claims?|filler|intros?|sales\w*|prices?|competitors?|names?|slang|effects?|transitions?|ads?|cta|swearing|dancing|trends?|politics)\b').hasMatch(no[1]!)) {
      avoid.add(tidy(no[1]!));
    }
    if (!asks && re(r"\b(?:let's go with|we(?:'ll| will) (?:go with|use|do|film|post|stick)|i(?:'ve| have)? decided|decision:|we agreed|agreed on|stick(?:ing)? with|always)\b").hasMatch(s)) decisions.add(tidy(s));
  }
  if (!f.containsKey('niche')) {
    // "Twice-weekly Instagram demos for beginner founders": the thing itself.
    for (final s in sentences) {
      final what = first(re(r'\b((?:[\w-]+ )?(?:demos?|tutorials?|walkthroughs?|recipes?|reviews?|tips|stories|explainers?|lessons))\b'), s);
      if (what != null) f['niche'] = tidy(what.replaceFirst(re(r'^(?:instagram|tiktok|youtube|linkedin|x|weekly|daily|the|a|some|of|post|make|short|do)\s+'), ''));
      if (what != null) break;
    }
  }
  if (decisions.isNotEmpty) f['decisions'] = decisions.toSet().take(5).join('; ');
  if (avoid.isNotEmpty) f['exclusions'] = avoid.toSet().take(6).join('; ');

  final picked = _agreedConcept(talk, sentences, hidden);
  if (picked.concept != null) f['concept'] = picked.concept!;
  if (picked.others.isNotEmpty) f['candidates'] = picked.others.take(4).join('; ');
  final urls = <String>[];
  for (final m in talk.where((m) => m['me'] != true)) {
    for (final c in (m['sourceCards'] as List? ?? const []).whereType<Map>()) {
      if ('${c['url'] ?? ''}'.startsWith('http')) urls.add('${c['url']}');
    }
    urls.addAll(RegExp(r'https?://[^\s)\]>]+').allMatches('${m['body']}').map((x) => x[0]!));
  }
  if (urls.isNotEmpty) f['sources'] = urls.toSet().take(5).join(' ');
  f['account'] = account ?? 'Not chosen yet';
  if (f['format'] == _formatNames['long_video']) {
    f['limits'] = 'I can research, script and storyboard a long video. The finished video has to be cut outside this app.';
  } else if (const {'Carousel', 'Audio'}.contains(f['format'])) {
    f['limits'] = 'I can research and write this. The finished ${f['format']!.toLowerCase()} file has to be made outside this app.';
  }
  final open = [
    if (!f.containsKey('platform')) 'where it is posted',
    if (!f.containsKey('audience')) 'who it is for',
    if (!f.containsKey('cadence')) 'how often',
    if (!f.containsKey('metric')) 'how success is measured',
    if (account == null) 'which account it uses',
  ];
  if (open.isNotEmpty) f['open'] = open.join(', ');
  return ProjectBrief(f);
}

/// The idea the creator accepted from the ones listed, by position or wording.
({String? concept, List<String> others}) _agreedConcept(List<Data> talk, List<String> sentences, Set<String> hidden) {
  final secret = hidden.map(_terms).expand((x) => x).toSet();
  bool safe(String s) => _terms(s).intersection(secret).length < 2 && !_personal.hasMatch(s);
  String? concept;
  var others = <String>[];
  for (var i = 0; i < talk.length; i++) {
    final m = talk[i];
    if (m['me'] != true) continue;
    final body = normalizeCreatorText('${m['body']}');
    if (marksPrivate(body) && sentences.every((s) => !body.contains(s))) continue;
    final before = talk.sublist(0, i).lastWhere((x) => x['me'] != true, orElse: () => const {});
    final options = [
      for (final o in RegExp(r'^\s*(?:\d+[.)]|[-*•])\s+(.+)$', multiLine: true).allMatches('${before['body'] ?? ''}'))
        o[1]!.replaceAll(RegExp(r'\*\*|__|`'), '').replaceAll(RegExp(r'\s*\(?https?://\S+\)?'), '').split(RegExp(r'\s+[–—-](?:\s+|$)|:\s')).first.trim(),
    ].where((o) => o.length > 3 && safe(o)).toList();
    if (options.isNotEmpty && !body.trim().endsWith('?')) {
      final low = body.toLowerCase();
      final at = RegExp(r'\b(?:(?:the |number |option |idea )?(first|second|third|fourth|fifth|last|1st|2nd|3rd)|(?:number|option|idea|#)\s*(\d))\b').firstMatch(low);
      int? pick;
      if (at != null) {
        pick = at[2] != null ? int.parse(at[2]!) - 1 : const {'first': 0, '1st': 0, 'second': 1, '2nd': 1, 'third': 2, '3rd': 2, 'fourth': 3, 'fifth': 4}[at[1]] ?? options.length - 1;
      } else {
        final mine = _terms(low);
        final scores = [for (final o in options) _terms(o).intersection(mine).length];
        final best = scores.fold(0, (a, b) => a > b ? a : b);
        if (best > 0 && scores.where((s) => s == best).length == 1) pick = scores.indexOf(best);
      }
      if (pick != null && pick >= 0 && pick < options.length) {
        concept = clip(options[pick], 120);
        others = [for (final (j, o) in options.indexed) if (j != pick) clip(o, 100)];
      }
    }
    final own = RegExp(
      r"\b(?:(?:the )?first (?:one|video|reel|post|short|episode|piece)(?: (?:should|will|can|could|would))? (?:be|is|covers?|shows?)(?: about| on)?|start with|let's go with|go with|agreed on|topic (?:one )?is|begin with)\s+([^.;!?]+)",
      caseSensitive: false,
    ).firstMatch(body)?[1]?.trim();
    if (own != null && own.split(' ').length > 1 && !RegExp(r'^(?:the |number |option |idea )*(?:first|second|third|last|\d|that|it|this)\b(?: one)?\s*$', caseSensitive: false).hasMatch(own) && !RegExp(r'\b(?:first|second|third|last|that) one\b', caseSensitive: false).hasMatch(own) && safe(own) && !hidden.any((h) => h.contains(own))) {
      final match = [for (final o in options) if (_terms(o).intersection(_terms(own)).isNotEmpty) o];
      concept = match.length == 1 ? clip(match.single, 120) : clip(own, 120);
    }
  }
  return (concept: concept, others: others);
}

Set<String> _terms(String s) => s
    .toLowerCase()
    .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
    .where((w) => w.length > 3 && !const {'this', 'that', 'with', 'from', 'about', 'your', 'first', 'second', 'third', 'okay', 'like', 'love', 'idea', 'lets', 'make', 'video', 'reel'}.contains(w))
    .toSet();

int kindFor(ProjectBrief b) {
  final where = b.platforms, format = b['format'].toLowerCase();
  if (format.contains('long video')) return kinds.indexOf('Long video');
  if (format.contains('reel') || format.contains('vertical')) {
    return where.contains('youtube') || where.isEmpty ? kinds.indexOf('YouTube Short') : kinds.indexOf('Reels / TikTok');
  }
  if (where.isNotEmpty && where.every(const {'x', 'linkedin'}.contains)) return kinds.indexOf('Founder story');
  return Workspace.infer('${b['format']} ${b['platform']} ${b['niche']}');
}

String _projectName(ProjectBrief b, String text) {
  final named = RegExp(
    r'''\b(?:called|named|call it|name it)\s+["']?([^"'.!?\n]+?)["']?(?:\s+(?:to|for|about|and)\b|[.!?]|$)''',
    caseSensitive: false,
  ).firstMatch(text)?[1]?.trim();
  if (named != null && named.isNotEmpty) return clip(named, 60);
  final topic = b['niche'].isNotEmpty ? b['niche'] : b['concept'];
  final what = b['format'].startsWith('Reels') ? 'Reels' : b.platforms.isNotEmpty ? platformNames[b.platforms.first]! : 'Content';
  final base = clip(topic.isEmpty ? 'New' : '${topic[0].toUpperCase()}${topic.substring(1)}', 44);
  return base.toLowerCase().contains(what.toLowerCase()) ? base : '$base $what';
}

/// The one operation that sets up a project, whoever asked for it: the chat,
/// a model or a form. The same request, or the same plan agreed twice, returns
/// the project already made.
({Data project, bool created}) setUpProject(
  Workspace ws, {
  String text = '',
  String? name,
  String? goal,
  int? kind,
  String? requestId,
  WorkingBrief? preferences,
  bool fromChat = true,
}) {
  if (requestId != null) {
    final same = ws.projects.where((p) => p['setupRequestId'] == requestId).firstOrNull;
    if (same != null) return (project: same, created: false);
  }
  final account = _namedAccount(ws, text);
  final plan = planFromChat(ws, fromChat: fromChat, latest: text, account: account == null ? null : '${account['handle'] ?? account['name'] ?? account['provider']}');
  final fields = {...plan.fields};
  final used = <String>[
    for (final c in preferences?.choices ?? const <CreativeChoice>[])
      if (c.source != ChoiceSource.currentRequest) '${c.dimension.replaceAll('_', ' ')}: ${c.value}',
  ];
  if (used.isNotEmpty) fields['preferences'] = used.take(8).join('; ');
  if (goal != null && goal.trim().isNotEmpty && !fields.containsKey('goal')) {
    final safe = goal
        .split(RegExp(r'(?<=[.!?])\s+|\n+'))
        .where((s) => !fromChat || !_personal.hasMatch(s) && !marksPrivate(s) && !_toldInConfidence(ws, s))
        .join(' ');
    if (safe.isNotEmpty) fields['goal'] = clip(safe, 2000);
  }
  final brief = ProjectBrief(fields);
  final title = clean(name ?? '').isNotEmpty ? clean(name!) : _projectName(brief, text);
  final mark = contentHash([for (final e in fields.entries) if (e.key != 'preferences') '${e.key}=${e.value}'].join('|'));
  final twin = ws.active.where((p) => p['setupMark'] == mark || clean('${p['name']}').toLowerCase() == title.toLowerCase()).firstOrNull;
  if (twin != null) return (project: twin, created: false);
  // An archived project of that name stays archived.
  final taken = ws.projects.any((p) => clean('${p['name']}').toLowerCase() == title.toLowerCase());
  final bare = fields.keys.every(const {'goal', 'account', 'open'}.contains);
  final p = ws.create(taken ? '$title ${day(DateTime.now())}' : title, bare ? fields['goal'] ?? '' : brief.text, kind ?? (bare ? Workspace.infer('$title ${goal ?? ''} $text') : kindFor(brief)));
  p['setupMark'] = mark;
  if (requestId != null) p['setupRequestId'] = requestId;
  if (account != null) p['accountRef'] = account['id'] ?? account['provider'];
  final rec = ws.messages('home').where((m) => m['me'] == true).lastOrNull;
  if (rec != null) rec['setupProject'] = p['id'];
  ws.save();
  return (project: p, created: true);
}

bool _toldInConfidence(Workspace ws, String s) {
  final mine = _terms(s);
  return ws.messages('home').where((m) => m['me'] == true).any((m) => confidences('${m['body']}').any((c) => _terms(c).intersection(mine).length >= 2));
}

/// The saved account the creator named by its handle. Never the first one.
Data? _namedAccount(Workspace ws, String text) {
  final said = '$text ${[for (final m in ws.recallable('home').reversed.take(20)) if (m['me'] == true) m['body']].join(' ')}'.toLowerCase();
  final hits = ws.rows('accounts').where((a) {
    final h = '${a['handle'] ?? a['account'] ?? ''}'.toLowerCase().replaceFirst('@', '');
    return h.length > 2 && RegExp('(?:^|[^\\w])@?${RegExp.escape(h)}(?![\\w])').hasMatch(said);
  }).toList();
  return hits.length == 1 ? hits.single : null;
}

/// Saves a corrected brief for future work. Approved cuts are not touched.
void updateProjectBrief(Workspace ws, Data project, String text) {
  final before = '${project['goal'] ?? ''}';
  if (before.trim() == text.trim()) return;
  ((project['briefHistory'] ??= <Data>[]) as List).add({'at': now(), 'text': before});
  project['goal'] = text.trim();
  ws.add('${project['id']}/0', 'Brief updated. It applies from the next piece on; finished work is unchanged.\n\n${text.trim()}', source: 'Project log', origin: 'system');
  ws.save();
}

/// "Change the audience to X": a correction to one line of the brief, or null.
({String label, String text})? briefCorrection(Data project, String said) {
  final m = RegExp(
    r"^(?:please |ok(?:ay)?,? |actually,? )*(?:change|set|update|switch|make) (?:the |our )?(platform|format|audience|niche|goal|voice|tone|cadence|metric|success measure)(?: (?:in|of) (?:the |this )?(?:brief|project))? (?:to|is|be) (.+?)[.!]*$",
    caseSensitive: false,
  ).firstMatch(said.trim());
  if (m == null) return null;
  final key = const {'tone': 'voice', 'success measure': 'metric'}[m[1]!.toLowerCase()] ?? m[1]!.toLowerCase();
  final now = ProjectBrief.of(project);
  final label = ProjectBrief.labels[key]!;
  final labelled = '${project['goal']}'.contains(RegExp('^(?:${ProjectBrief.labels.values.join('|')}):', multiLine: true));
  final text = labelled ? ProjectBrief({...now.fields, key: m[2]!.trim()}).text : '${project['goal']}\n$label: ${m[2]!.trim()}'.trim();
  return (label: label, text: text);
}
