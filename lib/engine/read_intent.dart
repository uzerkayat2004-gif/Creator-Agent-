import 'dart:math';

import '../data/workspace.dart';
import '../data/workspace_contracts.dart';
import 'phase1_contracts.dart';
import 'turn_policy.dart';

/// Reads a creator message by what each clause does (asks, instructs, reports,
/// rules out), not by matching whole phrases. Small word families are compared
/// with a spelling tolerance, so typing mistakes and new wordings still count.

const _makeVerbs = {
  'make', 'create', 'produce', 'build', 'draft', 'write', 'generate', 'render', 'turn', 'prepare', 'record',
  'compose', 'craft', 'film', 'whip', 'knock', 'put', 'assemble', 'start', 'begin', 'do', 'develop', 'convert', 'spin',
};
const _strongMake = {'make', 'create', 'produce', 'build', 'draft', 'write', 'generate', 'render', 'prepare', 'compose', 'craft', 'develop'};
const _reviseVerbs = {
  'revise', 'shorten', 'trim', 'tighten', 'lengthen', 'extend', 'change', 'fix', 'rework', 'rewrite', 'edit', 'redo',
  'adjust', 'tweak', 'swap', 'replace', 'remove', 'soften', 'simplify', 'polish', 'update', 'cut', 'condense', 'rephrase', 'improve', 'speed',
};
const _saveVerbs = {'save', 'keep', 'note', 'park', 'jot', 'stash', 'store', 'bookmark', 'remember', 'log', 'file', 'stick', 'pop'};
const _giveVerbs = {'give', 'suggest', 'brainstorm', 'pitch', 'propose', 'list', 'share', 'offer', 'think', 'recommend', 'throw'};
const _researchVerbs = {'research', 'investigate', 'verify', 'explore', 'search', 'browse', 'monitor', 'google', 'study', 'dig', 'scout', 'scan'};
const _lookVerbs = {'find', 'look', 'check', 'see', 'compare', 'confirm', 'show', 'tell', 'pull'};
const _pauseVerbs = {'pause', 'hold', 'wait', 'freeze'};
const _cancelVerbs = {'cancel', 'stop', 'scrap', 'abort', 'kill', 'drop', 'ditch', 'abandon'};
const _resumeVerbs = {'resume', 'continue', 'restart', 'unpause', 'carry', 'proceed'};
const _publishVerbs = {'publish', 'post', 'upload', 'share', 'send', 'tweet', 'schedule', 'release'};

/// What can be made. The plain word decides the format when the creator names it.
const _things = {
  'video', 'vid', 'short', 'reel', 'clip', 'post', 'tweet', 'thread', 'caption', 'carousel', 'draft', 'script', 'article',
  'content', 'episode', 'newsletter', 'podcast', 'cover', 'thumbnail', 'image', 'visual', 'copy', 'package', 'documentary',
  'reflection', 'storyboard', 'outline', 'demo', 'tiktok', 'item', 'slideshow', 'vlog', 'blog', 'montage', 'trailer', 'checklist', 'version',
};
const _ideaWords = {'idea', 'angle', 'topic', 'concept', 'suggestion', 'hook', 'theme'};
const _spaceWords = {'project', 'workspace', 'series', 'channel'};
const _freshWords = {
  'now', 'current', 'currently', 'latest', 'today', 'recent', 'recently', 'lately', 'trending', 'trend', 'viral', 'popular', 'nowadays',
  'fresh', 'week', 'month', 'moment', 'days', 'newest', 'upcoming', 'breaking',
};
const _worldWords = {
  'video', 'vid', 'short', 'reel', 'post', 'creator', 'niche', 'channel', 'people', 'audience', 'viewer', 'format', 'hook', 'trend', 'competitor',
  'youtube', 'tiktok', 'instagram', 'reddit', 'linkedin', 'twitter', 'market', 'news', 'topic', 'content', 'clip', 'founder', 'algorithm',
  'commenter', 'comment', 'documentary', 'series', 'episode', 'show', 'subreddit', 'account', 'carousel', 'thread', 'podcast', 'price', 'version', 'release', 'law', 'rule',
};
const _ownWords = {'my', 'our', 'mine', 'ours'};
const _doneWords = {
  'work', 'working', 'works', 'performing', 'taking', 'taken', 'blowing', 'winning', 'landing', 'viral', 'popular', 'trending', 'hot', 'hits', 'hitting',
  'doing', 'exploding', 'growing', 'succeeding', 'resonating', 'popping', 'biggest', 'top',
};
const _lead = {
  'please', 'now', 'ok', 'okay', 'hey', 'hi', 'so', 'then', 'just', 'also', 'lets', "let's", 'go', 'ahead', 'and', 'yes', 'yeah', 'yep', 'sure',
  'alright', 'right', 'great', 'cool', 'perfect', 'thanks', 'actually', 'instead', 'first', 'next', 'kindly', 'pls', 'plz', 'well', 'good', 'finally',
  'quickly', 'maybe', 'to', 'for', 'me', 'us', 'agreed', 'manager', 'again', 'but', 'yo', 'quick', 'today', 'time', 'lovely', 'nice', 'can', 'could', 'would', 'will', 'you',
  'sounds', 'use', 'that', 'this', 'fine', 'here', 'simply', 'always', 'only', 'definitely', 'try', 'love', 'it', 'with', 'from', 'great.', 'help',
};
const _negators = {
  'not', "don't", 'dont', 'never', 'no', 'without', "doesn't", "won't", 'wont', 'cannot', "can't", 'cant', 'avoid', "shouldn't", "needn't", "isn't", 'neither', 'nor', 'skip',
  'rather', "wouldn't", "didn't", 'stop',
};
const _fillVerbs = {'is', 'are', 'was', 'were', 'has', 'have', 'had', 'feel', 'feels', 'think', 'thought', 'made', 'did', 'does', 'am', "i'm", 'went', 'got', 'took', 'performed', 'flopped', 'failed', 'works', 'worked', 'needs', 'looks', 'sounds'};

String normalizeCreatorText(String text) => text
    .replaceAll(RegExp('[\u2018\u2019\u02bc]'), "'")
    .replaceAll(RegExp('[\u201c\u201d]'), '"')
    .replaceAll('\u2026', '. ');

/// Whether [word] is [target] allowing one slip in a longer word, or two
/// letters swapped. Three-letter words must match exactly.
bool spelledLike(String word, String target) {
  if (word == target) return true;
  // A dropped double letter: "lok" for "look".
  if (word.length == 3 && target.length == 4 && RegExp(r'(.)\1').hasMatch(target) && target.replaceAllMapped(RegExp(r'(.)\1'), (m) => m[1]!) == word) return true;
  if (target.length < 4 || word.length < 4 || word[0] != target[0]) return false;
  if ((word.length - target.length).abs() > (target.length >= 8 ? 2 : 1)) return false;
  if (word.length == target.length) {
    final a = word.split('')..sort(), b = target.split('')..sort();
    if (a.join() == b.join()) return true;
  }
  // A short word one letter away is usually another real word (make, take).
  if (target.length < 6) return false;
  return _edits(word, target) <= (target.length >= 8 ? 2 : 1);
}

