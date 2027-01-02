import '../data/workspace.dart';
import '../tools/tool_catalog.g.dart';
import '../tools/tool_spec.dart';
import 'claim_figures.dart';
import 'evidence_rows.dart';
import 'metrics_read.dart';
import 'phase1_contracts.dart';
import 'read_intent.dart';
import 'research/research_contracts.dart';
import 'research/research_dispatch.dart' show providerFor;
import 'research/research_service.dart';
import 'role_capabilities.dart';
import 'tool_routing.dart';
import 'turn_policy.dart';

export 'evidence_rows.dart' show evidenceRows, rowSeconds;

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
  const EvidenceStep(this.tool, this.args, this.reason, {this.network = ''});
  final String tool;

  /// The platform this step is meant to cover, when the message names one.
  final String network;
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
    this.ideation = false,
    this.networks = const [],
    this.longForm,
    this.period,
    this.blockedBy = '',
    this.sourceNotes = const [],
    this.blockedNetworks = const {},
  });

  final EvidenceNeed need;
  final List<EvidenceStep> steps;
  final String topic;
  final bool ideation;
  final List<String> networks;

  /// True for long videos only, false for short ones only, null for either.
  final bool? longForm;
  final AskedPeriod? period;

  /// Why nothing may be looked up, in words for the creator.
  final String blockedBy;
  final List<String> sourceNotes;
  final Set<String> blockedNetworks;

  /// The app checks these itself when a model answers without looking.
  bool get required => const {
    EvidenceNeed.trend,
    EvidenceNeed.comments,
    EvidenceNeed.facts,
    EvidenceNeed.ownResults,
    EvidenceNeed.link,
  }.contains(need);

  /// Each named platform needs its own evidence.
  bool get perNetwork => (need == EvidenceNeed.trend || need == EvidenceNeed.comments) && networks.length > 1;

  List<String> get tools => {for (final s in steps) s.tool}.toList();
}

const _filler = {
  'thing', 'things', 'produce', 'producing', 'create', 'creating', 'sorts', 'today’s', "today's", 'suggest', 'recommend', 'tomorrow',
  'what', 'which', 'when', 'where', 'whether', 'right', 'really', 'people', 'about', 'under', 'these', 'those', 'this', 'that', 'them', 'there',
  'their', 'they', 'should', 'could', 'would', 'please', 'some', 'good', 'best', 'great', 'have', 'been', 'being', 'does', 'doing', 'with', 'from',
  'into', 'your', 'our', 'ours', 'mine', 'just', 'like', 'more', 'most', 'much', 'many', 'very', 'also', 'video', 'videos', 'short', 'shorts', 'reel',
  'reels', 'clip', 'clips', 'long', 'longer', 'form', 'post', 'posts', 'content', 'niche', 'channel', 'channels', 'creator', 'creators', 'youtube',
  'tiktok', 'tiktoks', 'reddit', 'instagram', 'linkedin', 'twitter', 'working', 'works', 'work', 'taken', 'taking', 'blowing', 'trending', 'trend',
  'trends', 'popular', 'viral', 'performing', 'landing', 'growing', 'winning', 'top', 'biggest', 'current', 'currently', 'latest', 'recent',
  'recently', 'lately', 'today', 'week', 'month', 'year', 'days', 'moment', 'now', 'nowadays', 'research', 'find', 'look', 'check', 'search',
  'explore', 'investigate', 'tell', 'show', 'give', 'compare', 'verify', 'confirm', 'only', 'monid', 'treg', 'use', 'using', 'say', 'saying', 'complaining',
  'complain', 'complaints', 'comments', 'comment', 'asking', 'hate', 'love', 'want', 'think', 'thinking', 'react', 'true', 'story', 'accurate', 'fact',
  'factcheck', 'fake', 'correct', 'real', 'actually', 'myth', 'try', 'make', 'before', 'after', 'first', 'the', 'and', 'for', 'are', 'was', 'were',
  'did', 'how', 'why', 'who', 'can', 'you', 'out', 'off', 'has', 'had', 'get', 'got', 'any', 'all', 'one', 'two', 'not', 'but', 'too', 'let', 'lets',
  'viewers', 'viewer', 'audience', 'documentaries', 'documentary', 'then', 'than', 'keep', 'kind', 'sort', 'format', 'formats', 'hook', 'hooks',
  'ideas', 'idea', 'topics', 'topic', 'something', 'anything', 'going', 'here', 'okay', 'thanks', 'dont', "don't", 'is', 'on', 'in', 'to', 'of', 'at',
  'up', 'us', 'we', 'me', 'my', 'it', 'do', 'if', 'so', 'or', 'an', 'as', 'be', 'by', 'go', 'no', 'small', 'film', 'filming', 'shoot', 'record', 'web', 'online', 'tik', 'tok',
};

/// Words that ask how something did. In a question they are not its subject.
const _asking = {
  'successful', 'success', 'viewed', 'watched', 'liked', 'shared', 'performers', 'performer', 'engagement', 'platform', 'platforms', 'versus', 'vs',
  'against', 'better', 'worse', 'rank', 'ranking', 'rankings', 'ranked', 'list', 'hottest', 'hits', 'leading', 'overall', 'across', 'outperforming',
  'outperform', 'winner', 'winners', 'won', 'wins', 'win', 'last', 'past', 'previous', 'each', 'both', 'between', 'among', 'roundup', 'breakdown', 'rundown',
  'curious', 'need', 'know', 'wondering', 'see', 'seven', 'far', 'still', 'getting', 'views', 'likes', 'numbers', 'yesterday', 'morning', 'hours',
  'doing', 'done', 'others', 'other', 'else', 'every', 'everyone', 'side', 'hey', 'hello', 'exploding', 'dominating', 'crushing', 'popping', 'newest', 'stack', 'stacks', 'came', 'come', 'pack', 'highest', 'scoring', 'score', 'traction', 'racking',
  'gaining', 'strongest', 'side-by-side', 'ahead', 'behind', 'platform-wise', 'three', 'five', 'ten', 'total', 'combined',
};

/// Asking words worth knowing when mistyped.
const _mistyped = {'vids', 'popular', 'trending', 'successful', 'currently', 'performing', 'instagram', 'linkedin', 'compare', 'creators', 'recently', 'platforms', 'successfull'};

