part of 'agent_controller.dart';

/// Runs what a linked phone asked for, on this PC, under the same rules as a
/// message typed here.
///
/// The phone's message id is the request id everywhere: in the shared record,
/// in the run store, on the chat message and on the reply. The run store owns
/// the outcome; the shared record only says where the request is in the queue.
extension PhoneRequests on AgentController {
  /// The chat a phone may address: Main Chat, or a role of an open project.
  ({Data? project, int role})? _phoneTarget(String thread) {
    if (thread == 'home') return (project: null, role: 0);
    final match = RegExp(r'^([^/]+)/(\d{1,2})$').firstMatch(thread);
    final project = match == null ? null : workspace.find(match.group(1));
    final role = match == null ? -1 : int.parse(match.group(2)!);
    if (project == null || project['closed'] == true || role >= roles.length ||
        (workspace.data['migrationState'] as Map?)?['status'] == 'completed' &&
            isHistoricalSpecialistThread(workspace, thread)) {
      return null;
    }
    return (project: project, role: role);
  }

  /// On a linked phone: saves a request for the PC under one id. A retry
  /// reuses the same message and id, and counts as a new try.
  void _askPc(String text, String thread, {String? messageId, String? retryUserMessageId}) {
    final earlier = retryUserMessageId == null ? null : workspace.findMessageById(thread, retryUserMessageId);
    if (earlier != null && earlier['me'] == true) {
      if (earlier['ask'] == true) return;
      earlier
        ..['ask'] = true
        ..['askThread'] = thread
        ..['state'] = 'waiting'
        ..['askTry'] = ((earlier['askTry'] as int?) ?? 1) + 1
        ..remove('errorDetail');
      return;
    }
    final askId = messageId ?? retryUserMessageId;
    if (askId != null && workspace.findMessageById(thread, askId) != null) return;
    workspace.add(thread, text, me: true, origin: 'local', state: 'waiting', clientMessageId: askId)
      ..['ask'] = true
      ..['askThread'] = thread;
  }

  /// Work that needs the PC's tools is never handed to the gateway's model,
  /// which has none and could only pretend. On a linked phone it waits for the
  /// PC; anywhere else it is not sent. Null when the gateway may answer.
  SendResult? _waitForDevice(String text, String thread, String agentId, {String? messageId, String? retryUserMessageId}) {
    if (!routeCreatorTurn(text, agentId).needsTools) return null;
    if (!phoneLink.isReader) {
      return const SendResult(
        SendOutcome.engineUnavailable,
        message: 'This needs the tools on your PC, and no AI is connected there. Open Models to connect Google or ChatGPT, then send it again. Nothing was sent. Your draft is kept.',
      );
    }
    _askPc(text, thread, messageId: messageId, retryUserMessageId: retryUserMessageId);
    workspace.save();
    _scheduleChanged();
    return const SendResult(
      SendOutcome.handledLocally,
      message: 'This needs your PC. It is saved here and runs once your PC shares its work with this phone.',
    );
  }

  static const _reviewAction = 'phone_request';

  Iterable<Data> _reviewsFor(String askId) =>
      workspace.approvals.where((a) => a['action'] == _reviewAction && a['contentVersion'] == askId);

  /// True when the creator approved exactly [prompt] for this request; the
  /// approval is then used up. Otherwise asks for review of [prompt], replacing
  /// an earlier request for review that showed something else.
  bool _reviewed(String askId, String prompt, Data? project, void Function() hold) {
    const destination = 'Your AI on this PC';
    final hash = contentHash('$_reviewAction|$destination|$askId|$prompt');
    final approved = _reviewsFor(askId).where((a) => a['status'] == 'approved' && a['contentHash'] == hash).firstOrNull;
    if (approved != null) {
      approved
        ..['status'] = 'used'
        ..['usedAt'] = now();
      return true;
    }
    for (final a in _reviewsFor(askId).where((a) => {'pending', 'approved'}.contains(a['status']) && a['contentHash'] != hash)) {
      a
        ..['status'] = 'superseded'
        ..['note'] = 'What would be sent changed. Review the new version.'
        ..['resolvedAt'] = now();
    }
    workspace.createApproval(
      action: _reviewAction,
      destination: destination,
      contentVersion: askId,
      preview: prompt,
      projectId: project?['id']?.toString(),
      actor: 'creator',
    );
    hold();
    return false;
  }

