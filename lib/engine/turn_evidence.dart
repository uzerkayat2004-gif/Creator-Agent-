import '../data/workspace.dart';
import '../tools/tool_catalog.g.dart';
import '../tools/tool_spec.dart';
import 'phase1_contracts.dart';
import 'read_intent.dart';
import 'role_capabilities.dart';
import 'tool_routing.dart';
import 'turn_policy.dart';

/// What an answer has to rest on before it may be given as fact.
enum EvidenceNeed {
  /// Ordinary conversation. Tools are the model's choice.
  none,

  /// The creator supplied the material. Looking elsewhere is not wanted.
  supplied,

  /// The creator's saved choices.
  memory,

  /// What is public and current.
  trend,
  comments,
  facts,

  /// The creator's own recorded results.
  ownResults,

  /// One page to read, or one page to work in.
  link,
  page,
  localFile,

  /// A saved item and its files.
  item,
}

class EvidenceStep {
  const EvidenceStep(this.tool, this.args, this.reason);
  final String tool;
  final Map<String, dynamic> args;

  /// A short reason code for the saved diagnosis.
  final String reason;
}

/// The lookups that can answer one message, best first.
class EvidencePlan {
  const EvidencePlan(
    this.need, {
    this.steps = const [],
    this.topic = '',
    this.networks = const [],
    this.longForm,
    this.withinDays,
    this.blockedBy = '',
  });

  final EvidenceNeed need;
  final List<EvidenceStep> steps;
  final String topic;
  final List<String> networks;

  /// True for long videos only, false for short ones only, null for either.
  final bool? longForm;
  final int? withinDays;

  /// Why nothing may be looked up, in words for the creator.
  final String blockedBy;

  /// The app checks these itself when a model answers without looking.
  bool get required => const {
    EvidenceNeed.trend,
    EvidenceNeed.comments,
    EvidenceNeed.facts,
    EvidenceNeed.ownResults,
    EvidenceNeed.link,
  }.contains(need);

  List<String> get tools => {for (final s in steps) s.tool}.toList();
}

const _filler = {
  'what', 'which', 'when', 'where', 'whether', 'right', 'really', 'people', 'about', 'under', 'these', 'those', 'this', 'that', 'them', 'there',
  'their', 'they', 'should', 'could', 'would', 'please', 'some', 'good', 'best', 'great', 'have', 'been', 'being', 'does', 'doing', 'with', 'from',
  'into', 'your', 'our', 'ours', 'mine', 'just', 'like', 'more', 'most', 'much', 'many', 'very', 'also', 'video', 'videos', 'short', 'shorts', 'reel',
  'reels', 'clip', 'clips', 'long', 'longer', 'form', 'post', 'posts', 'content', 'niche', 'channel', 'channels', 'creator', 'creators', 'youtube',
  'tiktok', 'tiktoks', 'reddit', 'instagram', 'linkedin', 'twitter', 'working', 'works', 'work', 'taken', 'taking', 'blowing', 'trending', 'trend',
  'trends', 'popular', 'viral', 'performing', 'landing', 'growing', 'winning', 'top', 'biggest', 'current', 'currently', 'latest', 'recent',
  'recently', 'lately', 'today', 'week', 'month', 'year', 'days', 'moment', 'now', 'nowadays', 'research', 'find', 'look', 'check', 'search',
  'explore', 'investigate', 'tell', 'show', 'give', 'compare', 'verify', 'confirm', 'only', 'monid', 'use', 'using', 'say', 'saying', 'complaining',
  'complain', 'complaints', 'comments', 'comment', 'asking', 'hate', 'love', 'want', 'think', 'thinking', 'react', 'true', 'story', 'accurate', 'fact',
  'factcheck', 'fake', 'correct', 'real', 'actually', 'myth', 'try', 'make', 'before', 'after', 'first', 'the', 'and', 'for', 'are', 'was', 'were',
  'did', 'how', 'why', 'who', 'can', 'you', 'out', 'off', 'has', 'had', 'get', 'got', 'any', 'all', 'one', 'two', 'not', 'but', 'too', 'let', 'lets',
  'viewers', 'viewer', 'audience', 'documentaries', 'documentary', 'then', 'than', 'keep', 'kind', 'sort', 'format', 'formats', 'hook', 'hooks',
  'ideas', 'idea', 'topics', 'topic', 'something', 'anything', 'going', 'here', 'okay', 'thanks', 'dont', "don't", 'is', 'on', 'in', 'to', 'of', 'at',
  'up', 'us', 'we', 'me', 'my', 'it', 'do', 'if', 'so', 'or', 'an', 'as', 'be', 'by', 'go', 'no', 'small', 'film', 'filming', 'shoot', 'record', 'web', 'online', 'tik', 'tok',
};