/// The subject of a public search: the creator's topic words and nothing else.
/// Anything told in confidence is left out. In a [question] the words that ask
/// how something did are left out too, unless nothing else is left.
String publicTopic(String text, {bool question = false}) {
  final out = <String>[];
  for (final sentence in unquoted(normalizeCreatorText(text)).split(RegExp(r'(?<=[.!?])\s+|\n+'))) {
    if (marksPrivate(sentence)) {
      // The confidence usually refers to the sentence before it.
      out.clear();
      continue;
    }
    if (RegExp(r'\S+@\S+\.\w+|https?://').hasMatch(sentence)) continue;
    for (final m in RegExp(r"[\p{L}][\p{L}\p{N}'-]+", unicode: true).allMatches(sentence)) {
      final w = m[0]!.replaceFirst(RegExp(r"'s$"), '');
      if (_filler.contains(w.toLowerCase()) || out.any((x) => x.toLowerCase() == w.toLowerCase())) continue;
      out.add(w);
    }
  }
  final subject = question ? [for (final w in out) if (!_asking.contains(w.toLowerCase()) && !_mistyped.any((x) => spelledLike(w.toLowerCase(), x))) w] : out;
  return (subject.isEmpty ? out : subject).take(7).join(' ');
}

/// "Today" can be a production deadline rather than a publication filter.
/// Explicit rankings and reporting requests keep the strict trend checks.
bool contentRecommendation(String text) {
  final q = unquoted(normalizeCreatorText(text)).toLowerCase();
  if (RegExp(r'\b(?:views|rank\w*|perform\w*|posted|published|uploaded|most watched|doing well|went viral|analytics|yesterday|last \d+)\b').hasMatch(q)) return false;
  return RegExp(r'\b(?:what|which|best|ideas?|suggest|recommend)\b').hasMatch(q) &&
      RegExp(r'\b(?:content|posts?|videos?|shorts?|reels?|ideas?|make|create|produce|film|shoot|record)\b').hasMatch(q) &&
      RegExp(r'\b(?:today|tomorrow|this week|right now|tonight)\b').hasMatch(q) &&
      RegExp(r'\b(?:(?:can|should|could) (?:i|we)|(?:i|we) (?:can|should|could)|ideas?|suggest|recommend|to (?:make|create|produce|post|film|shoot))\b').hasMatch(q);
}

