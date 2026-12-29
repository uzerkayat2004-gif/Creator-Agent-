part of 'review_store.dart';

bool _isDesign(Data post, String channel) =>
    post['versions']?[channel]?['production']?['design'] is Map;

// ca_visuals can finish directly in chat, without a PrivateWork job.
ReviewScope? artworkScope(Workspace ws, Data post) {
  final project = post['projectId'];
  final id = post['id'];
  final itemId = post['itemId'];
  if (post['discarded'] == true ||
      id is! String ||
      itemId is! String ||
      !safeTimelineId(itemId) ||
      !FounderDrafts.draftChannels(post).any((c) => _isDesign(post, c))) {
    return null;
  }
  if (project != null) {
    final item = ws.contentItem(itemId);
    if (item == null ||
        item.archived ||
        item.workspaceId != project ||
        ws.find(project) == null ||
        ws.find(project)?['closed'] == true) {
      return null;
    }
  }
  return (
    projectId: (project as String?) ?? HomeWork.id,
    itemId: itemId,
    jobId: 'post:$id',
  );
}

extension _ArtworkReview on WorkspaceReviewStore {
  bool get _artworkOnly => scope.jobId.startsWith('post:');
  Data get _artworkPost => ws
      .rows('posts')
      .singleWhere(
        (p) => 'post:${p['id']}' == scope.jobId && artworkScope(ws, p) == scope,
      );

  VisualTool _visualTool(Data post, {bool Function()? current}) {
    final original = artworkScope(ws, post);
    final pid = post['projectId'] as String?;
    bool allowed() {
      if (original == null ||
          original.itemId != scope.itemId ||
          original.projectId != scope.projectId ||
          ctrl.phoneLink.isReader ||
          !ws.rows('posts').contains(post) ||
          artworkScope(ws, post) != original ||
          current?.call() == false) {
        return false;
      }
      if (pid == null) return true;
      final project = ws.find(pid)!;
      return effectiveProjectRoles(ws, project).activeRoles.contains(0) &&
          CapabilityGrant.forWorkspace(
            roleId: 'project-manager',
            policy: WorkspacePolicy.fromLegacyProject(project),
            item: item,
          ).tools.contains('ca_visuals');
    }

    return VisualTool(ws, ctrl.toolkit, pid, scope.itemId, allowed);
  }

  List<ReviewVariant> _visuals(Data post) {
    final tool = _visualTool(post);
    final variants = <ReviewVariant>[];
    for (final channel in FounderDrafts.draftChannels(post)) {
      if (!_isDesign(post, channel)) continue;
      final data = tool.studio.current(post, channel);
      final n = data['revision'] as int;
      final id = 'visual:${post['id']}:$channel';
      final account = data['accountRef'] as String;
      final digest = ws.draftDigest(post, channel);
      final current = _artVersion(tool, id, data);
      final approved = !current.missingMedia && data['approval'] == 'approved';
      Data? previous;
      if (n > 1) {
        if (post['projectId'] == null) {
          final settings =
              post['versions'][channel]['previousSettings'] as List?;
          previous = settings
              ?.where((s) => s['revision'] == n - 1)
              .firstOrNull?['production'];
        } else {
          final vid = item.activeVariantIds[channel.toLowerCase()];
          if (vid != null) {
            previous = ws
                .revisionsForVariant(vid)
                .where(
                  (r) =>
                      r.version == n - 1 &&
                      r.itemId == scope.itemId &&
                      r.workspaceId == scope.projectId &&
                      r.content['postId'] == post['id'],
                )
                .firstOrNull
                ?.content['production'];
          }
        }
      }
      final before =
          previous?['accountRef'] == account && previous?['design'] != null
          ? _artVersion(tool, id, {
              ...previous!,
              'revision': n - 1,
              'text': post[channel][n - 2],
              'projectId': tool.project,
              'itemId': scope.itemId,
            })
          : null;
      variants.add(
        ReviewVariant(
          id: id,
          destination: channel,
          current: current,
          before: before,
          draftDigest: digest,
          accountRef: account,
          accountLabel: account == 'private-local'
              ? 'Local only'
              : plain(account),
          approved: approved,
          feedback: _feedback(id, current.id, digest, account),
          beforeFeedback: before == null
              ? const []
              : _feedback(id, before.id, null, account, previousVersion: true),
          actions: {
            ReviewAction.feedback,
            if (!current.missingMedia && post['needsRecheck'] != true) ...{
              if (current.covers.length > 1) ReviewAction.cover,
              if (current.slides.isNotEmpty) ReviewAction.revise,
              if (current.covers.isEmpty || current.cover != null)
                approved ? ReviewAction.export : ReviewAction.approve,
            },
          },
        ),
      );
    }
    return variants;
  }