/// The subject of a public search: the creator's topic words and nothing else.
/// Anything told in confidence is left out.
String publicTopic(String text) {
  final out = <String>[];
  for (final sentence in unquoted(normalizeCreatorText(text)).split(RegExp(r'(?<=[.!?])\s+|\n+'))) {
    if (marksPrivate(sentence)) {
      // The confidence usually refers to the sentence before it.
      out.clear();
      continue;
    }
    if (RegExp(r'\S+@\S+\.\w+|https?://').hasMatch(sentence)) continue;
    for (final m in RegExp(r"[\p{L}][\p{L}\p{N}'-]+", unicode: true).allMatches(sentence)) {
      final w = m[0]!;
      if (_filler.contains(w.toLowerCase()) || out.any((x) => x.toLowerCase() == w.toLowerCase())) continue;
      out.add(w);
    }
  }
  return out.take(7).join(' ');
}

int? _window(String low) {
  if (RegExp(r'\b(?:today|yesterday|24 hours)\b').hasMatch(low)) return 2;
  if (RegExp(r'\b(?:this|past|last) week\b|\bthese days\b').hasMatch(low)) return 10;
  if (RegExp(r'\b(?:this|past|last) month\b|\blately\b|\brecent(?:ly)?\b').hasMatch(low)) return 45;
  if (RegExp(r'\b(?:now|current(?:ly)?|latest|at the moment|trending|taken off|taking off|blowing up)\b').hasMatch(low)) return 90;
  return null;
}

