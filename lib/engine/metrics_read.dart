import 'claim_figures.dart';

/// A saved-results lookup in either of the two shapes the app returns: channel
/// totals for Main Chat, or anonymized item rows for a project's approved
/// account. Anything that is not a well-formed record is counted, not trusted.
class MetricsRead {
  const MetricsRead._(this.totals, this.items, {required this.unreadable, required this.missing, required this.stale, required this.windowDays, this.latest, this.wider, this.unknown = const []});

  /// Channel name to its total. Zero is a result; an absent total is not here.
  final Map<String, ({num total, String unit, num recordedDays, num missingDays, String? lastDay, num? prior})> totals;
  final List<({String item, String format, num metric, String unit, DateTime observedAt})> items;

  /// Channels asked for that have no numbers in the window.
  final List<String> missing;
  final int unreadable, stale, windowDays;
  final DateTime? latest;

  /// Days covered by a channel total that spans more than was asked.
  final int? wider;

  /// Items that came back without a number.
  final List<String> unknown;

  bool get recorded => totals.isNotEmpty || items.isNotEmpty;
  Set<String> get units => {for (final t in totals.values) t.unit, for (final i in items) i.unit};

  /// Every figure an answer may repeat.
  List<num> get figures => [for (final t in totals.values) t.total, for (final i in items) i.metric];

  static const _units = {'views', 'impressions', 'seconds', 'minutes', 'hours', 'engagements', 'likes', 'comments', 'shares', 'saves', 'plays', 'followers', 'subscribers', 'clicks', 'percent'};

  /// The same figures by channel or item, for checking what a reply says.
  List<ClaimFact> get facts => [
    for (final e in totals.entries)
      ClaimFact(names: [e.key], measures: {e.value.unit: [e.value.total, ?e.value.prior, if (e.value.recordedDays > 0) e.value.total / e.value.recordedDays]}),
    for (final i in items) ClaimFact(names: [i.item], measures: {i.unit: [i.metric]}),
    for (final name in unknown)
      if (!items.any((i) => i.item == name)) ClaimFact(names: [name]),
  ];

  static num? _number(Object? v) => v is num && v.isFinite && v >= 0 ? v : null;

  static MetricsRead parse(Map<String, dynamic> result, {required DateTime now, int days = 7, int? within, DateTime Function(DateTime)? toLocal}) {
    // A reading stamped later today is today's; one from tomorrow is not real.
    final here = (toLocal ?? (at) => at.toLocal())(now), tomorrow = DateTime.utc(here.year, here.month, here.day + 1);
    bool ahead(DateTime at) {
      final day = at.isUtc ? (toLocal ?? (at) => at.toLocal())(at) : at;
      return !DateTime.utc(day.year, day.month, day.day).isBefore(tomorrow);
    }

    final review = result['review'];
    final totals = <String, ({num total, String unit, num recordedDays, num missingDays, String? lastDay, num? prior})>{};
    final items = <({String item, String format, num metric, String unit, DateTime observedAt})>[];
    final missing = <String>[];
    final unknown = <String>[];
    var unreadable = 0, stale = 0, window = days;
    DateTime? latest;

    if (result['windowDays'] case final int w when w > 0) window = w;
    if (review is Map && review['windowDays'] is int) window = review['windowDays'] as int;
    // A wider read than the creator asked about does not widen the answer.
    final wider = within != null && window > within ? window : null;
    final channels = switch (review) {
      {'channels': final Map m} => m,
      final Map m => m,
      _ => result['channels'] is Map ? result['channels'] as Map : const {},
    };
    for (final e in channels.entries) {
      final row = e.value;
      if (row is! Map) continue;
      final total = _number(row['total']);
      if (row['missingData'] == true || total == null) {
        row['missingData'] == true || row['total'] == null ? missing.add('${e.key}') : unreadable++;
        continue;
      }
      final unit = row['unit'] ?? 'views', last = row['lastRecordedDay'];
      final lastAt = last is String ? DateTime.tryParse(last) : null;
      if (unit is! String || !_units.contains(unit.toLowerCase()) || last != null && lastAt == null || lastAt != null && ahead(lastAt)) {
        unreadable++;
        continue;
      }
      if (lastAt != null && (latest == null || lastAt.isAfter(latest))) latest = lastAt;
      if (lastAt != null && lastAt.isBefore(now.subtract(Duration(days: window + 2)))) {
        stale++;
        continue;
      }
      totals['${e.key}'] = (
        total: total,
        unit: unit.toLowerCase(),
        recordedDays: _number(row['recordedDays']) ?? 0,
        missingDays: _number(row['missingDays']) ?? 0,
        lastDay: last as String?,
        prior: _number(row['priorWindowTotal']),
      );
    }

    final rows = review is List ? review : result['records'] ?? result['metrics'];
    if (rows is List) {
      final from = now.toUtc().subtract(Duration(days: wider == null ? window : within!, hours: 24));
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
          if (row['item'] != null) unknown.add('${row['item']}');
          continue;
        }
        final metric = _number(value);
        if (metric == null || ahead(seen)) {
          unreadable++;
          continue;
        }
        if (latest == null || seen.isAfter(latest)) latest = seen;
        if (seen.toUtc().isBefore(from)) {
          stale++;
          continue;
        }
        // A later reading of the same item replaces the earlier one.
        final name = '${row['item'] ?? 'item'}', kind = '$unit'.toLowerCase();
        final again = row['item'] == null ? -1 : items.indexWhere((x) => x.item == name && x.unit == kind);
        if (again >= 0 && !items[again].observedAt.isBefore(seen)) continue;
        if (again >= 0) items.removeAt(again);
        items.add((item: '${row['item'] ?? 'item'}', format: '${row['format'] ?? ''}', metric: metric, unit: '$unit'.toLowerCase(), observedAt: seen));
      }
      if (absent > 0) missing.add('$absent item${absent == 1 ? '' : 's'}');
    }
    return MetricsRead._(totals, items, unreadable: unreadable, missing: missing, stale: stale, windowDays: window, latest: latest, wider: totals.isEmpty ? null : wider, unknown: unknown);
  }

  /// What the creator should know about these figures, in plain words.
  List<String> get gaps => [
    if (!recorded && stale > 0)
      'saved results for this period; the newest are from ${latest!.toIso8601String().substring(0, 10)}'
    else if (!recorded)
      'saved results for this period',
    if (wider != null) 'the exact period you asked about; this total covers the last $wider days',
    if (recorded && missing.isNotEmpty) 'numbers for ${missing.join(', ')}, which are missing and not zero',
    if (recorded && stale > 0) '$stale older figure${stale == 1 ? '' : 's'} from before this period, left out',
    if (unreadable > 0) '$unreadable saved record${unreadable == 1 ? '' : 's'} that could not be read',
    if (units.length > 1) 'one combined total, because ${units.join(' and ')} are different measures',
  ];
}
