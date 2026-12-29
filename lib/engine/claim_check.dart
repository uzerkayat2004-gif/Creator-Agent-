import 'claim_figures.dart';
import 'evidence_rows.dart';
import 'read_intent.dart';

/// What a reply about public results may say.
class ClaimRules {
  const ClaimRules({
    required this.checked,
    this.platforms = const [],
    this.confirmed = const {},
    this.partly = const {},
    this.facts = const [],
    this.saved = const [],
    this.known = '',
    this.names = const [],
    this.unconfirmedNames = const [],
    this.privateFigure,
    this.ownResults = false,
    this.comments = false,
  });

  /// The message needed evidence. When false only a specific, unbacked public
  /// figure or winner is held back, so ordinary talk is left alone.
  final bool checked;

  /// The platforms asked about, and how well each was covered.
  final List<String> platforms;
  final Set<String> confirmed, partly;

  /// What this reply's lookups returned, one entry per post or record.
  final List<ClaimFact> facts;

  /// Numbers from the creator's own saved results.
  final List<num> saved;

  /// What the creator said or saved. They may be told it back.
  final String known;

  /// Titles and makers of the posts found, and of those left unconfirmed.
  final List<String> names, unconfirmedNames;

  /// Figures nobody but the platform could know, so none here can be backed.
  final RegExp? privateFigure;
  final bool ownResults, comments;

  bool get nothingFound => checked && confirmed.isEmpty && partly.isEmpty;
}

class CheckedReply {
  const CheckedReply(this.body, this.withheld, {this.crossPlatformWinner = false});
  final String body;
  final List<String> withheld;
  final bool crossPlatformWinner;
}

const _platform = r'''(?:instagram|insta|reels?|tik ?toks?|you ?tube|shorts|linked ?in|twitter|x|reddit|threads|facebook)''';
const _content = r'''(?:'s)?(?: (?:reels?|shorts|posts?|videos?|content|clips?|carousels?))?''';
const _unit = unitWords;
final _winner = RegExp(
  '\\b$_platform$_content (?:(?:clearly|easily|still|definitely|have|has|had|is|are|was|were|also|overall|by far|currently|really|just|both|all|always|came|come|did|do|does|the|a|clear|big|biggest|obvious|overall) ){0,4}'
  '(?:won|wins?|winning|winners?|beats?|beating|outperform\\w*|dominat\\w+|leads?|led|leading|ahead|out on top|on top|crush\\w*|first|best|strongest|number one|top (?:platform|performer|spot))\\b'
  '|\\b(?:winner|first place|top spot|(?:best|top|strongest|leading|number one) (?:platform|format|network|channel))\\b[^.!?\\n]{0,40}\\b$_platform\\b'
  '|\\b(?:more|better|higher|bigger|stronger|faster) [^.!?\\n]{0,40}\\bthan (?:on )?$_platform\\b'
  '|\\b$_platform$_content (?:then|followed by|>|over|ahead of) $_platform\\b'
  '|\\b$_platform$_content (?:\\w+ ){0,2}(?:finish\\w*|came|c[ao]me[sn]?|end\\w*|sits?|is|was|were) (?:\\w+ ){0,2}(?:ahead|first|on top|out on top|top)\\b'
  '|\\b$_platform$_content (?:\\w+ ){0,2}(?:took|takes|taking|claim\\w*|grab\\w*|earn\\w*|gets?|got|deserves?|has|holds?) (?:the |home )*(?:gold|crown|trophy|title|top|first|win|victory|lead|podium|medal)\\b'
  '|\\b$_platform$_content (?:\\w+ ){0,2}(?:takes|took|gets?|got|wins|claims?|is|was|were|has|had) (?:\\w+ ){0,3}(?:prize|victor|honou?rs)\\b'
  '|\\b(?:crown|gold|gold medal|trophy|victory|win|podium|title|prize|victor)\\b[^.!?\\n]{0,30}\\b(?:to|by|for|is|was|belongs?)\\b[^.!?\\n]{0,12}\\b$_platform\\b',
  caseSensitive: false,
);
final _rank = RegExp(
  r"\b(?:won|wins|winning|winners?|beat|beats|beating|outperform\w*|dominat\w+|number one|no\. ?1|most[- ](?:successful|popular|viewed|watched|liked|shared|viral|engaging)|best[- ]performing|top[- ]performing|highest|biggest|hottest|top (?:video|post|reel|short|clip|creator|spot|\d+)s?|came (?:first|second|out on top)|(?<!in the )first place(?! to)|1st place|runner-?up|leads|leading|crushing|the crown|took gold|gold medal|podium|topped the \w+|took the (?:lead|title|top)|(?:chart|list|table|ranking)s? (?:was|were|is|are) (?:topped|led))\b|#1\b",
  caseSensitive: false,
);
final _now = RegExp(
  r"\b(?:this (?:week|month|year)|last (?:week|month)|today|yesterday|right now|currently|at the moment|these days|nowadays|lately|recently|trending|going viral|went viral|blowing up|taking off|took off|exploding|surging|on the rise|huge|doing (?:well|great|best)|performing (?:well|best)|growing fast\w*|popular)\b",
  caseSensitive: false,
);
final _public = RegExp('\\b(?:$_platform|videos?|posts?|clips?|creators?|carousels?|content|channels?|trends?|format)\\b', caseSensitive: false);
final _open = RegExp(
  r"\b(?:i|we) (?:\w+ ){0,2}?(?:can't|cannot|can not|couldn't|could not|don't|do not|didn't|did not|haven't|won't|wouldn't|am unable|are unable)\b"
  r"|\b(?:no|not enough|without|missing|lacks?) (?:\w+ ){0,3}(?:data|source|sources|evidence|figures|numbers|information|results?)\b"
  r"|\bnot (?:been )?(?:verified|confirmed|checked|available|comparable|possible)\b|\b(?:unverified|unconfirmed|unknown|unclear)\b|\bno (?:single |overall |clear )*winner\b|\bcannot be (?:compared|confirmed|ranked)\b|\bif you (?:want|like)\b|\bwant me to\b|\bi can (?:check|look)\b",
  caseSensitive: false,
);
final _advice = RegExp(r'\b(?:aim|aiming|target|goal|try|imagine|suppose|if|say you|let us say|if you|once you|when you|e\.g\.|for example|for instance|would|could|might|hypothetical\w*)\b', caseSensitive: false);
final _named = RegExp(r'''["\u201c][^"\u201d\n]{4,}["\u201d]|\*\*[^*\n]{4,}\*\*|\]\(https?://|https?://\S+''');
final _feeling = RegExp(r'\b(?:people|viewers?|users?|fans|commenters|audiences?|they|everyone|many|most|some)\b[^.!?\n]{0,30}\b(?:say|says|saying|complain\w*|hate|love|want|ask\w*|frustrat\w*|annoyed|praise\w*)\b', caseSensitive: false);

