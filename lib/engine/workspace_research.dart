part of 'agent_controller.dart';

extension WorkspaceResearch on AgentController {
  List<Data> get researchCheckpoints => workspace.rows('researchAssignments');

  void _interruptResearch(ResearchState state) {
    var changed = false;
    for (final row in researchCheckpoints) {
      if (!{'running', 'queued'}.contains(row['state'])) continue;
      row['state'] = state.name;
      changed = true;
    }
    if (changed) workspace.save();
  }

  void cancelResearch(String assignmentId) {
    for (final row in researchCheckpoints.where(
      (r) =>
          r['assignmentId'] == assignmentId &&
          {'queued', 'running'}.contains(r['state']),
    )) {
      row['state'] = ResearchState.cancelled.name;
      workspace.save();
    }
  }

  Data? requestResearchDecision(
    ResearchAssignment assignment,
    String blockerKey,
    String what,
  ) {
    if (_disposed ||
        allPaused ||
        blockerKey.trim().isEmpty ||
        isBlockedContent(what)) {
      return null;
    }
    final key = jsonEncode([
      assignment.workspaceId,
      assignment.itemId,
      blockerKey,
    ]);
    final existing = workspace.inputRequests
        .where((r) => r['researchBlockerKey'] == key)
        .firstOrNull;
    if (existing != null) return existing;
    final created = workspace.requestInput(
      projectId: assignment.workspaceId,
      what: what,
      role: 'Project manager',
      source: 'independent_research',
      researchBlockerKey: key,
    );
    if (created != null) {
      workspace.save();
    }
    return created;
  }

