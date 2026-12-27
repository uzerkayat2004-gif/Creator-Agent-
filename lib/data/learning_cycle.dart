part of 'workspace.dart';

/// Proposed, changed or rejected, produced, measured, next test. One row per
/// piece of work, so the next proposal starts from what happened last time.
extension LearningCycle on Workspace {
  List<Data> get learning => rows('learning');
  Data? cycle(String id) => learning.where((l) => l['id'] == id).firstOrNull;

  Data proposeWork({
    required String proposal,
    required String channel,
    required String format,
    String? projectId,
    String source = 'creator-manager',
    DateTime? at,
  }) {
    final row = <String, dynamic>{
      'id': id(),
      'proposal': clean(proposal),
      'channel': channel,
      'format': clean(format),
      'projectId': ?projectId,
      'source': source,
      'at': (at ?? DateTime.now()).toIso8601String(),
    };
    learning.insert(0, row);
    return row;
  }

  /// The owner's choice is final. A rejection is kept so the idea is not
  /// offered again in other words.
  void ownerDecision(
    String cycleId, {
    required String decision,
    String change = '',
    String reason = '',
    DateTime? at,
  }) {
    final row = cycle(cycleId);
    if (row == null || !const ['accepted', 'changed', 'rejected'].contains(decision)) return;
    row['decision'] = decision;
    row['decidedAt'] = (at ?? DateTime.now()).toIso8601String();
    if (clean(change).isNotEmpty) row['ownerChange'] = clean(change);
    if (clean(reason).isNotEmpty) row['ownerReason'] = clean(reason);
    row['ownerFinal'] = true;
  }

  void recordProduced(
    String cycleId, {
    required String produced,
    String? releaseId,
    num? cost,
    String costUnit = 'hours',
  }) {
    final row = cycle(cycleId);
    if (row == null) return;
    row['produced'] = clean(produced);
    if (releaseId != null) row['releaseId'] = releaseId;
    if (cost != null) {
      row['cost'] = cost;
      row['costUnit'] = costUnit;
    }
  }

  void setNextTest(String cycleId, String test) {
    final row = cycle(cycleId);
    if (row != null) row['nextTest'] = clean(test);
  }

  Data? _release(Data row) => row['releaseId'] == null
      ? null
      : releases.where((r) => r['id'] == row['releaseId']).firstOrNull;

  /// measured, measured_zero, imported, stale, pending or missing for one
  /// comparison window of a post.
  String measurementState(Data release, String window, DateTime at, {int staleDays = 30}) {
    final point = checks(release).where((p) => p['window'] == window).firstOrNull;
    if (point == null) {
      final hours = window == '24h' ? 30 : 8 * 24;
      return at.difference(publishedAt(release)).inHours > hours ? 'missing' : 'pending';
    }
    if (at.difference(DateTime.parse(point['at']).toLocal()).inDays > staleDays) return 'stale';
    if (point['source'] == 'import') return 'imported';
    return point['count'] == 0 ? 'measured_zero' : 'measured';
  }

  String measurementLabel(String state) => switch (state) {
    'measured_zero' => 'Measured: zero',
    'measured' => 'Measured',
    'imported' => 'Imported, not checked by you',
    'stale' => 'Old reading, may have changed',
    'pending' => 'Not due yet',
    _ => 'No reading taken',
  };

  /// How a post did against like posts: same channel, account and format at
  /// the same age. It reports the gap and never names a cause.
  String performanceNote(Data release, DateTime at) {
    final lines = <String>[];
    for (final window in const ['24h', '7d']) {
      final state = measurementState(release, window, at);
      final point = checks(release).where((p) => p['window'] == window).firstOrNull;
      if (point == null) {
        lines.add('$window · ${measurementLabel(state)}.');
        continue;
      }
      lines.add('$window · ${measurementLabel(state)} · ${point["count"]} ${metricLabel(release)}. ${comparePost(release, point)}');
    }
    final below = lines.any((l) => l.contains('below median'));
    if (below) {
      lines.add(
        'This number alone does not say why. Topic, title, thumbnail, timing and distribution all move it. Change one thing next time to find out.',
      );
    }
    return lines.join('\n');
  }

  /// Low reach is not proof that a title or thumbnail caused it. A cause may
  /// be stated only after a like-for-like test that changed that one thing.
  static final _cause = RegExp(
    r"\b(?:because of|due to|caused by|thanks to|fault of|blame|hurt by|killed by|is why|was why|the reason (?:is|was))\b|\b(?:title|thumbnail|cover|hook|intro)\b.{0,40}\b(?:caused|killed|hurt|tanked|ruined|cost)\b",
    caseSensitive: false,
  );
  static final _tested = RegExp(
    r'\b(?:a/?b test|tested|experiment|compared|versus|vs\.?|variant|like[- ]for[- ]like)\b',
    caseSensitive: false,
  );
  bool unsupportedCause(String text) =>
      _cause.hasMatch(text) &&
      RegExp(r'\b(views?|reach|impressions?|performance|flopp\w*|underperform\w*|numbers?|clicks?)\b', caseSensitive: false).hasMatch(text) &&
      !_tested.hasMatch(text);

