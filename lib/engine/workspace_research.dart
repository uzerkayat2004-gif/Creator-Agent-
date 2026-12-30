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
      if (!this.clock().isBefore(a.deadline))
        return ResearchState.budgetStopped;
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
          .where(
            (t) => !const {
              'with',
              'that',
              'when',
              'have',
              'from',
              'many',
              'what',
              'were',
              'this',
              'about',
              'only',
              'make',
              'short',
              'research',
              'video',
              'does',
              'there',
            }.contains(t),
          )
          .toSet();
      var lost = false;
      try {
        final normalizedSources = <String>{
          for (final source in a.allowedSources)
            if (normalizePublicLink(source.toString()) case final link?
                when link.eligible && link.canonicalUrl != null)
              link.canonicalUrl!,
        };
        for (final source in normalizedSources) {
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
              .where(
                (s) =>
                    terms.isEmpty ||
                    RegExp(r'[a-z0-9]+')
                        .allMatches(s.toLowerCase())
                        .any((m) => terms.contains(m[0])),
              )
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
        final hosts = links
            .map(
              (link) =>
                  Uri.parse(link).host.toLowerCase().replaceFirst('www.', ''),
            )
            .toSet();
        final owners = links
            .map((link) => a.sourceAttributions[link]?.trim().toLowerCase())
            .whereType<String>()
            .where((owner) => owner.isNotEmpty)
            .toSet();
        final distinctDomains = hosts.length >= 2;
        final distinctOwners = owners.length >= 2;
        final independent =
            links.length >= 2 && (distinctDomains || distinctOwners);
        final independenceReason = distinctDomains
            ? 'At least two distinct public domains were checked; no duplicate canonical links were included.'
            : distinctOwners
            ? 'Distinct source-channel or owner attributions were observed on the same public domain; attribution was not independently verified.'
            : 'Source independence is not established because fewer than two distinct public domains or source-channel/owner attributions were identified.';
        final conflicts = <String>[];
        // Only compare amounts next to the same noun. These are leads,
        // never proof of an error or an attribution of cause.
        final numbers = <String, Map<String, Set<int>>>{};
        for (final (i, text) in observations.indexed) {
          for (final match in RegExp(
            r'\b(\d+(?:,\d{3})*)\s+([a-z]{3,})\b',
          ).allMatches(text.toLowerCase())) {
            ((numbers[match[2]!] ??= {})[match[1]!] ??= {}).add(i + 1);
          }
        }
        for (final entry in numbers.entries) {
          final counts = entry.value;
          if (counts.length < 2 ||
              counts.values.expand((s) => s).toSet().length < 2)
            continue;
          conflicts.add(
            'Check ${entry.key}: ${counts.entries.map((e) => "${e.key} in source ${e.value.join(", ")}").join(" vs ")}. The figures may refer to different contexts.',
          );
        }
        final unique = observations
            .map((s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), ' '))
            .toSet()
            .length;
        final diversity =
            '${hosts.length} source sites, $unique distinct excerpts. Matching wording may come from a single original.';
        final recommendation = conflicts.isNotEmpty
            ? 'Check the differing figures against the original record before scripting.'
            : hosts.length < 2 || unique < 2
            ? 'Find an independent primary source with different supporting evidence.'
            : 'Check dates and the original context for each claim before using it in a scene.';
        const caution =
            'Excerpts are unverified. Transcript completeness has not been checked.';
        if (enough) {
          final stamp = this.clock().toUtc();
          final record = ResearchRecord(
            id: a.assignmentId,
            workspaceId: a.workspaceId,
            itemId: a.itemId,
            revisionId: a.baseVersion,
            question: a.question,
            permittedSources: links,
            collectedAt: stamp.toIso8601String(),
            freshUntil: stamp.add(const Duration(days: 7)).toIso8601String(),
            evidence: (row['observations'] as List).cast<Data>(),
            conflicts: conflicts,
            observations: observations,
            inferences: [diversity],
            uncertainty: '$caution $independenceReason',
            recommendation: recommendation,
            stopReason: 'Evidence minimum reached',
          );
          workspace
              .rows('researchRecords')
              .add(
                (jsonDecode(jsonEncode(record.toJson())) as Data)
                  ..['inputVersion'] = row['inputVersion'],
              );
        }
        return settle(
          state,
          handoff: ResearchEvidenceHandoff(
            assignmentId: a.assignmentId,
            sourceLinks: links,
            publicationDates: dates,
            observationDates: observed,
            observations: observations,
            uncertainty: '$caution $independenceReason $diversity',
            conflictingEvidence: conflicts,
            sourcesIndependent: independent,
            independenceReason: independenceReason,
            recommendation: recommendation,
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