int _edits(String a, String b) {
  var before = List.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final row = [i, ...List.filled(b.length, 0)];
    for (var j = 1; j <= b.length; j++) {
      row[j] = [row[j - 1] + 1, before[j] + 1, before[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)].reduce(min);
    }
    before = row;
  }
  return before.last;
}

/// Real words that are one slip away from a family member.
const _notSlips = {'passed', 'poster', 'posture', 'context', 'contest', 'contents', 'reversed', 'preparing', 'research', 'searched', 'chance', 'charge', 'reply', 'relax', 'device', 'advice', 'remove'};

bool _in(String word, Set<String> family) {
  if (family.contains(word)) return true;
  for (final stem in _stems(word)) {
    if (family.contains(stem)) return true;
  }
  if (word.length < 3 || _notSlips.contains(word)) return false;
  return family.any((f) => spelledLike(word, f));
}

Iterable<String> _stems(String w) sync* {
  if (w.endsWith('ies') && w.length > 4) yield '${w.substring(0, w.length - 3)}y';
  if (w.endsWith('es') && w.length > 4) yield w.substring(0, w.length - 2);
  if (w.endsWith('s') && w.length > 3) yield w.substring(0, w.length - 1);
}

/// Whether [text] names something that can be made, or points at one. Accents
/// are ignored, since video, post and carousel are near the same in many languages.
bool namesPiece(String text) {
  const plain = {'á': 'a', 'à': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i', 'ó': 'o', 'ò': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u', 'ç': 'c', 'ñ': 'n'};
  final low = text.toLowerCase().split('').map((c) => plain[c] ?? c).join();
  final words = RegExp(r"[\p{L}\p{N}']+", unicode: true).allMatches(low).map((m) => m[0]!).toList();
  return namedFormat(low) != null || _namesThing(words);
}

bool _namesThing(List<String> words) => words.any((w) => _in(w, _things));

class _Clause {
  _Clause(this.raw, this.asks, this.underIf)
    : words = RegExp(r"[\p{L}\p{N}@#']+", unicode: true).allMatches(raw.toLowerCase()).map((m) => m[0]!).toList();
  final String raw;
  final bool asks, underIf;
  final List<String> words;

  int at(Set<String> family, [int from = 0]) {
    for (var i = from; i < words.length; i++) {
      if (_in(words[i], family)) return i;
    }
    return -1;
  }

  bool has(Set<String> family) => at(family) >= 0;

  bool negatedAt(int i) {
    if (i < 0) return false;
    for (var k = max(0, i - 5); k < i; k++) {
      if (_negators.contains(words[k]) || words[k] == 'hold' && k + 1 < words.length && words[k + 1] == 'off') {
        // "why not make", "not only" are not refusals.
        if (words[k] == 'not' && k > 0 && words[k - 1] == 'why') continue;
        if (words[k] == 'no' && k + 1 < words.length && const {'problem', 'worries'}.contains(words[k + 1])) continue;
        return true;
      }
    }
    return false;
  }

  bool get wondering =>
      (asks || !RegExp(r'^(?:when|if|who|where)\b').hasMatch(raw.toLowerCase().trim())) &&
      RegExp(r"^(?:(?:so|ok|okay|hey|and|but|hmm|also|well)[ ,]+)*(?:how|what|why|when|who|which|where|should|shall|do|does|did|is|are|would it|if)\b").hasMatch(raw.toLowerCase().trim());

  /// "can you", "could we", "I want you to", "I need a": a request that is
  /// worded as a question or a wish.
  int get requestEnd {
    final m = RegExp(
      r"^(?:.*?\b)?(?:(?:can|could|would|will) (?:you|we|u)(?: (?:please|just|maybe|also))*|(?:i|we)(?:'d| would|'ll| will)? (?:want|need|like|love)(?: (?:you|us|this|that|it))?(?: to)?|(?:i'd|i would) (?:like|love)(?: (?:you|us|this|that|it))?(?: to)?|let's|lets|let us|(?:it's |its )?time to|go ahead and|feel free to|you (?:can|should|may)|please|why don't (?:you|we)|how about (?:you|we)|mind)\b",
      caseSensitive: false,
    ).firstMatch(words.join(' '));
    return m == null ? -1 : m[0]!.split(' ').length;
  }

  /// The verb at [i] is something the creator is telling the app to do.
  bool instructs(int i) {
    if (i < 0 || underIf || negatedAt(i)) return false;
    if (wondering && !RegExp(r'^(?:do|did) ').hasMatch(raw.trim().toLowerCase())) return false;
    final before = words.take(i).toList();
    if (before.every(_lead.contains)) return true;
    final asked = requestEnd;
    if (asked < 0 || asked > i) return _tail(before);
    // Only filler may stand between the request and its verb, so a noun that
    // looks like a verb ("our pricing change") is not taken for one.
    return words.sublist(asked, i).every(_lead.contains) || _tail(before);
  }

  /// "…the launch slipped, and turn it into a clip": an instruction joined on.
  bool _tail(List<String> before) =>
      before.isNotEmpty &&
      const {'and', 'then', 'so', 'please', 'now', 'manager', 'just'}.contains(before.last) &&
      !before.any((w) => const {'if', 'when', 'said', 'says', 'told', 'asked', 'wants', 'to', 'would', 'should', 'might', 'who', 'they', 'he', 'she', 'i', 'we'}.contains(w));
}

List<_Clause> _clauses(String text) {
  final out = <_Clause>[];
  for (final m in RegExp(r'[^.!?;\n]+[.!?;\n]*').allMatches(text)) {
    final sentence = m[0]!.trim();
    if (sentence.isEmpty) continue;
    final asks = sentence.contains('?');
    final parts = sentence
        .split(RegExp(r'(?:,\s+(?:but|then|and|so|or)?\s*|\s+but\s+|\s+then\s+|\s+[-\u2013\u2014]+\s+|\s*\u2014\s*|:\s+)', caseSensitive: false))
        .where((p) => p.trim().isNotEmpty)
        .toList();
    var under = false;
    for (final p in parts) {
      final low = p.trim().toLowerCase();
      if (RegExp(r'^(?:if|when|once|after|until|unless|before|whenever|as soon as)\b').hasMatch(low)) under = true;
      out.add(_Clause(p.trim(), asks, under));
    }
  }
  return out;
}