  Future<Data?> runIndependentResearch(
    ResearchAssignment assignment, {
    required bool independent,
    required bool alreadyAnswered,
    required String justification,
  }) async {
    final a = assignment;
    final project = workspace.find(a.workspaceId);
    final item = workspace.contentItem(a.itemId);
    if (_disposed ||
        allPaused ||
        project == null ||
        project['closed'] == true ||
        item == null ||
        item.archived ||
        item.workspaceId != a.workspaceId ||
        item.currentRevisionId != a.baseVersion) {
      return null;
    }
    final policy = WorkspacePolicy.fromLegacyProject(project);
    if (a.revocationGeneration != policy.policyVersion ||
        !a.shouldDelegate(
          policyAllows:
              policy.optionalResearchEnabled &&
              !policy.retiredRoles.contains(1),
          independent: independent,
          alreadyAnswered: alreadyAnswered,
          justification: justification,
          now: this.clock(),
        ) ||
        [
          a.question,
          justification,
          ...a.allowedSources.map((u) => u.toString()),
        ].any((s) => isBlockedContent(s) || workspace.carriesForgotten(s))) {
      return null;
    }
    final previous = researchCheckpoints
        .where((r) => r['assignmentId'] == a.assignmentId)
        .firstOrNull;
    if (previous != null) return previous;
    if (researchCheckpoints.any(
      (r) =>
          r['workspaceId'] == a.workspaceId &&
          {'queued', 'running'}.contains(r['state']),
    )) {
      return null;
    }
    final row = a.toJson()
      ..['inputVersion'] = workspace.goalInputVersion(item)
      ..['toolCalls'] = 0
      ..['observations'] = <Data>[]
      ..['state'] = ResearchState.queued.name;
    researchCheckpoints.add(row);
    workspace.save();

    ResearchState? invalidated() {
      if (_disposed) return ResearchState.interrupted;
      final live = workspace.contentItem(a.itemId);
      final p = workspace.find(a.workspaceId);
      if (p == null || p['closed'] == true || live == null || live.archived) {
        return ResearchState.archived;
      }
      final current = WorkspacePolicy.fromLegacyProject(p);
      if (current.policyVersion != a.revocationGeneration ||
          !current.optionalResearchEnabled ||
          current.retiredRoles.contains(1)) {
        return ResearchState.revoked;
      }
      if (live.workspaceId != a.workspaceId ||
          live.currentRevisionId != a.baseVersion ||
          workspace.goalInputVersion(live) != row['inputVersion']) {
        return ResearchState.obsolete;
      }
      if (allPaused) return ResearchState.paused;
      final state = ResearchState.values.byName(row['state'] as String);
      if (state != ResearchState.running && state != ResearchState.queued) {
        return state;
      }
      if (!this.clock().isBefore(a.deadline)) return ResearchState.budgetStopped;
      return null;
    }

    Data settle(ResearchState state, {ResearchEvidenceHandoff? handoff}) {
      if (_disposed) return row;
      row['state'] = state.name;
      if (handoff != null) row['handoff'] = handoff.toJson();
      workspace.save();
      _scheduleChanged();
      return row;
    }

    Future<Data> work() async {
      if (invalidated() case final state?) return settle(state);
      row['state'] = ResearchState.running.name;
      workspace.save();
      final links = <String>[],
          dates = <String?>[],
          observed = <String>[],
          observations = <String>[];
      final terms = RegExp(r'[a-z0-9]{4,}')
          .allMatches(a.question.toLowerCase())
          .map((m) => m.group(0)!)
          .toSet();
      var lost = false;
      try {
        for (final source in a.allowedSources.toSet()) {
          if (invalidated() case final state?) return settle(state);
          final calls = row['toolCalls'] as int;
          if (calls >= a.maxToolCalls) break;
          row['toolCalls'] = calls + 1;
          workspace.save();
          final remaining = a.deadline.difference(this.clock());
          if (remaining <= Duration.zero) {
            return settle(ResearchState.budgetStopped);
          }
          final result = await toolkit.invoke(
            'web_fetch',
            {
              'url': source.toString(),
              'maxChars': 4000,
              'exactPublicSource': true,
            },
            timeout: remaining < const Duration(seconds: 30)
                ? remaining
                : const Duration(seconds: 30),
          );
          if (invalidated() case final state?) return settle(state);
          if (result['ok'] != true ||
              result['url'] != source.toString() ||
              result['status'] != 200) {
            lost = true;
            continue;
          }
          final text = result['text']?.toString() ?? '';
          final excerpt = text
              .split(RegExp(r'[\n.!?]+'))
              .map((s) => s.trim())
              .where((s) => terms.any(s.toLowerCase().contains))
              .take(2)
              .join('. ');
          if (excerpt.isEmpty ||
              isBlockedContent(excerpt) ||
              workspace.carriesForgotten(excerpt)) {
            continue;
          }
          links.add(source.toString());
          dates.add(null);
          observed.add(this.clock().toUtc().toIso8601String());
          observations.add(clip(excerpt, 350));
          (row['observations'] as List).add({
            'url': links.last,
            'observedAt': observed.last,
            'text': observations.last,
          });
          workspace.save();
        }
        if (invalidated() case final state?) return settle(state);
        final enough = links.length >= a.requiredEvidence;
        final state = enough
            ? ResearchState.completed
            : (row['toolCalls'] as int) >= a.maxToolCalls
            ? ResearchState.budgetStopped
            : ResearchState.failed;
        return settle(
          state,
          handoff: ResearchEvidenceHandoff(
            assignmentId: a.assignmentId,
            sourceLinks: links,
            publicationDates: dates,
            observationDates: observed,
            observations: observations,
            uncertainty: 'Unverified excerpts; publication dates and conflicts were not established.',
            conflictingEvidence: const [],
            recommendation: 'The workspace manager must compare and verify sources before use.',
            stopReason: enough
                ? 'Evidence minimum reached'
                : lost
                ? 'Required evidence unavailable from approved sources'
                : 'Insufficient relevant evidence',
          ),
        );
      } catch (_) {
        return settle(invalidated() ?? ResearchState.interrupted);
      }
    }

    try {
      return await background.run(DeviceWork.research, work);
    } on DeviceWorkStopped {
      return settle(invalidated() ?? ResearchState.paused);
    }
  }
}
