part of 'agent_controller.dart';

/// How a reply ended and what became of its last change are separate facts.
/// These keep the second one on the reply, so "Stopped" never reads as
/// "nothing happened".
extension ChangeOutcome on AgentController {
  /// Evidence for [RunStore.recover]: a workspace change carries its step's
  /// mark in the same save, so the mark tells whether it was saved.
  bool? _savedChange(String stepId, String tool) {
    final marks = workspace.data[openStepsKey];
    if (savedWithWorkspace.contains(tool)) return marks is Map && marks.containsKey(stepId);
    final intent = runs.intentOf(stepId);
    return intent == null ? null : changeEvidence(tool, intent);
  }

  Data? _replyOf(String thread, String run) =>
      workspace.messages(thread).where((m) => m['record'] == run && m['me'] != true).firstOrNull;

  void _setChange(Data? reply, String tool, StepState state) {
    if (reply == null) return;
    final what = humanizeToolName(tool);
    reply['changeState'] = switch (state) {
      StepState.running => 'checking',
      StepState.done => 'done',
      StepState.failed => 'notDone',
      StepState.unknown => 'unknown',
    };
    reply['changeNote'] = switch (state) {
      StepState.running => 'Checking previous result: "$what" was still under way when this ended.',
      StepState.done => '"$what" finished. Retry will not do it a second time.',
      StepState.failed => '"$what" did not happen. Retry is safe.',
      StepState.unknown =>
        '"$what" may or may not have happened. Check it before you retry.',
    };
  }

  /// Called when a run ends: says so if a change of it is still unsettled.
  void _noteOpenChanges(String thread, String run) {
    final open = runs.openChanges(run);
    if (open.isEmpty) return;
    _setChange(_replyOf(thread, run), open.last.tool, open.last.state);
  }

  /// A tool answered after its reply had already ended.
  void _noteLateResult(ActiveThreadRun run, String tool, Map<String, dynamic> result) {
    final record = run.record;
    if (record == null || toolCatalog[tool]?.changes != true || result['checking'] == true) return;
    // A hand-off that did not finish is reported by the specialist's own chat.
    if (tool == 'ca_delegate_to_role' && result['ok'] != true) return;
    _setChange(
      _replyOf(run.threadKey, record),
      tool,
      result['outcomeUnknown'] == true
          ? StepState.unknown
          : result['ok'] == true ? StepState.done : StepState.failed,
    );
    workspace.save();
  }

  /// After a restart: what evidence showed about each change that was cut off.
  void _noteRecovered() {
    for (final change in runs.settled) {
      _setChange(_replyOf(change.thread, change.run), change.tool, change.state);
    }
  }

  /// Stopping a reply also stops the work it handed to other roles.
  void _stopChildren(String? run) {
    if (run == null) return;
    for (final child in runs.openChildren(run)) {
      if (_activeRuns[child.thread]?.record == child.id) unawaited(cancelRun(child.thread));
    }
  }

  /// The request id of a hand-off: the same for a retry of the same parent
  /// request, so the specialist's finished steps are found instead of redone.
  String _childRequest(String parentRun, String toThread, String instruction) {
    final parent = runs.find(parentRun)!;
    final key = '${parent.requestId}|$toThread|${contentHash(instruction)}';
    final n = _handedOn['$parentRun|$key'] = (_handedOn['$parentRun|$key'] ?? 0) + 1;
    return 'del-${contentHash('$key|$n')}';
  }

  /// What an earlier attempt of the same hand-off already settled, or null
  /// when it should be sent (again).
  Map<String, dynamic>? _earlierHandOff(String childRequest, String toThread, int roleIndex) {
    final before = runs.latest(childRequest);
    if (before == null) return null;
    if (before.state == RunState.completed) {
      final reply = _replyOf(toThread, before.id);
      return {
        'ok': true,
        'alreadyDone': true,
        'threadKey': toThread,
        'role': roles[roleIndex],
        'status': 'completed',
        'reply': '${reply?['body'] ?? ''}',
      };
    }
    if (!before.state.ended || before.uncertain || runs.openChanges(before.id).isNotEmpty) {
      return {
        'ok': false,
        'outcomeUnknown': true,
        'threadKey': toThread,
        'error': '${roles[roleIndex]} was interrupted during a change in an earlier attempt. '
            'Tell the creator to check that chat. It is not handed on again automatically.',
      };
    }
    return null;
  }
}