final _privateTalk = RegExp(
  r"\b(?:just |only |mostly )?(?:venting|ranting|letting off steam|getting (?:it|this) off my chest)\b|\bneed(?:ed)? to vent\b|\bbetween (?:us|you and me)\b|\boff the record\b|\bin confidence\b"
  r"|\bkeep (?:it|this|that|all this|all of this|what i said) (?:\w+ )?(?:private|to yourself|between us|quiet|secret|confidential)\b"
  r"|\b(?:not|isn't|never) (?:for|meant for|meant to be) (?:content|public|posting|a post|sharing|publication)\b"
  r"|\b(?:don't|dont|do not|never|please don't) (?:share|repeat|mention|tell|use|post|publish) (?:this|that|it|any of this|anyone|anybody)\b"
  r"|\b(?:this|that|it)(?:'s| is| stays| should stay) (?:just )?(?:private|personal|confidential|a secret)\b|\bdiary\b|\bdear journal\b",
  caseSensitive: false,
);

/// Whether the creator marked what they are telling as not for use.
bool marksPrivate(String text) => _privateTalk.hasMatch(unquoted(normalizeCreatorText(text)));

/// The sentences a confidence covers: the marked one and the one before it.
List<String> confidences(String text) {
  final all = normalizeCreatorText(text).split(RegExp(r'(?<=[.!?])\s+|\n+')).where((s) => s.trim().isNotEmpty).toList();
  return [
    for (final (i, s) in all.indexed)
      if (marksPrivate(s) || i + 1 < all.length && marksPrivate(all[i + 1])) s,
  ];
}

List<String> namedDestinations(String text) {
  final low = unquoted(normalizeCreatorText(text)).toLowerCase();
  final found = <(int, String)>[];
  for (final (name, pattern) in const [
    ('x', r"\btwitter\b|\btweets?\b|(?<![\w'])x(?= (?:post|thread|account|copy|version|draft|and|or|only|\+)\b|[,.!?/&]|$)|\b(?:on|for|to|just|shorten) x\b"),
    ('linkedin', r'\blinked ?in\b'),
    ('instagram', r'\binstagram\b|\binsta\b|\big\b|\breels?\b'),
    ('youtube', r'\byou ?tube\b|\byt\b|\bshorts\b|\b(?:a|one|another|new|history|\d+[- ]seconds?) shorts?\b(?! (?:post|tweet|video|clip|caption|text|note|reply|message|script|story|thread|answer|update|summary|break|list|one|piece|version|\w+ (?:post|tweet|video|reel)))'),
    ('tiktok', r'\btik ?toks?\b'),
    ('threads', r'\bon threads\b'),
    ('facebook', r'\bfacebook\b'),
    ('newsletter', r'\bnewsletter\b|\bsubstack\b'),
    ('podcast', r'\bpodcast\b'),
    ('blog', r'\bblog\b'),
  ]) {
    for (final hit in RegExp(pattern).allMatches(low)) {
      final before = low.substring(max(0, hit.start - 24), hit.start);
      if (RegExp(r"(?:\bnot?|\bno|n't|\bwithout|\bskip|\bexcept|\binstead of|\brather than)(?: \w+){0,2}\s*$").hasMatch(before)) continue;
      found.add((hit.start, name));
      break;
    }
  }
  found.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final f in found) f.$2];
}

String? namedFormat(String text) {
  final low = unquoted(normalizeCreatorText(text)).toLowerCase();
  bool has(String p) {
    for (final m in RegExp(p).allMatches(low)) {
      final before = low.substring(max(0, m.start - 26), m.start);
      if (!RegExp(r"(?:\bnot|\bno|n't|\bwithout|\bskip|\binstead of|\brather than|\bexclude|\bexcluding)(?: \w+){0,3}\s*$").hasMatch(before)) return true;
    }
    return false;
  }

  if (has(r'\b(?:text|words|written)[- ]only\b|\b(?:only|just) (?:text|words|written)\b|\bplain text\b')) return 'text';
  if (has(r'\blong[- ]?(?:form|er)?(?: \w+){0,2} (?:videos?|documentary|docs?|episodes?|uploads?|vlogs?)\b|\blong[- ]form\b|\bdocumentar(?:y|ies)\b|\bfull[- ]length\b|\b(?:[2-9]\d|1[0-9])[- ]?min(?:ute)?s?\b')) return 'long_video';
  if (has(r'\breels?\b|\btik ?toks?\b|\bshorts\b|\bvertical (?:video|clip)\b|\bshort (?:\w+ )?(?:video|clip)s?\b|\b(?:video|clip)s?\b')) return 'short_video';
  if (namedDestinations(low).contains('youtube') && has(r'\bshorts?\b')) return 'short_video';
  if (has(r'\bcarr?[ou]+s+[ae]l+s?\b|\bslide ?shows?\b|\bswipe[- ]?(?:through|able)?s?\b|\bslides?[- ](?:posts?|decks?)\b|\b(?:\w+[- ])slides?\b(?= (?:about|on|for|showing))')) return 'carousel';
  if (has(r'\b(?:a|as a|into a|x|twitter|ordered|tweet) thread\b')) return 'thread';
  if (has(r'\barticle\b|\bblog\b|\bessay\b|\bnewsletter\b')) return 'article';
  if (has(r'\b(?:thumbnail|cover|image|photo|graphic|visual)\b')) return 'image';
  if (has(r'\bpodcasts?\b|\bvoice ?(?:note|memo)s?\b|\baudio[- ](?:version|piece|story|clip|post|episode|only|edition|note)s?\b|\b(?:as|in) audio\b|\bspoken (?:version|piece|story)\b')) return 'audio';
  if (has(r'\btweets?\b|\btext\b|\b(?:linkedin|x|twitter|facebook) (?:post|reflection|update|note)s?\b|\bcaptions?\b')) return 'text';
  return null;
}

String? _stopAt(String text) {
  final low = unquoted(normalizeCreatorText(text)).toLowerCase();
  bool has(String p) => RegExp(p).hasMatch(low);
  const no = r"(?:don't|dont|do not|no|without|never|skip)";
  if (has(r'\b(?:only|just) (?:do |the |some |a |bit of )*research\b|\bresearch(?:[ -]only)\b|\bstop (?:at|after) (?:the )?research\b')) return 'research';
  if (has(r'\b(?:only|just)(?: \w+){0,3} (?:shot ?list|storyboard|checklist)\b|\b(?:shot ?list|storyboard) only\b|\bstop (?:at|after|with) (?:the |a )?(?:shot ?list|storyboard)\b')) return 'shot_list';
  if (has(r'\b(?:only|just)(?: \w+){0,3} outline\b|\boutline only\b|\bstop (?:at|after|with) (?:the |an )?outline\b')) return 'outline';
  if (has(r'\b(?:only|just)(?: \w+){0,3} script\b|\bscript only\b|\bstop (?:at|after|with) (?:the |a )?script\b')) return 'script';
  if (has('\\b$no (?:any )?(?:render|rendering|video yet|final cut)\\b')) return 'no_render';
  return null;
}

