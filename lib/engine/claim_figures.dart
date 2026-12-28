/// Reads the figures in a sentence and says whether a source backs them: the
/// right number, of the right measure, for the right post.
library;

const unitWords =
    r'(?:views?|plays?|likes?|followers?|subscribers?|subs|impressions?|comments?|shares?|saves?|upvotes?|points?|reactions?|reposts?|retweets?|clicks?|watch(?:es|ers)?|engagements?|engagement rate|reach|streams?|visualizaciones|vistas|reproducciones|me gusta|aufrufe|vues|visualizzazioni|visualiza[cç][oõ]es)';
final _unitWord = RegExp('\\b$unitWords\\b', caseSensitive: false);

/// The measure a unit word names, or an empty string for a loose one.
String measureOf(String word) {
  final w = word.toLowerCase();
  for (final (kind, starts) in const [
    ('views', ['view', 'play', 'watch', 'stream', 'visuali', 'vista', 'reproduc', 'aufruf', 'vue']),
    ('likes', ['like', 'me gusta', 'reaction']),
    ('comments', ['comment']),
    ('score', ['upvote', 'point']),
    ('shares', ['share', 'repost', 'retweet']),
    ('saves', ['save']),
    ('followers', ['follower', 'sub']),
    ('impressions', ['impression']),
    ('clicks', ['click']),
  ]) {
    if (starts.any(w.startsWith)) return kind;
  }
  return '';
}

bool sameMeasure(String a, String b) => a.isEmpty || b.isEmpty || a == b || {a, b}.difference(const {'likes', 'score'}).isEmpty;

class Figure {
  const Figure(this.value, this.kind, {required this.at, required this.digits, this.decimals = 0, this.hedge = '', this.loose = false});
  final double value;

  /// `views`, `likes`…, `percent`, `times`, or empty when not said.
  final String kind;
  final int at, digits, decimals;

  /// `over`, `under` or `about` when the number is given as a rough one.
  final String hedge;

  /// "A million views" may be a figure of speech.
  final bool loose;
  bool get derived => kind == 'percent' || kind == 'times';

  /// Whether [real] can fairly be written this way.
  bool fits(num real) {
    if (value == real) return true;
    if (derived) return (value - real).abs() <= (hedge.isEmpty ? 0.5 / _ten(decimals) : 0.1 * real.abs() + 0.5 / _ten(decimals)) + 1e-9;
    if (real <= 10 || value <= 0) return false;
    if (hedge == 'over') return value <= real && real < value * 1.5;
    if (hedge == 'under') return value >= real && real > value * 0.8;
    if ((value - real).abs() / real > (hedge.isEmpty ? 0.06 : 0.1)) return false;
    if (hedge.isNotEmpty) return true;
    final step = _ten(real.truncate().toString().length - digits);
    return step >= 1 && ((real / step).round() * step == value || (real / step).floor() * step == value) || (real - value).abs() < 1;
  }

  static double _ten(int n) {
    var out = 1.0;
    for (var i = 0; i < n.abs(); i++) {
      out *= 10;
    }
    return n < 0 ? 1 / out : out;
  }
}

