part of 'agent_controller.dart';

// Keep whole scenes together whenever possible. Both the bridge and the
// provider cap each request at 5,000 characters.
List<String> _voiceReads(List<String> lines) {
  const limit = 5000;
  final reads = <String>[];
  var pending = '';
  for (var line in lines.where((s) => s.isNotEmpty)) {
    if (pending.isNotEmpty && pending.length + 1 + line.length > limit) {
      reads.add(pending);
      pending = '';
    }
    while (line.length > limit) {
      final split = line.lastIndexOf(RegExp(r'\s'), limit);
      if (split <= 0) return [];
      reads.add(line.substring(0, split).trimRight());
      line = line.substring(split).trimLeft();
    }
    pending = pending.isEmpty ? line : '$pending $line';
  }
  if (pending.isNotEmpty) reads.add(pending);
  return reads;
}

bool _validTimedCaptions(String path, double durationSec) {
  try {
    final text = File(path).readAsStringSync();
    final matches = RegExp(
      r'(\d{2}):(\d{2}):(\d{2})[,.](\d{3})\s*-->\s*(\d{2}):(\d{2}):(\d{2})[,.](\d{3})',
    ).allMatches(text).toList();
    if (matches.isEmpty) return false;
    int ms(Match match, int offset) =>
        (((int.parse(match[offset]!) * 60 + int.parse(match[offset + 1]!)) *
                    60 +
                int.parse(match[offset + 2]!)) *
            1000) +
        int.parse(match[offset + 3]!);
    var previous = -1;
    final limit = (durationSec + 0.25) * 1000;
    for (final (index, match) in matches.indexed) {
      final start = ms(match, 1);
      final end = ms(match, 5);
      if (start < previous || end <= start || end > limit) return false;
      final nextStart = index + 1 < matches.length
          ? matches[index + 1].start
          : text.length;
      final cue = text.substring(match.end, nextStart).split('\n').where(
            (line) {
              final trimmed = line.trim();
              return trimmed.isNotEmpty && !RegExp(r'^\d+$').hasMatch(trimmed);
            },
          ).join(' ').trim();
      if (cue.isEmpty) return false;
      previous = end;
    }
    return true;
  } on Object {
    return false;
  }
}