String? _contentClass(String text) {
  final low = normalizeCreatorText(text).toLowerCase();
  int count(String p) => RegExp(p).allMatches(low).length;
  final mine = count(r"\b(?:i|we|my|our|i'm|we're|i've|we've)\b");
  final past = count(r'\b(?:roman?s?|rome|ancient|medieval|empire|emperor|century|centuries|pharaoh|egyptians?|vikings?|dynasty|castle|legion|\d{3,4} ?(?:bc|ad|bce)|world war|history|historical)\b');
  if (past > 0 && past >= (mine > 1 ? 2 : 1)) return 'history_story';
  if (mine == 0 && !RegExp(r'\b(?:launch|build|release|deploy|customers?|startup|product|app)\b').hasMatch(low)) return null;
  final trouble = count(
    r"\b(?:setback|broke|broken|crash\w*|bugs?|errors?|fail\w*|lost|losing|outage|delay\w*|stuck|struggl\w*|wrong|mistakes?|refund\w*|churn\w*|rejected|slipped|disaster|mess|wast\w*|undo|rolled back|down for|late|blocked|issue|problem|nightmare|quit|cancelled)\b"
    r'|\b(?:ate|cost|took|burned|swallowed|killed|spent)\b[^.!?]{0,40}\b(?:days?|weekend|week|hours?|month|nights?|evening)\b',
  );
  if (trouble > 0) return 'founder_setback';
  if (count(r'\b(?:launched|shipped|milestone|signed|reached|hit|grew|first customer|record|won|raised|celebrat\w*)\b') > 0) return 'founder_win';
  if (count(r'\b(?:demo|feature|walkthrough|how (?:it|the app) works|tutorial)\b') > 0) return 'product_demo';
  return null;
}

final _agree = RegExp(
  r"^(?:(?:ok|okay|k|yes|yeah|yep|yup|sure|great|perfect|cool|alright|fine|absolutely|definitely|love it|sounds good|sounds great|go ahead|go for it|do it|do that|let's do (?:it|that|this)|lets do (?:it|that|this)|works for me|agreed|deal|please do|that works|make it so|yes please|please|thanks|exactly|good|nice)[ ,.!]*)+$",
  caseSensitive: false,
);

/// A bare yes, with nothing else asked.
bool agreesOnly(String text) {
  final own = normalizeCreatorText(text).trim();
  return own.length <= 90 && _agree.hasMatch(own);
}

/// What the manager's last message offered to do, if it ended by offering.
CreatorGoal? _offered(Workspace ws, String threadKey) {
  final last = ws.messages(threadKey).where((m) => m['me'] != true && '${m['body'] ?? ''}'.trim().isNotEmpty && m['source'] != 'Morning brief').lastOrNull;
  if (last == null) return null;
  final body = normalizeCreatorText('${last['body']}').trim();
  final question = RegExp(r'[^.!?\n]*\?').allMatches(body).lastOrNull?[0]?.toLowerCase();
  if (question == null || !RegExp(r"\b(?:want me|shall i|should i|would you like|ready for me|do you want|can i|may i|happy for me|ok to|okay to|let me)\b").hasMatch(question)) return null;
  final c = _Clause(question, false, false);
  if (c.has(_spaceWords) && (c.has(const {'set', 'create', 'start', 'open', 'build', 'make'})) || RegExp(r'\bset (?:this|it|that|everything) up\b').hasMatch(question)) return CreatorGoal.setup;
  if (c.has(_researchVerbs) || RegExp(r'\blook (?:in|for|at)|\bcheck\b|\bfind\b').hasMatch(question)) return CreatorGoal.currentResearch;
  if (c.at(_reviseVerbs) >= 0) return CreatorGoal.revise;
  if (c.has(_strongMake) || c.has(const {'start', 'turn'})) return CreatorGoal.make;
  if (c.has(_saveVerbs)) return CreatorGoal.saveOnly;
  return null;
}

const _ordinal = {'first': 0, 'second': 1, 'third': 2, 'fourth': 3, 'fifth': 4, '1st': 0, '2nd': 1, '3rd': 2};

/// A reference into a list of proposals, not the project's saved items.
int? selectedIdea(String text) {
  final match = RegExp(
    r'\b(?:(first|second|third|fourth|fifth|1st|2nd|3rd) (?:idea|angle|concept|option)|(?:idea|angle|concept|option) (?:number )?#?([1-9]))\b',
  ).firstMatch(unquoted(text).toLowerCase());
  if (match == null) return null;
  return match[1] == null ? int.parse(match[2]!) - 1 : _ordinal[match[1]];
}

/// The saved item this message is about, within the open project. Null when it
/// is a new one or when more than one item fits.
String? referencedItem(Workspace ws, String text, String? projectId) {
  if (projectId == null) return null;
  final project = ws.find(projectId);
  if (project == null) return null;
  final items = [for (final i in ws.itemsForWorkspace(projectId)) if (!i.archived) i]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  if (items.isEmpty) return null;
  final low = unquoted(normalizeCreatorText(text)).toLowerCase();
  if (RegExp(r'\b(?:another|a new|one more|a different|a second|a fresh|next one)\b').hasMatch(low)) return null;
  final named = [for (final i in items) if (i.title.trim().length > 3 && low.contains(i.title.toLowerCase())) i];
  if (named.length == 1) return named.single.id;
  // "Scene two" and "the first line" point inside an item, not at an item.
  final where = RegExp(
    r"\b(?:the |our |my |that )?(first|second|third|fourth|fifth|1st|2nd|3rd|last|latest|newest|previous)(?: (?:one|video|short|reel|clip|post|cut|draft|item|version|episode|demo)\b|(?=\s*(?:[,.!?;]|$|and\b|to\b|by\b|so\b|again\b|with\b)))",
  ).firstMatch(low)?[1];
  if (where != null) {
    if (const {'last', 'latest', 'newest', 'previous'}.contains(where)) return items.last.id;
    final at = _ordinal[where]!;
    return at < items.length ? items[at].id : null;
  }
  // Words shared with exactly one title.
  Set<String> terms(String s) => s.toLowerCase().split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)).where((w) => w.length > 4).toSet();
  final mine = terms(low);
  final near = [for (final i in items) if (mine.intersection(terms(i.title)).length >= 2) i];
  if (near.length == 1) return near.single.id;
  if (RegExp(r'\b(?:it|this|that|scene|shot|intro|hook|ending|voice ?over|narration|captions?|subtitles?|the (?:video|short|reel|clip|cut|draft|post))\b').hasMatch(low)) {
    return '${project['workingItemId'] ?? ''}'.isEmpty ? (items.length == 1 ? items.single.id : null) : '${project['workingItemId']}';
  }
  return null;
}

