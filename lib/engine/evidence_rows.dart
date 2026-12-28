/// Reads public results from any source: when each was published, how long it
/// is, how it performed and which platform it is on. A field a source did not
/// return stays unknown; it is never guessed.
library;

typedef Span = (DateTime from, DateTime to);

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

/// The one post a detail lookup returned, for the post that was asked about.
Map? detailRow(Object? value, String id, [int depth = 0]) {
  if (depth > 5) return null;
  if (value is Map) {
    if ('${value['id'] ?? value['videoId'] ?? value['canonicalId'] ?? value['url'] ?? ''}'.contains(id)) return value;
    for (final e in value.entries) {
      if (e.key == '_evidence') continue;
      if (detailRow(e.value, id, depth + 1) case final found?) return found;
    }
  }
  if (value is List) {
    for (final x in value) {
      if (detailRow(x, id, depth + 1) case final found?) return found;
    }
  }
  return null;
}

String rowUrl(Map row) => '${row['url'] ?? row['canonicalUrl'] ?? row['permalink'] ?? row['link'] ?? ''}';
String rowKey(Map row) => rowUrl(row).isNotEmpty ? rowUrl(row) : '${row['id'] ?? row['canonicalId'] ?? row['title'] ?? row['text']}';
String rowMaker(Map row) {
  final who = row['channel'] ?? row['author'] ?? row['subreddit'] ?? '';
  return '${who is Map ? who['name'] ?? who['handle'] ?? '' : who}'.trim();
}

/// The platform a web address belongs to, or an empty string.
String networkOfUrl(String url) {
  final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
  bool on(String d) => host == d || host.endsWith('.$d');
  for (final (name, hosts) in const [
    ('youtube', ['youtube.com', 'youtu.be']),
    ('tiktok', ['tiktok.com']),
    ('reddit', ['reddit.com', 'redd.it']),
    ('instagram', ['instagram.com']),
    ('linkedin', ['linkedin.com']),
    ('x', ['x.com', 'twitter.com']),
    ('threads', ['threads.net', 'threads.com']),
    ('facebook', ['facebook.com', 'fb.watch']),
  ]) {
    if (hosts.any(on)) return name;
  }
  return '';
}

double? _seconds(Object? v) {
  if (v is num) return v.isFinite && v >= 0 ? v.toDouble() : null;
  if (v is! String || v.trim().isEmpty) return null;
  final s = v.trim(), plain = double.tryParse(s);
  if (plain != null) return plain;
  final parts = s.split(':').map(int.tryParse).toList();
  if (parts.length > 1 && !parts.contains(null)) return parts.fold<int>(0, (t, p) => t * 60 + p!).toDouble();
  final iso = RegExp(r'^PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?$').firstMatch(s);
  if (iso == null) return null;
  return (int.parse(iso[1] ?? '0') * 3600 + int.parse(iso[2] ?? '0') * 60 + int.parse(iso[3] ?? '0')).toDouble();
}

double? rowSeconds(Map row) {
  for (final k in const ['durationSec', 'durationSeconds', 'lengthSeconds', 'duration', 'length', 'durationText', 'lengthText']) {
    if (_seconds(row[k]) case final s?) return s;
  }
  return null;
}

/// True for a short vertical video, false for a longer one, null when the
/// source did not say.
bool? rowIsShort(Map row) {
  if (rowUrl(row).contains('/shorts/')) return true;
  final s = rowSeconds(row);
  return s == null || s == 0 ? null : s <= 180;
}

const _views = ['viewCount', 'views', 'view_count', 'playCount', 'plays'];
const _otherMetrics = ['score', 'likes', 'likeCount', 'upvotes', 'reactions', 'numComments'];

/// A count such as `650`, `"1.2M views"` or `"12,400"`.
num? readCount(Object? v) {
  if (v is num) return v.isFinite && v >= 0 ? v : null;
  if (v is! String) return null;
  final m = RegExp(r'^\s*(\d[\d,]*(?:\.\d+)?)\s*(k|m|b|bn|thousand|million|billion)?\b', caseSensitive: false).firstMatch(v);
  if (m == null) return null;
  final n = double.parse(m[1]!.replaceAll(',', ''));
  return n * switch (m[2]?.toLowerCase()) { 'k' || 'thousand' => 1e3, 'm' || 'million' => 1e6, 'b' || 'bn' || 'billion' => 1e9, _ => 1 };
}