const smallNumbers = {
  'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, 'six': 6, 'seven': 7, 'eight': 8, 'nine': 9, 'ten': 10, 'eleven': 11, 'twelve': 12, 'thirteen': 13,
  'fourteen': 14, 'fifteen': 15, 'sixteen': 16, 'seventeen': 17, 'eighteen': 18, 'nineteen': 19, 'twenty': 20, 'thirty': 30, 'forty': 40, 'fifty': 50,
  'sixty': 60, 'seventy': 70, 'eighty': 80, 'ninety': 90,
};
const _large = {'hundred': 1e2, 'thousand': 1e3, 'lakh': 1e5, 'million': 1e6, 'crore': 1e7, 'billion': 1e9};
final _w = '(?:${smallNumbers.keys.join('|')})', _l = '(?:${_large.keys.join('|')})';
final _written = RegExp('\\b(?:half an? |an? |$_w(?:[ -]$_w)*[ -])$_l(?:(?: and |[ -])(?:$_w|$_l))*\\b', caseSensitive: false);
final _timesWord = RegExp('\\b(?:(twice|double|triple)(?= (?:as|the|its|that|what))|($_w) times(?= (?:as|more|the|higher|bigger)))\\b', caseSensitive: false);
final _digits = RegExp(
  r'(?<![\w.$€£₹])(?<![A-Za-z]-)(\d{1,3}(?:[ \u00a0\u202f]\d{3})+(?![\d,.]\d)|\d{1,3}(?:\.\d{3}){2,}|\d[\d,]*(?:\.\d+)?)\s*(k|m|b|bn|mn|thousand|million|millones|millionen|millions|billion|lakhs?|crores?)?(?:(\s?%|\s?percent\b|\s?x\b|\s?×)|(?!\w))',
  caseSensitive: false,
);
final _notCount = RegExp(r'^[\s-]*(?:seconds?|secs?|minutes?|mins?|hours?|hrs?|days?|weeks?|months?|years?|am|pm|px|fps|:\d)', caseSensitive: false);
final _date = RegExp(
  r'\b\d{4}-\d{1,2}-\d{1,2}\b|\b\d{1,2}/\d{1,2}/\d{2,4}\b|\b(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\.? \d{1,2}(?:st|nd|rd|th)?(?:,? \d{4})?\b|\b\d{1,2}(?:st|nd|rd|th)? (?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\.?(?: \d{4})?\b|https?://[^\s)]+',
  caseSensitive: false,
);

double _writtenValue(String s) {
  var total = 0.0, part = 0.0;
  for (final w in s.toLowerCase().split(RegExp(r'[ -]+'))) {
    if (smallNumbers[w] case final n?) {
      part += n;
    } else if (w == 'a' || w == 'an') {
      part = part == 0.5 ? part : 1;
    } else if (w == 'half') {
      part = 0.5;
    } else if (_large[w] case final n?) {
      if (n == 100) {
        part *= n;
      } else {
        total += part * n;
        part = 0;
      }
    }
  }
  return total + part;
}

double _scale(String? unit) {
  final u = (unit ?? '').toLowerCase();
  if (u.isEmpty) return 1;
  if (u.startsWith('lakh')) return 1e5;
  if (u.startsWith('crore')) return 1e7;
  if (u == 'k' || u == 'thousand') return 1e3;
  return u.startsWith('b') ? 1e9 : 1e6;
}

/// Every number in a text, whatever it counts.
Set<double> numbersIn(String text) => {
  for (final m in _digits.allMatches(text))
    if (double.tryParse(m[1]!.replaceAll(RegExp(r'[, \u00a0\u202f]'), '')) case final n?) n * _scale(m[2]),
};