const _performed = {
  'successful', 'popular', 'viral', 'trending', 'winning', 'winner', 'winners', 'won', 'leading', 'outperform', 'outperforming', 'performing', 'performers',
  'viewed', 'watched', 'liked', 'hottest', 'hit', 'hits', 'exploding', 'dominating', 'crushing', 'beating', 'topping', 'traction', 'engagement', 'buzzing', 'scoring', 'racking',
};
const _judged = {'best', 'better', 'top', 'biggest', 'strongest', 'highest', 'hot', 'big', 'growing', 'working', 'doing', 'ahead', 'performance', 'views', 'reach', 'worse', 'worst'};
const _publicPlural = {
  'videos', 'vids', 'shorts', 'reels', 'posts', 'clips', 'creators', 'channels', 'accounts', 'carousels', 'threads', 'formats', 'hooks', 'trends', 'topics', 'uploads', 'platform',
  'platforms', 'documentaries', 'podcasts', 'tiktoks', 'hashtags', 'sounds', 'songs', 'memes', 'competitors', 'niches',
};
const _tellVerbs = {'compare', 'rank', 'list', 'give', 'show', 'tell', 'find', 'name', 'pull', 'check', 'get', 'see', 'look', 'summarize', 'summarise', 'share', 'break', 'explain', 'review', 'analyze', 'analyse', 'report', 'stack', 'who', 'which'};

/// A question about what a word means, how something works or how to phrase
/// it. Popular words in it are the subject, not a request to look anything up.
bool _asksMeaning(String sentence) {
  if (RegExp(r'\b(?:right now|this (?:week|month|year)|today|yesterday|currently|lately|recently|these days|last (?:week|month))\b').hasMatch(sentence) && !RegExp(r'\bmean(?:s|ing)?\b').hasMatch(sentence)) return false;
  return RegExp(
    r"\bwhat (?:is|are|was) (?:an?|the (?:difference|meaning|definition|point|purpose)) (?!list\b|rundown\b|roundup\b)|\bwhat's an? |\bwhat (?:do|does|did) (?:\w+ ){0,6}mean\b|\b(?:meaning|definition) of\b|\bdifference between\b"
    r"|\bexplain (?:the (?:term|word|idea|concept|meaning|difference)|what .{0,30}\b(?:is|are|means?)\b)|\bhow (?:can|do|should|would|could) (?:i|you|we) (?:explain|describe|define|storyboard|phrase|say|word)\b|\bdefine\b"
    r"|\bhow would you (?!compare\b|rank\b|rate\b)\w+\b"
    r"|\b(?:suggest|write|give (?:me|us)|come up with|think of|draft|invent|pick) (?:me |us )?(?:an? |some |a few |\d+ )?(?:\w+ )?(?:slogans?|names?|titles?|taglines?|mottos?|bios?|jokes?|poems?|greetings?|jingles?|nicknames?|captions?|riddles?)\b"
    r"|\bwhich (?:word|phrase|wording|spelling|term)\b|\b(?:metaphor|analogy|synonym|pun|rhyme|storyboard|fictional|imaginary|made[- ]up|pretend|hypothetical)\b|\bwhat makes\b|\bhow (?:do|does) (?:\w+ ){1,4}(?:get|become|work|make money)\b",
  ).hasMatch(sentence);
}

/// Whether a sentence asks how public posts are really doing: which are the
/// most watched, what wins this week, how platforms compare right now. How-to
/// questions, wishes, ideas and the creator's own pieces are not that.
bool asksPublicResults(String text) {
  for (final m in RegExp(r'[^.!?;\n]+[.!?;\n]*').allMatches(unquoted(normalizeCreatorText(text)))) {
    final c = _Clause(m[0]!.trim(), m[0]!.contains('?'), false);
    final w = [for (final x in c.words) x.replaceFirst(RegExp(r"'s$"), '')], low = w.join(' ');
    while (w.isNotEmpty && _lead.contains(w.first) && w.length > 1) {
      w.removeAt(0);
    }
    if (w.isEmpty) continue;
    bool any(Set<String> family) => w.any((x) => _in(x, family));
    final places = {...namedDestinations(m[0]!), if (w.contains('reddit')) 'reddit'};
    final many = any(_publicPlural), subject = places.isNotEmpty || many || any(const {'niche', 'market', 'algorithm', 'audience'});
    if (!subject) continue;
    final asks = c.asks || RegExp(r'^(?:what|which|who|whose|where|how)\b').hasMatch(w.join(' ')) || _in(w.first, _tellVerbs) || _in(w.first, _researchVerbs) ||
        RegExp(r"\b(?:can|could|would|will) you\b|\b(?:i|we) (?:want|need|would like|'d like|wonder|am wondering)\b|\b(?:curious|wondering|roundup|rundown|breakdown|comparison|leaderboard|ranking) \b|\bversus\b|\bvs\b|\b(?:let's|lets|let us|please) (?:compare|rank|see|look|check)\b").hasMatch(low);
    if (!asks || _asksMeaning(m[0]!.toLowerCase())) continue;
    if (RegExp(r"\bhow (?:do|can|should|could|would|to) (?:i|we|you|one|to|a|an)?\b(?! .{0,40}\b(?:compare|comparing|stack up|doing)\b)|\bwhat makes\b|\bwhy (?:do|does|are|is) .{0,40}\b(?:go|get|become)\b|\b(?:tips|advice|ideas?|suggestions?|brainstorm\w*|explain (?:how|why|what))\b|\b(?:would|might|could) (?!you\b)|\bwill (?!you\b)|\b(?:should|shall) (?:i|we)\b").hasMatch(low)) continue;
    if (RegExp(r"\b(?:my|our|mine|ours|these|those|the two|both|her|his|their) (?:\w+ ){0,3}(?:videos?|posts?|drafts?|shorts?|reels?|clips?|titles?|hooks?|thumbnails?|versions?|captions?|ideas?|scripts?|covers?|intros?)\b").hasMatch(low)) continue;
    final timed = any(_freshWords) || RegExp(r'\b(?:so far|yesterday|tonight|still|anymore|this (?:year|season|quarter|morning)|last (?:year|quarter)|past (?:year|day)|hours)\b|\b20[2-9]\d\b').hasMatch(low);
    final measured = any(_performed) || RegExp(r'\bmost (?:views|viewers|eyeballs|attention|traffic|clicks|likes|shared|shares|comments|followers|upvotes|upvoted|plays|saves|saved|reactions|reposts|impressions|talked about|successful)\b').hasMatch(low);
    final several = places.length > 1 && RegExp(r'\b(?:compare\w*|comparison|versus|vs|against|or|stack up|side by side|rank\w*|which)\b').hasMatch(low);
    if (measured && !RegExp(r'\bpopular (?:opinion|culture|belief)\b').hasMatch(low)) return true;
    // "Best" and "working" are about now only with a time and more than one
    // public thing; "today's video" is the creator's own.
    final single = RegExp(r"\b(?:this|today|tomorrow|the|a|an|next|another) (?:\w+ ){0,2}(?:video|post|short|reel|clip|episode|script|draft|title|hook|caption)\b").hasMatch(low);
    if (timed && !single && (any(_judged) && (many || places.isNotEmpty) || several)) return true;
  }
  return false;
}

