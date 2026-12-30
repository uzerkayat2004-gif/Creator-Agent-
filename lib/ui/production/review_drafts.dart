part of 'review_store.dart';

extension _DraftReview on WorkspaceReviewStore {
  Data? get _post {
    final postId = job['postId'];
    return ws
        .rows('posts')
        .where(
          (p) =>
              p['discarded'] != true &&
              (p['projectId'] ?? HomeWork.id) == scope.projectId &&
              (p['workItemId'] ?? p['itemId']) == scope.itemId &&
              (p['itemId'] == null || p['itemId'] == scope.itemId) &&
              (postId != null ||
                  !FounderDrafts.draftChannels(p)
                      .every((c) => _isDesign(p, c))) &&
              (postId == null || p['id'] == postId),
        )
        .singleOrNull;
  }

  Future<ReviewVariant> _destination(
    Timeline? main,
    String id,
    String name,
    Data? draft,
    ContentRevision? revision,
    ContentRevision? parent,
  ) async {
    final row = (draft?['versions'] as Map?)?[name] as Map?;
    final account = row?['account'] ?? revision?.content['accountRef'] ?? '';
    final current = await _version(revision, draft: draft, channel: name);
    final count = (draft?[name] as List?)?.length ?? 0;
    final before = parent != null
        ? await _version(parent)
        : count > 1
        ? await _version(null, draft: draft, channel: name, previous: count - 1)
        : null;
    final digest = draft == null ? null : ws.draftDigest(draft, name);
    final layout = main?.variants.keys
        .where((key) => key.toLowerCase() == name.toLowerCase())
        .singleOrNull;
    final textOnly =
        draft != null &&
        ws.draftFiles(draft, name).isEmpty &&
        current.video == null &&
        current.slides.isEmpty &&
        current.covers.isEmpty;
    final video = current.timeline != null && current.video != null;
    final checkedCut =
        video &&
        _finishedCut(id, current.id) != null &&
        revision?.approvalState != PublicationState.stale;
    final privateCut =
        revision?.approvalState == PublicationState.approvedPrivate;
    final approved = draft == null
        ? privateCut
        : ws.draftReview(draft, name) == 'approved' && (!video || privateCut);
    return ReviewVariant(
      id: id,
      destination: plain(name, 'Private draft'),
      current: current,
      before: before,
      accountRef: '$account',
      accountLabel: plain(row?['account'] ?? revision?.content['accountLabel']),
      draftDigest: digest,
      renderTarget: layout == null
          ? null
          : (
              layout: layout,
              version: main!.version,
              account: ws.find(scope.projectId)?['accountRef'] as String?,
            ),
      approved: approved,
      feedback: _feedback(id, current.id, digest, '$account'),
      beforeFeedback: before == null
          ? const []
          : _feedback(id, before.id, null, '$account', previousVersion: true),
      actions: {
        ReviewAction.feedback,
        if (layout != null && plain(name).isNotEmpty && !_renderBusy)
          ReviewAction.finish,
        if ((checkedCut || draft != null && !video) &&
            name == plain(name) &&
            revision?.approvalState != PublicationState.stale &&
            draft?['needsRecheck'] != true)
          ReviewAction.approve,
        if (delivery != null)
          ...delivery!.actions(id)
        else ...{
          if (approved &&
              (textOnly || checkedCut) &&
              name == plain(name) &&
              draft?['needsRecheck'] != true)
            ReviewAction.export,
          if (draft == null && current.covers.length > 1) ReviewAction.cover,
        },
      },
    );
  }