/// Works out what an answer needs from its meaning, the project it belongs to
/// and what is connected. Every step is one the role may run and the creator
/// has not ruled out.
EvidencePlan planEvidence(
  String text,
  CreatorIntent intent,
  String agent, {
  bool monidReady = false,
  String projectTopic = '',
  List<String> projectNetworks = const [],
  List<({String network, String id})> shown = const [],
  TurnLimits? limits,
  bool followUp = false,
}) {
  final asked = limits ?? TurnLimits.parse(text);
  final own = unquoted(normalizeCreatorText(text)), low = own.toLowerCase();
  bool has(String p) => RegExp(p).hasMatch(low);
  if (intent.private || asked.privateTalk) return const EvidencePlan(EvidenceNeed.supplied);
  final url = RegExp(r'''https?://[^\s"'<>)\]]+''').firstMatch(own)?[0]?.replaceFirst(RegExp(r'[.,;!?]+$'), '');

  EvidencePlan finish(EvidenceNeed need, List<EvidenceStep> steps, {String topic = '', List<String> networks = const []}) {
    final allowed = [
      for (final s in steps)
        if (canRoleUseTool(agent, s.tool) && asked.refuses(s.tool, s.args) == null && !(s.tool.startsWith('ca_social_') && !monidReady)) s,
    ];
    final open = [for (final s in steps) if (canRoleUseTool(agent, s.tool)) s];
    return EvidencePlan(
      need,
      steps: allowed,
      topic: topic,
      networks: networks,
      longForm: switch (intent.format) { 'long_video' => true, 'short_video' when networks.contains('youtube') && has(r'\bshorts?\b') => false, _ => null },
      withinDays: _window(low),
      blockedBy: allowed.isNotEmpty || open.isEmpty
          ? ''
          : asked.noWeb || asked.noTools || asked.offlineOnly
          ? 'you asked me not to look anything up'
          : 'the only source you allowed is not available here',
    );
  }

  if (desktopIntent(low) && !has(r'\bfile\b')) return const EvidencePlan(EvidenceNeed.none);
  if (url != null) {
    final works = has(r'\b(?:click|tab|scroll|press|fill|select|log ?in|sign in|inspect|second|third|menu|button|navigate)\b');
    if (works) {
      return finish(EvidenceNeed.page, [EvidenceStep('ca_browser_open', {'url': url}, 'interactive_page'), const EvidenceStep('ca_browser_snapshot', {'screenshot': false}, 'read_page')]);
    }
    if (RegExp(r'youtu\.?be').hasMatch(url) && has(r'\b(?:transcript|say|said|summar\w*|about|quote)\b')) {
      return finish(EvidenceNeed.link, [EvidenceStep('ca_youtube_transcript', {'url': url}, 'video_text'), EvidenceStep('ca_web_fetch', {'url': url}, 'readable_page')]);
    }
    if (!has(r'\b(?:open|visit|browse|go to|navigate)\b')) return finish(EvidenceNeed.link, [EvidenceStep('ca_web_fetch', {'url': url}, 'readable_page')]);
    return const EvidencePlan(EvidenceNeed.none);
  }
  if (has(r'\b(?:file|upload(?:ed)?|attachment|attached|recording i (?:sent|added)|pdf)\b') && has(r'\b(?:check|read|look|review|open|see|listen|watch|summar\w*|what|is|does|inspect)\b') && !has(r'\bhow (?:do|can|should) i\b')) {
    return finish(EvidenceNeed.localFile, const [EvidenceStep('ca_list_project_files', {}, 'find_file')]);
  }
  final results = has(r'\b(?:my|our)\b[^.!?]{0,40}\b(?:doing|performing|performed|did|perform|numbers|stats|analytics|metrics|views|retention|watch time|impressions|followers|results|click.?through|ctr)\b') ||
      has(r'\b(?:how|which|what)\b[^.!?]{0,50}\b(?:my|our) (?:last |latest |recent |own )?(?:\w+ )?(?:videos?|posts?|shorts?|reels?|channel|uploads?)\b[^.!?]{0,30}\b(?:do|did|doing|perform\w*|best|worst|land\w*)\b');
  if (results && !has(r'\b(?:niche|competitors?)\b')) {
    final channel = {'x': 'X', 'linkedin': 'LinkedIn', 'youtube': 'YouTube'}[intent.destinations.firstOrNull];
    final days = has(r'\bmonth\b') ? 31 : has(r'\btoday|yesterday\b') ? 2 : 7;
    return finish(EvidenceNeed.ownResults, [EvidenceStep('ca_get_metrics', {'channel': ?channel, 'days': days}, 'saved_results')]);
  }
  if (intent.goal == CreatorGoal.revise) {
    final scene = intent.itemId != null || has(r'\b(?:scene|shot|cut|video|clip|voice ?over|narration|subtitles?|thumbnail|cover)\b');
    return EvidencePlan(scene ? EvidenceNeed.item : EvidenceNeed.supplied);
  }
  if (has(r'\b(?:what|which|do you (?:know|remember)|remind me|how) (?:\w+ ){0,3}(?:(?:do|did|does) (?:i|we) (?:prefer|like|usually|decide|agree|choose|want|say)|(?:is|are|was|were) (?:my|our) (?:\w+ ){0,2}(?:style|voice|preference|format|tone|rule|usual))\b|\b(?:my|our) (?:preferences?|usual (?:format|style|tone))\b|\bwhat did we\b')) {
    return finish(EvidenceNeed.memory, [EvidenceStep('ca_memory_search', {'query': publicTopic(own).isEmpty ? 'preferences' : publicTopic(own)}, 'saved_choices')]);
  }
  final suggesting = intent.goal == CreatorGoal.ideaOnly && has(r'\b(?:should|could) (?:i|we)\b|\btry\b');
  if (!intent.needsFreshEvidence && !suggesting && !followUp) {
    return EvidencePlan(
      const {CreatorGoal.saveOnly, CreatorGoal.setup}.contains(intent.goal) && routeCreatorTurn(own, agent, monidReady: monidReady).tools.every((t) => !_outside(t)) ? EvidenceNeed.supplied : EvidenceNeed.none,
    );
  }

  final said = publicTopic(own);
  // With no subject, place or format there is nothing sensible to look up.
  if (suggesting && !intent.needsFreshEvidence && said.isEmpty && projectTopic.isEmpty && intent.destinations.isEmpty && intent.format == null) return const EvidencePlan(EvidenceNeed.none);
  final topic = said.isNotEmpty && !has(r'\b(?:my|our) (?:niche|market|space|industry|field)\b') ? said : [said, projectTopic].where((x) => x.isNotEmpty).join(' ');
  final named = [
    ...intent.destinations,
    if (has(r'\breddit\b|\bsubreddit\b')) 'reddit',
  ];
  final networks = named.isNotEmpty ? named : projectNetworks;
  final truth = has(r'\b(?:true|accurate|real|correct|fake|myth|fact|really|actually|happened|legit|factual)\b') && !has(r"\bwhat'?s? (?:is |are )?(?:actually|really)\b");
  if (truth && intent.goal == CreatorGoal.currentResearch) {
    final q = topic.isEmpty ? clip(low, 120) : topic;
    return finish(EvidenceNeed.facts, [
      EvidenceStep('ca_web_search', {'query': '$q history evidence source', 'maxResults': 8}, 'find_original_source'),
      EvidenceStep('ca_web_search', {'query': q, 'maxResults': 8}, 'broader_wording'),
    ], topic: topic);
  }
  final words = has(r'\b(?:complain\w*|saying|comments?|asking|frustrat\w*|reactions?|sentiment|hate|think)\b') && !has(r'\btrend');
  final social = [for (final n in networks) if (const {'youtube', 'tiktok', 'reddit'}.contains(n)) n];
  final onlyOther = networks.isNotEmpty && social.isEmpty;
  final where = social.isNotEmpty ? social.first : 'youtube';
  final label = intent.format == 'long_video' ? 'long form' : intent.format == 'carousel' ? 'carousel' : '';
  final base = topic.isEmpty ? 'popular creator videos' : topic;
  final within = _window(low);
  final posted = within == null ? null : within <= 2 ? 'yesterday' : within <= 10 ? 'this-week' : 'this-month';
  if (words) {
    return finish(EvidenceNeed.comments, [
      for (final v in shown.take(2)) EvidenceStep('ca_social_comments', {'network': v.network, 'id': v.id, 'limit': 20}, 'comments_on_shown'),
      if (!onlyOther && shown.isEmpty) EvidenceStep('ca_social_search', {'network': where, 'query': base, 'limit': 8}, 'find_videos_first'),
      EvidenceStep('ca_reddit_search', {'query': base}, 'public_discussion'),
      EvidenceStep('ca_web_search', {'query': '$base complaints comments'}, 'public_web'),
    ], topic: topic, networks: networks);
  }
  return finish(EvidenceNeed.trend, [
    if (!onlyOther)
      EvidenceStep('ca_social_search', {'network': where, 'query': [base, label].where((x) => x.isNotEmpty).join(' '), 'limit': 12, if (where != 'youtube') 'postedWithin': ?posted}, 'connected_source'),
    if (!onlyOther && where == 'youtube')
      EvidenceStep('ca_youtube_search', {'query': [base, label].where((x) => x.isNotEmpty).join(' '), 'maxResults': 12, 'shortsOnly': intent.format == 'short_video'}, 'direct_public_lookup'),
    if (!onlyOther && where == 'reddit') EvidenceStep('ca_reddit_search', {'query': base}, 'direct_public_lookup'),
    if (networks.contains('x')) EvidenceStep('ca_x_search', {'query': base}, 'direct_public_lookup'),
    EvidenceStep('ca_web_search', {
      'query': [
        base,
        if (networks.isNotEmpty) networks.first,
        if (intent.format == 'long_video') 'long videos' else if (networks.contains('instagram')) 'reels examples' else 'examples',
        if (within != null) within <= 10 ? 'this week' : 'this month',
      ].join(' '),
      'maxResults': 8,
    }, 'public_web'),
  ], topic: topic, networks: networks);
}