  String cycleLine(Data l) {
    final release = _release(l);
    final point = release == null ? null : checks(release).firstOrNull;
    return [
      'Proposed: ${l["proposal"]}',
      if (l['decision'] != null)
        'You ${l["decision"]} it${l["ownerChange"] == null ? "" : ": ${l["ownerChange"]}"}${l["ownerReason"] == null ? "" : " (${l["ownerReason"]})"}',
      if (l['produced'] != null) 'Made: ${l["produced"]}',
      if (l['cost'] != null) 'Cost: ${l["cost"]} ${l["costUnit"]}',
      if (release != null && point != null) 'Result: ${summaryOfPost(release, point)}. ${comparePost(release, point)}',
      if (l['produced'] != null && point == null) 'Result: no reading taken',
      if (l['nextTest'] != null) 'Next test: ${l["nextTest"]}',
    ].join('. ');
  }

  static double similarity(String a, String b) {
    final x = MemoryRecords.searchWords(a).toSet(), y = MemoryRecords.searchWords(b).toSet();
    if (x.isEmpty || y.isEmpty) return 0;
    return x.intersection(y).length / min(x.length, y.length);
  }

  /// A rejected idea that this text repeats, even in other words.
  Data? rejectedBefore(String text, {String? projectId}) {
    for (final m in memoryItems) {
      if (kindOf(m) != 'rejected_idea' || m['status'] != 'active' || m['private'] == true) continue;
      if (m['projectId'] != null && m['projectId'] != projectId) continue;
      if (similarity(text, m['text'].toString()) >= 0.6) return m;
    }
    for (final l in learning) {
      if (l['decision'] != 'rejected') continue;
      if (l['projectId'] != null && l['projectId'] != projectId) continue;
      if (similarity(text, l['proposal'].toString()) >= 0.6) return l;
    }
    return null;
  }

  /// Earlier drafts and posts that pitched the same thing. Two or more means
  /// the next one needs a new fact, not new wording.
  List<Data> earlierPitches(String text, {String? projectId, double threshold = 0.5}) => [
    for (final p in rows('posts'))
      if ((projectId == null || p['projectId'] == projectId) &&
          [
            p['source'],
            p['angle'],
            ...(p['X'] as List? ?? const []).take(1),
            ...(p['LinkedIn'] as List? ?? const []).take(1),
          ].whereType<String>().any((s) => similarity(text, s) >= threshold))
        p,
  ];

  String? repeatedPitchNote(String text, {String? projectId}) {
    final earlier = earlierPitches(text, projectId: projectId);
    if (earlier.length < 2) return null;
    return 'This was already pitched ${earlier.length} times. Ask the creator for a new fact or result before drafting it again; do not reword the same pitch.';
  }

  /// When a format comes back, what it cost and what the audience said last
  /// time, with a cheaper way to try it. Shown once per format and channel.
  String? formatReturnNote(String format, String channel, {bool markShown = true}) {
    final seen = (data['formatReturnShown'] ??= <String, dynamic>{}) as Map;
    final key = '$channel|${clean(format).toLowerCase()}';
    if (seen[key] != null) return null;
    final earlier = learning
        .where((l) => l['channel'] == channel && l['format'].toString().toLowerCase() == clean(format).toLowerCase() && l['produced'] != null)
        .toList();
    if (earlier.isEmpty) return null;
    final last = earlier.first;
    final words = MemoryRecords.searchWords(format).toSet();
    final said = feedbackItems
        .where((f) => f['channel'] == channel && MemoryRecords.searchWords(f['text'].toString()).any(words.contains))
        .take(2)
        .map((f) => '“${clip(f["text"].toString(), 90)}”')
        .toList();
    if (markShown) seen[key] = now();
    final costs = earlier.where((l) => l['cost'] != null).toList();
    return [
      'You made this format ${earlier.length} time${earlier.length == 1 ? "" : "s"} before.',
      if (costs.isNotEmpty) 'Last time it cost ${costs.first["cost"]} ${costs.first["costUnit"]}.',
      if (said.isNotEmpty) 'Audience said: ${said.join(" ")}.' else 'No audience feedback was saved for it.',
      if (last['nextTest'] != null) 'A cheaper try: ${last["nextTest"]}.' else 'A cheaper try: one short version before a full production.',
      'Your call.',
    ].join(' ');
  }
}