  /// Requests held for review move on once the creator answers on either device.
  void _checkReviews(PhoneSync shared, void Function(Data ask, String why) fail) {
    for (final entry in shared.asks.entries) {
      final ask = entry.value as Data;
      if (ask['status'] != 'review') continue;
      final review = _reviewsFor(entry.key).where((a) => a['status'] != 'superseded').lastOrNull;
      final exp = DateTime.tryParse('${review?['expiresAt']}');
      switch (review?['status']) {
        case 'approved':
          // The creator's answer is fresh consent, so the queue's age limit starts again.
          ask
            ..['status'] = 'queued'
            ..['at'] = now();
        case 'pending' when exp == null || exp.isAfter(DateTime.now()):
          break;
        case 'denied':
          fail(ask, 'You chose not to send this.');
        default:
          fail(ask, 'The review for this request expired or was removed, so it was not sent. Send it again.');
      }
    }
  }

  String? _phoneNote(String run) =>
      runs.events(run).where((e) => e.kind == 'phone').lastOrNull?.detail;

  bool _dispatched(String run) => runs.events(run).any((e) => e.kind == RunState.running.name);

  Future<void> _stopPhoneRuns() async {
    for (final e in _phoneRuns.entries.toList()) {
      await stopRequest(e.value, e.key);
    }
    _phoneRuns.clear();
  }

