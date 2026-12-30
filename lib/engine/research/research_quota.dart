import '../../data/workspace.dart';

final class QuotaDecision {
  const QuotaDecision.granted() : reason = null, retryAt = null;
  const QuotaDecision.refused(String this.reason, DateTime this.retryAt);

  final String? reason;
  final DateTime? retryAt;
  bool get granted => reason == null;
}

/// Treg's free allowance as counted on this device, shared by every tab, role,
/// job and project. The remote balance is not known, so figures are estimates.
final class ResearchQuota {
  ResearchQuota(this.workspace, {DateTime Function()? clock})
    : clock = clock ?? DateTime.now;

  final Workspace workspace;
  final DateTime Function() clock;

  static const hourly = 50;
  static const daily = 350;

  /// One pool across every social tool.
  static const socialDaily = 200;

  /// Every other tool has its own cap and they also share one.
  static const endpointDaily = 30;
  static const otherDaily = 200;

  Map<String, dynamic> get _state =>
      workspace.data.putIfAbsent('tregQuota', () => <String, dynamic>{})
          as Map<String, dynamic>;

  /// The creator's own daily limit, when stricter than the provider's.
  int? get userDailyCap => _state['userDailyCap'] as int?;

  set userDailyCap(int? value) {
    _state['userDailyCap'] = value == null || value < 0 ? null : value;
    workspace.save();
  }

  List<Map<String, dynamic>> _calls(DateTime now) => [
    for (final row in (_state['calls'] as List? ?? const []).whereType<Map>())
      if (DateTime.tryParse('${row['at']}') case final at?
          when now.difference(at) < const Duration(hours: 1) ||
              _sameDay(at, now))
        Map<String, dynamic>.from(row),
  ];

  static bool _sameDay(DateTime a, DateTime b) {
    final x = a.toUtc(), y = b.toUtc();
    return x.year == y.year && x.month == y.month && x.day == y.day;
  }

  static DateTime nextReset(DateTime now) {
    final utc = now.toUtc();
    return DateTime.utc(utc.year, utc.month, utc.day + 1);
  }

  /// Counts one attempt, or refuses it, in a single synchronous step so calls
  /// made at the same time cannot both take the last place. Background calls
  /// may use half of each cap and leave the rest for the creator.
  QuotaDecision reserve(
    String endpoint, {
    required bool social,
    bool background = false,
  }) {
    final now = clock();
    final blocked = DateTime.tryParse(
      '${(_state['blocked'] as Map?)?[endpoint]}',
    );
    if (blocked != null && blocked.isAfter(now)) {
      return QuotaDecision.refused(
        'Treg asked to wait before this lookup.',
        blocked,
      );
    }
    final calls = _calls(now);
    final today = calls.where(
      (c) => _sameDay(DateTime.parse('${c['at']}'), now),
    );
    final recent = calls.where(
      (c) =>
          now.difference(DateTime.parse('${c['at']}')) <
          const Duration(hours: 1),
    );
    int cap(int value) => background ? value ~/ 2 : value;
    final user = userDailyCap;
    final reset = nextReset(now);
    if (recent.length >= cap(hourly)) {
      return QuotaDecision.refused(
        'The hourly free research limit is used up.',
        DateTime.parse('${recent.first['at']}').add(const Duration(hours: 1)),
      );
    }
    if (today.length >= cap(user != null && user < daily ? user : daily)) {
      return QuotaDecision.refused(
        'Today’s free research limit is used up.',
        reset,
      );
    }
    if (social) {
      if (today.where((c) => c['social'] == true).length >= cap(socialDaily)) {
        return QuotaDecision.refused(
          'Today’s shared free social limit is used up.',
          reset,
        );
      }
    } else if (today.where((c) => c['endpoint'] == endpoint).length >=
            cap(endpointDaily) ||
        today.where((c) => c['social'] != true).length >= cap(otherDaily)) {
      return QuotaDecision.refused(
        'Today’s free limit for this lookup is used up.',
        reset,
      );
    }
    _state['calls'] = [
      ...calls,
      {
        'at': now.toUtc().toIso8601String(),
        'endpoint': endpoint,
        'social': social,
        if (background) 'background': true,
      },
    ];
    workspace.save();
    return const QuotaDecision.granted();
  }

  /// Honors the provider's own retry time.
  void block(String endpoint, DateTime until) {
    _state['blocked'] = {
      ...(_state['blocked'] as Map? ?? const {}),
      endpoint: until.toUtc().toIso8601String(),
    };
    workspace.save();
  }

  ({
    int used,
    int remaining,
    int socialRemaining,
    int hourRemaining,
    DateTime resetsAt,
  })
  status() {
    final now = clock();
    final calls = _calls(now);
    final today = calls
        .where((c) => _sameDay(DateTime.parse('${c['at']}'), now))
        .toList();
    final user = userDailyCap;
    int left(int cap, int used) => used >= cap ? 0 : cap - used;
    final remaining = left(
      user != null && user < daily ? user : daily,
      today.length,
    );
    final social = left(
      socialDaily,
      today.where((c) => c['social'] == true).length,
    );
    return (
      used: today.length,
      remaining: remaining,
      socialRemaining: social < remaining ? social : remaining,
      hourRemaining: left(
        hourly,
        calls
            .where(
              (c) =>
                  now.difference(DateTime.parse('${c['at']}')) <
                  const Duration(hours: 1),
            )
            .length,
      ),
      resetsAt: nextReset(now),
    );
  }
}