bool _outside(String tool) {
  final e = toolCatalog[tool]?.effect;
  return e == ToolEffect.network || e == ToolEffect.browser;
}

enum Sufficiency { enough, partial, none }

class Verdict {
  const Verdict(this.level, this.reason, {this.rows = const [], this.gaps = const []});
  final Sufficiency level;

  /// `enough`, `empty`, `outage`, `rate_limited`, `stale`, `wrong_format`,
  /// `unrelated`, `duplicate`, `undated`, `length_unknown`, `not_evidence`…
  final String reason;
  final List<Map> rows;

  /// What the creator should know is missing, in plain words.
  final List<String> gaps;
}

/// Every record a lookup returned, whichever source it came from.
List<Map> evidenceRows(Object? value, [int depth = 0]) {
  if (depth > 6) return const [];
  if (value is List) {
    final rows = [
      for (final x in value)
        if (x is Map && (x['url'] ?? x['title'] ?? x['text'] ?? x['link'] ?? x['permalink']) != null) x,
    ];
    if (rows.isNotEmpty) return rows;
    return [for (final x in value) ...evidenceRows(x, depth + 1)];
  }
  if (value is Map) {
    return [
      for (final e in value.entries)
        if (e.key != '_evidence' && e.key != 'warnings' && (e.value is List || e.value is Map)) ...evidenceRows(e.value, depth + 1),
    ];
  }
  return const [];
}