final _compared = RegExp(
  r'\b(?:finish(?:ed|es)? (?:first|second|third|last|top|ahead)|(?:miles|way|far|well|streets|just) (?:ahead|behind)|ahead of|in the lead|on top|out in front|better than|more popular|less popular|bigger than|stronger than|behind|unbeatable|everywhere|the one to watch)\b',
  caseSensitive: false,
);

/// A prize or a rank given to somebody, whoever that is.
final _prize = RegExp(r'\b(?:the crown|took gold|gold medal|podium|(?<!in the )first place(?! to)|1st place|topped the \w+|top spot)\b', caseSensitive: false);

/// Says one post did best by a measure that can be checked.
final _top = RegExp(
  r'\bmost[- ](?:viewed|watched|liked|commented|shared|popular|successful|viral)\b|\b(?:won|wins|winner|number one|came first|took (?:the )?(?:gold|crown|lead|first|top)|top spot|(?<!in the )first place|1st place)\b|\b(?:leads|led|leading)\b(?! with| to| into| off)|#1\b|\b(?:highest|biggest|largest|higher|bigger|larger) (?:view|like|comment|share|play|score|number|count|total)|\bthe crown\b',
  caseSensitive: false,
);
final _over = RegExp(r'\b(?:beat|beats|beating|outperform\w*|more \w+ than|ahead of|higher than|bigger than|better than|more than|topped|tops|exceed\w*|surpass\w*|over)\b', caseSensitive: false);
final _under = RegExp(r'\b(?:behind|fewer \w+ than|less \w+ than|less than|fewer than|lower than|trail\w*|lost to|beaten by)\b', caseSensitive: false);
final _hedged = RegExp(r"\b(?:not|never|\w+n't|nor|second|third|lowest|least|fewest|may|might|could|would|if|whether)\b", caseSensitive: false);

