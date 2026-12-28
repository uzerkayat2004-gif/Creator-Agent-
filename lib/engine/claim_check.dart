import 'evidence_rows.dart';
import 'read_intent.dart';

/// What a reply about public results may say.
class ClaimRules {
  const ClaimRules({
    required this.checked,
    this.platforms = const [],
    this.confirmed = const {},
    this.partly = const {},
    this.figures = const [],
    this.figuresOn = const {},
    this.sums = const [],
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

  /// Figures from this reply's lookups, together and by platform.
  final List<num> figures;
  final Map<String, List<num>> figuresOn;

  /// Totals and averages of one measure on one platform.
  final List<num> sums;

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
const _unit =
    r'(?:views?|plays?|likes?|followers?|subscribers?|subs|impressions?|comments?|shares?|saves?|upvotes?|points?|reactions?|reposts?|retweets?|clicks?|watch(?:es|ers)?|engagements?|engagement rate|reach|streams?|visualizaciones|vistas|reproducciones|me gusta|aufrufe|vues|visualizzazioni|visualiza[cç][oõ]es)';
final _figure = RegExp(
  r'(?<![\w.$€£₹])(\d[\d,]*(?:\.\d+)?)\s*(k|m|b|bn|mn|thousand|million|millones|millionen|millions|billion|lakhs?|crores?)?(?![\w])(\s?%|\s?x\b)?',
  caseSensitive: false,
);
final _winner = RegExp(
  '\\b$_platform$_content (?:(?:clearly|easily|still|definitely|have|has|had|is|are|was|were|also|overall|by far|currently|really|just|both|all|always|came|come|did|do|does|the|a|clear|big|biggest|obvious|overall) ){0,4}'
  '(?:won|wins?|winning|winners?|beats?|beating|outperform\\w*|dominat\\w+|leads?|led|leading|ahead|out on top|on top|crush\\w*|first|best|strongest|number one|top (?:platform|performer|spot))\\b'
  '|\\b(?:winner|first place|top spot|(?:best|top|strongest|leading|number one) (?:platform|format|network|channel))\\b[^.!?\\n]{0,40}\\b$_platform\\b'
  '|\\b(?:more|better|higher|bigger|stronger|faster) [^.!?\\n]{0,40}\\bthan (?:on )?$_platform\\b'
  '|\\b$_platform$_content (?:then|followed by|>|over|ahead of) $_platform\\b',
  caseSensitive: false,
);
final _rank = RegExp(
  r"\b(?:won|wins|winning|winners?|beat|beats|beating|outperform\w*|dominat\w+|number one|no\. ?1|most[- ](?:successful|popular|viewed|watched|liked|shared|viral|engaging)|best[- ]performing|top[- ]performing|highest|biggest|hottest|top (?:video|post|reel|short|clip|creator|spot|\d+)s?|came (?:first|second|out on top)|in first place|leads|leading|crushing)\b|#1\b",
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

double _value(RegExpMatch m) {
  final n = double.parse(m[1]!.replaceAll(',', ''));
  final unit = (m[2] ?? '').toLowerCase();
  if (unit.isEmpty) return n;
  if (unit.startsWith('lakh')) return n * 1e5;
  if (unit.startsWith('crore')) return n * 1e7;
  if (unit == 'k' || unit == 'thousand') return n * 1e3;
  return n * (unit.startsWith('b') ? 1e9 : 1e6);
}

/// The figures in a sentence that say how something performed. Dates, lengths,
/// list numbers and years are not among them.
List<double> performanceFigures(String text, {bool table = false}) {
  final out = <double>[];
  final measured = table || RegExp('\\b$_unit\\b', caseSensitive: false).hasMatch(text);
  for (final m in _figure.allMatches(text)) {
    final after = text.substring(m.end), before = text.substring(0, m.start);
    if (RegExp(r'^[\s-]*(?:seconds?|secs?|minutes?|mins?|hours?|hrs?|days?|weeks?|months?|years?|am|pm|px|fps|:\d)', caseSensitive: false).hasMatch(after)) continue;
    if (m[3] != null) {
      out.add(_value(m));
      continue;
    }
    final next = RegExp('^[+\\s-]*(?:\\w+ ){0,2}?$_unit\\b', caseSensitive: false).hasMatch(after);
    final prior = RegExp('\\b$_unit\\s*(?:count|total)?\\s*(?:[:=]|of|at|was|were|is|are|hit|reached|passed|about|over|around)?\\s*(?:about|over|around|roughly|nearly|~|≈)?\\s*\$', caseSensitive: false).hasMatch(before);
    if (next || prior || measured && (m[2] != null || table && _value(m) >= 100)) out.add(_value(m));
  }
  return out;
}

bool _near(num a, num b) => a == b || b != 0 && a > 10 && (a - b).abs() / b.abs() <= 0.05;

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

  final knownFigures = [for (final m in _figure.allMatches(rules.known)) _value(m)];

  bool backed(double n, Set<String> on) {
    if (knownFigures.any((k) => k == n)) return true;
    final pools = [for (final p in on) ?rules.figuresOn[p]];
    final pool = on.isNotEmpty && rules.figuresOn.isNotEmpty ? [for (final p in pools) ...p] : rules.figures;
    return pool.any((k) => _near(n, k)) || rules.sums.any((k) => _near(n, k));
  }

  bool unsupported(String s, {bool table = false, bool item = false}) {
    final said = s.trim();
    if (said.isEmpty) return false;
    final figures = performanceFigures(said, table: table), on = _platformsIn(said);
    final advice = _advice.hasMatch(said);
    if (rules.privateFigure?.hasMatch(said) ?? false) return true;
    if (!rules.checked) {
      if (advice || said.endsWith('?')) return false;
      if (figures.isNotEmpty) return figures.any((n) => !backed(n, const {}));
      return _rank.hasMatch(said) && _now.hasMatch(said) && _public.hasMatch(said) && !_open.hasMatch(said) && !RegExp(r'\b(?:you|your|we|our)\b', caseSensitive: false).hasMatch(said);
    }
    if (figures.any((n) => !backed(n, on.length == 1 ? on : const {})) && !(advice && !_now.hasMatch(said) && !_rank.hasMatch(said))) return true;
    if (said.endsWith('?') || _open.hasMatch(said)) return false;
    if (rules.ownResults) return rules.figures.isEmpty && RegExp(r'\b(?:great|well|badly|poorly|up|down|grew|growing|fell|dropped|strong|weak|best|worst)\b', caseSensitive: false).hasMatch(said) && !advice;
    if (rules.platforms.length > 1 && _winner.hasMatch(said)) {
      winner = true;
      return true;
    }
    final low = said.toLowerCase();
    if (rules.unconfirmedNames.any((n) => low.contains(n.toLowerCase())) && (_rank.hasMatch(said) || _now.hasMatch(said))) return true;
    if (rules.platforms.length > 1 && figures.length > 1 && RegExp(r'\b(?:beats?|beating|tops?|exceeds?|outperform\w*|more than|higher than|bigger than|better than|ahead of|versus|vs)\b', caseSensitive: false).hasMatch(said) &&
        !rules.figuresOn.values.any((pool) => figures.every((n) => pool.any((k) => _near(n, k))))) {
      winner = true;
      return true;
    }
    if (rules.nothingFound) {
      if (_rank.hasMatch(said) || _now.hasMatch(said) && !RegExp(r'^(?:here|let)\b', caseSensitive: false).hasMatch(said)) return true;
      if (_named.hasMatch(said) || rules.platforms.length > 1 && _winner.hasMatch(said)) return true;
      if (rules.comments && _feeling.hasMatch(said)) return true;
      return !advice && !_general.hasMatch(said) && (item || _compared.hasMatch(said) || stranger(said));
    }
    final ranked = _rank.hasMatch(said) || _compared.hasMatch(said);
    if (!rules.comments && (ranked || item || _now.hasMatch(said)) && stranger(said)) return true;
    if (on.isNotEmpty && rules.platforms.length > 1) {
      final missing = on.where((p) => rules.platforms.contains(p) && !rules.confirmed.contains(p) && !rules.partly.contains(p));
      if (missing.isNotEmpty && (ranked || _now.hasMatch(said))) return true;
      return ranked && on.any((p) => rules.platforms.contains(p) && !rules.confirmed.contains(p));
    }
    return ranked && rules.confirmed.isEmpty;
  }

  final out = <String>[];
  var code = false, metricTable = false;
  for (final line in reply.split('\n')) {
    if (line.trimLeft().startsWith('```')) code = !code;
    if (code) {
      out.add(line);
      continue;
    }
    final table = line.trimLeft().startsWith('|');
    if (table) {
      if (RegExp(r'^[\s|:-]+$').hasMatch(line)) {
        out.add(line);
        continue;
      }
      if (RegExp('\\b$_unit\\b', caseSensitive: false).hasMatch(line) && performanceFigures(line).isEmpty) metricTable = true;
      if (unsupported(line, table: metricTable)) {
        withheld.add(line.trim());
      } else {
        out.add(line);
      }
      continue;
    }
    metricTable = false;
    final lead = RegExp(r'^\s*(?:[-*•]|\d+[.)]|#{1,6})?\s*').firstMatch(line)![0]!;
    final kept = <String>[], numbered = RegExp(r'^\s*\d+[.)]').hasMatch(lead);
    var cut = false;
    for (final s in line.substring(lead.length).split(RegExp(r'(?<=[.!?])\s+(?=\S)'))) {
      if (unsupported(s, item: numbered)) {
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