double? rowSeconds(Map row) {
  for (final k in const ['durationSec', 'durationSeconds', 'lengthSeconds', 'duration', 'length']) {
    final v = row[k];
    if (v is num) return v.toDouble();
    if (v is String) {
      final plain = double.tryParse(v);
      if (plain != null) return plain;
      final parts = v.split(':').map(int.tryParse).toList();
      if (parts.length > 1 && !parts.contains(null)) return parts.fold<int>(0, (s, p) => s * 60 + p!).toDouble();
      final iso = RegExp(r'^PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?$').firstMatch(v);
      if (iso != null) return (int.parse(iso[1] ?? '0') * 3600 + int.parse(iso[2] ?? '0') * 60 + int.parse(iso[3] ?? '0')).toDouble();
    }
  }
  return null;
}

DateTime? rowDate(Map row, DateTime now) {
  for (final k in const ['publishedAt', 'uploadDate', 'createdAt', 'postedAt', 'date', 'published', 'publishedTime', 'publishedTimeText', 'timestamp', 'created_utc']) {
    final v = row[k];
    if (v is num && v > 1000000000) return DateTime.fromMillisecondsSinceEpoch((v > 100000000000 ? v : v * 1000).toInt());
    if (v is! String || v.trim().isEmpty) continue;
    if (RegExp(r'^\d{8}$').hasMatch(v)) return DateTime.tryParse('${v.substring(0, 4)}-${v.substring(4, 6)}-${v.substring(6)}');
    final at = DateTime.tryParse(v);
    if (at != null) return at;
    final ago = RegExp(r'(\d+)\s*(hour|day|week|month|year)s?\s+ago', caseSensitive: false).firstMatch(v);
    if (ago != null) {
      return now.subtract(Duration(days: int.parse(ago[1]!) * const {'hour': 0, 'day': 1, 'week': 7, 'month': 30, 'year': 365}[ago[2]!.toLowerCase()]!));
    }
  }
  return null;
}

bool _isShort(Map row) => '${row['url'] ?? ''}'.contains('/shorts/') || (rowSeconds(row) ?? 9999) <= 180 && '${row['url'] ?? ''}'.contains('youtu');

/// Follows one reply's lookups: judges each result, says what to try next and
/// keeps the facts for the saved diagnosis.
class EvidenceLedger {
  EvidenceLedger(this.plan, {DateTime Function()? clock}) : clock = clock ?? DateTime.now;

  final EvidencePlan plan;
  final DateTime Function() clock;
  final List<Map<String, dynamic>> trace = [];
  final List<Map> rows = [];

  /// Pages whose text was read for a fact-check. A search snippet is not one.
  final List<({String url, String title, String excerpt, List<String> disputes})> pagesRead = [];
  final Set<String> gaps = {};
  final _urls = <String>{};
  final _tried = <String>{};
  final _added = <EvidenceStep>[];

  /// The one app-run correction this reply may have.
  bool corrected = false;
  bool readOutside = false;
  bool _browsing = false;
  Sufficiency level = Sufficiency.none;
  String lastReason = '';

  bool get unmet => plan.required && level == Sufficiency.none || plan.required && level == Sufficiency.partial && next() != null;

  static String _key(String tool, Map<String, dynamic> args) => sameCallKey(tool, args);

  EvidenceStep? next() {
    if (level == Sufficiency.enough || lastReason == 'stop') return null;
    // The same source is not asked again after it failed or refused.
    final down = {for (final t in trace) if (t['outcome'] == 'outage' || t['outcome'] == 'rate_limited') t['capability']};
    for (final s in [..._added, ...plan.steps]) {
      if (_tried.contains(_key(s.tool, s.args)) || down.contains(s.tool)) continue;
      return s;
    }
    return null;
  }

