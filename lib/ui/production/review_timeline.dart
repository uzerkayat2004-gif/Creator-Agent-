part of 'review_store.dart';

extension _TimelineReview on WorkspaceReviewStore {
  bool get _renderBusy => const {
    'running',
    'queued',
    'paused',
    'interrupted',
  }.contains(job['status']);

  Data? _finishedCut(String variant, String revision) => ctrl.work.jobs
      .where(
        (j) =>
            j['timelineJob'] == true &&
            j['quality'] == 'finish' &&
            j['videoSha256'] is String &&
            const {'awaiting_review', 'reviewed'}.contains(j['status']) &&
            j['workspaceId'] == scope.projectId &&
            j['itemId'] == scope.itemId &&
            j['variantId'] == variant &&
            j['revisionId'] == revision,
      )
      .singleOrNull;

  Future<ReviewResult> _reviewCut(
    ReviewAction action,
    ReviewVariant variant,
  ) async {
    final original = scope;
    final record = _finishedCut(variant.id, variant.current.id)!;
    final channel = variant.destination;
    final draft = variant.draftDigest == null ? null : _post!;
    final cut = timelines.load(scope.itemId, record['timelineVersion'])!;
    final layout = record['variant'];

    bool current() {
      if (original != scope ||
          ctrl.phoneLink.isReader ||
          !identical(record, _finishedCut(variant.id, variant.current.id)) ||
          ws.contentVariant(variant.id)?.currentRevisionId !=
              variant.current.id ||
          record['inputVersion'] != ws.goalInputVersion(item) ||
          _checkedVideo(record) != variant.current.video) {
        return false;
      }
      final project = ws.find(scope.projectId)!;
      final policy = WorkspacePolicy.fromLegacyProject(project);
      if (record['policyVersion'] != policy.policyVersion ||
          !effectiveProjectRoles(ws, project).activeRoles.contains(0) ||
          !CapabilityGrant.forWorkspace(
            roleId: 'project-manager',
            policy: policy,
            item: item,
          ).tools.contains('ca_timeline')) {
        return false;
      }
      if (draft != null &&
          (!identical(draft, _post) ||
              draft['needsRecheck'] == true ||
              record['postId'] != draft['id'] ||
              record['channel'] != channel ||
              ws.draftDigest(draft, channel) != variant.draftDigest)) {
        return false;
      }
      if (draft == null && record['channel'] != null) return false;
      final active = timelines.load(scope.itemId)!;
      return cut.payloadKey(layout) == record['payloadKey'] &&
          (active.data['preservedVariants']?[layout] == cut.version ||
              active.payloadKey(layout) == record['payloadKey']);
    }

    if (!current()) throw StateError('Cut changed');
    if (action == ReviewAction.approve) {
      await PlanImport(root).verify(cut);
      final hash = await sha256
          .bind(File(variant.current.video!).openRead())
          .first;
      if (!current() || hash.toString() != record['videoSha256']) {
        throw StateError('Cut changed');
      }
      final revision = ws
          .rows('contentRevisions')
          .singleWhere(
            (row) =>
                row['id'] == variant.current.id &&
                row['variantId'] == variant.id &&
                row['workspaceId'] == scope.projectId &&
                row['itemId'] == scope.itemId &&
                row['content']['jobId'] == record['id'] &&
                row['content']['preview'] == variant.current.video &&
                row['stale'] != true &&
                const {
                  PublicationState.privateReview,
                  PublicationState.approvedPrivate,
                }.contains(PublicationState.fromWire(row['approvalState'])),
          );
      revision['approvalState'] = PublicationState.approvedPrivate.toWire();
      if (draft != null) ws.reviewDraft(draft, channel, keep: true);
      ws.save();
      return ReviewResult(
        message:
            'Approved $channel · ${variant.current.label} privately. Nothing was posted.',
      );
    }
    final handoff = PrivateHandoff(ws, ctrl.toolkit, current: current);
    final result = draft == null
        ? await handoff.exportCut(record)
        : await handoff.export(draft, [channel]);
    if (result['ok'] != true || !current()) {
      throw StateError('Package unavailable');
    }
    (draft ?? record)['lastPrivatePackage'] = {
      'path': result['path'],
      'projectId': result['manifest']['projectId'],
      'itemId': result['manifest']['itemId'],
      'channels': [draft == null ? record['variant'] ?? 'editor' : channel],
    };
    final home =
        HomeWork.isHome(scope.projectId) || record['threadKey'] == 'home';
    ws.add(
      home ? 'home' : '${scope.projectId}/0',
      '$channel · ${variant.current.label} · Private package ready',
      project: home ? null : scope.projectId,
      origin: 'local',
      source: 'Review',
      artifactPath: projectFile(root, result['path']).path,
    );
    ws.save();
    return const ReviewResult(message: 'Private package saved in chat.');
  }