  ReviewVersion _artVersion(VisualTool tool, String id, Data data) {
    final n = data['revision'] as int;
    final images = <ReviewImage>[];
    int? selected;
    bool missing = false;
    try {
      tool.verifyReview(data);
      final assets = (data['assets'] as List).cast<Data>();
      for (final page in data['design']['pages'] as List) {
        final asset = assets.singleWhere((a) => a['id'] == page['id']);
        if (asset['path'] == (data['cover'] ?? data['thumbnail'])) {
          selected = images.length;
        }
        final file = projectFile(
          ctrl.toolkit.workspaceOutputDir(tool.project),
          asset['path'],
        );
        if (!isImageFile(file.path)) throw StateError('Missing page');
        images.add((path: file.path, alt: plain(asset['altText'])));
      }
      if (images.isEmpty) throw StateError('Missing pages');
    } catch (_) {
      missing = true;
      images.clear();
      selected = null;
    }
    final covers = const {
      'cover',
      'thumbnail',
    }.contains(data['design']['kind']);
    return ReviewVersion(
      id: '$id:$n',
      number: n,
      title: plain(data['title']),
      copy: plain(data['text']),
      description: plain(data['caption']),
      slides: covers ? const [] : images,
      covers: covers ? images : const [],
      cover: selected,
      warnings: [
        if (!missing && covers && selected == null)
          'Choose a cover before approval.',
      ],
      missingMedia: missing,
    );
  }

  Future<ReviewResult> _editVisual(
    ReviewCommand command,
    ReviewVariant variant,
  ) async {
    final channel = variant.destination;
    final post = ws
        .rows('posts')
        .singleWhere((p) => 'visual:${p['id']}:$channel' == variant.id);
    final tool = _visualTool(
      post,
      current: () =>
          ws.draftDigest(post, channel) == variant.draftDigest &&
          post['needsRecheck'] != true,
    );
    final data = tool.studio.current(post, channel);
    tool.verifyReview(data);
    if (command.action == ReviewAction.approve) {
      ws.reviewDraft(post, channel, keep: true);
      return const ReviewResult(
        message: 'Approved privately. Nothing was posted.',
      );
    }
    final pages = (data['design']['pages'] as List).cast<Data>();
    final args = <String, dynamic>{
      'channel': channel,
      'postId': post['id'],
      'itemId': scope.itemId,
      'revision': variant.current.number,
      'accountRef': variant.accountRef,
    };
    switch (command.action) {
      case ReviewAction.export:
        args['action'] = 'export';
      case ReviewAction.cover:
        args['action'] = 'choose';
        args['pageId'] = pages[command.cover!]['id'];
      case ReviewAction.revise:
        final i = command.slide;
        if (i == null) {
          return const ReviewResult(question: 'Which slide should change?');
        }
        final change = RegExp(
          r'^(?:(?:change|set|replace|update)\s+(?:the\s+)?)?(title|headline|body|alt text|caption)(?:\s*:\s*|\s+(?:to|with)\s+)(.+)$',
          caseSensitive: false,
          dotAll: true,
        ).firstMatch(command.text.trim());
        if (change == null) {
          return ReviewResult(
            question:
                'What exact wording should I use? Try “Title: New heading” for slide ${i + 1}.',
          );
        }
        final field = switch (change[1]!.toLowerCase()) {
          'headline' => 'title',
          'alt text' => 'altText',
          final other => other,
        };
        final value = change[2]!.trim();
        final page = {...pages[i]};
        if (field == 'caption') {
          args['caption'] = value;
        } else {
          page[field] = value;
        }
        if (page.remove('image') case final Data image) {
          page['imageId'] = image['id'];
        }
        args['action'] = 'revise';
        args['page'] = page;
      default:
        throw StateError('Unknown artwork action');
    }
    final result = await tool.run(args);
    if (result['ok'] != true) {
      return ReviewResult(
        question: plain(result['error'], 'Check this design and try again.'),
      );
    }
    return ReviewResult(
      message: switch (command.action) {
        ReviewAction.export => 'Private package saved in chat.',
        ReviewAction.cover => 'Cover selected. Review this version privately.',
        _ => 'Updated the design. Review this version privately.',
      },
    );
  }
}