/// A count under [name], on the post itself or in a list of named metrics.
num? _count(Map row, String name) {
  if (readCount(row[name]) case final n?) return n;
  final listed = row['metrics'];
  if (listed is! List) return null;
  for (final m in listed) {
    if (m is Map && m['name'] == name) return readCount(m['value']);
  }
  return null;
}

/// What a post says: its text, however the source calls it.
String rowText(Map row) => '${row['text'] ?? row['snippet'] ?? row['selftext'] ?? row['excerpt'] ?? row['description'] ?? ''}';
String rowId(Map row) => '${row['id'] ?? row['canonicalId'] ?? ''}';

/// How a post performed, by one kind of measure. Views and likes are never
/// treated as the same thing.
({String kind, num value})? rowMetric(Map row) {
  for (final k in _views) {
    if (_count(row, k) case final n?) return (kind: 'views', value: n);
  }
  for (final k in _otherMetrics) {
    if (_count(row, k) case final n?) {
      return (kind: switch (k) { 'likeCount' => 'likes', 'upvotes' => 'score', 'numComments' => 'comments', _ => k }, value: n);
    }
  }
  return null;
}

/// Every figure a source reported for a post, by what it counts.
Map<String, List<num>> rowMeasures(Map row) => {
  for (final (kind, keys) in const [
    ('views', _views),
    ('likes', ['likes', 'likeCount', 'reactions']),
    ('score', ['score', 'upvotes']),
    ('comments', ['numComments', 'comments', 'commentCount']),
    ('shares', ['shares', 'shareCount', 'reposts', 'retweets']),
    ('saves', ['saves', 'saveCount']),
    ('followers', ['subscribers', 'followers', 'subscriberCount', 'followerCount']),
  ])
    if ([for (final k in keys) ?_count(row, k)] case final all when all.isNotEmpty) kind: all,
};

const _dateKeys = [
  'publishedAt', 'postedAt', 'uploadDate', 'createdAt', 'date', 'published', 'publishedTime', 'publishedTimeText', 'timestamp', 'created_utc', 'upload_date',
];

/// The creator-local stretch of time in which a post was published. A plain
/// date covers its whole day and "3 weeks ago" covers that whole week, so a
/// vague date is not taken for an exact one.
Span? rowSpan(Map row, DateTime now, DateTime Function(DateTime) local) {
  for (final k in _dateKeys) {
    if (_span(row[k], now, local) case final s?) return s;
  }
  return null;
}

/// Whether a source gave a date that no calendar has. Such a record is broken,
/// which is not the same as one that left its date out.
bool rowDateBroken(Map row, DateTime now, DateTime Function(DateTime) local) =>
    rowSpan(row, now, local) == null && _dateKeys.any((k) => RegExp(r'^\d{4}-?\d{2}-?\d{2}').hasMatch('${row[k] ?? ''}'));