/// The figures in a sentence that say how something performed. Dates, lengths,
/// list numbers and years are not among them. A table cell takes its measure
/// from its [column], and [bare] also reads "Title — 24,000".
List<Figure> performanceFigures(String text, {String? column, bool bare = false}) {
  final clean = text.replaceAllMapped(_date, (m) => ' ' * m[0]!.length);
  final kinds = {for (final m in _unitWord.allMatches(clean)) measureOf(m[0]!)};
  final measured = kinds.isNotEmpty || column != null, only = column ?? (kinds.length == 1 ? kinds.single : '');
  final raw = <({int start, int end, double value, int digits, int decimals, bool scaled, String derived, bool loose, bool grouped})>[
    for (final m in _written.allMatches(clean))
      if (_writtenValue(m[0]!) case final v)
        (start: m.start, end: m.end, value: v, digits: v.truncate().toString().replaceFirst(RegExp(r'0+$'), '').length, decimals: 0, scaled: true, derived: '', loose: RegExp(r'^(?:half|an?) ', caseSensitive: false).hasMatch(m[0]!), grouped: false),
    for (final m in _timesWord.allMatches(clean))
      (start: m.start, end: m.end, value: (switch (m[1]?.toLowerCase()) { 'triple' => 3, null => smallNumbers[m[2]!.toLowerCase()]!, _ => 2 }).toDouble(), digits: 1, decimals: 0, scaled: false, derived: 'times', loose: false, grouped: false),
    for (final m in _digits.allMatches(clean))
      if (m[1]!.replaceAll(RegExp(r'[, \u00a0\u202f]'), '') case final s)
        if (double.tryParse(RegExp(r'^\d{1,3}(?:\.\d{3}){2,}$').hasMatch(s) ? s.replaceAll('.', '') : s) case final n?)
          (
            start: m.start,
            end: m.end,
            value: n * _scale(m[2]),
            digits: s.replaceAll('.', '').replaceFirst(RegExp(r'^0+'), '').replaceFirst(s.contains('.') ? RegExp(r'$^') : RegExp(r'0+$'), '').length,
            decimals: s.contains('.') ? s.length - s.indexOf('.') - 1 : 0,
            scaled: m[2] != null,
            derived: m[3] == null ? '' : RegExp('%|percent', caseSensitive: false).hasMatch(m[3]!) ? 'percent' : 'times',
            loose: false,
            grouped: RegExp(r'\d[, \u00a0\u202f]\d{3}').hasMatch(m[1]!),
          ),
  ];
  final out = <Figure>[];
  for (final r in raw) {
    final after = clean.substring(r.end), before = clean.substring(0, r.start);
    if (_notCount.hasMatch(after) || RegExp(r'\bper\s*$', caseSensitive: false).hasMatch(before)) continue;
    final hedge = switch (RegExp(r'\b(about|around|roughly|nearly|almost|approximately|approx\.?|some|close to|over|more than|above|past|passed|under|less than|fewer than|below)\s*(?:the\s*)?$|(~|≈)\s*$', caseSensitive: false).firstMatch(before)?[0]?.trim().toLowerCase()) {
      null => RegExp(r'^\+').hasMatch(after) ? 'over' : '',
      'over' || 'more than' || 'above' || 'past' || 'passed' => 'over',
      'under' || 'less than' || 'fewer than' || 'below' || 'nearly' || 'almost' => 'under',
      _ => 'about',
    };
    Figure figure(String kind) => Figure(r.value, kind, at: r.start, digits: r.digits, decimals: r.decimals, hedge: hedge, loose: r.loose);
    if (r.derived.isNotEmpty) {
      out.add(figure(r.derived));
      continue;
    }
    final next = RegExp('^[+\\s-]*(?:(?!and\\b|or\\b|on\\b|in\\b|of\\b|from\\b|to\\b|with\\b)\\w+ ){0,2}?($unitWords)\\b', caseSensitive: false).firstMatch(after);
    final prior = RegExp('\\b($unitWords)\\s*(?:count|total)?\\s*(?:[:=]|of|at|was|were|is|are|hit|reached|passed|about|over|around)?\\s*(?:about|over|around|roughly|nearly|~|≈)?\\s*\$', caseSensitive: false).firstMatch(before);
    // "Up from 700 to 1,400 views" and "81,000–86,000 views" share one unit.
    final shared = RegExp('^\\s*(?:-|–|—|to|and|or)\\s*\\d[\\d,.]*\\s*(?:k|m|b|thousand|million|billion)?\\s*($unitWords)\\b', caseSensitive: false).firstMatch(after);
    if ((next ?? shared ?? prior) case final m?) {
      out.add(figure(measureOf(m[1]!)));
    } else if (column != null || measured && r.scaled || bare && (r.grouped || r.scaled)) {
      out.add(figure(only));
    }
  }
  return out..sort((a, b) => a.at.compareTo(b.at));
}

/// One post, channel or saved record and what its source reported.
class ClaimFact {
  const ClaimFact({this.text = '', this.names = const [], this.url = '', this.group = '', this.measures = const {}, this.confirmed = true});

  /// How a reply may call it: its title and its maker.
  final List<String> names;
  final String url, group;

  /// What was written, for a comment.
  final String text;
  final Map<String, List<num>> measures;
  final bool confirmed;

  Iterable<num> of(String kind) => [
    for (final e in measures.entries)
      if (sameMeasure(kind, e.key)) ...e.value,
  ];
}

