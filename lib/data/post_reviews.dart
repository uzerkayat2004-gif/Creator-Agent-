part of 'workspace.dart';

/// A post's cumulative observations must never be added to channel daily totals.
extension PostReviews on Workspace {
  List<Data> get releases => rows('releases');

  Data trackRelease({
    required String title,
    required String channel,
    required String account,
    required String format,
    required DateTime published,
    DateTime? asOf,
  }) {
    if (!channels.contains(channel) ||
        clean(title).isEmpty ||
        clean(account).isEmpty ||
        clean(format).isEmpty ||
        published.isAfter(asOf ?? DateTime.now())) {
      throw const FormatException(
        'Check the title, account and publication time.',
      );
    }
    final stamp = published.toUtc().toIso8601String();
    final same = releases
        .where(
          (r) =>
              r['channel'] == channel &&
              r['account'] == clean(account) &&
              r['title'] == clean(title) &&
              r['published'] == stamp,
        )
        .firstOrNull;
    if (same != null) return same;
    final item = <String, dynamic>{
      'id': id(),
      'title': clean(title),
      'channel': channel,
      'account': clean(account),
      'format': clean(format),
      'published': stamp,
      'checks': <Data>[],
    };
    releases.add(item);
    releases.sort((a, b) => b['published'].compareTo(a['published']) as int);
    return item;
  }

  List<Data> checks(Data r) => (r['checks'] as List).cast<Data>();
  DateTime publishedAt(Data r) => DateTime.parse(r['published']).toLocal();
  static String ageWindow(Duration age) {
    final minutes = age.inMinutes;
    if (minutes >= 18 * 60 && minutes <= 30 * 60) return '24h';
    if (minutes >= 6 * 1440 && minutes <= 8 * 1440) return '7d';
    return 'other';
  }

  void observeRelease(
    Data r, {
    required DateTime observed,
    required int count,
    int? responses,
    double? viewed,
    String lesson = '',
    DateTime? asOf,
    bool imported = false,
  }) {
    if (observed.isBefore(publishedAt(r)) ||
        observed.isAfter(asOf ?? DateTime.now())) {
      throw const FormatException(
        'Observation must be between publication and now.',
      );
    }
    if (count < 0 ||
        (responses != null && responses < 0) ||
        (viewed != null && (!viewed.isFinite || viewed < 0))) {
      throw const FormatException('Use non-negative numbers.');
    }
    final window = ageWindow(observed.difference(publishedAt(r)));
    final point = <String, dynamic>{
      'window': window,
      'at': observed.toUtc().toIso8601String(),
      'count': count,
      'responses': ?responses,
      'viewed': ?viewed,
      'lesson': clean(lesson),
      'source': imported ? 'import' : 'manual',
    };
    final points = checks(r);
    points.removeWhere((v) => v['at'] == point['at']);
    points.add(point);
    points.sort((a, b) => b['at'].compareTo(a['at']) as int);
  }

  String metricLabel(Data r) =>
      r['channel'] == 'YouTube' ? 'views' : 'impressions';
  List<int> baseline(Data r, Data point) {
    if (point['window'] == 'other') return [];
    final values = <int>[];
    for (final other in releases) {
      if (!publishedAt(other).isBefore(publishedAt(r)) ||
          other['channel'] != r['channel'] ||
          other['account'] != r['account'] ||
          other['format'] != r['format']) {
        continue;
      }
      final prior = checks(other)
          .where(
            (p) =>
                p['window'] == point['window'] &&
                !DateTime.parse(p['at']).isAfter(DateTime.parse(point['at'])),
          )
          .firstOrNull;
      if (prior != null) values.add(prior['count']);
      if (values.length == 10) break;
    }
    return values..sort();
  }

  String comparePost(Data r, Data p) {
    final values = baseline(r, p);
    if (p['window'] == 'other') {
      return 'Outside the 24h and 7d comparison windows.';
    }
    if (values.length < 3) {
      return '${values.length}/3 earlier matches. Too few to compare yet.';
    }
    final mid = values.length ~/ 2;
    final median = (values[mid] + values[(values.length - 1) ~/ 2]) / 2;
    final delta = p['count'] - median;
    final direction = delta == 0
        ? 'At median'
        : median == 0
        ? '${p['count']} above zero median'
        : '${(100 * delta.abs() / median).toStringAsFixed(1)}% ${delta > 0 ? "above" : "below"} median';
    return '$direction · ${median.toStringAsFixed(median == median.round() ? 0 : 1)} ${metricLabel(r)} across ${values.length} prior matches.';
  }