  List<String> _feedback(
    String id,
    String revision,
    String? digest,
    String account, {
    bool previousVersion = false,
  }) => [
    for (final note in ws.rows('privateReviewNotes'))
      if (note['projectId'] == scope.projectId &&
          note['itemId'] == scope.itemId &&
          note['variantId'] == id &&
          note['revisionId'] == revision &&
          (previousVersion || note['digest'] == digest) &&
          note['accountRef'] == account)
        [
          if (note['slide'] case final int i) 'Slide ${i + 1}',
          if (note['positionMs'] case final int ms when ms > 0) reviewTime(ms),
          plain(note['text'], 'Private note saved.'),
        ].join(' · '),
    for (final record in ctrl.work.jobs)
      if (reviewScope(record) case final previous?
          when previous.projectId == scope.projectId &&
              previous.itemId == scope.itemId)
        for (final note
            in (record['privateReviewNotes'] as List? ?? const [])
                .whereType<Map>())
          if (note['variantId'] == id &&
              note['revisionId'] == revision &&
              note['digest'] == digest &&
              note['accountRef'] == account)
            plain(note['text'], 'Private note saved.'),
  ];

  ReviewResult _note(ReviewCommand command) {
    final variant = command.variant!;
    final text = command.text.trim();
    if (text.isEmpty ||
        ws.containsProtectedContent(text) ||
        ws.carriesForgotten(text)) {
      throw StateError('Note unavailable');
    }
    // Keep this off the draft fields exposed to tools and exported packages.
    ws.rows('privateReviewNotes').add(<String, dynamic>{
      'projectId': scope.projectId,
      'itemId': scope.itemId,
      'variantId': variant.id,
      'revisionId': variant.current.id,
      'digest': variant.draftDigest,
      'accountRef': variant.accountRef,
      'positionMs': ?command.positionMs,
      'slide': ?command.slide,
      'text': text,
    });
    ws.save();
    return const ReviewResult(message: 'Private note saved.');
  }

  ReviewResult _reviewDraft(ReviewCommand command) {
    final draft = _post!;
    final variant = command.variant!;
    final channel = variant.destination;
    if (ws.draftDigest(draft, channel) != variant.draftDigest ||
        draft['needsRecheck'] == true) {
      throw StateError('Draft changed');
    }
    if (command.action == ReviewAction.approve) {
      ws.reviewDraft(draft, channel, keep: true);
      return const ReviewResult(message: 'Kept this version privately.');
    }
    if (ws.draftReview(draft, channel) != 'approved' ||
        ws.draftFiles(draft, channel).isNotEmpty) {
      throw StateError('Media needs a package');
    }
    final folder = ws.exportDrafts(
      draft,
      '${ctrl.dataDir}${Platform.pathSeparator}exports',
      channels: [channel],
    );
    final manifest = jsonDecode(
      File('${folder.path}${Platform.pathSeparator}contents.json')
          .readAsStringSync(),
    );
    if (manifest['posted'] != false ||
        (manifest['versions'] as List).single['destination'] != channel) {
      throw StateError('Export mismatch');
    }
    return const ReviewResult(
      message: 'Saved this draft in your private exports.',
    );
  }

  ReviewResult _selectCover(ReviewCommand command) {
    final variant = command.variant!;
    final previous = ws
        .revisionsForVariant(variant.id)
        .singleWhere((r) => r.id == variant.current.id);
    if (ws.contentVariant(variant.id)?.currentRevisionId != previous.id) {
      throw StateError('Cut changed');
    }
    // A finished cut stays reviewable under its new revision, unapproved.
    final cut = ctrl.work.jobs
        .where(
          (j) =>
              j['timelineJob'] == true &&
              j['id'] == previous.content['jobId'] &&
              j['revisionId'] == previous.id,
        )
        .firstOrNull;
    final next = ws.commitRevision(
      itemId: scope.itemId,
      variantId: variant.id,
      content: {...previous.content, 'selectedCover': command.cover},
      baseRevisionId: previous.id,
      assetChecksums: previous.assetChecksums,
      outputManifest: previous.outputManifest,
      changeNotes: 'Selected cover ${command.cover! + 1}.',
      approvalState: cut == null
          ? PublicationState.draft
          : PublicationState.privateReview,
    );
    if (cut != null) {
      cut.addAll({
        'revisionId': next.id,
        'version': next.version,
        'status': 'awaiting_review',
      });
      ws.save();
    }
    return const ReviewResult(message: 'Cover saved.');
  }
}