Future<Data> _runWorkspaceGoal(
  AgentController ctrl,
  String pid,
  String objective,
  String? itemId,
  String? requestKey,
  ResearchAssignment? independentResearch,
  String researchJustification,
  ({String audio, String captions})? preparedNarration, {
  _WorkRun? work,
}) async {
  final ws = ctrl.workspace;
  final workEpoch = ctrl.background.epoch;
  final server = ctrl.bridge;
  final topic = objective.trim();
  final project = ws.find(pid);
  if (project == null ||
      project['closed'] == true ||
      server == null ||
      ctrl._disposed) {
    if (work != null && !ctrl._disposed) {
      return work.job
        ..['status'] = 'failed'
        ..['reason'] = 'This project is closed, so the work stopped.';
    }
    return {
      'status': 'needs_input',
      'reason': 'An active workspace and local tools are required.',
    };
  }
  if (topic.isEmpty || ctrl.isBlockedContent(topic)) {
    return {
      'status': 'needs_input',
      'reason': 'Enter a topic without protected details.',
    };
  }
  if (project['kind'] == 4 && work == null) {
    final liveItem = itemId == null
        ? ws.startBrief(project, topic)
        : ws.contentItem(itemId);
    if (liveItem == null ||
        liveItem.workspaceId != pid ||
        liveItem.archived) {
      return {
        'status': 'needs_input',
        'reason': 'Choose an active item in this live-stream workspace.',
      };
    }
    ws.save();
    return {
      'status': 'needs_input',
      'itemId': liveItem.id,
      'toolCalls': 0,
      'workerProcesses': 0,
      'files': null,
      'reason':
          'Live operations are unavailable. Prepare a run-of-show and production checklist in this item; no live session or publishing was started.',
    };
  }
  if (ctrl.allPaused || ws.carriesForgotten(topic)) {
    if (work != null) {
      return work.job
        ..['status'] = ctrl.allPaused ? 'paused' : 'failed'
        ..['pausedBy'] = 'all'
        ..['reason'] = ctrl.allPaused
            ? 'All work is paused.'
            : 'This topic contains details you removed.';
    }
    return {
      'status': 'needs_input',
      'reason': 'Work is paused or this topic contains removed details.',
    };
  }
  final key = requestKey ?? id();
  final earlier = ws.goals
      .where(
        (g) =>
            work == null &&
            g['workspaceId'] == pid &&
            g['requestKey'] == key &&
            (itemId == null
                ? g['implicitBrief'] == true
                : g['itemId'] == itemId),
      )
      .firstOrNull;
  if (earlier != null) {
    if (earlier['title'] != topic ||
        itemId != null && itemId != earlier['itemId']) {
      return {
        'status': 'needs_input',
        'reason': 'The request belongs to different work.',
      };
    }
    return earlier;
  }
  final mode = itemId == null
      ? project['deliverableMode'] as String? ?? 'full_cut'
      : 'full_cut';
  final stopPoint =
      mode == 'research' ||
          RegExp(
            r'\bresearch[- ]only\b|\bonly research\b',
            caseSensitive: false,
          ).hasMatch(topic)
      ? 'research_only'
      : mode == 'outline'
      ? 'outline_only'
      : RegExp(
          r'\b(?:stop after (?:the )?outline|no rendering|do not render|don.t render)\b',
          caseSensitive: false,
        ).hasMatch(topic)
      ? 'outline_only'
      : 'private_review';
  var item = itemId == null ? null : ws.contentItem(itemId);
  if (itemId != null &&
      (item == null || item.workspaceId != pid || item.archived)) {
    return {
      'status': 'needs_input',
      'reason': 'Choose an active item in this workspace.',
    };
  }
  if (itemId == null) {
    // Continue a blocked run of the same brief. Never infer revision from a
    // second request key or reuse sources from an unrelated earlier topic.
    final selected = ws.itemForThread('$pid/0');
    if (requestKey == null &&
        selected?.objective == topic &&
        selected?.stopPoint == stopPoint &&
        ws.goals.any(
          (g) =>
              g['itemId'] == selected!.id &&
              [
                'running',
                'needs_input',
                'failed',
                'awaiting_review',
              ].contains(g['status']),
        )) {
      item = selected;
    }
    item ??= ws.startBrief(
      project,
      topic,
      stop: stopPoint,
    );
  }
  var current = item!;
  // Version checks now use the item's own inputs, including jobs started
  // without an explicit selection. Switching the visible item is harmless.
  if (ws.goals.any(
    (job) =>
        job['itemId'] == current.id &&
        job['status'] == 'running' &&
        !identical(job, work?.job),
  )) {
    if (work != null) {
      return work.job
        ..['status'] = 'needs_input'
        ..['reason'] = 'This item already has a running job.';
    }
    return {
      'status': 'needs_input',
      'reason': 'This item already has a running job.',
    };
  }
  final researchOnly =
      current.stopPoint == 'research_only' ||
      RegExp(
        r'\bresearch[- ]only\b|\bonly research\b',
        caseSensitive: false,
      ).hasMatch(topic);
  final outlineOnly = current.stopPoint == 'outline_only';
  final shortPlan =
      outlineOnly || mode == 'shot_list' || work?.text == true;
  const actor = 'project-manager';
  const ownerLabel = 'Project manager';
  final steps = <Data>[
    {
      'id': 'research',
      'role': ownerLabel,
      'title': work == null
          ? 'Check source evidence'
          : 'Find and read sources',
      'status': 'pending',
    },
    if (!researchOnly)
      {
        'id': 'planning',
        'role': ownerLabel,
        'title': work == null
            ? 'Check scenes and narration'
            : work.text
            ? 'Write the drafts'
            : 'Write the plan',
        'status': 'pending',
      },
    if (!researchOnly && !shortPlan)
      {
        'id': 'production',
        'role': ownerLabel,
        'title': 'Prepare narrated cut and covers',
        'status': 'pending',
      },
    if (!researchOnly && !shortPlan)
      {
        'id': 'review',
        'role': 'Owner',
        'title': 'Review this deliverable',
        'status': 'pending',
      },
  ];
  // Asked-for work keeps one record from request to review.
  final job =
      work?.job ?? ws.createGoal(projectId: pid, title: topic, steps: steps);
  job['steps'] = steps;
  final baseVersion = current.currentRevisionId;
  final thread = '$pid/0';
  final jobId = job['id'] as String;
  job.addAll({
    'jobId': jobId,
    'workspaceId': pid,
    'itemId': current.id,
    'baseVersion': baseVersion,
    'inputVersion': ws.goalInputVersion(current),
    'requestKey': key,
    'implicitBrief': itemId == null,
    'actor': actor,
    'reasoningOwner': actor,
    'deliverableMode': researchOnly ? 'research' : mode,
    'legacyInputs': false,

    if (work == null || job['toolCalls'] == null) ...{
      'reasoningTurns': 0,
      'helperTurns': 0,
      'toolCalls': 0,
      'workerProcesses': 0,
    },
    'status': 'running',
  });
  List<T> kept<T>(String field) =>
      work == null ? <T>[] : [...(job[field] as List? ?? const []).cast<T>()];
  final history = kept<Data>('stages'),
      calls = kept<Data>('tools'),
      workers = kept<String>('workers');
  job.addAll({'stages': history, 'tools': calls, 'workers': workers});
  late CapabilityGrant grant;
  var index = 0;
  void persist() {
    if (ctrl._disposed) return;
    job['updatedAt'] = now();
    ws.save();
    ctrl._goalChanged();
  }

  CapabilityGrant resolveGrant(Data project, ContentItem item) {
    final policy = WorkspacePolicy.fromLegacyProject(project);
    return CapabilityGrant.forWorkspace(
      roleId: actor,
      policy: policy,
      item: item,
      retiredRoles: {if (policy.retiredRoles.contains(0)) actor},
    );
  }

  void stage(String name) {
    final latest = ws.contentItem(current.id)!;
    current = ws.updateContentItem(latest.copyWith(stage: name));
    grant = resolveGrant(project, current);
    final record = <String, dynamic>{
      'stage': name,
      'stamp': grant.stamp,
      'profile': grant.profile?.name,
      'generation': grant.generation,
      'tools': grant.tools.toList()..sort(),
    };
    history.add(record);
    job['stage'] = name;
    job['capabilityGrant'] = record;
    steps[index]['status'] = 'running';
    if (work != null && name == 'production') job['phase'] = 'rendering';
    persist();
  }

  void post(String message, {String? path}) => ws.add(
    job['threadKey'] as String? ?? thread,
    message,
    source: ownerLabel,
    origin: 'local',
    project: HomeWork.isHome(pid) ? null : pid,
    artifactPath: path,
  );
  Data stop(String reason, {bool error = false}) {
    if (ctrl._disposed) return job;
    // Stopped or paused by the creator: that stands.
    if (work?.stopped == true) {
      persist();
      return job;
    }
    if (work != null && ctrl.allPaused) {
      steps[index]['status'] = 'pending';
      job['status'] = 'paused';
      job['pausedBy'] = 'all';
      job['reason'] = 'All work is paused. This carries on when you resume.';
      persist();
      return job;
    }
    steps[index]['status'] = error ? 'error' : 'blocked';
    job['status'] = error ? 'failed' : 'needs_input';
    if (work != null) {
      job['phase'] = error ? 'failed' : const {'footage', 'direction_footage'}.contains(job['gate']) ? 'needs_footage' : 'blocked';
    }
    job['reason'] = reason;
    final repeat = (job['attempts'] as int? ?? 0) > 1 && job['told'] == reason;
    if (!ctrl._disposed && !repeat) post(reason);
    job['told'] = reason;
    persist();
    return job;
  }

  void markAwaitingReview() {
    job['status'] = 'awaiting_review';
    if (work != null) {
      job['phase'] = (job['direction'] as Map?)?['outcome'] == 'preview' ? 'preview_ready' : 'ready_for_review';
    }
  }

  Data finish(String reason) {
    markAwaitingReview();
    steps[index]['status'] = 'done';
    job['reason'] = reason;
    post(reason);
    persist();
    return job;
  }

  void checkCurrent() {
    if (work?.stopped == true || work?.owner.recheck(job) == true) {
      throw const _GoalBlocked('Stopped.');
    }
    if (ctrl.allPaused ||
        ctrl._disposed ||
        ctrl.background.epoch != workEpoch) {
      throw const _GoalBlocked(
        'Work is paused or closed. Resume before retrying.',
      );
    }
    final saved = ws.contentItem(current.id);
    final live = ws.find(pid);
    if (saved == null ||
        saved.archived ||
        live == null ||
        live['closed'] == true ||
        !effectiveProjectRoles(ws, live).activeRoles.contains(0) ||
        saved.currentRevisionId != baseVersion ||
        saved.stage != job['stage'] ||
        ws.goalInputVersion(saved) != job['inputVersion']) {
      if (work != null &&
          saved != null &&
          !saved.archived &&
          live?['closed'] != true &&
          saved.currentRevisionId == baseVersion) {
        // Edited while this ran: use the edited version, with the same job.
        job['gate'] = 'changed';
        throw const _GoalBlocked(
          'You changed the plan or sources, so I am starting this part again.',
        );
      }
      throw const _GoalBlocked(
        'The item or its inputs changed. Start a new job for the current version.',
      );
    }
    final actual = resolveGrant(live, saved);
    if (actual.stamp != grant.stamp) {
      throw const _GoalBlocked(
        'Workspace permissions changed. Start a new job to use the current permissions.',
      );
    }
  }

  late final String root;
  late final Directory output;
  Future<Data> tool(String name, Data args) async {
    checkCurrent();
    if (work != null && (skillBlocks(actor, '${job['request']}').contains(name) ||
        TurnLimits.parse('${job['request']}').refuses(name, args) != null)) {
      throw const _GoalBlocked('This request limits which tools I can use. I saved the work so far.');
    }
    if (!grant.tools.contains(name)) {
      throw _GoalBlocked(
        'This workspace does not authorize ${toolCatalog[name]?.label ?? name} during ${job['stage']}.',
      );
    }
    // A finished file is used again after a stop or restart, never remade.
    final voice = name == 'ca_tts_generate' && work != null;
    final keepKey = work == null || job['stage'] != 'production'
        ? null
        : contentHash(jsonEncode([name, args, if (voice && job['voiceChoice'] != null) job['voiceChoice']]));
    final saved = keepKey == null ? null : (job['finished'] as Map?)?[keepKey];
    if (saved is Map &&
        ws.mediaVersion((saved['files'] as List).cast<String>()) ==
            saved['version']) {
      return Map<String, dynamic>.from(saved['result'] as Map);
    }
    if (voice) {
      if (job['voiceChoice'] != work.owner._voiceChoice) {
        return {'ok': false, 'error': 'Voice settings changed. Confirm the selected voice before continuing.'};
      }
      // A lost provider reply is not permission to incur a second charge.
      if (job['voiceInFlight'] != null) {
        return {'ok': false, 'error': 'The previous voice request was interrupted. Check usage before authorizing another attempt.'};
      }
      job['voiceInFlight'] = keepKey;
    }
    final call = <String, dynamic>{
      'tool': name,
      'stage': job['stage'],
      'status': 'running',
      if (work != null) 'at': now(),
    };
    calls.add(call);
    job['toolCalls'] = calls.length;
    persist();
    try {
      final result = await server.toolkit.inJob(
        jobId,
        output,
        (command) {
          workers.add(command);
          job['workerProcesses'] = workers.length;
          persist();
        },
        () => server.toolkit.withWorkPriority(
          true,
          () => work != null && job['currentClaim'] == true && name == 'ca_web_search' && server.research != null
              ? currentDirectionSearch(server.research!, job, args)
              : server.dispatch(name, args, {
            'agentId': actor,
            'sessionKey': ws.sessionKeyFor(thread),
            'goalJob': jobId,
          }, grant: grant),
          isCurrent: () {
            try {
              checkCurrent();
              return true;
            } on _GoalBlocked {
              return false;
            }
          },
        ),
      );
      checkCurrent();
      if (voice && result['ok'] == true) job.remove('voiceInFlight');
      call['status'] = result['ok'] == true ? 'ok' : 'failed';
      if (keepKey != null && result['ok'] == true) {
        final files = [
          for (final field in ['path', 'captionsPath', 'srtPath'])
            if (result[field] case final String path) path,
        ];
        (job['finished'] ??= <String, dynamic>{})[keepKey] = {
          'result': result,
          'files': files,
          'version': ws.mediaVersion(files),
        };
      }
      persist();
      return result;
    } catch (_) {
      call['status'] = 'failed';
      if (voice || name == 'ca_transcribe_audio') {
        checkCurrent();
        return {'ok': false, 'error': voice
            ? 'No voice reply arrived. Check usage before retrying.'
            : 'Transcription did not complete.'};
      }
      rethrow;
    }
  }

  String outputPathKey(String path) => Platform.isWindows
      ? path.replaceAll('/', Platform.pathSeparator).toLowerCase()
      : path;

  String? fileFrom(
    Data answer,
    Set<String> extensions, {
    String field = 'path',
  }) {
    final path = answer[field];
    if (answer['ok'] != true ||
        path is! String ||
        !extensions.any(path.toLowerCase().endsWith) ||
        !WorkspaceContractCompat.isCanonicalItemPath(root, current.id, path) ||
        !outputPathKey(File(path).absolute.path).startsWith(
          '${outputPathKey(output.path)}${Platform.pathSeparator}',
        ) ||
        !File(path).existsSync() ||
        File(path).lengthSync() == 0) {
      return null;
    }
    return path;
  }

  try {
    stage('research_only');
    if (!effectiveProjectRoles(ws, project).activeRoles.contains(0) ||
        grant.tools.isEmpty) {
      return stop('The workspace manager is unavailable.');
    }
    checkCurrent();
    if (independentResearch != null &&
        independentResearch.itemId == current.id &&
        independentResearch.workspaceId == pid) {
      final checkpoint = await ctrl.runIndependentResearch(
        independentResearch,
        independent: true,
        justification: researchJustification,
        alreadyAnswered: ws
            .evidenceRecords(
              workspaceId: pid,
              itemId: current.id,
              revisionId: current.currentRevisionId,
              includeProjectLevel: false,
            )
            .any((record) => record.isOwnerChecked),
      );
      checkCurrent();
      if (checkpoint != null) {
        job['researchAssignmentId'] = checkpoint['assignmentId'];
        job['researchState'] = checkpoint['state'];
        if (checkpoint['state'] == ResearchState.completed.name) {
          final result = checkpoint['handoff'] as Map;
          post(
            [
              'Independent research · unverified. No changes to the cut.',
              for (final (i, entry)
                  in (checkpoint['observations'] as List).indexed)
                '${i + 1}. ${entry["text"]}\n${entry["url"]}',
              result['uncertainty'],
              ...result['conflictingEvidence'],
              result['recommendation'],
            ].join('\n'),
          );
        } else if ({
          ResearchState.budgetStopped.name,
          ResearchState.failed.name,
        }.contains(checkpoint['state'])) {
          ctrl.requestResearchDecision(
            independentResearch,
            'unavailable-evidence',
            'Supply another approved public source for this research.',
          );
        }
        persist();
      }
    }
    root = server.toolkit.workspaceOutputDir(pid).absolute.path;
    output = ws
        .resolveItemOutputFile(root, current.id, 'jobs/$jobId/output')
        .parent;
    final currentEvidence = () => ws.evidenceRecords(
      workspaceId: pid,
      itemId: current.id,
      revisionId: current.currentRevisionId,
      includeProjectLevel: false,
    );
    if (work != null) {
      if (job['direction'] case final Map<String, dynamic> saved) {
        final direction = Direction.fromJson(saved);
        final savedTimeline = !work.text &&
            const {DesiredOutcome.revise, DesiredOutcome.finish, DesiredOutcome.preview, DesiredOutcome.roughCut}.contains(direction.outcome) &&
            hasSavedTimeline(Directory(root), current.id);
        if (usesFootage(direction, job['request']) || direction.outcome == DesiredOutcome.export ||
            direction.kind == StoryKind.reaction && direction.outcome == DesiredOutcome.scriptOnly ||
            direction.kind == StoryKind.rehearsal || savedTimeline) {
          stage('planning');
          if (!savedTimeline &&
              !personalMaterial(withoutOwnFootage(creatorRequest(job['request']))) &&
              const {DesiredOutcome.roughCut, DesiredOutcome.preview, DesiredOutcome.finish}.contains(direction.outcome) &&
              factualRequest(direction, job['request'])) {
            current = await work.checkSources(current, tool);
            persist();
            checkCurrent();
          }
          try {
            final result = await directProduction(
              ws: ws, job: job, root: root, tool: tool, checkCurrent: checkCurrent,
              tools: directionTools(job['request'], server.toolsFor(actor, pid, current.id), grant.tools),
              savedTimeline: savedTimeline,
            );
            if (result != null) return result.complete ? finish(result.message) : stop(result.message);
            if (job['phase'] == 'editing') {
              final rendered = await work.owner._runDirection(job);
              if (job['timelineJob'] != true && job['reason'] is String) post(job['reason']);
              return rendered;
            }
          } on FormatException catch (e) {
            return stop(e.message);
          }
        }
      }
      current = work.ownStory(current);
      if (work.researches) {
        current = await work.research(current, tool);
      }
      job['inputVersion'] = ws.goalInputVersion(current);
      persist();
      checkCurrent();
    } else if (currentEvidence().isEmpty) {
      final found = await tool('ca_youtube_search', {
        'query': clip(topic, 200),
        'shortsOnly': project['kind'] != 4,
        'maxResults': 4,
      });
      if (found['ok'] != true) {
        return stop(
          'Research search failed. Add a checked source or retry the search.',
          error: true,
        );
      }
      final cards = extractSourceCards('ca_youtube_search', found);
      final sources = [
        for (final card in cards.take(3))
          if ((card['url'] as String? ?? '').isNotEmpty)
            {
              'id': id(),
              'url': card['url'],
              'title': card['title'],
              'claim': card['meta'],
              'status': 'unverified',
              'at': now(),
            },
      ];
      if (sources.isNotEmpty) {
        current = ws.updateContentItem(current.copyWith(sourceRefs: sources));
        job['inputVersion'] = ws.goalInputVersion(current);
      }
    }
    final checked = currentEvidence().any((record) => record.isOwnerChecked);
    if (researchOnly) {
      if (currentEvidence().isEmpty) {
        return stop(
          'Research found no usable references. Add a source or refine the topic.',
        );
      }
      return finish(
        checked
            ? 'Research stop: checked sources are ready. No cut was produced.'
            : 'Research stop: candidate references need owner verification. No cut was produced.',
      );
    }
    if (!checked && work == null) {
      return stop('A source needs owner verification before production.');
    }
    steps[index++]['status'] = 'done';
    stage('planning');
    if (work != null) {
      if (work.text) {
        await work.writeCopy(current);
        checkCurrent();
        return finish([await work.write(current), if (job['rehearsal'] != null) job['rehearsal']].join('\n'));
      }
      current = await work.plan(current);
      recordPlannedBeats(job, current);
      job['inputVersion'] = ws.goalInputVersion(current);
      persist();
      checkCurrent();
      if (!outlineOnly) {
        if (work.gate(current) case final needed?) throw needed;
        await work.writeCopy(current);
        checkCurrent();
      }
    }
    final shots = current.shots;
    if (shots.isEmpty) {
      return stop(
        'Scene notes are missing. Add a shot plan with visuals, durations and narration.',
      );
    }
    if (outlineOnly) {
      return finish(
        work == null
            ? 'Outline stop: ${shots.length} scene notes are saved. No cut was rendered.'
            : [
                'The plan for “${current.title}” is saved. No video was made.',
                for (final (i, s) in shots.indexed)
                  '${i + 1}. ${s['visual']} (${s['durationSec']} s)\n   ${s['narration']}',
                if (!checked) 'The facts still need your check in Sources.',
                for (final l in (job['unsupported'] as List? ?? const [])) 'Nothing in the sources supports: “$l”',
              ].join('\n'),
      );
    }
    if (shots.length > 200) {
      return stop('Split the plan into chapters of up to 200 scenes each.');
    }
    if (shots.any((shot) => shot['assetStatus'] == 'needed')) {
      return stop(
        'A scene still needs creator input. Complete the missing shots first.',
      );
    }
    final lines = shots.map((s) => '${s['narration'] ?? ''}'.trim()).toList();
    final narration = lines.where((line) => line.isNotEmpty).join(' ');
    final narrationScenes = [
      for (final (i, shot) in shots.indexed)
        {
          'durationSec': shot['durationSec'] ?? 4,
          'narration': lines[i],
          if (lines[i].isEmpty && shot['intentionalPause'] == true) 'pause': true,
        },
    ];
    if (narration.isEmpty ||
        narrationScenes.any((s) => s['narration'] == '' && s['pause'] != true) ||
        narration.contains(
          'Here is the verified angle backed by our research.',
        ) ||
        narration.contains(
          'Save this format and review the draft cut before publishing.',
        )) {
      return stop(
        'Narration is missing or is still placeholder text. Add the intended narration.',
      );
    }
    if (ctrl.isBlockedContent(narration) ||
        ctrl.isBlockedContent(current.title)) {
      return stop(
        'Protected text detected. Revise the plan before generating media.',
      );
    }
    if (shortPlan) {
      return finish(
        'Shot-list stop: ${shots.length} scenes are ready. No cut was rendered.',
      );
    }
    final scenePaths = <String?>[];
    for (final (i, shot) in shots.indexed) {
      final path = (shot['assetPath'] ?? shot['path']) as String?;
      if (shot['rightsApproved'] == false ||
          (path != null && path.isNotEmpty && shot['rightsApproved'] != true)) {
        return stop(
          'Scene ${i + 1} is missing approved usage rights. Verify its license or replace the asset.',
        );
      }
      if (path != null &&
          path.isNotEmpty &&
          (!File(path).existsSync() ||
              !WorkspaceContractCompat.isCanonicalItemPath(
                root,
                current.id,
                path,
              ))) {
        return stop(
          'Scene ${i + 1} needs an existing asset in this item’s Files.',
        );
      }
      if (path != null &&
          path.isNotEmpty &&
          shot['rightsApproved'] == true &&
          shot['provenance'] == null &&
          shot['sourceUrl'] == null &&
          shot['assetId'] == null) {
        return stop(
          'Scene ${i + 1} has no asset provenance. Add its public source or mark it as generated for this item.',
        );
      }
      if ((path == null || path.isEmpty) &&
          (shot['visual'] is! String ||
              (shot['visual'] as String).trim().isEmpty)) {
        return stop(
          'Scene ${i + 1} has no visual source or generated description. Add one before rendering.',
        );
      }
      scenePaths.add(path == '' ? null : path);
    }
    if (scenePaths.any((p) => p == null) && scenePaths.any((p) => p != null)) {
      return stop(
        'Some scenes lack visuals. Supply approved assets for every scene or use a fully generated visual treatment.',
      );
    }
    steps[index++]['status'] = 'done';
    stage('production');
    Data needNarration(String detail) {
      job['gate'] = 'narration';
      if (work == null) {
        return stop('$detail Provide approved narration with timed captions for this item.');
      }
      final request = [
        '$detail I kept the script, scenes and finished work.',
        if (work.onCamera)
          'Attach your replacement take with microphone audio, naming its scene number, or say “Script only”.'
        else ...[
          'Attach your WAV or MP3 and say “Use my recording”. Pause briefly between lines.',
          'Or choose an authorized voice in Settings and say “Use selected voice” (may use credits), or say “Script only”.',
        ],
        for (final (i, s) in shots.indexed)
          '${i + 1}. (${s['durationSec']} s) ${lines[i].isEmpty ? 'Pause' : lines[i]}',
      ].join('\n');
      job['narrationRequest'] = request;
      return stop(request);
    }

    final recording = job['narrationRecording'] as Map?;
    final assembled = scenePaths.every((p) => p != null);
    final preparedPaths = <String>[];
    if (preparedNarration != null) {
      final (:audio, :captions) = preparedNarration;
      if (!assembled ||
          !const ['.wav', '.mp3'].any(audio.toLowerCase().endsWith) ||
          !captions.toLowerCase().endsWith('.srt') ||
          [audio, captions].any(
            (path) =>
                !WorkspaceContractCompat.isCanonicalItemPath(
                  root,
                  current.id,
                  path,
                ) ||
                !File(path).existsSync() ||
                File(path).lengthSync() == 0,
          )) {
        return stop(
          'Prepared narration and captions require existing WAV or MP3 and SRT files and approved visuals in this item.',
        );
      }
      preparedPaths.addAll([audio, captions]);
    }
    final preparedVersion = ws.mediaVersion(preparedPaths);
    final render = assembled ? 'ca_assemble_timeline' : 'ca_render_hyperframes';
    for (final required in [
      render,
      if (preparedNarration == null) ...[
        if (work?.onCamera != true && recording == null) 'ca_tts_generate',
        if (recording != null || ctrl.vault.read('elevenlabs-api-key') == null)
          'ca_transcribe_audio',
      ],
      'ca_generate_cover',
    ]) {
      if (!grant.tools.contains(required)) {
        if (required == 'ca_tts_generate' || required == 'ca_transcribe_audio') {
          return needNarration('This workspace does not authorize ${toolCatalog[required]!.label}.');
        }
        return stop(
          'This workspace does not authorize ${toolCatalog[required]!.label} during production.',
        );
      }
    }
    Future<Data> local(String name, Data args) async {
      checkCurrent();
      final result = await server.toolkit.inJob(jobId, output, (command) {
        workers.add(command);
        job['workerProcesses'] = workers.length;
      }, () => server.toolkit.invoke(name, args, projectId: pid,
          timeout: name == 'fit_narration' ? const Duration(minutes: 10) : const Duration(seconds: 120)));
      checkCurrent();
      return result;
    }

    final total = shots.fold<num>(
      0,
      (sum, shot) => sum + (shot['durationSec'] as num? ?? 4),
    );
    if (recording != null) {
      final path = fileFrom({'ok': true, 'path': recording['path']}, {'.wav', '.mp3'});
      if (path == null || recording['rightsStatus'] != 'creatorOwned' ||
          (await sha256.bind(File(path).openRead()).first).toString() != recording['sha256']) {
        return needNarration('The approved recording is missing or changed.');
      }
      checkCurrent();
    }
    if (work != null && recording == null && !work.onCamera) {
      job['voiceChoice'] ??= work.owner._voiceChoice;
    }
    final parts = <Map<String, String>>[];
    final reads = preparedNarration != null || recording != null || work?.onCamera == true
        ? [narration] : _voiceReads(lines);
    if (reads.isEmpty || reads.length > 200) {
      return needNarration('Split the script into shorter spoken lines or supply your own recording.');
    }
    for (final read in reads) {
      if (preparedNarration != null) {
        parts.add({'path': preparedNarration.audio, 'srtPath': preparedNarration.captions});
        break;
      }
      final tts = recording != null
        ? <String, dynamic>{'ok': true, 'path': recording['path']}
        : work?.onCamera == true
        ? await local('clip_audio', {
            'scenes': [
              for (final (i, shot) in shots.indexed)
                {'path': scenePaths[i], 'durationSec': shot['durationSec']},
            ],
          })
        : await tool('ca_tts_generate', {'projectId': pid, 'text': read});
      final path = fileFrom(tts, {'.mp3', '.wav'});
      if (path == null) {
        final detail = tts['error'] is String
            ? SecretVault.redact('${tts['error']}')
            : 'Check local speech capability and retry.';
        if (work == null && tts['ok'] == true && tts['path'] is String) {
          return stop('Voiceover failed. No valid audio in this job.', error: true);
        }
        return needNarration('Narration unavailable. $detail');
      }
      var srt = fileFrom(tts, {'.srt'}, field: 'captionsPath');
      var speechError = 'Check transcription capability.';
      if (srt == null) {
        final heard = await tool('ca_transcribe_audio', {'projectId': pid, 'path': path});
        srt = fileFrom(heard, {'.srt'}, field: 'srtPath');
        if (heard['error'] is String) speechError = SecretVault.redact('${heard['error']}');
      }
      if (srt == null) {
        return needNarration('Timed captions could not be produced. $speechError');
      }
      parts.add({'path': path, 'srtPath': srt});
    }
    String? audio = parts.first['path']!;
    String? captions = parts.first['srtPath']!;
    if (preparedNarration == null && work?.onCamera != true &&
        (work != null || shots.length > 1 || parts.length > 1)) {
      final inputs = {
        ...parts.first, if (parts.length > 1) 'parts': parts,
        'targetSec': total, 'scenes': narrationScenes,
      };
      final sources = [for (final part in parts) ...part.values];
      final key = contentHash(jsonEncode([inputs, ws.mediaVersion(sources)]));
      final saved = (job['finished'] as Map?)?[key];
      final Data fitted;
      if (saved is Map &&
          ws.mediaVersion((saved['files'] as List).cast<String>()) == saved['version']) {
        fitted = Map<String, dynamic>.from(saved['result'] as Map);
      } else {
        fitted = await local('fit_narration', inputs);
      }
      audio = fileFrom(fitted, {'.wav'});
      captions = fileFrom(fitted, {'.srt'}, field: 'captionsPath');
      if (audio == null || captions == null) {
        return needNarration(SecretVault.redact('${fitted['error'] ?? 'Check scene narration and captions.'}'));
      }
      (job['finished'] ??= <String, dynamic>{})[key] = {
        'result': fitted,
        'files': [audio, captions],
        'version': ws.mediaVersion([audio, captions]),
      };
      persist();
    }
    final canvas = work?.canvas ?? VideoCanvas.requested(current.objective) ??
        (current.format == kinds[7] ? VideoCanvas.landscape : VideoCanvas.portrait);
    final cut = await tool(render, {
      'projectId': pid,
      ...canvas.toJson(),
      'audioPath': audio,
      if (assembled) ...{
        'srtPath': captions,
        'scenes': [
          for (final (i, shot) in shots.indexed)
            {'path': scenePaths[i], 'durationSec': shot['durationSec'] ?? 4},
        ],
      } else ...{
        'title': current.title,
        'theme': 'twilight',
        'captionsPath': captions,
        'fps': 30,
        'shots': [
          for (final shot in shots)
            {
              'durationSec': shot['durationSec'] ?? 4,
              'intentionalPause': shot['intentionalPause'] == true,
              for (final field in ['visual', 'caption'])
                if (shot[field] is String) field: shot[field],
              // Long scripts already travel in full in the audio and SRT.
              if (shot['narration'] case final String line when line.length <= 4000)
                'narration': line,
              'diagram': ?shot['diagram'],
            },
        ],
      },
    });
    final video = fileFrom(cut, {'.mp4'});
    if (video == null) {
      if (work != null) {
        checkCurrent();
        work.block(const _WorkStop('', error: true, later: true));
      }
      return stop(
        cut['stage'] is String && cut['error'] is String
            ? 'No narrated cut was produced. ${SecretVault.redact('${cut['error']}')}'
            : 'No narrated cut was produced. Check the renderer and its inputs.',
        error: true,
      );
    }
    final options = automaticCovers(
      title: job['checkedCoverTitle'] as String? ?? current.title,
      shots: shots,
      evidence: currentEvidence(),
      blocked: (line) => ctrl.isBlockedContent(line) || ws.carriesForgotten(line),
      seconds: (cut['durationSec'] as num? ?? total).round(),
    );
    if (options == null) {
      if (work != null) job['gate'] = 'cover';
      job.remove('checkedCoverTitle');
      return stop('Add a short, checked title or caption for the covers.');
    }
    Future<Data> cover(Data copy) async {
      final result = await tool('ca_generate_cover', {
        'projectId': pid,
        ...copy,
        'format': coverFormat(job['canvas']),
      });
      if (result['ok'] != true && result['stage'] != null &&
          result['error'] is String) {
        throw _GoalBlocked('Cover: ${SecretVault.redact(result['error'])}');
      }
      return result;
    }
    final firstResult = await cover(options.first);
    final firstCover = fileFrom(firstResult, {'.png'});
    if (firstCover == null) {
      return stop('The primary cover could not be generated.', error: true);
    }
    final altResult = await cover(options.alternate);
    final altCover = fileFrom(altResult, {'.png'});
    if (altCover == null || altCover == firstCover) {
      return stop(
        'A separate alternate cover could not be generated.',
        error: true,
      );
    }
    steps[index++]['status'] = 'done';
    stage('review');
    checkCurrent();
    if (preparedNarration != null &&
        ws.mediaVersion(preparedPaths) != preparedVersion) {
      return stop(
        'Prepared narration or captions changed during production. Start a new job.',
      );
    }
    final probe = await server.toolkit.invoke(
      'media_probe',
      {'path': video, 'narrationScenes': narrationScenes},
      projectId: pid,
    );
    final info = probe['info'] as Map? ?? const {};
    final streams = (info['streams'] as List? ?? const []).whereType<Map>();
    final videoStream =
        streams.where((stream) => stream['codec_type'] == 'video').firstOrNull;
    final actualDuration =
        double.tryParse('${info['format'] is Map ? (info['format'] as Map)['duration'] : ''}') ??
        0;
    final targetDuration = current.targetDurationSec;
    final targetDurationOkay = targetDuration == null ||
        (actualDuration >= targetDuration * 0.85 &&
            actualDuration <= targetDuration * 1.15);
    final captionsOkay = _validTimedCaptions(captions, actualDuration);
    final quality = QualityGate.evaluateVideo(
      width: (videoStream?['width'] as num?)?.toInt(),
      height: (videoStream?['height'] as num?)?.toInt(),
      hasAudio: streams.any((stream) => stream['codec_type'] == 'audio'),
      hasCaptions: captionsOkay,
      durationSec: actualDuration,
      noveltyHit: ws.repeated(topic),
    );
    final issues = List<String>.from(quality['issues'] as List);
    final coverage = probe['narration'] as Map?;
    quality['narration'] = coverage;
    if (coverage?['ok'] != true) {
      issues.add('${coverage?['error'] ?? 'Could not verify narration in each scene.'}');
    }
    if (videoStream?['width'] != canvas.size.$1 || videoStream?['height'] != canvas.size.$2) {
      issues.add('The cut does not match the planned ${canvas.description} canvas.');
    }
    if (probe['ok'] != true || probe['decodeOk'] != true) {
      issues.add('The bundled media decoder could not fully decode the cut.');
    }
    if (!targetDurationOkay) {
      issues.add('The cut is outside ±15% of the requested $targetDuration-second target.');
    }
    if (work != null) {
      if (!work.onCamera &&
          targetDuration != null &&
          (actualDuration - targetDuration).abs() > 1) {
        issues.add('The cut is ${actualDuration.toStringAsFixed(1)} seconds instead of $targetDuration.');
      }
      Set<String> words(String text) => {
        for (final m in RegExp(r"[a-z']{4,}").allMatches(text.toLowerCase())) m[0]!,
      };
      final said = words(narration);
      final shown = words(File(captions).readAsStringSync());
      if (!work.onCamera &&
          said.isNotEmpty &&
          said.intersection(shown).length < said.length * 0.6) {
        issues.add('The captions do not match the narration.');
      }
      job['checked'] = {
        'width': videoStream?['width'],
        'height': videoStream?['height'],
        'durationSec': actualDuration,
        'decoded': probe['decodeOk'] == true,
        'audio': streams.any((s) => s['codec_type'] == 'audio'),
        'captions': captionsOkay,
      };
    }
    quality['issues'] = issues;
    quality['ok'] = issues.isEmpty;
    quality['ready'] = issues.isEmpty;
    job['qualityGate'] = quality;
    if (probe['decodeOk'] == true && coverage?['ok'] != true) {
      return needNarration('${coverage?['error'] ?? 'Could not verify narration in each scene.'}');
    }
    if (quality['ok'] != true || actualDuration <= 0) {
      return stop(
        'Quality gate: ${issues.first}. Next action: correct that output and run the check again.',
      );
    }
    String snapshot(String input, String name) =>
        File(input)
            .copySync('${output.path}${Platform.pathSeparator}$name')
            .path;
    final files = [
      video,
      firstCover,
      if (preparedNarration == null) ...[
        audio,
        captions,
      ] else ...[
        snapshot(
          audio,
          audio.toLowerCase().endsWith('.wav')
              ? 'narration.wav'
              : 'narration.mp3',
        ),
        snapshot(captions, 'captions.srt'),
      ],
      altCover,
    ];
    final fileVersion = ws.mediaVersion(files);
    if (fileVersion.isEmpty) {
      return stop('A required review file is missing.', error: true);
    }
    final variant = ws.ensureVariant(current.id, 'Private review');
    final revision = ws.commitRevision(
      itemId: current.id,
      variantId: variant.id,
      baseRevisionId: variant.currentRevisionId,
      content: {
        'jobId': jobId,
        'objective': topic,
        'preview': video,
        'canvas': canvas.toJson(),
        if (work != null) 'shots': shots,
        if (work != null) 'durationSec': actualDuration,
      },
      outputManifest: [
        for (final (i, kind) in [
          'video',
          'cover',
          'audio',
          'captions',
          'alternate_cover',
        ].indexed)
          {
            'kind': kind,
            'path': files[i],
            'provenance': kind == 'video'
                ? [
                    for (final (scene, shot) in shots.indexed)
                      {
                        'scene': scene + 1,
                        'source': shot['provenance'] ??
                            shot['sourceUrl'] ??
                            shot['assetId'] ??
                            'Generated locally from the saved scene description.',
                        'rightsApproved': shot['rightsApproved'] == true ||
                            scenePaths[scene] == null,
                      },
                  ]
                : {
                    'generatedBy': 'Creator Agent local production workflow',
                    'workspaceId': pid,
                    'itemId': current.id,
                    'revisionId': current.currentRevisionId,
                  },
          },
      ],
      approvalState: PublicationState.privateReview,
    );
    for (final previous in ws.goals.where(
      (g) =>
          g['itemId'] == current.id &&
          g['id'] != jobId &&
          g['status'] == 'awaiting_review' &&
          g['approvalId'] != null,
    )) {
      previous['status'] = 'needs_input';
      previous['reason'] = 'A newer cut is ready for private review.';
      final pending = ws.pendingApprovals
          .where((a) => a['id'] == previous['approvalId'])
          .firstOrNull;
      if (pending != null) {
        pending['status'] = 'superseded';
        pending['note'] = previous['reason'];
        pending['resolvedAt'] = now();
      }
    }
    for (final entry in revision.outputManifest) {
      ws.addArtifact(
          projectId: pid,
          role: 0,
          kind: entry['kind'] as String,
          title: current.title,
          path: entry['path'] as String,
        )
        ..['itemId'] = current.id
        ..['revisionId'] = revision.id;
    }
    {
      final covers = ws.itemCovers(project, current.id);
      for(final cover in covers){cover['selected']=false;}
      for (final (path, copy, result) in [
        (firstCover, options.first, firstResult),
        (altCover, options.alternate, altResult),
      ]) {
        covers.add({
          'id': id(),
          'path': path,
          'title': copy['title'],
          'hook': copy['subtitle'],
          'palette': copy['palette'],
          for (final key in ['altText', 'layout', 'checks', 'width', 'height'])
            if (result[key] != null) key: result[key],
          'selected': path == firstCover,
          'at': now(),
          'itemId': current.id,
          'revisionId': revision.id,
        });
      }
      if (ws.workingRecord(project)?['id'] == current.id) {
        project..remove('cutReady')..remove('unreadyReason');
      }
    }
    final approval = ws.createApproval(
      action: 'review_cut',
      destination: 'Private review',
      contentVersion: '${revision.id}-$fileVersion',
      preview:
          '${current.title} · ${shots.length} scenes\nReview only. No upload or publication.',
      projectId: pid,
      role: 0,
      actor: actor,
    );
    job.addAll({
      'revisionId': revision.id,
      'version': revision.version,
      'files': files,
      'fileVersion': fileVersion,
      'approvalId': approval['id'],
    });
    approval['itemId'] = current.id;
    approval['revisionId'] = revision.id;
    steps[index]['status'] = 'pending';
    final package = work?.deliver(current, video: video) ?? '';
    if (package.isNotEmpty) {
      // Copy saved beside the cut never takes its place as the current version.
      ws.setCurrentRevision(current.id, revision.id);
    }
    // Only a delivered cut is ready; a failure above is reported instead.
    markAwaitingReview();
    post(
      work == null
          ? 'Your narrated cut and covers are ready for private review in Approvals. Nothing was published.'
          : '${job['explanation'] is String && job['explanation'] != '' && job['revisionOf'] == null ? '${job['explanation']}\n\n' : ''}The private cut of “${current.title}” is ready: ${actualDuration.toStringAsFixed(1)} seconds, ${videoStream?['width']} × ${videoStream?['height']}, with voice, captions and two covers. I checked that it plays to the end. Please judge the look and the wording yourself. It is in Approvals for your review; nothing was published.${package.isEmpty ? '' : '\n\n$package'}',
      path: video,
    );
    persist();
    return job;
  } on _GoalBlocked catch (blocked) {
    return stop(blocked.reason);
  } on _WorkStop catch (blocked) {
    try {
      checkCurrent();
    } on _GoalBlocked catch (changed) {
      return stop(changed.reason);
    }
    work?.block(blocked);
    return stop(blocked.reason, error: blocked.error);
  } catch (_) {
    return stop(
      'The workspace manager could not finish ${steps[index]['id']}. Try again, or tell me what to change.',
      error: true,
    );
  }
}

final class _GoalBlocked implements Exception {
  const _GoalBlocked(this.reason);
  final String reason;
}