/// An instruction, whose numbers are settings and not results.
final _command = RegExp(
  r"^\W*(?:start|open|keep|use|make|post|pick|choose|test|show|film|write|focus|cut|put|add|avoid|stick|begin|save|repeat|record|set|fill|lower|raise|reduce|increase|scale|crop|trim|slow|speed|mix|leave|try|aim|reply|cover|don't|never|always)\b",
  caseSensitive: false,
);
final _suggesting = RegExp(r'\b(?:try|tries|ideas?|suggest\w*|next|steps?|tips?|plan|how to|your|shoot\w*|outline|script|experiments?|takeaways?|recommend\w*|to do|test)\b', caseSensitive: false);

/// A bold line that names a part of a plan and not a result.
final _label = RegExp(
  r'^\W*\*\*(?:\w+ ){0,2}(?:opening|hook|intro|shots?|scenes?|ending|payoff|close|reveal|middle|build|steps?|ideas?|formats?|titles?|captions?|visuals?|sound|audio|music|script|structure|thumbnail|cover|length|setup|summary|takeaways?|suggestions?|tips?|notes?|plan|call to action|cta|why it works|what to try|try this)(?: \w+)?:?\*\*:?\W*$',
  caseSensitive: false,
);

/// A link to one post, which only a source can give.
final _postLink = RegExp(
  r'https?://(?:[\w-]+\.)*(?:youtube\.com/(?:watch\?|shorts/)|youtu\.be/|tiktok\.com/[^\s)]*video/|reddit\.com/r/[^\s)]*comments/|redd\.it/|instagram\.com/(?:p|reel|tv)/|(?:x|twitter)\.com/[^\s)]*status/|linkedin\.com/(?:posts|feed/update)/|threads\.(?:net|com)/[^\s)]*post/)[^\s)>\]]*',
  caseSensitive: false,
);

/// The part of a link that names the post.
String postId(String url) {
  final m = RegExp(r'(?:[?&]v=|youtu\.be/|/shorts/|/video/|/comments/|redd\.it/|/p/|/reel/|/tv/|/status/|/posts/|/update/|/post/)([\w:%-]+)').firstMatch(url);
  return m?[1] ?? url;
}

/// Words for the same thing in a comment and in a summary of it.
const _alike = [
  {'caption', 'subtitle', 'text'},
  {'audio', 'hear', 'sound', 'volume', 'loud', 'quiet', 'voice', 'microphone', 'noise', 'music', 'song', 'mute'},
  {'slow', 'fast', 'speed', 'pace', 'quick', 'rush'},
  {'long', 'short', 'length', 'longer', 'shorter', 'brief', 'full'},
  {'price', 'cost', 'expensive', 'cheap', 'afford', 'money', 'budget', 'free'},
  {'tutorial', 'explain', 'explanation', 'teach', 'step', 'guide', 'instruction', 'learn', 'process', 'show', 'demonstrate', 'demo'},
  {'where', 'link', 'buy', 'source', 'shop', 'purchase'},
  {'tool', 'equipment', 'gear', 'material', 'product', 'brand'},
  {'easy', 'hard', 'difficult', 'beginner', 'simple', 'confuse', 'confusing', 'unclear', 'clear', 'clearer', 'understand', 'lost', 'follow'},
  {'camera', 'angle', 'shot', 'close', 'closeup', 'view', 'zoom', 'shaky', 'lighting', 'dark', 'bright', 'blurry', 'see'},
  {'ads', 'sponsor', 'advert', 'promotion', 'promo'},
  {'love', 'amazing', 'great', 'beautiful', 'awesome', 'nice', 'enjoy', 'praise', 'best', 'relaxing', 'satisfying'},
  {'boring', 'hate', 'bad', 'annoying', 'worst', 'terrible'},
];

/// Advice that does not say how anything is doing.
final _general = RegExp(
  r"^\W*(?:(?:start|open|keep|use|make|post|pick|choose|test|show|film|write|focus|lead|cut|put|add|avoid|stick|ask|think|consider|share|plan|look|check|begin|save|repeat|record|do|don't|never|always)\b|(?:i|i'd|i'll|we|you|your|let's|it's|to|a good|one way|as a|in general|generally|usually)\b)",
  caseSensitive: false,
);

/// Quoted, bold or linked titles, and runs of capitalized words.
final _names = RegExp(r'''["\u201c][^"\u201d\n]{4,}["\u201d]|\*\*[^*\n]{4,}\*\*|\[[^\]\n]{4,}\]\(|(?:(?<=\s|^|\()[\p{Lu}][\p{L}\p{N}'&-]+(?:\s+(?=[\p{Lu}])|\b)){2,}''', unicode: true);