  // All writes go through the manager so edits also reconcile prior
  // destination approvals and preserve explicitly excluded versions.
  Future<ReviewResult> _manager(ReviewCommand command) async {
    final original = scope;
    final project = ws.find(original.projectId)!;
    final account = project['accountRef'];
    final active = job;
    final action = command.action;
    if (active['timelineJob'] == true && active['accountRef'] != account) {
      throw StateError('Account changed');
    }
    final target = command.variant?.id == WorkspaceReviewStore._mainCut
        ? null
        : command.variant?.renderTarget;
    if (command.variant case final variant?) {
      final accountChanged = target == null
          ? variant.accountRef != (account ?? '')
          : target.account != account;
      if (accountChanged ||
          timelines.load(scope.itemId)?.version !=
              (target?.version ?? variant.current.number)) {
        throw StateError('Cut changed');
      }
    }
    final thread =
        HomeWork.isHome(scope.projectId) || active['threadKey'] == 'home'
        ? 'home'
        : '${scope.projectId}/0';
    final result = await ctrl.work.production.command(
      thread,
      {
        'action': action == ReviewAction.revise ? 'edit' : action.name,
        'projectId': scope.projectId,
        'itemId': scope.itemId,
        'accountRef': account,
        if (command.variant case final variant?)
          'version': target?.version ?? variant.current.number,
        if (target != null) 'variant': target.layout,
      },
      requestId: id(),
      text: action == ReviewAction.revise ? command.text : null,
      current: () =>
          scope == original &&
          reviewScope(job) == original &&
          ws.find(original.projectId)?['accountRef'] == account,
    );
    if (result['ok'] != true) {
      if (result['code'] == 'question') {
        return ReviewResult(
          question: plain(result['error'], 'Which shot should change?'),
        );
      }
      throw TimelineRefusal(
        'review',
        plain(result['error'], 'Check the current cut and try again.'),
      );
    }
    // A preview or finish creates a new job. Follow only the specific job
    // returned by this command, never another concurrent edit.
    if (action == ReviewAction.preview || action == ReviewAction.finish) {
      final next = ctrl.work.production.latest(scope.projectId, scope.itemId);
      if (next != null &&
          next['id'] == result['jobId'] &&
          next['accountRef'] == account) {
        scope = reviewScope(next)!;
      }
    }
    return ReviewResult(message: plain(result['message']));
  }

  ReviewVariant _mainVariant(Timeline main) {
    final parent = main.basedOn == null
        ? null
        : timelines.load(scope.itemId, main.basedOn);
    final account = ws.find(scope.projectId)?['accountRef'] as String? ?? '';
    final current = _cut(main, parent: parent);
    return ReviewVariant(
      id: WorkspaceReviewStore._mainCut,
      accountRef: account,
      destination: 'Main cut',
      current: current,
      before: parent == null ? null : _cut(parent),
      beforeFeedback: parent == null
          ? const []
          : _feedback(
              WorkspaceReviewStore._mainCut,
              'timeline:${parent.version}',
              null,
              account,
            ),
      pinned: timelines.pinned(scope.itemId) == main.version,
      feedback: _feedback(
        WorkspaceReviewStore._mainCut,
        current.id,
        null,
        account,
      ),
      actions: {
        ReviewAction.feedback,
        ReviewAction.pin,
        if (!_renderBusy) ...{
          ReviewAction.preview,
          ReviewAction.finish,
          ReviewAction.revise,
          if (parent != null) ReviewAction.undo,
          ReviewAction.redo,
        },
      },
    );
  }

  String? _checkedVideo(Data record) {
    final files = record['files'];
    final checked = record['checked'];
    if (checked is! Map ||
        checked['decoded'] != true ||
        files is! List ||
        files.length != 1 ||
        files.first is! String ||
        record['accountRef'] != ws.find(scope.projectId)?['accountRef']) {
      return null;
    }
    final path = localFile(files.first);
    if (path == null || !isVideoFile(path)) return null;
    final stamp = ws.mediaVersion(files.cast<String>());
    return stamp.isNotEmpty && stamp == record['fileVersion'] ? path : null;
  }