  Future<void> _runPhoneAsks() async {
    if (_asking || _disposed) return;
    final shared = phoneLink.shared;
    var staleFinished = false;
    if (!phoneLink.isReader && !allPaused) {
      for (final entry in shared.asks.entries.toList()) {
        final ask = entry.value as Data;
        if (ask['status'] != 'queued' || !workspace.staleForgotten(ask['text'], ask['at'])) continue;
        ask
          ..['status'] = 'failed'
          ..['text'] = Forgetting.removed
          ..['reply'] = 'This repeated something you removed after sending it, so your PC did not run it.';
        staleFinished = true;
      }
    }
    // Sharing was turned off or this PC was unlinked: the phone's requests end here.
    if (phoneLink.isReader || !phoneLink.sharing) {
      await _stopPhoneRuns();
      if (staleFinished) {
        workspace.save();
        await phoneLink.sync(force: true);
        _scheduleChanged();
      }
      return;
    }
    _asking = true;
    var finished = staleFinished;
    try {
      void fail(Data ask, String why) {
        ask['status'] = 'failed';
        ask['reply'] = why;
        finished = true;
      }

      // Taking a request back works while everything is paused too.
      for (final entry in shared.asks.entries.toList()) {
        if (entry.value['status'] != 'stop') continue;
        await stopRequest('${entry.value["thread"]}', entry.key);
        shared.asks.remove(entry.key);
        _phoneRuns.remove(entry.key);
        finished = true;
      }

      void collect() {
        for (final entry in shared.asks.entries) {
          final ask = entry.value as Data;
          if (ask['status'] != 'started') continue;
          final thread = '${ask["thread"]}';
          final run = runs.find('${ask["run"]}') ?? runs.latest(entry.key);
          if (_activeRuns[thread]?.userMessageId == entry.key) continue;
          if (run != null && run.thread != thread) {
            fail(ask, 'This reply did not finish. Open the chat on your PC to try again.');
          } else if (run != null && run.state == RunState.failed && !run.uncertain && !_dispatched(run.id)) {
            // Saved, but closed before anything was sent: nothing ran, so it runs now.
            ask['status'] = 'queued';
            continue;
          } else {
            shared.collectReply(ask, runId: run?.id, state: run == null ? null : (run.uncertain ? RunState.needsConfirmation : run.state).name);
          }
          _phoneRuns.remove(entry.key);
          finished = true;
        }
      }

      collect();
      _checkReviews(shared, fail);
      for (final entry in allPaused ? const <MapEntry<String, dynamic>>[] : shared.readyAsks(DateTime.now())) {
        final ask = entry.value as Data;
        final askId = entry.key;
        final thread = '${ask["thread"]}';
        final target = _phoneTarget(thread);
        if (target == null) {
          fail(ask, 'That project is not open on your PC any more.');
          continue;
        }
        // Sent before the creator removed those words: it does not bring them back.
        if (workspace.staleForgotten(ask['text'], ask['at'])) {
          ask['status'] = 'failed';
          ask['text'] = Forgetting.removed;
          ask['reply'] = 'This repeated something you removed after sending it, so your PC did not run it.';
          finished = true;
          continue;
        }
        final bind = '${ask["bind"] ?? PhoneSync.bindOf(thread, ask["text"])}';
        final attempt = (ask['try'] as int?) ?? 1;
        final earlier = runs.latest(askId);
        if (earlier != null) {
          final note = _phoneNote(earlier.id);
          if (note == null || !note.endsWith('|$bind') || earlier.thread != thread) {
            fail(ask, 'Your PC already used this request for something else, so it did not run. Send it again.');
            continue;
          }
          final ran = int.tryParse(note.split('|').first) ?? 1;
          final open = !earlier.state.ended && earlier.state != RunState.needsConfirmation;
          final again = !open &&
              earlier.state != RunState.completed &&
              earlier.state != RunState.needsConfirmation &&
              !earlier.uncertain &&
              (attempt > ran || !_dispatched(earlier.id));
          if (!again) {
            // A second delivery of work this PC already took: answer from the first.
            ask['status'] = 'started';
            ask['run'] = earlier.id;
            continue;
          }
        }
        // It waits for this PC's own AI; it is never passed to another service.
        if (isBusy(thread) || !engine.isReady) continue;
        final agentId = target.project == null ? 'creator-manager' : roleAgentIds[target.role.clamp(0, roleAgentIds.length - 1)];
        final RunInfo run;
        try {
          run = runs.accept(
            requestId: askId,
            thread: thread,
            role: agentId,
            source: 'phone',
            project: target.project?['id']?.toString(),
            device: 'phone',
          );
        } on StateError catch (e) {
          fail(ask, e.message);
          continue;
        }
        runs.note(run.id, 'phone', '$attempt|$bind');
        ask
          ..['status'] = 'started'
          ..['run'] = run.id
          ..remove('from');
        workspace.save();
        _phoneRuns[askId] = thread;
        var held = false;
        final had = workspace.findMessageById(thread, askId) != null;
        final before = Set<Data>.identity()..addAll(workspace.messages(thread));
        final res = await sendMessage(
          rawText: '${ask["text"]}',
          threadKey: thread,
          project: target.project,
          roleIdx: target.role,
          messageId: had ? null : askId,
          retryUserMessageId: had ? askId : null,
          deviceOnly: true,
          // Review before sending covers a phone request exactly as one typed here.
          review: workspace.chatMode == chatModeReview
              ? (prompt) => _reviewed(askId, prompt, target.project, () => held = true)
              : null,
        );
        if (_disposed) return;
        if (phoneLink.isReader || !phoneLink.sharing) return await _stopPhoneRuns();
        if (held) {
          runs.move(run.id, RunState.failed, error: 'Waiting for your review.');
          ask['status'] = 'review';
          _phoneRuns.remove(askId);
          finished = true;
        } else if (res.outcome == SendOutcome.handledLocally) {
          // Answered by the app itself: tie what it wrote to this request.
          for (final m in workspace.messages(thread)) {
            if (!before.contains(m) && m['me'] != true) m['record'] = run.id;
          }
          runs.move(run.id, RunState.running);
          runs.move(run.id, RunState.completed);
        } else if (res.outcome != SendOutcome.sentToAi) {
          runs.move(run.id, RunState.failed, error: clip(res.message ?? 'Not sent.', 200));
          fail(ask, res.message ?? 'Your PC could not run this.');
          _phoneRuns.remove(askId);
        }
      }
      collect();
      workspace.save();
    } finally {
      _asking = false;
    }
    if (finished) {
      await phoneLink.sync(force: true);
      _scheduleChanged();
    }
  }
}