Set<String> _words(String s) => {
  for (final m in RegExp(r'[\p{L}\p{N}]+', unicode: true).allMatches(s.toLowerCase()))
    if (m[0]!.length > 2) m[0]!,
}.difference(const {'the', 'and', 'for', 'with', 'you', 'instagram', 'youtube', 'tiktok', 'linkedin', 'reddit', 'facebook', 'threads', 'twitter', 'reels', 'shorts', 'posts', 'videos'});

/// The gist of what viewers are said to want, without the words around it.
Set<String> _wish(String s) {
  final m = RegExp(r'\b(?:say|says|said|saying|complain\w*|hate\w*|love[sd]?|want\w*|ask\w*|request\w*|demand\w*|frustrat\w*|annoyed|prais\w*)\b(.*)$', caseSensitive: false).firstMatch(s);
  if (m == null) return const {};
  return {
    for (final w in _words(m[1]!))
      if (w.length > 3 && !const {'that', 'this', 'more', 'less', 'about', 'them', 'they', 'their', 'your', 'have', 'been', 'would', 'could', 'like', 'video', 'videos', 'just', 'very', 'really', 'much', 'many', 'with', 'from', 'some', 'when', 'what', 'which', 'were', 'being', 'part', 'parts', 'thing', 'things', 'better', 'most', 'also', 'into', 'same', 'other', 'another', 'different', 'over', 'please', 'comments', 'detail', 'details'}.contains(w)) w,
  };
}

bool _related(String a, String b) {
  String stem(String w) => w.length > 5 ? w.substring(0, 5) : w;
  if (a == b || a.length > 3 && b.length > 3 && (a.startsWith(stem(b)) && b.length > 4 || b.startsWith(stem(a)) && a.length > 4 || a.startsWith(b) || b.startsWith(a))) return true;
  bool within(Set<String> g, String w) => g.any((x) => w == x || w.startsWith(x) && w.length - x.length < 4);
  return _alike.any((g) => within(g, a) && within(g, b));
}

Set<String> _platformsIn(String s) => {
  ...namedDestinations(s),
  if (RegExp(r'\breddit\b', caseSensitive: false).hasMatch(s)) 'reddit',
};