  String summaryOfPost(Data r, Data p) {
    final t = DateTime.parse(p['at']).toLocal();
    return '${p["window"] == "other" ? "Snapshot" : p["window"]} · ${p["count"]} ${metricLabel(r)}'
        '${p["responses"] == null ? "" : " · ${p["responses"]} responses"}'
        '${p["viewed"] == null ? "" : " · ${p["viewed"]}% viewed"} · ${day(t)} ${clock(t.toIso8601String())}';
  }

  ({String label, DateTime? at, bool due}) nextCheck(Data r, DateTime time) {
    final age = time.difference(publishedAt(r));
    final points = checks(r);
    for (final h in [24, 168]) {
      final window = h == 24 ? '24h' : '7d';
      if (points.any((p) => p['window'] == window)) continue;
      if (age.inMinutes > (h == 24 ? 30 * 60 : 8 * 1440)) continue;
      final at = publishedAt(r).add(Duration(hours: h));
      return (label: window, at: at, due: !at.isAfter(time));
    }
    return (
      label: points.any((p) => p['window'] == '7d')
          ? 'Reviewed'
          : 'Window closed',
      at: null,
      due: false,
    );
  }

  List<Data> dueChecks(DateTime time) =>
      releases.where((r) => nextCheck(r, time).due).toList()..sort(
        (a, b) => nextCheck(a, time).at!.compareTo(nextCheck(b, time).at!),
      );

  String evidenceSummary({
    String? channel,
    DateTime? asOf,
    DateTime? from,
    int limit = 4,
  }) {
    final time = asOf ?? DateTime.now();
    final lines = <String>[];
    for (final r in releases) {
      if (channel != null && r['channel'] != channel) continue;
      final p = checks(r)
          .where((v) => !DateTime.parse(v['at']).isAfter(time))
          .firstOrNull;
      if (p == null ||
          (from != null && DateTime.parse(p["at"]).isBefore(from))) {
        continue;
      }
      lines.add(
        '${r["channel"]} · ${r["format"]} · ${clip(r["title"], 60)}\n${summaryOfPost(r, p)}\n${comparePost(r, p)}'
        '${p["lesson"] == "" ? "" : "\nCreator note: ${clip(p["lesson"], 140)}"}',
      );
      if (lines.length >= limit) break;
    }
    return lines.join('\n');
  }

  String nextAction(DateTime time) {
    final due = dueChecks(time);
    final filmingTomorrow = tasks.where((t) {
      if (t['done'] == true || t['due'] == null) return false;
      return t['due'].toString() == day(time.add(const Duration(days: 1))) &&
          t['text'].toString().toLowerCase().contains('film');
    }).firstOrNull;
    if (filmingTomorrow != null && pendingApprovals.isNotEmpty) {
      return 'Filming is due tomorrow. Clear the script approval before starting another project.';
    }
    if (pendingApprovals.isNotEmpty) {
      return 'Review the pending ${pendingApprovals.first["action"]} decision in Activity.';
    }
    if (due.isNotEmpty) {
      return 'Log the ${nextCheck(due.first, time).label} results for “${clip(due.first["title"], 54)}” in Channel review → Posts.';
    }
    final feedback = feedbackItems
        .where((f) => f['status'] == 'open')
        .firstOrNull;
    if (feedback != null) {
      return 'Check this ${feedback["channel"]} audience ${feedback["kind"]} before planning another post — ${clip(feedback["text"], 95)}';
    }
    if (active.where((p) => p['backlog'] != true).length >= 3) {
      return 'Three productions already fill the available time. Improve one of them before opening a fourth.';
    }
    if (tasks.any((t) => t['done'] != true)) {
      return 'Start with ${tasks.firstWhere((t) => t["done"] != true)["text"]}.';
    }
    return 'Track your latest published post in Channel review → Posts to compare it at 24 hours and seven days.';
  }
}
