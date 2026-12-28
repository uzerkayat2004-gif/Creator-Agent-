part of 'workspace.dart';

/// What a piece of background work declares before it may run. Each one has
/// a purpose, a trigger, a scope, prerequisites, the actions it may take, a
/// budget, an end or recurrence, a recorded result and a way to pause it.
typedef Automation = ({
  String id,
  String name,
  String purpose,
  String trigger,
  String scope,
  String prerequisites,
  String actions,
  String budget,
  String recurrence,
  bool on,
});

const _weekdayNames = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

extension Automations on Workspace {
  bool get paused => data['allPaused'] == true;

  /// The founder check-in runs only when the creator turned it on.
  bool get eveningPrompt => data['ideaPrompt'] == true;

  Data get founderCheckIn => (data['checkIn'] ??= <String, dynamic>{}) as Data;
  int get checkInTime => (founderCheckIn['time'] as num?)?.toInt() ?? 17 * 60;

  /// At most once in this many days.
  int get checkInEvery => ((founderCheckIn['every'] as num?)?.toInt() ?? 1).clamp(1, 30);

  /// Drafting privately from verified material when the creator stays silent
  /// needs its own explicit rule.
  bool get privateDraftRule => data['privateDraftRule'] == true;

  List<Data> get creatorSchedules => rows('creatorSchedules');
  List<Data> get automationRuns => rows('automationRuns');
  Map get _held => (data['automationPaused'] ??= <String, dynamic>{}) as Map;