/// Works out what an answer needs from its meaning, the project it belongs to
/// and what is connected. Every step is one the role may run and the creator
/// has not ruled out.
EvidencePlan planEvidence(
  String text,
  CreatorIntent intent,
  String agent, {
  bool monidReady = false,
  bool monidPaused = false,
  bool tregReady = false,
  bool tregPaused = false,
  Set<ResearchProvider> scheduledOff = const {},
  String projectTopic = '',
  List<String> projectNetworks = const [],
  List<({String network, String id})> shown = const [],
  TurnLimits? limits,
  bool followUp = false,
  DateTime? now,
  DateTime Function(DateTime)? toLocal,
}) {
  final at = now ?? DateTime.now(), local = toLocal ?? deviceLocal;
  final ideas = contentRecommendation(text);
  final asked = limits ?? TurnLimits.parse(text);
  final own = unquoted(normalizeCreatorText(text)), low = own.toLowerCase();
  bool has(String p) => RegExp(p).hasMatch(low);
  if (intent.private || asked.privateTalk) return const EvidencePlan(EvidenceNeed.supplied);
  final url = RegExp(r'''https?://[^\s"'<>)\]]+''').firstMatch(own)?[0]?.replaceFirst(RegExp(r'[.,;!?]+$'), '');

  EvidencePlan finish(EvidenceNeed need, List<EvidenceStep> steps, {String topic = '', List<String> networks = const []}) {
    final notes = <String>{};
    final blocked = <String>{};
    bool available(EvidenceStep s) {
      if (!s.tool.startsWith('ca_social_')) return true;
      final provider = _socialProvider(s.tool, s.args);
      final name = provider == ResearchProvider.tregFree ? 'Treg Free' : 'Monid';
      final network = s.network.isEmpty ? '${s.args['network']}' : s.network;
      final prefix = '${platformWords[network] ?? network}: $name is';
      if (provider == ResearchProvider.tregFree && tregPaused ||
          provider == ResearchProvider.monidFree && monidPaused) {
        notes.add('$prefix paused. Check Research sources in Settings.');
        blocked.add(network);
        return false;
      }
      if (scheduledOff.contains(provider)) {
        notes.add('$prefix not enabled for scheduled checks.');
        return false;
      }
      if (provider == ResearchProvider.tregFree && !tregReady) {
        notes.add('$prefix not connected.');
      }
      return switch (provider) {
        ResearchProvider.monidFree => monidReady,
        ResearchProvider.tregFree => tregReady,
        _ => false,
      };
    }
    final candidates = [
      for (final s in steps)
        if (canRoleUseTool(agent, s.tool) && asked.refuses(s.tool, s.args) == null && available(s)) s,
    ];
    final allowed = [
      for (final s in candidates)
        if (blocked.isEmpty || networks.length > 1 && s.network.isNotEmpty && !blocked.contains(s.network)) s,
    ];
    if (networks.contains('linkedin') && !steps.any((s) => s.tool == 'ca_social_channel_posts')) {
      notes.add('For LinkedIn posts, please share a public profile or company URL.');
    }
    final open = [for (final s in steps) if (canRoleUseTool(agent, s.tool)) s];
    return EvidencePlan(
      need,
      steps: allowed,
      sourceNotes: notes.toList(),
      blockedNetworks: blocked,
      topic: topic,
      networks: networks,
      longForm: switch (intent.format) { 'long_video' => true, 'short_video' when networks.contains('youtube') && has(r'\bshorts?\b') => false, _ => null },
      ideation: ideas && need == EvidenceNeed.trend,
      period: AskedPeriod.read(ideas && need == EvidenceNeed.trend ? 'last seven days' : low),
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
    if (RegExp(r'\b(?:posts?|updates?|posted|posting|published|uploads?)\b').hasMatch(low.replaceFirst(url.toLowerCase(), '')) &&
        has(r'\b(?:linkedin|facebook)\b')) {
      final network = has(r'\blinkedin\b') ? 'linkedin' : 'facebook';
      final args = {'network': network, 'handle': url, 'limit': 10};
      final resource = ResearchService.needFor('ca_social_channel_posts', args)?.resource;
      return finish(EvidenceNeed.trend, [
        if (resource?.url case final link?)
          EvidenceStep('ca_social_channel_posts', {...args, 'handle': link}, 'public_profile', network: network),
      ], networks: [network]);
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
    return finish(EvidenceNeed.memory, [EvidenceStep('ca_memory_search', {'query': publicTopic(own, question: true).isEmpty ? 'preferences' : publicTopic(own, question: true)}, 'saved_choices')]);
  }
  final suggesting = intent.goal == CreatorGoal.ideaOnly && has(r'\b(?:should|could) (?:i|we)\b|\btry\b');
  if (has(r'\blinkedin\b') && has(r'\b(?:posts|updates|posted|published)\b') &&
      has(r'\b(?:show|find|search|look up|check|research|latest|recent)\b') && !intent.needsFreshEvidence) {
    return finish(EvidenceNeed.trend, const [], networks: const ['linkedin']);
  }
  if (!ideas && !intent.needsFreshEvidence && !suggesting && !followUp) {
    return EvidencePlan(
      const {CreatorGoal.saveOnly, CreatorGoal.setup}.contains(intent.goal) && routeCreatorTurn(own, agent, monidReady: monidReady, tregReady: tregReady).tools.every((t) => !_outside(t)) ? EvidenceNeed.supplied : EvidenceNeed.none,
    );
  }

  final said = publicTopic(own, question: true);
  // With no subject, place or format there is nothing sensible to look up.
  if (!ideas && suggesting && !intent.needsFreshEvidence && said.isEmpty && projectTopic.isEmpty && intent.destinations.isEmpty && intent.format == null) return const EvidencePlan(EvidenceNeed.none);
  final topic = said.isNotEmpty && !has(r'\b(?:my|our) (?:niche|market|space|industry|field)\b') ? said : [said, projectTopic].where((x) => x.isNotEmpty).join(' ');
  final named = [
    ...intent.destinations,
    if (has(r'\breddit\b|\bsubreddit\b')) 'reddit',
    if (has(r'\bgoogle trends\b')) 'google-trends',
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
  final words = has(r'\b(?:complain\w*|saying|(?<!most )comments?|asking|frustrat\w*|(?<!most )reactions?|sentiment|hate|think)\b') && !has(r'\btrend');
  final social = [for (final n in networks) if (_socialNetworks.contains(n)) n];
  final onlyOther = networks.isNotEmpty && social.isEmpty;
  final label = intent.format == 'long_video' ? 'long form' : intent.format == 'carousel' ? 'carousel' : '';
  if (ideas && !words && networks.isEmpty) {
    final subject = topic.isEmpty ? '"creator economy" OR "social media trends"' : topic;
    return finish(EvidenceNeed.trend, [
      EvidenceStep('ca_web_search', {'query': '$subject when:7d', 'maxResults': 6, 'includeWiki': false}, 'recent_examples'),
      EvidenceStep('ca_web_search', {'query': '$subject audience questions this week', 'maxResults': 5, 'includeWiki': false}, 'audience_needs'),
    ], topic: topic);
  }
  final base = topic.isEmpty ? 'popular creator videos' : topic;
  final period = AskedPeriod.read(ideas ? 'last seven days' : low), back = period?.daysBack(local(at));
  // The sources only know rolling windows, so the one that covers the whole
  // period is asked for and each post's own date is checked afterwards.
  final posted = back == null ? null : back <= 1 ? 'yesterday' : back <= 7 ? 'this-week' : back <= 30 || period!.vague ? 'this-month' : null;
  if (words) {
    return finish(EvidenceNeed.comments, [
      for (final v in shown.take(2)) EvidenceStep('ca_social_comments', {'network': v.network, 'id': v.id, 'limit': 20}, 'comments_on_shown'),
      if (!onlyOther && shown.isEmpty)
        for (final n in social.isEmpty ? ['youtube'] : social) EvidenceStep('ca_social_search', {'network': n, 'query': base, 'limit': 8}, 'find_videos_first', network: n),
      EvidenceStep('ca_reddit_search', {'query': base}, 'public_discussion', network: networks.contains('reddit') ? 'reddit' : ''),
      if (networks.length > 1)
        for (final n in networks)
          if (!social.contains(n)) EvidenceStep('ca_web_search', {'query': '$base ${platformWords[n] ?? n} comments'}, 'public_web', network: n),
      EvidenceStep('ca_web_search', {'query': '$base complaints comments'}, 'public_web'),
    ], topic: topic, networks: networks);
  }
  final asking = [base, label].where((x) => x.isNotEmpty).join(' ');
  final when = period == null ? '' : period.vague ? 'this month' : period.words;
  List<EvidenceStep> cover(String n) => [
    if (_socialNetworks.contains(n))
      EvidenceStep('ca_social_search', {'network': n, 'query': asking, 'limit': 12, if (n != 'youtube') 'postedWithin': ?posted}, 'connected_source', network: n),
    if (n == 'youtube') EvidenceStep('ca_youtube_search', {'query': asking, 'maxResults': 12, 'shortsOnly': intent.format == 'short_video' && !has(r'\blong')}, 'direct_public_lookup', network: n),
    if (n == 'reddit') EvidenceStep('ca_reddit_search', {'query': base}, 'direct_public_lookup', network: n),
    if (n == 'x' && !tregReady && !tregPaused) EvidenceStep('ca_x_search', {'query': base}, 'direct_public_lookup', network: n),
    EvidenceStep('ca_web_search', {
      'query': [
        base,
        if (networks.isNotEmpty) platformWords[n] ?? n,
        if (n == 'youtube' && intent.format == 'long_video') 'long videos' else if (n == 'instagram') 'reels examples' else 'examples',
        if (when.isNotEmpty) when,
      ].join(' '),
      'maxResults': 8,
    }, 'public_web', network: n),
  ];
  if (networks.length > 1) {
    final each = [for (final n in networks) cover(n)];
    // The best source for every platform first, then the fallbacks.
    return finish(EvidenceNeed.trend, [
      for (var i = 0; i < 3; i++)
        for (final steps in each)
          if (i < steps.length) steps[i],
    ], topic: topic, networks: networks);
  }
  return finish(EvidenceNeed.trend, cover(networks.firstOrNull ?? 'youtube'), topic: topic, networks: networks);
}

/// The clock of this device, for callers with no creator time zone.
DateTime deviceLocal(DateTime at) => at.isUtc ? at.toLocal() : at;

const platformWords = {'x': 'X', 'youtube': 'YouTube', 'tiktok': 'TikTok', 'linkedin': 'LinkedIn', 'instagram': 'Instagram', 'reddit': 'Reddit', 'threads': 'Threads', 'facebook': 'Facebook'};

/// The platforms the connected source can search, as its own contract says.
final Set<String> _socialNetworks = switch (toolCatalog['ca_social_search']?.input['properties']) {
  {'network': {'enum': final List all}} => {for (final n in all) '$n'},
  _ => const {},
};

ResearchProvider? _socialProvider(String tool, Map<String, dynamic> args) {
  final need = ResearchService.needFor(tool, args);
  if (need != null) return providerFor(need.platform, need.operation);
  final platform = ResearchPlatform.tryParse('${args['network']}');
  if (platform == null) return null;
  return switch (tool) {
    'ca_social_comments' => providerFor(platform, ResearchOperation.comments),
    'ca_social_post' => providerFor(platform, ResearchOperation.item),
    _ => null,
  };
}

bool _outside(String tool) {
  final e = toolCatalog[tool]?.effect;
  return e == ToolEffect.network || e == ToolEffect.browser;
}

enum Sufficiency { enough, partial, none }

class Verdict {
  const Verdict(this.level, this.reason, {this.rows = const [], this.gaps = const [], this.leftOut = const [], this.levels = const {}});
  final Sufficiency level;

  /// `enough`, `empty`, `outage`, `rate_limited`, `stale`, `wrong_format`,
  /// `unrelated`, `duplicate`, `undated`, `length_unknown`, `not_evidence`…
  final String reason;
  final List<Map> rows;

  /// What the creator should know is missing, in plain words.
  final List<String> gaps;

  /// Results that must not be ranked, each with what is not known about it.
  final List<({Map row, String why})> leftOut;

  /// For a question about several platforms, how well each one is covered.
  final Map<String, Sufficiency> levels;
}

/// Follows one reply's lookups: judges each result, says what to try next and
/// keeps the facts for the saved diagnosis.
class EvidenceLedger {
  EvidenceLedger(this.plan, {DateTime Function()? clock, DateTime Function(DateTime)? toLocal}) : clock = clock ?? DateTime.now, toLocal = toLocal ?? deviceLocal;

  final EvidencePlan plan;
  final DateTime Function() clock;

  /// The creator's own time zone, which decides when a day or a week starts.
  final DateTime Function(DateTime) toLocal;
  final List<Map<String, dynamic>> trace = [];
  final List<Map> rows = [];

  /// Figures an answer about the creator's own results may repeat.
  final List<ClaimFact> records = [];

  /// Results seen but not confirmed. They are never part of a ranking.
  final Map<String, ({Map row, String why, String network})> leftOut = {};
  final Map<String, Sufficiency> _levels = {};
  final Map<String, Set<String>> _gaps = {};
  final _unconfirmed = <String, String>{};
  Map? _newest;

  /// Pages whose text was read for a fact-check. A search snippet is not one.
  final List<({String url, String title, String excerpt, List<String> disputes})> pagesRead = [];
  Set<String> get gaps => {
    for (final e in _gaps.entries)
      for (final g in e.value) _named(e.key, g),
    for (final n in {for (final x in leftOut.values) x.network})
      if ([for (final x in leftOut.values) if (x.network == n) x.why] case final all when rows.isNotEmpty)
        _named(n, '${all.length} result${all.length == 1 ? '' : 's'} left out because the ${{for (final w in all) ...w.split(' and ')}.join(' or ')} could not be confirmed'),
    if (plan.perNetwork && level != Sufficiency.none)
      for (final n in plan.networks)
        if (levelOf(n) == Sufficiency.none) '${platformWords[n] ?? n}: nothing I could check came back',
  };
  final _urls = <String>{};
  final _tried = <String>{};
  final _added = <EvidenceStep>[];
  final _sourceNotes = <String>{};
  late final _blockedNetworks = {...plan.blockedNetworks};
  final _limitedNetworks = <String>{};

  String get sourceNotice => {...plan.sourceNotes, ..._sourceNotes}.join(' ');

  /// The one app-run correction this reply may have.
  bool corrected = false;
  bool readOutside = false;
  bool _browsing = false;
  String _named(String network, String gap) => plan.perNetwork && network.isNotEmpty ? '${platformWords[network] ?? network}: $gap' : gap;

  Sufficiency _level = Sufficiency.none;

  /// How well the whole question is covered. With several platforms the
  /// weakest one decides, so one good result cannot stand for the rest.
  Sufficiency get level {
    if (!plan.perNetwork) return _level;
    final all = [for (final n in plan.networks) levelOf(n)];
    return all.every((l) => l == Sufficiency.enough)
        ? Sufficiency.enough
        : all.every((l) => l == Sufficiency.none)
        ? Sufficiency.none
        : Sufficiency.partial;
  }

  Sufficiency levelOf(String network) => plan.perNetwork ? _levels[network] ?? Sufficiency.none : _level;

  /// Whether a post was missing something a ranking needs.
  bool isUnconfirmed(Map row) => _unconfirmed.containsKey(rowKey(row));
  String missingFor(Map row) => _unconfirmed[rowKey(row)] ?? '';
  String lastReason = '';

  bool get unmet => plan.required && level == Sufficiency.none || plan.required && level == Sufficiency.partial && next() != null;

  static String _key(String tool, Map<String, dynamic> args) => sameCallKey(tool, args);

  EvidenceStep? next() {
    if (level == Sufficiency.enough || lastReason == 'stop') return null;
    if (plan.ideation && !plan.perNetwork &&
        (rows.isNotEmpty || trace.length >= 3)) {
      return null;
    }
    // The same source is not asked again after it failed or refused.
    final down = {for (final t in trace) if (t['outcome'] == 'outage' || t['outcome'] == 'rate_limited') '${t['capability']}'.startsWith('ca_social_') ? '${t['capability']} ${t['network']}' : '${t['capability']}'};
    final open = [
      for (final s in [..._added, ...plan.steps])
        if (!_blocked(s.network, s.tool, s.args) && !_tried.contains(_key(s.tool, s.args)) && !down.contains(s.tool) && !down.contains('${s.tool} ${s.args['network']}') && !(plan.perNetwork && levelOf(s.network) == Sufficiency.enough)) s,
    ];
    if (!plan.perNetwork) return open.firstOrNull;
    // Every platform gets a first look before any gets a second one.
    final looked = {for (final t in trace) t['network']};
    return open.where((s) => s.network.isNotEmpty && !looked.contains(s.network)).firstOrNull ??
        open.where((s) => levelOf(s.network) == Sufficiency.none).firstOrNull ??
        open.firstOrNull;
  }

  /// Judges a finished lookup and returns advice for whoever asked for it.
  Map<String, dynamic>? record(String tool, Map<String, dynamic> args, Map<String, dynamic> result) {
    final outside = _outside(tool);
    if (outside) readOutside = true;
    if (tool.startsWith('ca_browser_')) _browsing = true;
    _tried.add(_key(tool, args));
    if (!plan.required || !(outside || tool == 'ca_get_metrics')) return null;
    Verdict v;
    try {
      v = judge(tool, args, result);
    } on Object {
      // A shape no reader knows is not evidence, and never ends the reply.
      v = const Verdict(Sufficiency.none, 'malformed');
    }
    lastReason = v.reason;
    final step = [..._added, ...plan.steps].where((s) => _key(s.tool, s.args) == _key(tool, args)).firstOrNull;
    final about = _about(tool, args, step);
    if (tool.startsWith('ca_social_') || _platformTools.containsKey(tool)) {
      final name = platformWords[about] ?? about;
      if (v.reason == 'access_denied') {
        _blockedNetworks.add(about);
        final reason = switch (result['status'] ?? result['outcome']) {
          'cancelled' => 'The lookup was stopped.',
          'disconnected' || 'invalidKey' => 'Check the connection in Settings.',
          'paymentRequired' || 'blockedPrice' => 'This lookup was not confirmed free.',
          'blockedPolicy' when RegExp('quota|budget').hasMatch('${result['reason']}') =>
            'The provider quota or call budget is exhausted.',
          'blockedPolicy' when result['reason'] == 'Invalid value for query.' =>
            'Use a short public topic without project names or private details.',
          _ when result['charged'] == true => 'The provider reported a charge and has been paused.',
          _ when result['error'] == 'The source has opted out of this.' => 'The source has opted out.',
          _ => 'Check the source permissions in Settings.',
        };
        _sourceNotes.add('$name: access was denied. $reason');
      } else if (v.reason == 'rate_limited') {
        _limitedNetworks.add(about);
        _sourceNotes.add('$name: the free source is limiting requests.');
      } else if (result['status'] == 'partial') {
        _sourceNotes.add('$name: the source returned only part of the results.');
      } else if (v.reason == 'outage' || v.reason == 'malformed') {
        _sourceNotes.add('$name: the public source did not return a usable answer.');
      }
    }
    if (tool == 'ca_web_search' && plan.networks.contains(about)) {
      _sourceNotes.add('${platformWords[about] ?? about}: I searched the public web as an alternative.');
    }
    if (plan.perNetwork) {
      for (final n in plan.networks) {
        final got = v.levels[n] ?? Sufficiency.none;
        if (got.index < levelOf(n).index) _levels[n] = got;
      }
    }
    if (!plan.perNetwork && v.level.index < _level.index) _level = v.level;
    if (v.level == Sufficiency.enough) _confirm(about);
    // Another source gave the same doubtful post with the same gaps.
    final knownDoubt = v.level == Sufficiency.partial && v.rows.isNotEmpty && v.rows.every((r) => isUnconfirmed(r) && leftOut.containsKey(rowKey(r)));
    if (knownDoubt || tool == 'ca_social_post' && const {'enough', 'stale', 'wrong_format', 'unrelated', 'broken_dates', 'undated', 'length_unknown', 'loosely_related', 'no_popularity'}.contains(v.reason) && !_pending.values.any((r) => _networkOf(r, about) == about)) {
      // The one post in doubt is settled, so the confirmed ones can stand.
      if (rows.any((r) => !isUnconfirmed(r) && _networkOf(r, about) == about)) {
        plan.perNetwork ? _levels[about] = Sufficiency.enough : _level = Sufficiency.enough;
        _confirm(about);
      }
    }
    if (v.gaps.isNotEmpty && !(v.level != Sufficiency.enough && levelOf(about) == Sufficiency.enough)) (_gaps[about] ??= {}).addAll(v.gaps);
    for (final r in v.leftOut) {
      if (!_urls.contains(rowKey(r.row))) leftOut[rowKey(r.row)] = (row: r.row, why: r.why, network: _networkOf(r.row, about));
    }
    for (final r in v.rows) {
      final net = _networkOf(r, about);
      // Loose examples add nothing once there are confirmed ones.
      if (plan.need == EvidenceNeed.trend && v.level != Sufficiency.enough && levelOf(net) == Sufficiency.enough) {
        if (isUnconfirmed(r)) leftOut[rowKey(r)] = (row: r, why: missingFor(r), network: net);
        continue;
      }
      final key = rowKey(r);
      if (_urls.add(key)) {
        rows.add(plan.perNetwork && net.isNotEmpty ? {...r, 'platform': net} : r);
        leftOut.remove(key);
      }
    }
    final then = next();
    trace.add({
      'capability': tool,
      if (about.isNotEmpty) 'network': about,
      'need': plan.need.name,
      'reason': step?.reason ?? 'chosen_by_model',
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
      if (v.leftOut.isNotEmpty) 'doNotRank': [for (final r in v.leftOut.take(8)) {'title': clip('${r.row['title'] ?? r.row['text'] ?? r.row['url'] ?? ''}', 120), 'why': 'no ${r.why}'}],
      if (then != null) 'next': {'tool': then.tool, 'args': then.args} else if (v.level != Sufficiency.enough) 'next': 'Stop looking. Answer from what was found and say what could not be checked.',
    };
  }

  /// How many days of saved results the question is about, if it says.
  int? get _askedDays {
    final period = plan.period;
    if (period == null || period.vague) return null;
    final days = period.daysBack(toLocal(clock()));
    return days < 7 ? 7 : days;
  }

  Verdict judge(String tool, Map<String, dynamic> args, Map<String, dynamic> result) {
    final outcome = '${result['outcome'] ?? result['status'] ?? ''}'.toLowerCase(), error = '${result['error'] ?? result['reason'] ?? ''}'.toLowerCase();
    if (const {'denied', 'disconnected', 'invalidkey', 'paymentrequired', 'blockedprice', 'blockedpolicy', 'cancelled'}.contains(outcome)) {
      return const Verdict(Sufficiency.none, 'access_denied');
    }
    if (result['needsUser'] == true || RegExp(r'captcha|challenge|log ?in|sign ?in|forbidden|access denied').hasMatch(error)) {
      return const Verdict(Sufficiency.none, 'access_denied', gaps: ['a page that needs you to sign in']);
    }
    if (outcome == 'ratelimited' || error.contains('429') || error.contains('rate limit')) return const Verdict(Sufficiency.none, 'rate_limited');
    if (tool == 'ca_get_metrics' && result['ok'] != true && RegExp(r'authori[sz]ed|approved|permission|connection').hasMatch(error)) return const Verdict(Sufficiency.none, 'access_denied');
    if (result['ok'] != true) return Verdict(Sufficiency.none, outcome == 'malformed' ? 'malformed' : 'outage');
    if (tool == 'ca_get_metrics') {
      final days = args['days'];
      final read = MetricsRead.parse(result, now: clock(), days: days is num && days > 0 ? days.toInt() : 7, within: _askedDays, toLocal: toLocal);
      records.addAll(read.facts);
      return Verdict(Sufficiency.enough, read.recorded ? 'enough' : 'empty', gaps: [...read.gaps, 'audience retention and watch time']);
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
    if (tool == 'ca_social_post') return _detail(args, result);
    var found = evidenceRows(result);
    if (found.isEmpty) return const Verdict(Sufficiency.none, 'empty');
    // A general page handed back by a platform lookup says nothing about that
    // platform's posts.
    final from = _platformTools[tool] ?? (tool.startsWith('ca_social_') ? '${args['network'] ?? ''}' : '');
    if (from.isNotEmpty) {
      final asked = {from, if (args['alsoNetworks'] case final List more) ...more.map((n) => '$n')};
      found = [for (final r in found) if (rowUrl(r).isEmpty || asked.contains(networkOfUrl(rowUrl(r)))) r];
      if (found.isEmpty) return const Verdict(Sufficiency.none, 'unrelated');
    }
    var kept = [for (final r in found) if (!_urls.contains(rowKey(r))) r];
    if (kept.isEmpty) return const Verdict(Sufficiency.none, 'duplicate');
    if (tool != 'ca_social_comments') {
      kept = _onTopic(kept);
      if (kept.isEmpty) return const Verdict(Sufficiency.none, 'unrelated');
    }
    if (plan.need == EvidenceNeed.facts) {
      final source = kept.where((r) => !RegExp(r'youtube\.|youtu\.be|tiktok\.|reddit\.|instagram\.|facebook\.|(?:^|//|\.)x\.com|twitter\.|pinterest\.').hasMatch('${r['url']}')).toList();
      if (source.isEmpty) return const Verdict(Sufficiency.none, 'not_evidence', gaps: ['an original or reputable source']);
      source.sort((a, b) => _trust(b).compareTo(_trust(a)));
      _added.addAll([for (final r in source.take(2)) EvidenceStep('ca_web_fetch', {'url': '${r['url']}'}, 'read_source')]);
      return Verdict(Sufficiency.partial, 'snippets_only', rows: source.take(5).toList(), gaps: const []);
    }
    if (plan.need == EvidenceNeed.comments) {
      final about = _about(tool, args, null);
      Verdict comments(Sufficiency level, String reason, List<Map> rows, [List<String> gaps = const []]) =>
          Verdict(level, reason, rows: rows, gaps: gaps, levels: {if (about.isNotEmpty) about: level});
      if (tool == 'ca_social_comments' || tool == 'ca_reddit_search') {
        return comments(kept.length >= 3 ? Sufficiency.enough : Sufficiency.partial, kept.length >= 3 ? 'enough' : 'few', kept, [if (kept.length < 3) 'enough comments to call it a pattern']);
      }
      if (tool == 'ca_social_search') {
        final network = '${args['network'] ?? 'youtube'}';
        _added.addAll([
          if (_socialProvider('ca_social_comments', args) != null)
            for (final r in kept.where((r) => r['id'] != null).take(2)) EvidenceStep('ca_social_comments', {'network': network, 'id': '${r['id']}', 'limit': 20}, 'comments_on_found', network: network),
        ]);
        return comments(Sufficiency.partial, 'comments_not_read', kept.take(3).toList());
      }
      return comments(Sufficiency.partial, 'web_page_only', kept, const ['the comments themselves']);
    }
    if (plan.ideation && plan.networks.isEmpty) {
      // Examples inspire a recommendation. They don't establish a ranking.
      final now = clock();
      final usable = kept.where((r) {
        if (r['engine'] == 'wikipedia' || RegExp(r'\b(?:sign in|log ?in|creator dashboard|creator hub)\b', caseSensitive: false).hasMatch('${r['title']}')) return false;
        final span = rowSpan(r, now, toLocal);
        return rowUrl(r).isNotEmpty && !rowDateBroken(r, now, toLocal) &&
            (span == null || plan.period?.holds(span, toLocal(now)) != InPeriod.no);
      }).toList();
      if (usable.isEmpty) return const Verdict(Sufficiency.none, 'stale');
      final dated = usable.where((r) => plan.period?.holds(rowSpan(r, now, toLocal), toLocal(now)) == InPeriod.yes).toList();
      if (dated.isEmpty) return const Verdict(Sufficiency.none, 'unknown_date');
      for (final r in dated) {
        _unconfirmed[rowKey(r)] = 'comparative performance';
      }
      return Verdict(Sufficiency.partial, 'examples', rows: dated, gaps: const ['comparative performance']);
    }
    return _rank(kept, tool, args);
  }

  static const _platformTools = {'ca_youtube_search': 'youtube', 'ca_youtube_channel': 'youtube', 'ca_x_search': 'x', 'ca_reddit_search': 'reddit'};

  /// The platform a lookup was made for.
  String _about(String tool, Map<String, dynamic> args, EvidenceStep? step) {
    if (_platformTools[tool] case final n?) return n;
    if (tool.startsWith('ca_social_')) return '${args['network'] ?? ''}';
    if (step != null) return step.network;
    if (!plan.perNetwork) return '';
    final planned = [for (final s in [..._added, ...plan.steps]) if (_key(s.tool, s.args) == _key(tool, args)) s.network].firstOrNull;
    if (planned != null) return planned;
    final asked = namedDestinations('${args['query'] ?? ''}').where(plan.networks.contains).toList();
    return asked.length == 1 ? asked.single : networkOfUrl('${args['url'] ?? ''}');
  }

  String _networkOf(Map row, String about) => switch (networkOfUrl(rowUrl(row))) { '' => about, final n => n };

  /// The posts that are about the asked subject. When some match it fully,
  /// those that share only one of its words are set aside.
  List<Map> _onTopic(List<Map> found) {
    final terms = {
      for (final w in plan.topic.toLowerCase().split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)))
        if (w.length > 1 && !_filler.contains(w)) _root(w),
    };
    if (terms.isEmpty) return found;
    int score(Map r) {
      final text = '${r['title'] ?? ''} ${rowText(r)} ${rowMaker(r)}'.toLowerCase();
      final words = text.split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)).map(_root).toSet();
      // Languages written without spaces have no separate words to compare.
      return terms.where((t) => words.contains(t) || RegExp(r'[^\x00-\u024F]').hasMatch(t) && text.contains(t)).length;
    }

    final scored = [for (final r in found) if (score(r) case final n when n > 0) (row: r, score: n)];
    final full = terms.length == 2 ? 2 : (terms.length / 2).ceil();
    final near = [for (final s in scored) if (s.score >= full) s.row];
    if (near.isNotEmpty) return near;
    // One shared word out of many is a lead, not a match.
    if (terms.length > 2) _weak.addAll([for (final s in scored) rowKey(s.row)]);
    return [for (final s in scored) s.row];
  }

  final _weak = <String>{};

  /// Checks every post by itself. A post is ranked only when its date, length
  /// and measure are all known and fit the question.
  Verdict _rank(List<Map> found, String tool, Map<String, dynamic> args) {
    var kept = found;
    final short = plan.longForm;
    if (short != null) {
      kept = [for (final r in kept) if (rowIsShort(r) != short) r];
      if (kept.isEmpty) return const Verdict(Sufficiency.none, 'wrong_format', gaps: ['videos of the length you asked about']);
    }
    final now = clock(), here = toLocal(now), period = plan.period;
    InPeriod timing(Map r) => period == null ? InPeriod.yes : period.holds(rowSpan(r, now, toLocal), here);
    if (period != null) {
      kept = [for (final r in kept) if (!rowDateBroken(r, now, toLocal)) r];
      if (kept.isEmpty) return const Verdict(Sufficiency.none, 'broken_dates', gaps: ['usable publication dates']);
      final old = [for (final r in kept) if (timing(r) == InPeriod.no) r];
      for (final r in old) {
        final at = rowSpan(r, now, toLocal)!.$1, best = _newest == null ? null : rowSpan(_newest!, now, toLocal)?.$1;
        if (!at.isAfter(here) && (best == null || at.isAfter(best))) _newest = r;
      }
      kept = [for (final r in kept) if (!old.contains(r)) r];
      if (kept.isEmpty) return Verdict(Sufficiency.none, 'stale', gaps: [period.vague ? 'anything published recently' : 'anything published ${period.words}']);
    }
    // Views and likes are not the same measure, so one is chosen for the list.
    final kinds = [for (final r in kept) ?rowMetric(r)?.kind];
    final measure = kinds.contains('views') ? 'views' : kinds.isEmpty ? null : (kinds.toSet().toList()..sort((a, b) => kinds.where((k) => k == b).length.compareTo(kinds.where((k) => k == a).length))).first;
    List<String> missing(Map r) => [
      if (timing(r) == InPeriod.unknown) 'publication date',
      if (short != null && rowIsShort(r) == null) 'video length',
      if (_weak.contains(rowKey(r))) 'match to your topic',
      if (rowMetric(r)?.kind != measure || measure == null) 'view count',
    ];
    final sound = [for (final r in kept) if (missing(r).isEmpty) r], unsure = [for (final r in kept) if (missing(r).isNotEmpty) r];
    if (sound.isEmpty) {
      final all = {for (final r in unsure) ...missing(r)};
      for (final r in unsure) {
        _unconfirmed[rowKey(r)] = missing(r).join(' and ');
      }
      _askForDetails(unsure, tool, args);
      final noDates = all.contains('publication date'), noLength = all.contains('video length'), loose = all.contains('match to your topic');
      return _covering(
        Sufficiency.partial,
        noDates ? 'undated' : noLength ? 'length_unknown' : loose ? 'loosely_related' : 'no_popularity',
        unsure,
        tool,
        args,
        gaps: [
          if (noDates) 'publication dates',
          if (noLength) 'video length',
          if (loose) 'how closely these match your topic',
          if (measure == null) 'view counts, so this shows examples and not a ranking' else if (all.contains('view count')) 'view counts for every example',
        ],
      );
    }
    final best = sound.map((r) => rowMetric(r)!.value).reduce((a, b) => a > b ? a : b);
    // An unchecked post that would outrank the rest is worth one more look.
    final rivals = [for (final r in unsure) if (rowMetric(r) case final m? when m.kind == measure && m.value > best) r];
    final canCheck = _askForDetails(rivals, tool, args);
    return _covering(
      canCheck ? Sufficiency.partial : Sufficiency.enough,
      canCheck ? 'leader_unconfirmed' : 'enough',
      sound,
      tool,
      args,
      leftOut: [for (final r in unsure) (row: r, why: missing(r).join(' and '))],
    );
  }

  /// Credits a lookup to the platforms its posts are really on.
  Verdict _covering(Sufficiency level, String reason, List<Map> rows, String tool, Map<String, dynamic> args, {List<String> gaps = const [], List<({Map row, String why})> leftOut = const []}) {
    if (!plan.perNetwork) return Verdict(level, reason, rows: rows, gaps: gaps, leftOut: leftOut);
    final about = _about(tool, args, null), levels = <String, Sufficiency>{};
    for (final r in rows) {
      final on = networkOfUrl(rowUrl(r));
      if (on.isNotEmpty) {
        levels[on] = level;
        continue;
      }
      // An article about a platform is a lead, not that platform's figures.
      final told = namedDestinations('${r['title'] ?? ''} ${rowText(r)}');
      for (final n in {if (about.isNotEmpty) about, ...told}) {
        levels.putIfAbsent(n, () => _platformTools.containsKey(tool) || tool.startsWith('ca_social_') ? level : Sufficiency.partial);
      }
    }
    return Verdict(level, reason, rows: rows, gaps: gaps, leftOut: leftOut, levels: levels);
  }

  /// Plans one details lookup each for up to two posts whose source left
  /// something out. False when no source could supply it.
  bool _askForDetails(List<Map> posts, String tool, Map<String, dynamic> args) {
    if (posts.isEmpty || !plan.steps.any((s) => s.tool.startsWith('ca_social_'))) return false;
    if (trace.any((t) => '${t['capability']}'.startsWith('ca_social_') && const {'outage', 'rate_limited'}.contains(t['outcome']))) return false;
    final ranked = [...posts]..sort((a, b) => (rowMetric(b)?.value ?? 0).compareTo(rowMetric(a)?.value ?? 0));
    var asked = false;
    for (final r in ranked) {
      if (_details >= 2) break;
      final network = _networkOf(r, _about(tool, args, null)), key = rowId(r);
      if (key.length < 3 || _socialProvider('ca_social_post', {'network': network}) == null ||
          !plan.steps.any((s) => s.tool == 'ca_social_search' && s.network == network)) {
        continue;
      }
      _details++;
      asked = true;
      _pending[key] = r;
      _added.add(EvidenceStep('ca_social_post', {'network': network, 'id': key}, 'missing_details', network: network));
    }
    return asked;
  }

  int _details = 0;
  final _pending = <String, Map>{};

  /// Fills in what a search left out and checks that post again.
  Verdict _detail(Map<String, dynamic> args, Map<String, dynamic> result) {
    final key = '${args['id']}', first = _pending.remove(key);
    final more = detailRow(result['data'] ?? result, key);
    if (more == null) return const Verdict(Sufficiency.none, 'empty');
    final whole = {
      ...?first,
      for (final e in more.entries)
        if (e.value != null) e.key: e.value,
    };
    final near = _onTopic([whole]);
    if (near.isEmpty) return const Verdict(Sufficiency.none, 'unrelated');
    _urls.remove(rowKey(whole));
    rows.removeWhere((r) => rowKey(r) == rowKey(whole));
    _unconfirmed.remove(rowKey(whole));
    leftOut.remove(rowKey(whole));
    return _rank(near, 'ca_social_post', args);
  }

  /// Confirmed posts replace the loose examples found before them.
  void _confirm(String about) {
    _gaps[about]?.clear();
    if (plan.need != EvidenceNeed.trend) return;
    rows.removeWhere((r) {
      if (!_unconfirmed.containsKey(rowKey(r)) || plan.perNetwork && _networkOf(r, about) != about) return false;
      leftOut[rowKey(r)] = (row: r, why: _unconfirmed[rowKey(r)]!, network: about);
      return true;
    });
  }

  static String _root(String w) => w.replaceFirst(RegExp(r'(?:ing|ers?|ed|es|s)$'), '');
  static int _trust(Map r) {
    final u = '${r['url']}'.toLowerCase();
    return RegExp(r'\.edu|\.gov|\.ac\.|museum|britannica|jstor|loeb|perseus|archive\.org|nature\.com|cambridge|oxford').hasMatch(u) ? 2 : u.contains('wikipedia') ? 1 : 0;
  }

  bool _blocked(String network, String tool, Map<String, dynamic> args) {
    bool matches(Set<String> networks) => networks.isNotEmpty &&
        (!plan.perNetwork || network.isEmpty || networks.contains(network) ||
            tool.startsWith('ca_browser_') ||
            args['alsoNetworks'] is List && (args['alsoNetworks'] as List).any(networks.contains));
    if (matches(_blockedNetworks)) return true;
    // A direct Shorts lookup never calls Monid. Other search aliases can
    // dispatch the exact same rate-limited endpoint through the bridge.
    final directShorts = _limitedNetworks.contains('youtube') && tool == 'ca_youtube_search' && args['shortsOnly'] == true;
    return matches(_limitedNetworks) && !directShorts;
  }

  /// Tools this message gives no reason to run.
  String? refuses(String tool, Map<String, dynamic> args) {
    final e = toolCatalog[tool]?.effect;
    final lookup = e == ToolEffect.network || e == ToolEffect.browser, desktop = e == ToolEffect.desktop;
    if (lookup && _blocked(_about(tool, args, null), tool, args)) {
      return 'Access was denied or limited. Do not try another route around that restriction.';
    }
    if (tool == 'ca_social_channel_posts' && const {'linkedin', 'facebook'}.contains(args['network'])) {
      final url = ResearchService.needFor(tool, args)?.resource?.url;
      if (url == null || !plan.steps.any((s) => s.tool == tool && s.args['handle'] == url)) {
        return 'Ask for a public profile or company URL. Do not guess one.';
      }
      return null;
    }
    return switch (plan.need) {
      EvidenceNeed.supplied || EvidenceNeed.memory when lookup && tool != 'ca_sign_in_request' => 'This can be answered from what the creator gave or already saved, so $tool was not run.',
      EvidenceNeed.item when lookup || desktop || tool == 'ca_create_project' => 'This is a change to a saved item, so $tool was not run. Use the item and its files.',
      EvidenceNeed.localFile when lookup => 'The creator asked about their own file, so $tool was not run.',
      EvidenceNeed.link when desktop || lookup && level == Sufficiency.enough && !(tool.startsWith('ca_browser_') && _browsing) => 'That page was already read. Answer from it.',
      EvidenceNeed.trend || EvidenceNeed.comments when tool.startsWith('ca_social_') && plan.networks.isNotEmpty && !plan.networks.any(_socialNetworks.contains) =>
        'That source does not cover ${plan.networks.first}. Use public web pages and say what cannot be seen.',
      EvidenceNeed.trend || EvidenceNeed.comments when tool.startsWith('ca_social_') && plan.networks.isNotEmpty && args['network'] != null && !plan.networks.contains('${args['network']}') =>
        'The creator asked about ${[for (final n in plan.networks) platformWords[n] ?? n].join(' and ')}. Look there, not on ${platformWords[args['network']] ?? args['network']}.',
      EvidenceNeed.trend || EvidenceNeed.comments || EvidenceNeed.facts || EvidenceNeed.ownResults when desktop => 'A public question does not need the computer, so $tool was not run.',
      _ => null,
    };
  }

  /// A page or article whose text may be quoted, rather than a list of posts.
  bool pageRead(String tool) => const {'ca_web_fetch', 'ca_browser_open', 'ca_browser_snapshot', 'ca_browser_act', 'ca_youtube_transcript'}.contains(tool);

  /// The confirmed posts first, strongest first, with every platform shown.
  List<Map> best(int most) {
    final groups = <String, List<Map>>{};
    for (final r in rows) {
      (groups[plan.perNetwork ? '${r['platform'] ?? networkOfUrl(rowUrl(r))}' : ''] ??= []).add(r);
    }
    if (plan.need == EvidenceNeed.trend) {
      for (final g in groups.values) {
        g.sort((a, b) {
          final doubt = (isUnconfirmed(a) ? 1 : 0) - (isUnconfirmed(b) ? 1 : 0);
          return doubt != 0 ? doubt : (rowMetric(b)?.value ?? -1).compareTo(rowMetric(a)?.value ?? -1);
        });
      }
    }
    final out = <Map>[];
    for (var i = 0; out.length < most && groups.values.any((g) => i < g.length); i++) {
      out.addAll([for (final g in groups.values) if (i < g.length) g[i]]);
    }
    return out.take(most).toList();
  }

  /// One line for the creator, only from lookups that really returned.
  String get activity {
    if (rows.isEmpty) return '';
    final makers = {for (final r in rows) if (rowMaker(r).isNotEmpty) rowMaker(r)};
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

  String get _nearest {
    final r = _newest;
    if (r == null) return '';
    final at = rowSpan(r, clock(), toLocal)?.$1;
    return ' (the newest I found, “${clip('${r['title'] ?? r['text'] ?? ''}', 70)}”, is from about ${at == null ? 'earlier' : day(at)})';
  }

  /// What could not be checked, in the creator's words.
  String limitation({bool general = true}) {
    if (!plan.required) return '';
    final note = sourceNotice;
    final limit = _limitation(general);
    return [limit, note].where((s) => s.isNotEmpty).join(' ');
  }

  String _limitation(bool general) {
    if (level == Sufficiency.none) {
      final why = plan.blockedBy.isNotEmpty
          ? plan.blockedBy
          : switch (_whyNot) {
              'outage' || 'malformed' => 'the public sources did not respond',
              'rate_limited' => 'the public source is limiting requests right now',
              'access_denied' => plan.need == EvidenceNeed.ownResults ? 'this project has no current permission to read your results' : _blockedNetworks.isNotEmpty ? 'the source did not permit this read' : 'the page needs you to sign in',
              'stale' => plan.period == null || plan.period!.vague ? 'nothing recent enough came back' : 'nothing published ${plan.period!.words} came back$_nearest',
              'wrong_format' => 'nothing of the length you asked about came back',
              'unrelated' || 'empty' || 'duplicate' => 'the search returned nothing relevant',
              'broken_dates' => 'the results came back with impossible dates',
              'not_evidence' => 'I found no original or reputable source',
              _ => 'no source for this is available here',
            };
      final names = [for (final n in plan.networks) platformWords[n] ?? n];
      final what = plan.perNetwork ? '${names.take(names.length - 1).join(', ')} or ${names.last}' : 'this';
      final head = 'I could not check $what, because $why.';
      return general ? '$head Treat what follows as general advice, not as what is true or working right now.' : head;
    }
    if (gaps.isEmpty) return '';
    return 'Not confirmed: ${gaps.join('; ')}.';
  }
}

/// A filtered answer must not leave empty headings or half a comparison.
bool damagedResearchReply(String text) =>
    RegExp(r'^(?:#{1,6}\s*\d+[.)]?\s*$|[ \t]*[-*]\s+.*\bvs\.\s*$)', multiLine: true).hasMatch(text) ||
    text.split('\n').any((line) => '**'.allMatches(line).length.isOdd);