Span? _span(Object? v, DateTime now, DateTime Function(DateTime) local) {
  Span wholeDay(int y, int m, int d) => (DateTime(y, m, d), DateTime(y, m, d + 1).subtract(const Duration(microseconds: 1)));
  if (v is num) {
    if (!v.isFinite || v < 1000000000) return null;
    if (v >= 19700101 && v <= 21001231) return null;
    final at = local(DateTime.fromMillisecondsSinceEpoch((v > 100000000000 ? v : v * 1000).toInt(), isUtc: true));
    return (at, at);
  }
  if (v is! String || v.trim().isEmpty) return null;
  final s = v.trim();
  final plain = RegExp(r'^(\d{4})-?(\d{2})-?(\d{2})$').firstMatch(s);
  if (plain != null) {
    final y = int.parse(plain[1]!), m = int.parse(plain[2]!), d = int.parse(plain[3]!), day = DateTime(y, m, d);
    return day.month == m && day.day == d ? wholeDay(y, m, d) : null;
  }
  // Dart rolls 30 February, month 13 and 24:05 over into a later date.
  final parts = RegExp(r'^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2})(?::?(\d{2})(?::?(\d{2}))?)?)?').firstMatch(s);
  if (parts != null) {
    int n(int i) => int.parse(parts[i] ?? '0');
    final day = DateTime(n(1), n(2), n(3));
    if (day.month != n(2) || day.day != n(3) || n(4) > 23 || n(5) > 59 || n(6) > 59) return null;
  }
  final at = DateTime.tryParse(s);
  if (at != null) {
    // Without a zone the time is taken as the creator's own.
    final here = at.isUtc ? local(at) : at;
    return (here, here);
  }
  final here = local(now), low = s.toLowerCase();
  if (RegExp(r'\b(?:just now|moments? ago|today)\b').hasMatch(low)) return (DateTime(here.year, here.month, here.day), here);
  if (RegExp(r'\byesterday\b').hasMatch(low)) return wholeDay(here.year, here.month, here.day - 1);
  final ago = RegExp(r'\b(\d+|an?|one)\s*(seconds?|secs?|minutes?|mins?|hours?|hrs?|days?|weeks?|months?|years?|yrs?|mo|[smhdwy])\b(?:\s+ago)?').firstMatch(low);
  if (ago == null || !low.contains('ago') && !RegExp(r'^\d+\s?(?:mo|[smhdwy])$').hasMatch(low)) return null;
  final n = int.tryParse(ago[1]!) ?? 1, unit = ago[2]!;
  Span between(Duration one) => (here.subtract(one * (n + 1)), here.subtract(one * n));
  if (unit.startsWith('mo')) return between(const Duration(days: 30));
  return switch (unit[0]) {
    's' => between(const Duration(seconds: 1)),
    'm' => between(const Duration(minutes: 1)),
    'h' => between(const Duration(hours: 1)),
    'd' => wholeDay(here.year, here.month, here.day - n),
    'w' => between(const Duration(days: 7)),
    _ => between(const Duration(days: 365)),
  };
}

enum InPeriod { yes, no, unknown }

/// The time a question is about, in the creator's own calendar. "This week"
/// starts on their Monday; "the last seven days" ends now.
class AskedPeriod {
  const AskedPeriod(this.words, this._range, {this.vague = false, this.parts = const []});

  /// How to say it back, such as "this week".
  final String words;

  /// The separate periods of "last month and today".
  final List<AskedPeriod> parts;

  /// A loose word such as "lately" or "trending" gives a wide limit.
  final bool vague;
  final Span Function(DateTime now) _range;

  Span range(DateTime localNow) => _range(localNow);

  InPeriod holds(Span? published, DateTime localNow) {
    if (published == null) return InPeriod.unknown;
    if (parts.isNotEmpty) {
      final each = [for (final p in parts) p.holds(published, localNow)];
      if (each.contains(InPeriod.yes)) return InPeriod.yes;
      if (each.every((x) => x == InPeriod.no)) return InPeriod.no;
      final all = [for (final p in parts) p.range(localNow)]..sort((a, b) => a.$1.compareTo(b.$1));
      for (var i = 1; i < all.length; i++) {
        if (all[i].$1.isAfter(all[i - 1].$2)) return InPeriod.unknown;
      }
    }
    final (from, until) = range(localNow);
    final (a, b) = published;
    // Times are kept to the second, so the current second is not the future.
    final soon = localNow.add(const Duration(milliseconds: 999));
    final open = !until.isBefore(localNow);
    // Not out yet, whatever the source says.
    if (a.isAfter(soon)) return InPeriod.no;
    if (!a.isBefore(from) && (open || b.isBefore(until))) return InPeriod.yes;
    if (b.isBefore(from) || a != b && b == from || !open && !a.isBefore(until)) return InPeriod.no;
    return vague ? InPeriod.yes : InPeriod.unknown;
  }

  /// How far back a source has to look to cover the whole period.
  int daysBack(DateTime localNow) => (localNow.difference(range(localNow).$1).inHours / 24).ceil();