/// Takes out what the lookups do not back. Whole sentences or list lines go,
/// never parts of one, and everything else is kept as written.
CheckedReply checkClaims(String reply, ClaimRules rules) {
  final withheld = <String>[];
  var winner = false;
  final evidence = _words([...rules.names, rules.known].join(' '));

  /// A title or name the lookups never returned.
  bool stranger(String s) {
    final names = [for (final m in _names.allMatches(s)) m[0]!];
    return names.isNotEmpty && names.every((n) => _words(n).intersection(evidence).isEmpty);
  }

  final told = [for (final l in rules.known.split(RegExp(r'\n|(?<=[.!?])\s+'))) ...performanceFigures(l)], anyTold = numbersIn(rules.known);
  final links = {for (final f in rules.facts) if (f.url.isNotEmpty) postId(f.url), for (final m in _postLink.allMatches(rules.known)) postId(m[0]!)};
  final wishes = rules.comments ? _words(rules.names.join(' ')) : const <String>{};

  /// Quoted or linked titles that share less than half their words with
  /// anything found.
  bool inventedTitle(String s) => [for (final m in RegExp(r'''["\u201c]([^"\u201d\n]{4,})["\u201d]|\[([^\]\n]{4,})\]\(''').allMatches(s)) _words(m[1] ?? m[2]!)].any((t) => t.length > 1 && t.intersection(evidence).length * 2 < t.length);

  final said = rules.comments ? [for (final f in rules.facts) if ((f.names.firstOrNull ?? '').isEmpty) f.text] : const <String>[];
  String flat(String s) => [for (final m in RegExp(r'[\p{L}\p{N}]+', unicode: true).allMatches(s.toLowerCase())) m[0]!].join(' ');
  final flatSaid = [for (final s in said) flat(s)], flatKnown = '${flat(rules.names.join(' '))} ${flat(rules.known)}';

  /// A quotation nobody wrote.
  bool misquoted(String s) {
    for (final m in RegExp(r'["\u201c]([^"\u201d\n]{6,})["\u201d]').allMatches(s)) {
      for (final part in m[1]!.split(RegExp(r'\u2026|\.\.\.|\[[^\]]*\]'))) {
        final words = flat(part);
        if (words.split(' ').length > 2 && !flatKnown.contains(words) && !flatSaid.any((x) => x.contains(words))) return true;
      }
    }
    return false;
  }

  /// "Three of four comments ask for a map" when fewer do.
  bool overcounted(String s) {
    if (said.isEmpty) return false;
    final part = RegExp('\\b(\\d+|${smallNumbers.keys.join('|')}) (?:(?:out )?of (?:the |these |those )?(\\d+|${smallNumbers.keys.join('|')}) )?(?:\\w+ )?(?:comments?|commenters?|viewers?|people|users?)\\b', caseSensitive: false).firstMatch(s);
    final all = RegExp(r'\b(?:every|each|all|everyone|everybody|nobody|unanimous\w*)\b', caseSensitive: false).hasMatch(s), most = RegExp(r'\b(?:most|majority)\b', caseSensitive: false).hasMatch(s);
    if (part == null && !all && !most) return false;
    num? read(String? x) => x == null ? null : num.tryParse(x) ?? smallNumbers[x.toLowerCase()];
    final some = read(part?[1]), total = read(part?[2]);
    if (total != null && total != said.length) return true;
    final wish = _wish(s);
    if (wish.isEmpty) return some != null && some > said.length;
    final agree = [for (final c in said) if (_words(c).any((x) => wish.any((w) => _related(w, x)))) c].length;
    if (all && total == null) return agree < said.length;
    if (most) return agree * 2 <= said.length;
    return some != null && some > agree;
  }

  bool backed(Figure f, String text, List<ClaimFact> facts) {
    if (told.any((k) => k.value == f.value && sameMeasure(k.kind, f.kind) && k.derived == f.derived)) return true;
    if (rules.saved.contains(f.value) && !f.derived) return true;
    if (!rules.checked && anyTold.contains(f.value)) return true;
    // "I read 12 comments" counts what was looked at.
    final untitled = rules.facts.where((x) => (x.names.firstOrNull ?? '').isEmpty).length;
    if (rules.comments && f.kind == 'comments' && f.value > 0 && {rules.facts.length, untitled, rules.facts.length - untitled}.contains(f.value) && RegExp(r'\b(?:i|we|these|this|the|sample|based on|from|across|of)\b', caseSensitive: false).hasMatch(text) && namedFacts(text, facts).isEmpty) return true;
    return figureBacked(f, text, facts);
  }

  /// A top place or a comparison that the figures themselves contradict.
  bool wrongOrder(String said, List<ClaimFact> facts) {
    if (_hedged.hasMatch(said)) return false;
    var named = namedFacts(said, facts);
    if (named.isEmpty) named = namedFacts(said, facts, loosely: true);
    if (named.isEmpty) return false;
    final first = named.first, liked = RegExp(r'\b(?:lik|comment|shar|sav|scor|upvot)', caseSensitive: false).firstMatch(said)?[0];
    final kind = liked == null ? 'views' : measureOf(liked.length < 4 ? '${liked}e' : liked);
    num? of(ClaimFact f) => f.measures[kind.isEmpty ? 'views' : kind]?.firstOrNull ?? (liked == null ? f.measures.values.firstOrNull?.firstOrNull : null);
    final mine = of(first.fact);
    if (mine == null) return false;
    if (named.length > 1) {
      final next = named.firstWhere((n) => n.fact != first.fact), other = of(next.fact);
      if (other == null || next.at <= first.at || next.fact.group != first.fact.group) return false;
      final between = said.substring(first.at, next.at);
      if (_under.hasMatch(between)) return mine > other;
      return _over.hasMatch(between) && mine < other;
    }
    if (!_top.hasMatch(said)) return false;
    return facts.any((f) => f.confirmed && f.group == first.fact.group && (of(f) ?? 0) > mine);
  }

  bool unsupported(String s, {List<Figure>? cells, List<ClaimFact>? about, bool item = false}) {
    final said = s.trim();
    if (said.isEmpty) return false;
    final on = _platformsIn(said);
    final there = about ?? (on.length == 1 && rules.platforms.length > 1 ? [for (final f in rules.facts) if (f.group == on.single) f] : rules.facts);
    final named = rules.checked && namedFacts(said, there).isNotEmpty;
    // Example wording in quotation marks reports nothing.
    final spoken = rules.checked ? said : said.replaceAllMapped(RegExp(r'''["\u201c](?:i|we) [^"\u201d\n]*["\u201d]''', caseSensitive: false), (m) => ' ' * m[0]!.length);
    final figures = cells ?? performanceFigures(spoken, bare: named);
    final advice = _advice.hasMatch(said);
    if (rules.privateFigure?.hasMatch(said) ?? false) return true;
    // A percentage is a result only next to something that has results.
    final results = named || RegExp('\\b(?:$_unit|viewers?|audience|growth|grew|engagement)\\b', caseSensitive: false).hasMatch(said) || _public.hasMatch(said) && (_now.hasMatch(said) || _rank.hasMatch(said));
    final claimed = [for (final f in figures) if (results || !f.derived) f];
    if (!rules.checked) {
      if (advice || said.endsWith('?') ||
          RegExp(r'^(?:as |in )?(?:an? )?(?:fictional|imaginary|made[- ]up|hypothetical|invented)(?: example| scenario| script| story)?[: ,—-]', caseSensitive: false).hasMatch(said)) {
        return false;
      }
      if (claimed.any((f) => !backed(f, said, there))) return true;
      if (on.isNotEmpty && !_open.hasMatch(said) && !_hedged.hasMatch(said) &&
          RegExp(r'\b(?:is|are|was|were|ranked|ranks?|became|remains?)\b.{0,28}(?:\b(?:number one|most[- ](?:popular|viewed|watched|liked|shared)|top[- ]performing|best[- ]performing|trending)\b|#1\b)', caseSensitive: false).hasMatch(said)) {
        return true;
      }
      return _rank.hasMatch(said) && _now.hasMatch(said) && _public.hasMatch(said) && !_open.hasMatch(said) && !RegExp(r'\b(?:you|your|we|our)\b', caseSensitive: false).hasMatch(said);
    }
    final plainAdvice = (advice || _command.hasMatch(said)) && !named && !_now.hasMatch(said) && !_rank.hasMatch(said);
    if (!plainAdvice && claimed.any((f) => !backed(f, said, there))) return true;
    if (_postLink.allMatches(said).any((m) => !links.contains(postId(m[0]!)))) return true;
    if (rules.comments && !advice && !_command.hasMatch(said) && (misquoted(said) || overcounted(said))) return true;
    if (rules.comments && rules.names.isNotEmpty && _feeling.hasMatch(said) && !advice) {
      final wish = _wish(said);
      if (wish.isNotEmpty && !wish.any((w) => wishes.any((x) => _related(w, x)))) return true;
    }
    if (said.endsWith('?') || _open.hasMatch(said)) return false;
    if (rules.ownResults) return rules.facts.every((f) => f.measures.isEmpty) && RegExp(r'\b(?:great|well|badly|poorly|up|down|grew|growing|fell|dropped|strong|weak|best|worst)\b', caseSensitive: false).hasMatch(said) && !advice;
    if (rules.platforms.length > 1 && _winner.hasMatch(said)) {
      winner = true;
      return true;
    }
    final low = said.toLowerCase();
    if (rules.unconfirmedNames.any((n) => low.contains(n.toLowerCase())) && (_rank.hasMatch(said) || _now.hasMatch(said))) return true;
    if (rules.platforms.length > 1 && claimed.length > 1 && RegExp(r'\b(?:beats?|beating|tops?|exceeds?|outperform\w*|more than|higher than|bigger than|better than|ahead of|versus|vs)\b', caseSensitive: false).hasMatch(said) &&
        !{for (final f in rules.facts) f.group}.any((g) => claimed.every((n) => figureBacked(n, said, [for (final f in rules.facts) if (f.group == g) f])))) {
      winner = true;
      return true;
    }
    if (rules.nothingFound) {
      if (_rank.hasMatch(said) || _now.hasMatch(said) && !RegExp(r'^(?:here|let)\b', caseSensitive: false).hasMatch(said)) return true;
      if (_named.hasMatch(said) && !_label.hasMatch(said) || rules.platforms.length > 1 && _winner.hasMatch(said)) return true;
      if (rules.comments && _feeling.hasMatch(said)) return true;
      return !advice && !_label.hasMatch(said) && !_general.hasMatch(said) && (item || _compared.hasMatch(said) || stranger(said));
    }
    if (wrongOrder(said, there)) return true;
    final ranked = _rank.hasMatch(said) || _compared.hasMatch(said);
    if (!rules.comments && (ranked || _top.hasMatch(said)) && inventedTitle(said)) return true;
    if (!rules.comments && _prize.hasMatch(said) && !advice && namedFacts(said, there, loosely: true).isEmpty) return true;
    if (!rules.comments && (ranked || item && !_general.hasMatch(said) || _now.hasMatch(said)) && stranger(said)) return true;
    if (on.isNotEmpty && rules.platforms.length > 1) {
      final missing = on.where((p) => rules.platforms.contains(p) && !rules.confirmed.contains(p) && !rules.partly.contains(p));
      if (missing.isNotEmpty && (ranked || _now.hasMatch(said))) return true;
      return ranked && on.any((p) => rules.platforms.contains(p) && !rules.confirmed.contains(p));
    }
    return ranked && rules.confirmed.isEmpty;
  }

  final lines = reply.split('\n'), misranked = rules.checked && !rules.comments ? _misranked(lines, rules.facts) : const <int>{};
  final out = <String>[];
  var code = false, suggesting = false;
  List<String>? columns;
  List<String> heads = const [];
  List<String> split(String line) => [for (final c in line.trim().replaceAll(RegExp(r'^\||\|$'), '').split('|')) c.trim()];
  final unitOf = RegExp('\\b$_unit\\b', caseSensitive: false);
  String? measure(String head) => RegExp(r'\b(?:rate|ratio|per)\b|%', caseSensitive: false).hasMatch(head) ? null : switch (unitOf.firstMatch(head)?[0]) { null => null, final w => measureOf(w) };

  /// Reads a row by its column titles, or by its own title when the posts are
  /// the columns.
  bool rowUnsupported(String line) {
    final titles = columns ?? const <String>[], cells = split(line), down = titles.any((c) => c.isNotEmpty) ? null : measure(cells.first);
    if (down == null) {
      final figures = [
        for (final (i, c) in cells.indexed)
          ...performanceFigures(c, column: i < titles.length && titles[i].isNotEmpty ? titles[i].replaceFirst('?', '') : null),
      ];
      return unsupported(line, cells: figures);
    }
    for (final (i, c) in cells.indexed.skip(1)) {
      final whose = i < heads.length ? [for (final n in namedFacts(heads[i], rules.facts)) n.fact] : const <ClaimFact>[];
      if (performanceFigures(c, column: down).any((f) => !backed(f, c, whose.isEmpty ? rules.facts : whose))) return true;
    }
    return false;
  }

  for (final (i, line) in lines.indexed) {
    if (misranked.contains(i)) {
      withheld.add(line.trim());
      continue;
    }
    if (line.trimLeft().startsWith('```')) {
      code = !code;
      if (!code && out.isNotEmpty && out.last.trimLeft().startsWith('```') && withheld.isNotEmpty) {
        out.removeLast();
      } else {
        out.add(line);
      }
      continue;
    }
    if (code) {
      // A block may hold a script, so only its result figures are checked.
      final bare = rules.checked && namedFacts(line, rules.facts).isNotEmpty;
      if (rules.checked && performanceFigures(line, bare: bare).isNotEmpty && unsupported(line)) {
        withheld.add(line.trim());
      } else {
        out.add(line);
      }
      continue;
    }
    final table = line.trimLeft().startsWith('|');
    if (table) {
      if (RegExp(r'^[\s|:-]+$').hasMatch(line)) {
        out.add(line);
        continue;
      }
      if (columns == null) {
        heads = split(line);
        // An empty string is a column with no measure; "?" one without a kind.
        columns = [for (final h in heads) switch (measure(h)) { null => '', '' => '?', final k => k }];
        if (performanceFigures(line).isEmpty) {
          out.add(line);
          continue;
        }
      }
      if (rowUnsupported(line)) {
        withheld.add(line.trim());
      } else {
        out.add(line);
      }
      continue;
    }
    columns = null;
    if (line.trimLeft().startsWith('#') || RegExp(r'^\s*\*\*[^*]+\*\*:?\s*$|:\s*$').hasMatch(line)) suggesting = _suggesting.hasMatch(line);
    final lead = RegExp(r'^\s*(?:[-*•](?=\s)|\d+[.)](?=\s)|#{1,6}(?=\s))?\s*').firstMatch(line)![0]!;
    final kept = <String>[], numbered = RegExp(r'^\s*\d+[.)]').hasMatch(lead);
    var cut = false;
    for (final s in line.substring(lead.length).split(RegExp(r'(?<=[.!?])\s+(?=\S)'))) {
      if (unsupported(s, item: numbered && !suggesting)) {
        withheld.add(s.trim());
        cut = true;
      } else {
        kept.add(s);
      }
    }
    final rest = kept.join(' ');
    if (!cut || rest.trim().isNotEmpty) out.add('$lead$rest');
  }
  if (withheld.isEmpty) return CheckedReply(reply, const []);
  return CheckedReply(_tidy(out), withheld, crossPlatformWinner: winner);
}