  List<Automation> automations() => [
    (
      id: 'morning',
      name: 'Morning check-in',
      purpose: 'One report of yesterday: the channel numbers on record, progress, blockers and one next step.',
      trigger:
          'With your first Main Chat message of the day, at whatever time that is. The weekly review joins it on ${_weekdayNames[(weeklyDay - 1) % 7]} and the monthly review from day $monthlyDay.',
      scope: 'Records saved on this device, and public posts on the topics of up to two active projects.',
      prerequisites: 'The daily brief is on, work is not paused and this device holds the workspace.',
      actions:
          'Adds one message to Main chat. Nothing is drafted, sent or posted.',
      budget: 'One a day. No AI use.',
      recurrence: 'Daily until you turn it off.',
      on: dailyEnabled,
    ),
    (
      id: 'evening',
      name: 'Evening prompt',
      purpose: 'Asks for one real moment from the day, or offers one idea that has evidence behind it.',
      trigger: '${checkInEvery == 1 ? 'Every day' : 'At most every $checkInEvery days'} from ${clockLabel(checkInTime)}, your local time, outside quiet hours.',
      scope: 'Audience requests, saved lessons and work finished in the last two days. Your profile goals guide the wording and are never used as an event.',
      prerequisites: 'You turned the evening prompt on and work is not paused.',
      actions: privateDraftRule
          ? 'Adds one message to Main chat. If you do not answer, saves one private draft from a story you saved earlier. A topic you chose may also be looked up with a free search. Nothing is posted.'
          : 'Adds one message to Main chat. Nothing is drafted, saved as a story or posted.',
      budget: 'One a day. No AI use.',
      recurrence: 'Daily until you turn it off.',
      on: eveningPrompt,
    ),
    (
      id: 'alerts',
      name: 'Deadlines, blockers and post reviews',
      purpose: 'Tells you once about a task that is due, a clip a project is waiting for, a decision after a restart and a post due for its 24 hour or seven day review.',
      trigger: 'When one of these becomes due, outside quiet hours.',
      scope: 'Tasks, open projects and the posts you track.',
      prerequisites: 'Local alerts are on and work is not paused.',
      actions: 'Adds one message to Main chat that lists what is new. Changes nothing else.',
      budget: 'One message for everything that came due together. No AI use.',
      recurrence: 'Each item once a day at most.',
      on: localAlerts,
    ),
    (
      id: 'retry',
      name: 'Retry after a limit',
      purpose: 'Sends your last message again once a usage limit has passed.',
      trigger: 'The time the provider gave, when you asked to wait.',
      scope: 'The one chat and message you chose.',
      prerequisites: 'Same model, your AI is connected, the message is still your last one and it has no answer yet.',
      actions: 'Sends that message once.',
      budget: 'One attempt, within twelve hours.',
      recurrence: 'Once.',
      on: ((data['waitingRetry'] as Map?) ?? const {}).isNotEmpty,
    ),
    for (final s in creatorSchedules.where((s) => s['kind'] == 'monitor'))
      (
        id: 'schedule:${s["id"]}',
        name:
            'Watch · ${[s["topic"], ...(s["channels"] is List ? s["channels"] as List : const [])].map((v) => '${v ?? ''}').where((v) => v.isNotEmpty).join(' · ')}',
        purpose: 'Looks for new public videos on this topic or channel.',
        trigger:
            '${s["cadence"] == 'weekly' ? 'Every week' : 'Every day'} at ${clockLabel((s["minute"] as num?)?.toInt() ?? 0)}, your local time, while the app is open.',
        scope:
            'Public YouTube results for ${find('${s["projectId"]}')?["name"] ?? "its project"}.',
        prerequisites:
            'The project is open, its Researcher is on and work is not paused.',
        actions: s['delivery'] == 'notify'
            ? 'Saves new results and tells you once about recent ones, outside its quiet hours.'
            : 'Saves new results for your next brief.',
        budget:
            'At most ${s["callBudget"] ?? 4} public lookups a check. No AI use.',
        recurrence: 'Repeats until you pause or remove it.',
        on: s['enabled'] == true,
      ),
    for (final s in creatorSchedules.where(
      (s) => s['kind'] != 'monitor' && s['minute'] is num,
    ))
      (
        id: 'schedule:${s["id"]}',
        name: '${s["name"]}',
        purpose: 'Sends the prompt you scheduled to your AI.',
        trigger:
            '${s["cadence"]} at ${clockLabel((s["minute"] as num).toInt())}, your local time.',
        scope: s['thread'] == 'home'
            ? 'Main chat.'
            : 'The chat of ${find('${s["thread"]}'.split('/').first)?["name"] ?? "its project"}.',
        prerequisites: 'Same model and account as when you scheduled it, your AI is connected, the project is open and the chat is free.',
        actions: 'One AI turn in that chat with the tools that chat already has. Posting still needs your approval.',
        budget:
            'One turn per occurrence. Not run later than ${Automations.lateLimit.inHours} hours after its time.',
        recurrence: s['cadence'] == 'Once'
            ? 'Once, on or after ${s["firstDay"]}.'
            : '${s["cadence"]} until you pause or delete it.',
        on: s['enabled'] == true,
      ),
    for (final r in routines)
      (
        id: 'routine:${r["id"]}',
        name: '${r["name"]}',
        purpose: 'Sends the routine prompt you saved to your AI.',
        trigger:
            'Schedule ${r["schedule"]} (${r["timeZone"]}), while the app is open.',
        scope: r['projectId'] == null
            ? 'Main chat.'
            : 'The ${roles[((r["role"] as num?)?.toInt() ?? 0) % roles.length]} chat of ${find(r["projectId"])?["name"] ?? "its project"}.',
        prerequisites: 'Same model and account as when it first ran, your AI is connected and the project is open.',
        actions: 'One AI turn in that chat with the tools that chat already has. Posting still needs your approval.',
        budget:
            'At most ${routineBudget(r)} turns a day. A missed time is not run late.',
        recurrence: r['until'] == null
            ? 'Repeats until you pause it.'
            : 'Repeats until ${r["until"]}.',
        on: r['enabled'] == true,
      ),
  ];

  /// A scheduled turn is not sent later than this after its time.
  static const lateLimit = Duration(hours: 2);

  static int routineBudget(Data r) =>
      ((r['maxPerDay'] as num?)?.toInt() ?? 6).clamp(1, 48);

  Automation? automation(String id) =>
      automations().where((a) => a.id == id).firstOrNull;

