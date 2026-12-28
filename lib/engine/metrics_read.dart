/// A saved-results lookup in either of the two shapes the app returns: channel
/// totals for Main Chat, or anonymized item rows for a project's approved
/// account. Anything that is not a well-formed record is counted, not trusted.
class MetricsRead {
  const MetricsRead._(this.totals, this.items, {required this.unreadable, required this.missing, required this.stale, required this.windowDays, this.latest});

  /// Channel name to its total. Zero is a result; an absent total is not here.
  final Map<String, ({num total, String unit, num recordedDays, num missingDays, String? lastDay})> totals;
  final List<({String item, String format, num metric, String unit, DateTime observedAt})> items;

  /// Channels asked for that have no numbers in the window.
  final List<String> missing;
  final int unreadable, stale, windowDays;
  final DateTime? latest;

  bool get recorded => totals.isNotEmpty || items.isNotEmpty;
  Set<String> get units => {for (final t in totals.values) t.unit, for (final i in items) i.unit};

  /// Every figure an answer may repeat.
  List<num> get figures => [for (final t in totals.values) t.total, for (final i in items) i.metric];

  static const _units = {'views', 'impressions', 'seconds', 'minutes', 'hours', 'engagements', 'likes', 'comments', 'shares', 'saves', 'plays', 'followers', 'subscribers', 'clicks', 'percent'};

  /// Sums that mean something: one measure at a time.
  List<num> get sums => [
    for (final u in units)
      if ([for (final t in totals.values) if (t.unit == u) t.total, for (final i in items) if (i.unit == u) i.metric] case final all when all.length > 1) ...[
        all.reduce((a, b) => a + b),
        all.reduce((a, b) => a + b) / all.length,
      ],
  ];

  static num? _number(Object? v) => v is num && v.isFinite && v >= 0 ? v : null;

  static MetricsRead parse(Map<String, dynamic> result, {required DateTime now, int days = 7}) {
    final review = result['review'];
    final totals = <String, ({num total, String unit, num recordedDays, num missingDays, String? lastDay})>{};
    final items = <({String item, String format, num metric, String unit, DateTime observedAt})>[];
    final missing = <String>[];
    var unreadable = 0, stale = 0, window = days;
    DateTime? latest;

    if (result['windowDays'] case final int w when w > 0) window = w;
    if (review is Map && review['windowDays'] is int) window = review['windowDays'] as int;
    final channels = switch (review) {
      {'channels': final Map m} => m,
      final Map m => m,
      _ => result['channels'] is Map ? result['channels'] as Map : const {},
    };
    for (final e in channels.entries) {
      final row = e.value;
      if (row is! Map) continue;
      final total = _number(row['total']);
      if (total == null) {
        row['total'] == null ? missing.add('${e.key}') : unreadable++;
        continue;
      }
      totals['${e.key}'] = (
        total: total,
        unit: '${row['unit'] ?? 'views'}',
        recordedDays: _number(row['recordedDays']) ?? 0,
        missingDays: _number(row['missingDays']) ?? 0,
        lastDay: row['lastRecordedDay'] as String?,
      );
    }

    final rows = review is List ? review : result['records'] ?? result['metrics'];
    if (rows is List) {
      final from = now.toUtc().subtract(Duration(days: window, hours: 24));
      var absent = 0;
      for (final row in rows) {
        final unit = row is Map ? row['units'] ?? row['unit'] : null;
        final seen = row is Map ? DateTime.tryParse('${row['observedAt'] ?? row['day']}') : null;
        if (row is! Map || !_units.contains('$unit'.toLowerCase()) || seen == null) {
          unreadable++;
          continue;
        }
        final value = row['metric'] ?? row['value'] ?? row['count'];
        if (row['missingData'] == true || value == null) {
          absent++;
          continue;
        }
        final metric = _number(value);
        if (metric == null || seen.isAfter(now.add(const Duration(days: 1)))) {
          unreadable++;
          continue;
        }
        if (latest == null || seen.isAfter(latest)) latest = seen;
        if (seen.toUtc().isBefore(from)) {
          stale++;
          continue;
        }
        items.add((item: '${row['item'] ?? 'item'}', format: '${row['format'] ?? ''}', metric: metric, unit: '$unit'.toLowerCase(), observedAt: seen));
      }
      if (absent > 0) missing.add('$absent item${absent == 1 ? '' : 's'}');
    }
    return MetricsRead._(totals, items, unreadable: unreadable, missing: missing, stale: stale, windowDays: window, latest: latest);
  }

  /// What the creator should know about these figures, in plain words.
  List<String> get gaps => [
    if (!recorded && stale > 0)
      'saved results for this period; the newest are from ${latest!.toIso8601String().substring(0, 10)}'
    else if (!recorded)
      'saved results for this period',
    if (recorded && missing.isNotEmpty) 'numbers for ${missing.join(', ')}, which are missing and not zero',
    if (recorded && stale > 0) '$stale older figure${stale == 1 ? '' : 's'} from before this period, left out',
    if (unreadable > 0) '$unreadable saved record${unreadable == 1 ? '' : 's'} that could not be read',
    if (units.length > 1) 'one combined total, because ${units.join(' and ')} are different measures',
  ];
}