/// The lines of a numbered ranking whose order its own figures contradict,
/// with the line that calls it a ranking.
Set<int> _misranked(List<String> lines, List<ClaimFact> facts) {
  final out = <int>{}, number = RegExp(r'^\s*\d+[.)]\s');
  for (var i = 0; i < lines.length; i++) {
    if (!number.hasMatch(lines[i]) || i > 0 && number.hasMatch(lines[i - 1])) continue;
    var title = i - 1;
    while (title >= 0 && lines[title].trim().isEmpty) {
      title--;
    }
    final head = title < 0 ? '' : lines[title].toLowerCase();
    if (!RegExp(r'\b(?:rank\w*|top|most|highest|leaderboard|best|by (?:views|likes|comments|score|shares)|in order|lowest|fewest)\b').hasMatch(head)) continue;
    final up = RegExp(r'\b(?:fewest|lowest|least|smallest) (?:to|first)\b|\bascending\b').hasMatch(head);
    final word = RegExp(unitWords, caseSensitive: false).firstMatch(head)?[0];
    final kind = word == null || measureOf(word).isEmpty ? 'views' : measureOf(word);
    final values = <num>[];
    var end = i;
    for (; end < lines.length && (number.hasMatch(lines[end]) || lines[end].startsWith(RegExp(r'\s+\S')) || lines[end].trim().isEmpty); end++) {
      if (!number.hasMatch(lines[end])) continue;
      final fact = namedFacts(lines[end], facts).firstOrNull?.fact;
      final value = fact?.measures[kind]?.firstOrNull ?? (word == null ? fact?.measures.values.firstOrNull?.firstOrNull : null);
      if (value != null) values.add(value);
    }
    if ([for (var k = 1; k < values.length; k++) up ? values[k] < values[k - 1] : values[k] > values[k - 1]].contains(true)) {
      out.addAll([title, for (var k = i; k < end; k++) if (lines[k].trim().isNotEmpty) k]);
    }
  }
  return out;
}