  static const _numbers = {'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, 'six': 6, 'seven': 7, 'eight': 8, 'nine': 9, 'ten': 10, 'twelve': 12, 'fourteen': 14, 'thirty': 30, 'couple of': 2, 'few': 3};

  static AskedPeriod? read(String text) {
    final low = text.toLowerCase();
    bool has(String p) => RegExp(p).hasMatch(low);
    DateTime dayOf(DateTime n, [int shift = 0]) => DateTime(n.year, n.month, n.day + shift);
    DateTime monday(DateTime n, [int weeks = 0]) => DateTime(n.year, n.month, n.day - (n.weekday - 1) + 7 * weeks);
    Span back(DateTime n, Duration d) => (n.subtract(d), n);
    final found = <AskedPeriod>[
      if (has(r"\btoday(?:'s)?\b|\bthis (?:morning|afternoon|evening)\b|\btonight\b")) AskedPeriod('today', (n) => (dayOf(n), dayOf(n, 1))),
      if (has(r"\byesterday(?:'s)?\b")) AskedPeriod('yesterday', (n) => (dayOf(n, -1), dayOf(n))),
      if (has(r"\bthis week(?:'s)?\b|\bthis week-?end\b|\bso far this week\b")) AskedPeriod('this week', (n) => (monday(n), monday(n, 1))),
      if (has(r"\b(?:last|previous) week(?:'s)?\b")) AskedPeriod('last week', (n) => (monday(n, -1), monday(n))),
      if (has(r"\bthis month(?:'s)?\b")) AskedPeriod('this month', (n) => (DateTime(n.year, n.month), DateTime(n.year, n.month + 1))),
      if (has(r"\b(?:last|previous) month(?:'s)?\b")) AskedPeriod('last month', (n) => (DateTime(n.year, n.month - 1), DateTime(n.year, n.month))),
      if (has(r"\bthis year(?:'s)?\b")) AskedPeriod('this year', (n) => (DateTime(n.year), DateTime(n.year + 1))),
      if (has(r"\b(?:last|previous) year(?:'s)?\b")) AskedPeriod('last year', (n) => (DateTime(n.year - 1), DateTime(n.year))),
      if (has(r'\b(?:past|last) day\b|(?<!last |past |previous )\b24 hours\b')) AskedPeriod('the last 24 hours', (n) => back(n, const Duration(hours: 24))),
      if (has(r'\bpast week\b|\bin a week\b')) AskedPeriod('the last seven days', (n) => back(n, const Duration(days: 7))),
      if (has(r'\bpast month\b')) AskedPeriod('the last 30 days', (n) => back(n, const Duration(days: 30))),
      if (has(r'\bpast year\b')) AskedPeriod('the last year', (n) => back(n, const Duration(days: 365))),
      for (final m in RegExp('\\b(?:last|past|previous|recent)?\\s*(?:a )?(\\d+|${_numbers.keys.join('|')})[ -](hours?|days?|weeks?|months?)\\b').allMatches(low))
        if (RegExp(r'\b(?:last|past|previous|recent)\b').hasMatch(m[0]!))
          if (int.tryParse(m[1]!) ?? _numbers[m[1]!] case final int n when n > 0)
            AskedPeriod('the last ${m[1]} ${m[2]}', (at) => back(at, switch (m[2]![0]) {
              'h' => Duration(hours: n),
              'd' => Duration(days: n),
              'w' => Duration(days: 7 * n),
              _ => Duration(days: 30 * n),
            })),
    ];
    if (found.length == 1) return found.single;
    if (found.length > 1) {
      // "This week against last week" needs both.
      return AskedPeriod(found.map((p) => p.words).join(' and '), (n) {
        final all = [for (final p in found) p.range(n)];
        return (
          all.map((s) => s.$1).reduce((a, b) => a.isBefore(b) ? a : b),
          all.map((s) => s.$2).reduce((a, b) => a.isAfter(b) ? a : b),
        );
      }, parts: found);
    }
    if (has(r'\blately\b|\brecent(?:ly)?\b|\bthese days\b|\bnowadays\b')) return AskedPeriod('recently', (n) => back(n, const Duration(days: 45)), vague: true);
    if (has(r'\b(?:now|current(?:ly)?|latest|newest|at the moment|trending|taken off|taking off|blowing up)\b')) return AskedPeriod('right now', (n) => back(n, const Duration(days: 90)), vague: true);
    return null;
  }
}