/// Where a reply names each fact, first mention first.
List<({ClaimFact fact, int at})> namedFacts(String text, List<ClaimFact> facts, {bool loosely = false}) {
  final low = text.toLowerCase(), out = <({ClaimFact fact, int at})>[];
  final titles = [for (final f in facts) _titleWords(f.names.firstOrNull ?? '')];
  for (final (i, f) in facts.indexed) {
    var at = -1;
    void found(int x) {
      if (x >= 0 && (at < 0 || x < at)) at = x;
    }

    if (f.url.length > 12) found(low.indexOf(f.url.toLowerCase()));
    for (final n in f.names) {
      if (n.trim().length > 3) found(low.indexOf(n.trim().toLowerCase()));
    }
    // Part of a title is enough when no other title has it.
    if (at < 0) {
      final words = [for (final m in _word.allMatches((f.names.firstOrNull ?? '').toLowerCase())) m[0]!];
      for (var n = words.length - 1; n >= 2 && at < 0; n--) {
        for (var k = 0; k + n <= words.length; k++) {
          final run = words.sublist(k, k + n);
          if (n < 3 && run.any((w) => w.length < 4) || run.every((w) => w.length < 4)) continue;
          final part = RegExp('(?<![\\p{L}\\p{N}])${run.map(RegExp.escape).join(r'[^\p{L}\p{N}]+')}(?![\\p{L}\\p{N}])', unicode: true);
          final where = low.indexOf(part);
          if (where >= 0 && facts.where((x) => part.hasMatch((x.names.firstOrNull ?? '').toLowerCase())).length == 1) found(where);
        }
      }
    }
    if (at < 0 && loosely) {
      // A word only this title has.
      for (final w in titles[i]) {
        if (titles.where((t) => t.contains(w)).length == 1) found(low.indexOf(RegExp('\\b${RegExp.escape(w)}\\b')));
      }
    }
    if (at >= 0) out.add((fact: f, at: at));
  }
  return out..sort((a, b) => a.at.compareTo(b.at));
}

final _word = RegExp(r'[\p{L}\p{N}]+', unicode: true);

Set<String> _titleWords(String s) => {
  for (final m in _word.allMatches(s.toLowerCase()))
    if (m[0]!.length > 3) m[0]!,
};

final _change = RegExp(r'\b(?:more|increase\w*|r[io]se|up|grew|growth|gain\w*|added|drop\w*|fell|down|decrease\w*|decline\w*|fewer|less|lost|difference|change\w*)\b', caseSensitive: false);
final _fewer = RegExp(r'\b(?:fewer|less|lower|behind|trail\w*|smaller|below|half|quarter|third)\b', caseSensitive: false);
final _together = RegExp(r'\b(?:total\w*|combined|together|altogether|in all|average\w*|averaging|avg|mean|sum|per (?:video|post|clip|item|day)|between them|collectively)\b', caseSensitive: false);