  /// Judges a finished lookup and returns advice for whoever asked for it.
  Map<String, dynamic>? record(String tool, Map<String, dynamic> args, Map<String, dynamic> result) {
    final outside = _outside(tool);
    if (outside) readOutside = true;
    if (tool.startsWith('ca_browser_')) _browsing = true;
    _tried.add(_key(tool, args));
    if (!plan.required || !(outside || tool == 'ca_get_metrics')) return null;
    final v = judge(tool, args, result);
    lastReason = v.reason;
    if (v.level == Sufficiency.enough) {
      level = Sufficiency.enough;
      gaps.removeAll(const {'publication dates', 'video length'});
    } else if (v.level == Sufficiency.partial && level == Sufficiency.none) {
      level = Sufficiency.partial;
    }
    gaps.addAll(v.gaps);
    for (final r in v.rows) {
      final u = '${r['url'] ?? r['permalink'] ?? r['link'] ?? r['title'] ?? r['text']}';
      if (_urls.add(u)) rows.add(r);
    }
    final then = next();
    trace.add({
      'capability': tool,
      'need': plan.need.name,
      'reason': [..._added, ...plan.steps].where((s) => s.tool == tool).firstOrNull?.reason ?? 'chosen_by_model',
      'outcome': v.reason,
      'enough': v.level.name,
      'found': v.rows.length,
      'at': clock().toIso8601String(),
      'evidence': [for (final r in v.rows.take(5)) '${r['id'] ?? r['url'] ?? ''}'],
      'then': then?.tool ?? 'answer',
    });
    return {
      'enough': v.level == Sufficiency.enough,
      'why': v.reason,
      if (v.gaps.isNotEmpty) 'missing': v.gaps,
      if (then != null) 'next': {'tool': then.tool, 'args': then.args} else if (v.level != Sufficiency.enough) 'next': 'Stop looking. Answer from what was found and say what could not be checked.',
    };
  }