  ReviewVersion _cut(Timeline cut, {Timeline? parent}) {
    final record = ctrl.work.jobs
        .where(
          (j) =>
              j['timelineJob'] == true &&
              j['workspaceId'] == scope.projectId &&
              j['itemId'] == scope.itemId &&
              j['timelineVersion'] == cut.version &&
              (j['variant'] == null ||
                  (j['id'] == scope.jobId && j['status'] == 'failed')) &&
              j['replaced'] != true &&
              j['accountRef'] == ws.find(scope.projectId)?['accountRef'] &&
              (j['id'] == scope.jobId || j['checked'] != null),
        )
        .firstOrNull;
    final video = record == null || record['status'] == 'failed'
        ? null
        : _checkedVideo(record);
    return ReviewVersion(
      id: 'timeline:${cut.version}',
      number: cut.version,
      timeline: ReviewTimeline.fromJson(cut.toJson()),
      changed: [
        if (plain(cut.reason).isNotEmpty) plain(cut.reason),
        if (parent != null)
          for (final range in diff(parent, cut).ranges)
            'Frames ${range.start}–${range.end - 1}',
      ].join(' · '),
      durationMs: (cut.frames * 1000 / cut.timebase.rate).round(),
      video: video,
      captionsBurned: _captionsBurned(record),
      missingMedia: video == null && record?['checked'] != null,
      warnings: _warnings(cut, record),
      notes: _measurements(record),
    );
  }
}

// Older timeline jobs always burned captions and didn't record the mode.
bool _captionsBurned(Data? job) => job != null && job['captions'] != 'clean';

List<String> _warnings(Timeline cut, Data? job) {
  final warnings = <String>{
    if (cut.syncUnverified)
      'Sync not verified. Check that the sound matches the picture.',
  };
  final findings = job?['findings'];
  if (findings is! List) return warnings.toList();
  for (final finding in findings.whereType<Map>()) {
    final start = finding['start'], end = finding['end'];
    final timing = start is int && end is int && end > start
        ? ' At ${reviewTime((start * 1000 / cut.timebase.rate).round())} for ${((end - start) / cut.timebase.rate).toStringAsFixed(2)} seconds.'
        : '';
    final message = switch (finding['code']) {
      'reading_speed' => 'Some captions may be too fast to read.',
      'overlap' => 'Some captions overlap.',
      'uncertain' => 'Check the uncertain words in the captions.',
      'freeze' => 'The picture holds still. Check this pause.',
      'black' => 'Check this dark section.',
      'silence' => 'Check this gap in the sound.',
      'sync' => 'Check the sound at the start and end of the video.',
      _ => plain(
        finding['message'],
        'Check the picture and sound before export.',
      ),
    };
    final actual = finding['measured'];
    final measurement = switch (finding['code']) {
      'sync' when measuredOffsets(job?['measured']) != null =>
        ' ${measuredOffsets(job?['measured'])}',
      'clipping' when actual is num =>
        ' Peak · ${actual.toStringAsFixed(1)} dB.',
      'duration' when actual is num => ' $actual frames decoded.',
      'captions' when actual is num =>
        ' ${actual.toStringAsFixed(1)} ms out of time.',
      _ => '',
    };
    warnings.add('$message$timing$measurement');
  }
  return warnings.toList();
}

String? measuredOffsets(Object? measured) => switch (measured) {
  {'streamStartOffsetMs': num start, 'streamEndOffsetMs': num end} =>
    'Sound offset · ${start.toStringAsFixed(1)} ms at the start, ${end.toStringAsFixed(1)} ms at the end.',
  _ => null,
};

List<String> _measurements(Data? job) {
  final checked = job?['checked'];
  final measured = job?['measured'];
  final chapters = job?['chapters'];
  return [
    if (checked case {
      'decoded': true,
      'width': int w,
      'height': int h,
      'durationSec': num seconds,
    })
      '$w × $h · ${seconds.toStringAsFixed(2)} seconds · ${checked['audio'] == true ? 'With sound' : 'No sound'}',
    if (measured case {'decodedFrames': int frames}) '$frames frames checked.',
    if (measured case {'peakDb': num peak})
      'Loudest peak · ${peak.toStringAsFixed(1)} dB',
    ?measuredOffsets(measured),
    if (chapters is List && chapters.isNotEmpty)
      '${chapters.length} chapters · ${chapters.whereType<Map>().where((c) => c['reused'] == true).length} reused.',
  ];
}