/// Whether [f], as said in [text], is what the sources reported or follows
/// from it by simple arithmetic.
bool figureBacked(Figure f, String text, List<ClaimFact> facts) {
  final named = namedFacts(text, facts), about = named.isNotEmpty || !f.derived ? named : namedFacts(text, facts, loosely: true);
  // "24,000 views for A and 12,000 for B" puts each name after its number.
  final spots = [for (final x in performanceFigures(text, bare: true)) x.at];
  final leads = named.isNotEmpty && (spots.firstOrNull ?? text.length) < named.first.at;
  final next = spots.where((x) => x > f.at).firstOrNull ?? text.length;
  final after = [for (final n in named) if (leads && n.at > f.at && n.at < next) n];
  final before = [for (final n in named) if (leads ? after.isNotEmpty && n.at == after.first.at : n.at < f.at) n.fact];
  if (f.derived) return _derived(f, text, [for (final n in about) n.fact], named.isEmpty ? [for (final n in about) if (n.at < f.at) n.fact] : before, facts);
  if (f.loose && named.isEmpty) return true;
  // A number belongs to the post named just before it.
  if (RegExp(r'\brespectively\b', caseSensitive: false).hasMatch(text) && named.length > 1) {
    final each = [for (final x in performanceFigures(text, bare: true)) if (!x.derived) x.at], i = each.indexOf(f.at);
    if (each.length == named.length && i >= 0) return named[i].fact.of(f.kind).any(f.fits);
  }
  final last = named.where((n) => n.at < f.at).lastOrNull?.at;
  final nearest = leads ? before : [for (final n in named) if (n.at == last) n.fact];
  final subjects = named.isEmpty ? facts : nearest.isEmpty ? [for (final n in named) n.fact] : nearest;
  if (subjects.any((x) => x.of(f.kind).any(f.fits))) return true;
  // How much one record changed between two periods.
  if (_change.hasMatch(text)) {
    for (final x in subjects) {
      for (final v in x.measures.entries) {
        if (sameMeasure(f.kind, v.key) && v.value.any((a) => v.value.any((b) => a > b && f.fits(a - b)))) return true;
      }
    }
  }
  final adding = _together.hasMatch(text) || RegExp(r'\bof (?:the |all |our |their )?$', caseSensitive: false).hasMatch(text.substring(0, f.at));
  if (named.length == 1 && !adding) return false;
  final pool = named.length > 1 ? [for (final n in named) n.fact] : facts;
  for (final group in {for (final x in pool) x.group}) {
    for (final kind in {for (final x in pool) ...x.measures.keys}) {
      if (!sameMeasure(f.kind, kind)) continue;
      final all = [for (final x in pool) if (x.group == group) ?x.measures[kind]?.firstOrNull]..sort((a, b) => b.compareTo(a));
      if (all.length < 2) continue;
      var sum = all.first;
      for (var i = 1; i < all.length; i++) {
        sum += all[i];
        if ((i == all.length - 1 || adding) && (f.fits(sum) || f.fits(sum / (i + 1)))) return true;
      }
      if (all.length == 2 && RegExp(r'\b(?:more|fewer|less|difference|gap|ahead|behind)\b', caseSensitive: false).hasMatch(text) && f.fits(all.first - all.last)) return true;
    }
  }
  return false;
}

bool _derived(Figure f, String text, List<ClaimFact> about, List<ClaimFact> before, List<ClaimFact> facts) {
  final said = {for (final m in _unitWord.allMatches(text)) measureOf(m[0]!)};
  final percent = f.kind == 'percent';
  bool ratio(num a, num b) {
    if (b == 0) return false;
    if (!percent) return f.fits(a / b) || a > b && f.fits((a - b) / b);
    return f.fits(a / b * 100) || f.fits((a - b).abs() / b * 100);
  }

  if (facts.any((x) => (x.measures[f.kind] ?? const []).any(f.fits))) return true;
  final own = about.isEmpty ? facts : about;
  for (final x in before.isEmpty ? facts : before) {
    final all = [for (final e in x.measures.entries) if (e.key != 'percent' && e.key != 'times') for (final v in e.value) (kind: e.key, value: v)];
    for (final a in all) {
      // A share of views is a percentage; "times" compares like with like.
      if (all.any((b) => a != b && (percent || a.kind == b.kind) && ratio(a.value, b.value))) return true;
    }
  }
  for (final group in {for (final x in own) x.group}) {
    for (final kind in {for (final x in own) ...x.measures.keys}) {
      if (said.isNotEmpty && !said.any((k) => sameMeasure(k, kind))) continue;
      final ranked = [for (final x in facts) if (x.group == group && x.measures[kind] != null) (fact: x, value: x.measures[kind]!.first)]..sort((a, b) => b.value.compareTo(a.value));
      final sum = ranked.fold<num>(0, (t, r) => t + r.value);
      // With nothing named, only the leaders can be meant.
      final mine = about.isEmpty ? ranked.take(2).toList() : [for (final r in ranked) if (about.contains(r.fact)) r];
      final others = about.length > 1 || about.isEmpty ? mine : ranked;
      // "A drew twice the views of B" is about A, the last one named before it.
      final by = RegExp(r'\bby (?:\w+ )?$', caseSensitive: false).hasMatch(text.substring(0, f.at));
      final lead = before.isEmpty || by ? mine : [for (final m in mine) if (m.fact == before.last) m];
      final either = about.isEmpty || _fewer.hasMatch(text);
      for (final a in lead) {
        if (percent && ranked.length > 1 && sum > 0 && f.fits(a.value / sum * 100)) return true;
        if (others.any((b) => b.fact != a.fact && (ratio(a.value, b.value) || either && ratio(b.value, a.value)))) return true;
      }
    }
  }
  return false;
}