  Verdict judge(String tool, Map<String, dynamic> args, Map<String, dynamic> result) {
    final outcome = '${result['outcome'] ?? ''}'.toLowerCase(), error = '${result['error'] ?? result['reason'] ?? ''}'.toLowerCase();
    if (result['needsUser'] == true || RegExp(r'captcha|challenge|log ?in|sign ?in|forbidden|access denied').hasMatch(error)) {
      return const Verdict(Sufficiency.none, 'access_denied', gaps: ['a page that needs you to sign in']);
    }
    if (outcome == 'ratelimited' || error.contains('429') || error.contains('rate limit')) return const Verdict(Sufficiency.none, 'rate_limited');
    if (result['ok'] != true) return Verdict(Sufficiency.none, outcome == 'malformed' ? 'malformed' : 'outage');
    if (tool == 'ca_get_metrics') {
      final channels = ((result['review'] as Map?) ?? (result['channels'] as Map?) ?? const {}).values.whereType<Map>().toList();
      final recorded = channels.any((c) => c['total'] != null) || (result['records'] as List? ?? result['metrics'] as List? ?? const []).isNotEmpty;
      return Verdict(Sufficiency.enough, recorded ? 'enough' : 'empty', gaps: [if (!recorded) 'saved results for this period', 'audience retention and watch time']);
    }
    if (plan.need == EvidenceNeed.link) {
      final text = '${result['text'] ?? result['markdown'] ?? result['transcript'] ?? ''}'.trim();
      if (tool.startsWith('ca_browser_')) return const Verdict(Sufficiency.enough, 'enough');
      return text.length > 40 ? const Verdict(Sufficiency.enough, 'enough') : const Verdict(Sufficiency.none, 'empty', gaps: ['readable text on that page']);
    }
    if (plan.need == EvidenceNeed.facts) {
      if (tool.startsWith('ca_social_') || const {'ca_reddit_search', 'ca_x_search', 'ca_youtube_search'}.contains(tool)) {
        return const Verdict(Sufficiency.none, 'not_evidence', gaps: ['an original or reputable source']);
      }
      if (tool == 'ca_web_fetch' || tool == 'ca_browser_open') {
        final text = '${result['text'] ?? result['markdown'] ?? ''}';
        if (text.trim().length < 200) return const Verdict(Sufficiency.none, 'empty');
        final terms = plan.topic.toLowerCase().split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)).where((w) => w.length > 3).toSet();
        final near = [
          for (final s in text.split(RegExp(r'(?<=[.!?])\s+|\n+')))
            if (terms.any(s.toLowerCase().contains)) s.trim(),
        ];
        // A page that never mentions the subject says nothing about it.
        if (terms.isNotEmpty && near.isEmpty) return const Verdict(Sufficiency.none, 'unrelated');
        pagesRead.add((
          url: '${args['url']}',
          title: clip('${result['title'] ?? args['url']}', 160),
          excerpt: clip(near.toSet().take(3).join(' '), 400),
          disputes: [
            for (final s in near.toSet())
              if (RegExp(r'\b(?:myth|legend\w*|disput\w*|no evidence|doubt\w*|debunk\w*|exaggerat\w*|apocryphal|unlikely|false|invented)\b', caseSensitive: false).hasMatch(s)) clip(s, 240),
          ].take(3).toList(),
        ));
        return Verdict(Sufficiency.enough, 'enough', rows: [{'url': args['url'], 'title': result['title'] ?? args['url'], 'text': clip(text, 1200)}]);
      }
    }
    final found = evidenceRows(result);
    if (found.isEmpty) return const Verdict(Sufficiency.none, 'empty');
    var kept = [for (final r in found) if (!_urls.contains('${r['url'] ?? r['permalink'] ?? r['link'] ?? r['title'] ?? r['text']}')) r];
    if (kept.isEmpty) return const Verdict(Sufficiency.none, 'duplicate');
    final terms = plan.topic.toLowerCase().split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)).where((w) => w.length > 3).map(_root).toSet();
    if (terms.isNotEmpty && tool != 'ca_social_comments') {
      final near = [
        for (final r in kept)
          if ('${r['title'] ?? ''} ${r['text'] ?? r['snippet'] ?? r['selftext'] ?? r['description'] ?? ''} ${r['channel'] ?? r['author'] ?? r['subreddit'] ?? ''}'.toLowerCase().split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)).map(_root).any(terms.contains)) r,
      ];
      if (near.isEmpty) return const Verdict(Sufficiency.none, 'unrelated');
      kept = near;
    }
    if (plan.need == EvidenceNeed.facts) {
      final source = kept.where((r) => !RegExp(r'youtube\.|youtu\.be|tiktok\.|reddit\.|instagram\.|facebook\.|(?:^|//|\.)x\.com|twitter\.|pinterest\.').hasMatch('${r['url']}')).toList();
      if (source.isEmpty) return const Verdict(Sufficiency.none, 'not_evidence', gaps: ['an original or reputable source']);
      source.sort((a, b) => _trust(b).compareTo(_trust(a)));
      _added.addAll([for (final r in source.take(2)) EvidenceStep('ca_web_fetch', {'url': '${r['url']}'}, 'read_source')]);
      return Verdict(Sufficiency.partial, 'snippets_only', rows: source.take(5).toList(), gaps: const []);
    }
    if (plan.need == EvidenceNeed.comments) {
      if (tool == 'ca_social_comments' || tool == 'ca_reddit_search') {
        return Verdict(kept.length >= 3 ? Sufficiency.enough : Sufficiency.partial, kept.length >= 3 ? 'enough' : 'few', rows: kept, gaps: [if (kept.length < 3) 'enough comments to call it a pattern']);
      }
      if (tool == 'ca_social_search') {
        final network = '${args['network'] ?? 'youtube'}';
        _added.addAll([
          for (final r in kept.where((r) => r['id'] != null).take(2)) EvidenceStep('ca_social_comments', {'network': network, 'id': '${r['id']}', 'limit': 20}, 'comments_on_found'),
        ]);
        return Verdict(Sufficiency.partial, 'comments_not_read', rows: kept.take(3).toList());
      }
      return Verdict(Sufficiency.partial, 'web_page_only', rows: kept, gaps: const ['the comments themselves']);
    }
    if (plan.longForm != null) {
      final right = [for (final r in kept) if (_isShort(r) != plan.longForm) r];
      if (right.isEmpty) return const Verdict(Sufficiency.none, 'wrong_format', gaps: ['videos of the length you asked about']);
      kept = right;
    }
    final now = clock(), within = plan.withinDays;
    if (within != null) {
      final fresh = [
        for (final r in kept)
          if (rowDate(r, now) case final at when at == null || !at.isBefore(now.subtract(Duration(days: within)))) r,
      ];
      if (fresh.isEmpty) return const Verdict(Sufficiency.none, 'stale', gaps: ['anything published in that period']);
      kept = fresh;
    }
    final undated = kept.every((r) => rowDate(r, now) == null), unsized = plan.longForm == true && kept.every((r) => rowSeconds(r) == null);
    final popular = kept.any((r) => const ['viewCount', 'views', 'score', 'likes', 'likeCount', 'playCount', 'numComments', 'plays'].any((k) => r[k] is num));
    final missing = [
      if (undated && within != null) 'publication dates',
      if (unsized) 'video length',
      if (!popular) 'view counts, so this shows examples and not a ranking',
    ];
    return Verdict(missing.isEmpty ? Sufficiency.enough : Sufficiency.partial, undated && within != null ? 'undated' : unsized ? 'length_unknown' : missing.isEmpty ? 'enough' : 'no_popularity', rows: kept, gaps: missing);
  }

  static String _root(String w) => w.replaceFirst(RegExp(r'(?:ing|ers?|ed|es|s)$'), '');
  static int _trust(Map r) {
    final u = '${r['url']}'.toLowerCase();
    return RegExp(r'\.edu|\.gov|\.ac\.|museum|britannica|jstor|loeb|perseus|archive\.org|nature\.com|cambridge|oxford').hasMatch(u) ? 2 : u.contains('wikipedia') ? 1 : 0;
  }

  /// Tools this message gives no reason to run.
  String? refuses(String tool, Map<String, dynamic> args) {
    final e = toolCatalog[tool]?.effect;
    final lookup = e == ToolEffect.network || e == ToolEffect.browser, desktop = e == ToolEffect.desktop;
    return switch (plan.need) {
      EvidenceNeed.supplied || EvidenceNeed.memory when lookup && tool != 'ca_sign_in_request' => 'This can be answered from what the creator gave or already saved, so $tool was not run.',
      EvidenceNeed.item when lookup || desktop || tool == 'ca_create_project' => 'This is a change to a saved item, so $tool was not run. Use the item and its files.',
      EvidenceNeed.localFile when lookup => 'The creator asked about their own file, so $tool was not run.',
      EvidenceNeed.link when desktop || lookup && level == Sufficiency.enough && !(tool.startsWith('ca_browser_') && _browsing) => 'That page was already read. Answer from it.',
      EvidenceNeed.trend || EvidenceNeed.comments when tool.startsWith('ca_social_') && plan.networks.isNotEmpty && !plan.networks.any(const {'youtube', 'tiktok', 'reddit'}.contains) =>
        'That source does not cover ${plan.networks.first}. Use public web pages and say what cannot be seen.',
      EvidenceNeed.trend || EvidenceNeed.comments || EvidenceNeed.facts || EvidenceNeed.ownResults when desktop => 'A public question does not need the computer, so $tool was not run.',
      _ => null,
    };
  }

  /// One line for the creator, only from lookups that really returned.
  String get activity {
    if (rows.isEmpty) return '';
    final makers = {for (final r in rows) if ('${r['channel'] ?? r['author'] ?? r['subreddit'] ?? ''}'.trim().isNotEmpty) '${r['channel'] ?? r['author'] ?? r['subreddit']}'};
    String n(int c, String one) => '$c $one${c == 1 ? '' : 's'}';
    return switch (plan.need) {
      EvidenceNeed.trend => makers.isEmpty ? 'Checked ${n(rows.length, 'public result')}' : 'Checked ${n(rows.length, 'post')} from ${n(makers.length, 'channel')}',
      EvidenceNeed.comments => 'Read ${n(rows.length, 'public post')}',
      EvidenceNeed.facts => 'Checked ${n(rows.length, 'source')}',
      _ => '',
    };
  }

  /// The most telling failure: a source that answered with nothing usable says
  /// more than one that did not answer.
  String get _whyNot {
    final all = [for (final t in trace) '${t['outcome']}'];
    return all.where((o) => !const {'outage', 'malformed', 'rate_limited'}.contains(o)).lastOrNull ?? all.where((o) => o == 'rate_limited').lastOrNull ?? lastReason;
  }

  /// What could not be checked, in the creator's words.
  String limitation() {
    if (!plan.required) return '';
    if (level == Sufficiency.none) {
      final why = plan.blockedBy.isNotEmpty
          ? plan.blockedBy
          : switch (_whyNot) {
              'outage' || 'malformed' => 'the public sources did not respond',
              'rate_limited' => 'the public source is limiting requests right now',
              'access_denied' => 'the page needs you to sign in',
              'stale' => 'nothing recent enough came back',
              'wrong_format' => 'nothing of the length you asked about came back',
              'unrelated' || 'empty' || 'duplicate' => 'the search returned nothing relevant',
              'not_evidence' => 'I found no original or reputable source',
              _ => 'no source for this is available here',
            };
      return 'I could not check this, because $why. Treat what follows as general advice, not as what is true or working right now.';
    }
    if (gaps.isEmpty) return '';
    return 'Not confirmed: ${gaps.join('; ')}.';
  }
}