/// Reads one creator-authored message. See [ReadIntent].
CreatorIntent readIntent(Workspace workspace, String text, {required String threadKey}) {
  final plain = normalizeCreatorText(text);
  final own = unquoted(plain).trim();
  final low = own.toLowerCase();
  final projectId = threadKey.contains('/') ? threadKey.split('/').first : null;
  final clauses = _clauses(own);
  final private = marksPrivate(own);
  final destinations = namedDestinations(own);
  final format = namedFormat(own);
  final stopAt = _stopAt(own);
  bool said(String p) => RegExp(p).hasMatch(low);

  var make = false, refusedMake = false, revise = false, save = false, idea = false, research = false, setup = false;
  var aspiration = false;
  var status = false, pause = false, cancel = false, resume = false, publish = false, fresh = false, truth = false, advice = false;

  final technical = said(r'\b(?:windows|microphone|mic|audio input|speakers?|volume|bluetooth|wifi|wi-fi|display settings|monitor resolution|desktop)\b') && !said(r'\b(?:video|scene|draft|post|short|reel|clip)\b');

  for (final c in clauses) {
    final w = c.words;
    if (w.isEmpty) continue;
    final thing = c.at(_things), ideas = c.at(_ideaWords), space = c.at(_spaceWords);
    final pointer = RegExp(r"\b(?:it|this|that|these|those|one|ones|both|all three)\b").hasMatch(c.raw.toLowerCase());

    // Project set-up.
    final up = RegExp(r'\b(?:set|spin|get|wire|put)(?:ting)?\b(?: \w+){0,4} (?:up|going|running)\b').hasMatch(w.join(' '));
    final opening = c.at(const {'sort', 'set', 'create', 'start', 'open', 'make', 'build', 'spin', 'launch', 'begin', 'get', 'turn'});
    if ((up || space >= 0 && opening >= 0 && opening < space && (thing < 0 || thing > space) && !w.sublist(opening, space).any(const {'in', 'for', 'from', 'to', 'on', 'of', 'about'}.contains)) && c.instructs(opening)) {
      if (!technical && !c.negatedAt(opening)) setup = setup || up && (pointer || space >= 0 || thing >= 0) || space >= 0;
      if (setup) continue;
    }

    // Making.
    for (var i = 0; i < w.length; i++) {
      final verb = w[i];
      if (!_in(verb, _makeVerbs)) continue;
      final strong = _in(verb, _strongMake);
      final object = c.at(_things, i + 1), about = object >= 0 || RegExp(r'\b(?:it|this|that|these|those|one|both|something|anything)\b').hasMatch(w.sublist(i + 1).join(' ')) || namedFormat(w.sublist(i + 1).join(' ')) != null;
      final shaping = RegExp(r"^(?:it|this|that|the|my|our|them|these|both|paragraph)\b(?: \w+){0,4}? (?:\w+er|more|less|sound|feel|read|look|funny|simple|clear|punchy|personal|bolder)\b").hasMatch(w.sublist(i + 1).join(' ')) &&
          _in(verb, const {'make'});
      if (_in(verb, const {'record'}) && namedFormat(w.sublist(i + 1).join(' ')) == null) continue;
      if (verb == 'put' && !RegExp(r'\bput (?:\w+ )?(?:together|out)\b').hasMatch(w.sublist(i).join(' '))) continue;
      if (verb == 'do') {
        final tail = w.sublist(i).join(' ');
        final before = i > 0 ? w[i - 1] : '';
        final nearThing = object >= 0 && object <= i + 4;
        if (RegExp(r'^do (?:one thing|(?:me |us )?a favou?r)\b').hasMatch(tail)) continue;
        if (before == 'you' && !nearThing) continue;
        if (i + 1 < w.length && const {'you', 'we', 'they', 'i', 'people', 'creators', 'viewers'}.contains(w[i + 1])) continue;
        if (!nearThing && !RegExp(r'^do (?:the |a |another |it|that|this|one|both)\b').hasMatch(tail)) continue;
        if (!nearThing && RegExp(r'^do (?:it|that|this)\b').hasMatch(tail)) {
          // Modal/permission phrasing ("you can do that right now") and
          // non-production verbs refer to checking or chatting, not drafting.
          final modalBefore = const {'can', 'could', 'may', 'might', 'should', 'would', 'will', 'to'}.contains(before) ||
              RegExp(r'\b(?:you|we) (?:can|could|may|might|should|would|will)(?: also| just| still| now| then)?$').hasMatch(w.sublist(0, i).join(' '));
          final nonMakeClause = RegExp(
            r'\b(?:check|find|look|read|see|review|inspect|search|verify|tell|ask|explain|help|remember|interview|learn|know|answer|connect|connected|login|sign in|signed in|accounts?|profiles?|information)\b',
          ).hasMatch(c.raw.toLowerCase());
          if (modalBefore || nonMakeClause) continue;
        }
      }
      if (verb == 'start' && !about && !RegExp(r'\bstart (?:making|producing|filming|on|with)\b').hasMatch(w.sublist(i).join(' '))) continue;
      if (_in(verb, const {'turn', 'convert', 'spin', 'develop'}) && !RegExp(r'\b(?:into|in to|as)\b').hasMatch(w.sublist(i).join(' '))) continue;
      final ideasFirst = ideas > i && (object < 0 || ideas < object) || ideas > i && RegExp(r'\b(?:list|some|few|\d+|more|ideas) (?:\w+ )?(?:ideas|angles|topics|concepts|hooks)\b').hasMatch(w.join(' '));
      if (c.negatedAt(i)) {
        if (about || strong || w.contains('yet') || w.contains('anything')) refusedMake = true;
        break;
      }
      if (!c.instructs(i)) {
        if (c.asks || c.wondering) advice = true;
        continue;
      }
      if (shaping) {
        revise = true;
        break;
      }
      if (ideasFirst) {
        if (strong && selectedIdea(w.sublist(i + 1).join(' ')) != null) {
          make = true;
        } else {
          idea = true;
        }
        break;
      }
      if (about || strong && w.length > i + 1) {
        // "I want to make ..." can introduce a question. "I want you
        // to make ..." and imperatives are instructions in their own right.
        if (RegExp(r"\b(?:i|we)(?:'d| would)? (?:want|need|like|love|hope|plan) to$").hasMatch(w.take(i).join(' '))) {
          aspiration = true;
        } else {
          make = true;
        }
        break;
      }
    }
    // "I'd love a carousel": wanting a thing is asking for it.
    if (!make && !refusedMake && thing >= 0 && !c.underIf && RegExp(r"^(?:\w+ ){0,3}?(?:i|we)(?:'d| would|'ll)? (?:want|need|like|love) (?:you to \w+ )?(?:a|an|another|one|some|two|three|\d+)\b").hasMatch(w.join(' ')) && !c.negatedAt(thing) && (ideas < 0 || thing < ideas)) make = true;
    if (!c.wondering && RegExp(r'\b(?:fancy|how about|up for|mind|what about|consider) (?:making|doing|creating|producing|writing|filming|drafting)\b').hasMatch(w.join(' ')) && _namesThing(w)) make = true;
    // "Hold off on producing anything", "stop making clips".
    if (w.any((x) => x.endsWith('ing') && (_strongMake.contains(x.substring(0, x.length - 3)) || _strongMake.contains('${x.substring(0, x.length - 3)}e'))) &&
        RegExp(r"\b(?:hold off|stop|don't start|not start|no|avoid|without|wait (?:before|with))\b").hasMatch(w.join(' '))) refusedMake = true;
    // A request with no verb: "a 30-second one on aqueducts, please".
    if (!make && !revise && !refusedMake && !c.asks && ideas < 0 && w.length <= 22 && !w.any(_fillVerbs.contains)) {
      final head = w.where((x) => !_lead.contains(x)).toList();
      if (head.isNotEmpty &&
          RegExp(r'^(?:a|an|another|one|next|new|two|three|\d+)$').hasMatch(head.first) &&
          (c.at(_things) >= 0 || RegExp(r'\b(?:another|next) one\b').hasMatch(w.join(' '))) &&
          (w.contains('please') || w.contains('about') || w.contains('on') || w.contains('another') || w.contains('for')) &&
          !c.negatedAt(max(0, c.at(_things)))) {
        make = true;
      }
    }

    // Revising.
    final change = c.at(_reviseVerbs);
    if (change >= 0 && !technical && c.instructs(change) && !(ideas >= 0) && !RegExp(r'^(?:cut|speed)$').hasMatch(w[change]) || change >= 0 && !technical && c.instructs(change) && RegExp(r'\bcut (?:\w+ )?(?:down|out|scene|the|it|that)\b|\bspeed (?:\w+ )?up\b').hasMatch(w.join(' '))) {
      revise = true;
    }
    if (RegExp(r'^(?:less|more|shorter|longer|warmer|softer|punchier|faster|slower|too (?:long|short|formal|salesy))\b').hasMatch(w.where((x) => !_lead.contains(x)).join(' ')) && w.length <= 9) revise = true;

    // Keeping.
    final keep = c.at(_saveVerbs);
    if (keep >= 0 && c.instructs(keep) && !private && !RegExp(r"\b(?:keep (?:going|the|my|making|it up|an eye|watching|working|track|doing|private|in mind)|remember (?:when|how|that time))\b").hasMatch(w.join(' '))) {
      if (pointer || ideas >= 0 || thing >= 0 || RegExp(r'\b(?:for later|for now|only|down)\b').hasMatch(w.join(' '))) save = true;
    }
    if (RegExp(r'\b(?:save|saving) only\b|\bonly save\b|\bjust save\b|\b(?:for later|for now)\b').hasMatch(w.join(' ')) && (keep >= 0)) save = true;

    // Ideas.
    if (ideas >= 0 && !c.negatedAt(ideas)) {
      final give = c.at(_giveVerbs);
      if (give >= 0 && c.instructs(give) || c.asks && !c.wondering && keep < 0 && make == false || RegExp(r'\b(?:any|some|few|more|fresh|new|need|\d+|ideas) (?:\w+ ){0,3}(?:ideas?|angles?|topics?|concepts?|hooks?)\b').hasMatch(w.join(' ')) && keep < 0 && change < 0) {
        idea = true;
      }
    }
    if (RegExp(r'^(?:so |ok |and )*(?:what|which)\b').hasMatch(w.join(' ')) && RegExp(r'\b(?:should|could|can|shall) (?:i|we) (?:\w+ )?(?:make|try|post|film|do|cover|talk|create|write)\b').hasMatch(w.join(' '))) idea = true;

    // Looking things up.
    final dig = c.at(_researchVerbs), look = c.at(_lookVerbs);
    if (dig >= 0 && c.instructs(dig)) research = true;
    if (dig >= 0 && c.negatedAt(dig)) research = false;
    if (RegExp(r'\bfind out\b').hasMatch(w.join(' ')) && c.instructs(look)) research = true;
    final world = c.has(_worldWords), now = c.at(_freshWords) >= 0, doing = c.at(_doneWords) >= 0;
    final mine = w.any(_ownWords.contains) && !RegExp(r'\b(?:my|our) (?:\w+ )?(?:niche|market|industry|audience|competitors?|space|field|category|corner)\b').hasMatch(w.join(' '));
    final aboutOwn = mine || RegExp(r'\b(?:i|we) (?:decide|agree|say|save|post|make|made|did|do)\b').hasMatch(w.join(' '));
    final meaning = _asksMeaning(c.words.join(' '));
    if (!meaning && world && !aboutOwn && !c.negatedAt(c.at(_worldWords)) && (now && (c.asks || c.wondering || look >= 0 || dig >= 0 || doing) || doing && (c.asks || c.wondering) && !c.has(const {'would', 'could'}))) fresh = true;
    if (RegExp(r'^(?:so |and )?what (?:are|do|is) (?:\w+ ){1,4}(?:posting|post|sharing|share|making|make|filming|publishing|uploading)\b').hasMatch(w.join(' ')) && now && !aboutOwn && !RegExp(r'\b(?:i|we)\b').hasMatch(w.join(' '))) fresh = true;
    if (look >= 0 && c.instructs(look) && !aboutOwn && (now || doing) && world) research = true;
    if (RegExp(r'\b(?:people|viewers|commenters|audience|fans|they|everyone|folks|users)\b[^.!?]{0,30}\b(?:saying|say|complain\w*|asking|hate|love|want\w*|think\w*|respond\w*|react\w*|frustrat\w*)\b|\b(?:complaints?|reactions?|sentiment|comments?) (?:about|on|under|in|to|below)\b').hasMatch(w.join(' ')) && (c.asks || c.wondering || look >= 0)) fresh = true;
    if (RegExp(r"\b(?:is|was|are|were|whether|if)\b[^.!?]{0,60}\b(?:true|accurate|real|correct|legit|myth|fake|happened|factual|right about)\b|\bfact[- ]?check\b|\bdid (?:the|that|this|it|they|\w+s)\b[^.!?]{0,60}\b(?:really|actually)\b|\b(?:true|accurate) (?:that|story)\b").hasMatch(w.join(' ')) && (c.asks || look >= 0 || c.wondering || dig >= 0 || RegExp(r'fact').hasMatch(w.join(' '))) && !RegExp(r'\b(?:is|was) (?:it|that|this) (?:ok|okay|alright|right) (?:to|if)\b').hasMatch(w.join(' '))) truth = true;

    // Progress and control.
    if ((c.asks || c.wondering || w.length <= 6) && RegExp(r"\b(?:status|progress|how far|where (?:are we|are things|do we stand|(?:did|have) we (?:get|got|left|leave)|is (?:my|the|that))|(?:is|are) (?:it|that|they|(?:the|my|our) (?:\w+ ){1,4})\s?(?:done|ready|finished|rendered)(?: yet)?|how(?:'s| is|s) (?:it|that|the|my) (?:\w+ ){0,3}(?:going|coming|doing|looking)|how (?:are|is) (?:my|our) (?:\w+ ){1,3}(?:doing|performing)|any update|what's left|whats left|still (?:running|working on))\b").hasMatch(w.join(' '))) {
      status = true;
    }
    if (w.length <= 9) {
      final halt = c.at(_cancelVerbs), hold = c.at(_pauseVerbs), on = c.at(_resumeVerbs);
      bool plainControl(int i) =>
          i >= 0 && !(i > 0 && const {"don't", 'dont', 'not', 'never', "didn't"}.contains(w[i - 1])) && w.take(i).every((x) => _lead.contains(x) || const {"let's", 'we', 'should', 'on', 'nevermind', 'never', 'mind', 'no', 'wait'}.contains(x));
      final after = halt >= 0 && halt + 1 < w.length ? w[halt + 1] : '';
      if (plainControl(halt) && !after.endsWith('ing') && !const {'at', 'after', 'with', 'by', 'before', 'using'}.contains(after)) cancel = true;
      if (plainControl(hold) && !(w[hold] == 'hold' && RegExp(r'\bhold (?:a|my|the) (?!render|production|work|job|video|edit|cut|export|short|reel|post)').hasMatch(w.join(' '))) && !RegExp(r'\bwait (?:for|until)\b').hasMatch(w.join(' '))) pause = true;
      if (plainControl(on) && !(w[on] == 'carry' && !w.contains('on'))) resume = true;
      if (RegExp(r'\b(?:pick up where|keep going|keep at it|carry on)\b').hasMatch(w.join(' '))) resume = true;
      if (RegExp(r'^(?:never ?mind|forget it|leave it)$').hasMatch(w.join(' '))) cancel = true;
    }

    // Asking to post is recorded only.
    final out = c.at(_publishVerbs);
    if (out >= 0 && c.instructs(out) && !RegExp(r'\b(?:a|the|my|this|that|each|one|x|linkedin|draft) (?:post|share|release|schedule)\b').hasMatch(w.join(' ').substring(0, min(w.join(' ').length, w.take(out + 1).join(' ').length))) &&
        (pointer || RegExp(r'\b(?:now|today|tomorrow|tonight|live|on (?:my|x|linkedin|youtube|instagram|tiktok|the)|to (?:x|linkedin|youtube|instagram|tiktok|my))\b').hasMatch(w.join(' ')) || w.length <= out + 2)) {
      publish = true;
    }
  }

  if (said(r'\b(?:and|then) (?:post|publish|upload|share|tweet) (?:it|this|that|them|both)\b')) publish = true;

  // Short agreement takes its meaning from what was just offered.
  CreatorGoal? agreed;
  if (own.length <= 90 && _agree.hasMatch(own)) agreed = _offered(workspace, threadKey);

  // In speech the follow-up can be unpunctuated and omit its subject.
  if (format != null && !_asksMeaning(low) &&
      said(r"\b(?:what(?:'s|s| is| are)?|which|how)\b[^.!?]{0,65}\b(?:trending|taking off|going viral|(?:working|performing|landing|resonating|popular)\b[^.!?]{0,28}\b(?:now|today|currently|lately|recently|this (?:week|month)|these days))\b") &&
      !said(r"\b(?:my|our|how (?:do|can|should) i|what if)\b")) {
    fresh = true;
  }
  if (truth || !private && asksPublicResults(own)) fresh = true;
  if (aspiration && !fresh && !research && !idea && !advice && !refusedMake) make = true;
  if (refusedMake && !make) advice = true;
  if (said(r"\b(?:not yet|hold off|don't start|dont start|do not start|no production|nothing (?:gets )?(?:made|produced))\b")) {
    make = false;
    refusedMake = true;
  }
  if (stopAt == 'research') research = true;
  final onlySave = said(r'\bsav(?:e|ing) only\b|\bonly save\b|\bjust save\b');
  if (onlySave) save = true;

  final goal = () {
    if (private && !setup) return CreatorGoal.conversation;
    if (stopAt == 'research') return CreatorGoal.currentResearch;
    if (cancel && !make && !setup) return CreatorGoal.cancel;
    if (pause && !make && !setup && !refusedMake) return CreatorGoal.pause;
    if (setup) return CreatorGoal.setup;
    if (save && (onlySave || refusedMake || !make)) return CreatorGoal.saveOnly;
    if (make && !(research && !clauses.any((c) => c.has(_strongMake) && c.has(_things)))) return CreatorGoal.make;
    if (revise) return CreatorGoal.revise;
    if (research || truth) return CreatorGoal.currentResearch;
    if (resume) return CreatorGoal.resume;
    if (status) return CreatorGoal.status;
    if (idea) return CreatorGoal.ideaOnly;
    if (fresh) return CreatorGoal.currentResearch;
    if (publish) return CreatorGoal.discussion;
    if (agreed != null) return agreed;
    if (advice || clauses.any((c) => c.asks || c.wondering)) return CreatorGoal.discussion;
    return CreatorGoal.conversation;
  }();

  final another = said(r'\b(?:another|a new|one more|a different|a fresh|next) (?:one|video|short|reel|clip|post|demo|item)?\b');
  final item = goal == CreatorGoal.setup || goal == CreatorGoal.conversation || goal == CreatorGoal.make && another ? null : referencedItem(workspace, own, projectId);
  return CreatorIntent(
    goal: goal,
    contentClass: _contentClass(own),
    destinations: destinations,
    format: format,
    itemId: goal == CreatorGoal.make && item != null && !said(r'(?<!\d[- ])\b(?:first|second|third|fourth|last|latest|it|this(?! (?:time|week|month|morning|evening|year|once))|that)\b') ? null : item,
    stopAt: stopAt ?? (refusedMake && goal != CreatorGoal.make ? 'discussion' : null),
    private: private,
    oneOff: said(r"\b(?:this time|just (?:this )?once|only (?:for )?today|today only|only this (?:one|time)|for this one|(?:only|just|text only|no \w+) today|for now)\b") && !said(r'\b(?:from now on|always|every time|going forward)\b'),
    needsFreshEvidence: !private && goal != CreatorGoal.saveOnly && (fresh || research),
    publishRequested: publish,
  );
}

/// A titled item for the project a request belongs to.
extension ItemLookup on Workspace {
  List<ContentItem> openItems(String projectId) =>
      [for (final i in itemsForWorkspace(projectId)) if (!i.archived) i]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
}