/// Drops a heading, list opening or table header left with nothing under it.
String _tidy(List<String> lines) {
  final out = <String>[];
  bool blank(String s) => s.trim().isEmpty;
  for (var i = 0; i < lines.length; i++) {
    final l = lines[i], next = lines.skip(i + 1).where((x) => !blank(x)).firstOrNull;
    if (l.trimLeft().startsWith('#') && (next == null || next.trimLeft().startsWith('#'))) continue;
    if (l.trimRight().endsWith(':') && (next == null || !RegExp(r'^\s*(?:[-*•]|\d+[.)]|\|)').hasMatch(next))) continue;
    if (l.trimLeft().startsWith('|')) {
      final block = lines.skip(i).takeWhile((x) => x.trimLeft().startsWith('|')).toList();
      final first = i == 0 || !lines[i - 1].trimLeft().startsWith('|');
      if (first && block.where((x) => !RegExp(r'^[\s|:-]+$').hasMatch(x)).length < 2) {
        i += block.length - 1;
        continue;
      }
    }
    out.add(l);
  }
  return out.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

/// One line per confirmed post, for a reply that had nothing left to say.
String evidenceList(Iterable<Map> rows, DateTime now, DateTime Function(DateTime) local) {
  String line(Map r) {
    final metric = rowMetric(r), at = rowSpan(r, now, local)?.$1, who = rowMaker(r);
    return [
      '- ${rowUrl(r).startsWith('http') ? '[${_plain(r)}](${rowUrl(r)})' : _plain(r)}${who.isEmpty ? '' : ' by $who'}',
      if (metric != null) '${metric.value} ${metric.kind}',
      if (at != null) 'published ${at.year}-${'${at.month}'.padLeft(2, '0')}-${'${at.day}'.padLeft(2, '0')}',
    ].join(', ');
  }

  return rows.map(line).join('\n');
}

String _plain(Map r) {
  final t = '${r['title'] ?? r['text'] ?? 'Example'}'.replaceAll(RegExp(r'[\[\]\n]'), ' ').trim();
  return t.length > 90 ? '${t.substring(0, 89)}…' : t;
}