  /// Pauses one automation, for good or until a time.
  void pauseAutomation(String id, {DateTime? until}) {
    final target = _target(id);
    if (target != null) {
      target['enabled'] = false;
      target['pausedReason'] = 'Paused by owner';
      if (id.startsWith('schedule:')) target['status'] = 'Paused by you';
    } else {
      _held[id] = until?.toIso8601String() ?? 'on';
    }
    recordAudit(
      actor: 'creator',
      action: 'automation_paused',
      outcome: 'ok',
      detail: id,
    );
    save();
  }

  void resumeAutomation(String id) {
    final target = _target(id);
    if (target != null) {
      target['enabled'] = true;
      target.remove('pausedReason');
      target.remove('pausedCause');
      if (id.startsWith('schedule:')) target['status'] = 'Scheduled';
    } else {
      _held.remove(id);
    }
    recordAudit(
      actor: 'creator',
      action: 'automation_resumed',
      outcome: 'ok',
      detail: id,
    );
    save();
  }

  Data? _target(String id) {
    final at = id.indexOf(':');
    if (at < 0) return null;
    final list = id.startsWith('schedule:') ? creatorSchedules : routines;
    return list.where((r) => r['id'] == id.substring(at + 1)).firstOrNull;
  }

  /// Why this automation may not act now, or null when it may. Pause All
  /// comes first, so nothing routine gets past it.
  String? heldReason(String id, DateTime time, {bool quiet = true}) {
    if (paused) return 'Paused with all work';
    final a = automation(id);
    if (a == null) return 'No longer exists';
    final hold = _held[id];
    if (hold == 'on') return 'Paused by you';
    final until = DateTime.tryParse('$hold');
    if (until != null) {
      if (until.isAfter(time)) {
        return 'Snoozed until ${day(until)} ${clock(until.toIso8601String())}';
      }
      _held.remove(id);
    }
    if (!a.on) return 'Turned off';
    if (quiet && inQuietHours(time)) return 'Waiting for quiet hours to end';
    return null;
  }

  /// Records what one run was triggered by, what it checked, what it changed,
  /// what remains and why the creator is needed. The same occurrence is
  /// recorded once, so a repeated callback adds nothing.
  bool logAutomation(
    String id, {
    required String occurrence,
    required DateTime at,
    required String trigger,
    required String checked,
    required String changed,
    String remains = '',
    String owner = '',
    String outcome = 'done',
  }) {
    final runs = automationRuns;
    if (runs.any(
      (r) =>
          r['automation'] == id &&
          r['occurrence'] == occurrence &&
          r['outcome'] == outcome,
    )) {
      return false;
    }
    runs.insert(0, {
      'automation': id,
      'name': automation(id)?.name ?? id,
      'occurrence': occurrence,
      'at': at.toIso8601String(),
      'trigger': trigger,
      'checked': checked,
      'changed': changed,
      'remains': remains,
      'owner': owner,
      'outcome': outcome,
    });
    if (runs.length > 200) runs.removeRange(200, runs.length);
    return true;
  }

  Data? lastRun(String id) =>
      automationRuns.where((r) => r['automation'] == id).firstOrNull;

  /// The report built this morning, reused when the creator asks for the brief
  /// the same day. Without one, a fresh brief is built.
  String todayReport(DateTime time) {
    final kept = data['dailyReport'];
    final local = creatorLocal(time);
    if (kept is Map &&
        kept['day'] == day(local) &&
        '${kept["body"] ?? ""}'.isNotEmpty) {
      return '${kept["body"]}';
    }
    return brief(local);
  }

  /// The end of a report: what is blocked, then one next step and its reason.
  List<String> reportTail(DateTime time) {
    final blocked = attention(time)
        .where(
          (a) => const [
            'approval',
            'goal',
            'input',
            'incident',
            'decision',
          ].contains(a.key.split('-').first),
        )
        .toList();
    final step = rankedSteps(time).firstOrNull;
    return [
      if (blocked.isNotEmpty) '\n### Blocked · ${blocked.length}',
      for (final a in blocked.take(3)) '- ${a.title}',
      '\n### Next action\n${step?.say ?? NextSteps.noStep}',
      if (step != null) 'Why · ${step.why.join(' ')}',
    ];
  }
}
