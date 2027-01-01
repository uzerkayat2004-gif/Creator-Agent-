part of '../main.dart';

// ignore_for_file: unused_element

extension _WorkspaceViews on _DeskState {
  ContentItem? _activeWorkspaceItem(Data project) {
    final pid = project['id'] as String;
    return ws.itemForThread('$pid/0');
  }

  void _openWorkspaceItem(String itemId) {
    final item = ws.contentItem(itemId);
    final owner = item == null ? null : ws.find(item.workspaceId);
    if (item == null || owner == null || owner['closed'] == true) {
      tell('This item is no longer active.');
      return;
    }
    if (item.archived) {
      unawaited(_itemDetails(item));
      return;
    }
    if (project?['id'] != owner['id'] || agent != 0) enter(owner, role: 0);
    _selectWorkspaceItem(item.workspaceId, item.id);
    unawaited(_itemDetails(item));
  }

  Widget _workspaceSidebar(Data project, {bool drawer = false}) {
    final pid = project['id'] as String;
    final allItems = ws.itemsForWorkspace(pid, includeArchived: true);
    final hiddenCount = allItems
        .where(
          (item) => item.archived || _itemIsCancelledWithoutDeliverable(item),
        )
        .length;
    final items = _showArchivedItems
        ? allItems
        : allItems
              .where(
                (item) =>
                    !item.archived && !_itemIsCancelledWithoutDeliverable(item),
              )
              .toList();
    final selected = _activeWorkspaceItem(project);
    final showResearcher = effectiveProjectRoles(
      ws,
      project,
    ).activeRoles.contains(1);
    return Builder(
      builder: (sidebarContext) {
        void closeDrawer() {
          if (drawer) Scaffold.of(sidebarContext).closeDrawer();
        }

        void runFromSidebar(VoidCallback action) {
          closeDrawer();
          action();
        }

        Widget navigationTile(
          String title,
          IconData icon,
          VoidCallback action, {
          bool fullRow = false,
        }) => innerTile(
          onTap: () => runFromSidebar(action),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 8),
          child: Row(
            children: [
              Icon(icon, size: 17, color: iris),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  title,
                  maxLines: fullRow ? 2 : 1,
                  overflow: fullRow ? TextOverflow.clip : TextOverflow.ellipsis,
                  style: small.copyWith(color: ink),
                ),
              ),
            ],
          ),
        );

        return Container(
          key: const ValueKey('workspace-sidebar'),
          decoration: BoxDecoration(
            color: tone(0x14304050, 0x2E05080E),
            border: Border(right: BorderSide(color: glassEdge)),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
                child: Row(
                  children: [
                    roundButton(
                      Icons.chevron_left_rounded,
                      'Back to projects',
                      () => runFromSidebar(() => go(Scene.list)),
                      size: 38,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        project['name'].toString(),
                        key: const ValueKey('workspace-project-title'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: label.copyWith(fontSize: 15),
                      ),
                    ),
                    roundButton(
                      Icons.tune_rounded,
                      'Project settings',
                      () => runFromSidebar(projectSettings),
                      size: 38,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: EdgeFade(
                  top: 16,
                  topInset: 0,
                  bottom: 20,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
                    children: [
                      KeyedSubtree(
                        key: const ValueKey('workspace-chats'),
                        child: railCard([
                          cardTitle(Icons.chat_bubble_outline_rounded, 'Chats'),
                          _buildAgentRow(pid, 0, afterTap: closeDrawer),
                          if (showResearcher)
                            _buildAgentRow(pid, 1, afterTap: closeDrawer),
                        ]),
                      ),
                      ...[
                        gap,
                        railCard([
                          Row(
                            children: [
                              Expanded(
                                child: cardTitle(Icons.movie_outlined, 'Items'),
                              ),
                              IconButton(
                                tooltip: 'New item',
                                onPressed: () => runFromSidebar(
                                  () => unawaited(_newWorkspaceItem(project)),
                                ),
                                icon: const Icon(Icons.add_circle_outline),
                              ),
                            ],
                          ),
                          if (items.isEmpty)
                            Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text(
                                hiddenCount > 0
                                    ? 'No active items yet. Show archived to view stopped ones.'
                                    : 'No items yet. Create one to get started.',
                              ),
                            ),
                          for (final item in items)
                            (() {
                              final badge = _itemStageBadge(item);
                              final next = _itemNextAction(item);
                              final isSelected = selected?.id == item.id;
                              return KeyedSubtree(
                                key: isSelected
                                    ? const ValueKey('active-workspace-item')
                                    : ValueKey('workspace-item-${item.id}'),
                                child: Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Material(
                                    color: isSelected
                                        ? tone(0x183C70B8, 0x404B78C0)
                                        : Colors.transparent,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      side: BorderSide(
                                        color: isSelected ? iris : studioLine,
                                      ),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: InkWell(
                                      onTap: () => runFromSidebar(
                                        () => _openWorkspaceItem(item.id),
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 8,
                                        ),
                                        child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            ClipRRect(
                                              borderRadius:
                                                  BorderRadius.circular(9),
                                              child: SizedBox(
                                                width: 44,
                                                height: 44,
                                                child:
                                                    _itemThumbnail(
                                                      item,
                                                      width: 44,
                                                      height: 44,
                                                    ) ??
                                                    Container(
                                                      color: tone(
                                                        0x12304050,
                                                        0x26FFFFFF,
                                                      ),
                                                      alignment:
                                                          Alignment.center,
                                                      child: Icon(
                                                        Icons.movie_outlined,
                                                        size: 20,
                                                        color: muted,
                                                      ),
                                                    ),
                                              ),
                                            ),
                                            const SizedBox(width: 9),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Text(
                                                    item.title,
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: small.copyWith(
                                                      color: ink,
                                                      height: 1.25,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 5),
                                                  Row(
                                                    children: [
                                                      _itemStagePill(
                                                        badge.$1,
                                                        badge.$2,
                                                      ),
                                                      if (next != badge.$1) ...[
                                                        const SizedBox(
                                                          width: 6,
                                                        ),
                                                        Expanded(
                                                          child: Text(
                                                            next,
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style: caption,
                                                          ),
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            })(),
                          if (hiddenCount > 0)
                            Tooltip(
                              message: _showArchivedItems
                                  ? 'Hide archived and stopped items'
                                  : 'Show archived and stopped items',
                              child: TextButton(
                                onPressed: () {
                                  _showArchivedItems = !_showArchivedItems;
                                  refresh();
                                },
                                child: Text(
                                  _showArchivedItems
                                      ? 'Hide archived'
                                      : 'Show archived ($hiddenCount)',
                                ),
                              ),
                            ),
                        ]),
                      ],
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 2, 14, 12),
                child: railCard([
                  SizedBox(
                    width: double.infinity,
                    child: navigationTile(
                      'Sources & Insights',
                      Icons.travel_explore_outlined,
                      () => unawaited(_workspaceResearch(project)),
                      fullRow: true,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: navigationTile(
                          'Schedule',
                          Icons.calendar_month_outlined,
                          () => unawaited(_workspaceCalendar(project)),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: navigationTile(
                          'Main chat',
                          Icons.home_outlined,
                          () => runFromSidebar(() => go(Scene.chat)),
                        ),
                      ),
                    ],
                  ),
                ]),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _newWorkspaceItem(Data project) async {
    var title = '';
    var objective = '';
    final value = await panel<Map<String, String>>(
      'New item',
      (c, update) => [
        field('Item title', (text) => update(() => title = text), lines: 1),
        field(
          'What should the manager work on?',
          (text) => update(() => objective = text),
          lines: 2,
        ),
        FilledButton(
          onPressed: title.trim().isEmpty
              ? null
              : () => Navigator.pop(c, {
                  'title': title.trim(),
                  'objective': objective.trim(),
                }),
          child: const Text('Create item'),
        ),
      ],
    );
    if (value == null) return;
    final item = ws.createContentItem(
      workspaceId: project['id'].toString(),
      title: value['title']!,
      objective: value['objective'] ?? '',
      format: kinds[project['kind'] as int],
    );
    ws.focusContent(item.workspaceId, item.id);
    refresh();
  }

  Directory _workspaceOutput(String pid) =>
      ctrl.bridge?.toolkit.outputDirFor(pid) ??
      Directory(
        '${ctrl.dataDir}${Platform.pathSeparator}Outputs${Platform.pathSeparator}${WorkspaceContractCompat.safeSegment(pid)}',
      );

  bool _isCanonicalProjectOutputPath(
    String workspaceId,
    String candidatePath,
  ) {
    if (candidatePath.isEmpty ||
        (!Platform.isWindows && candidatePath.contains('\\'))) {
      return false;
    }
    final sep = Platform.pathSeparator;
    String native(String p) => Platform.isWindows ? p.replaceAll('/', sep) : p;
    String compare(String p) => Platform.isWindows ? p.toLowerCase() : p;
    final reserved = RegExp(
      r'^(con|prn|aux|nul|conin\$|conout\$|com[0-9¹²³]|lpt[0-9¹²³])(?:\.|$)',
      caseSensitive: false,
    );
    final root = native(_workspaceOutput(workspaceId).absolute.path);
    final cleanRoot = root.endsWith(sep)
        ? root.substring(0, root.length - 1)
        : root;
    final requested = native(candidatePath);
    if (requested.split(sep).any((part) => part == '.' || part == '..')) {
      return false;
    }
    final candidate = File(requested).absolute.path;
    if (!compare(candidate).startsWith('${compare(cleanRoot)}$sep')) {
      return false;
    }
    final suffix = candidate.substring(cleanRoot.length + 1).split(sep);
    if (suffix.isEmpty ||
        suffix.any(
          (part) =>
              part.isEmpty ||
              part.endsWith('.') ||
              part.endsWith(' ') ||
              part.contains(RegExp(r'[<>:"|?*\x00-\x1f]')) ||
              reserved.hasMatch(part),
        )) {
      return false;
    }
    try {
      if (FileSystemEntity.typeSync(cleanRoot, followLinks: false) !=
          FileSystemEntityType.directory) {
        return false;
      }
      var expected = Directory(cleanRoot).resolveSymbolicLinksSync();
      if (expected.endsWith(sep)) {
        expected = expected.substring(0, expected.length - 1);
      }
      var current = cleanRoot;
      for (final (index, part) in suffix.indexed) {
        current = '$current$sep$part';
        final type = FileSystemEntity.typeSync(current, followLinks: false);
        if (type == FileSystemEntityType.notFound ||
            type == FileSystemEntityType.link) {
          return false;
        }
        if (index < suffix.length - 1 &&
            type != FileSystemEntityType.directory) {
          return false;
        }
        if (index == suffix.length - 1 && type != FileSystemEntityType.file) {
          return false;
        }
        expected = '$expected$sep$part';
        if (compare(File(current).resolveSymbolicLinksSync()) !=
            compare(expected)) {
          return false;
        }
      }
      return true;
    } on FileSystemException {
      return false;
    }
  }

  String? _itemFile(ContentItem item, Object? value) {
    if (value is! String || value.isEmpty) return null;
    final root = _workspaceOutput(item.workspaceId).path;
    if (WorkspaceContractCompat.isCanonicalItemPath(root, item.id, value) &&
        File(value).existsSync()) {
      return value;
    }
    if ((isVideoFile(value) || isImageFile(value)) &&
        _isCanonicalProjectOutputPath(item.workspaceId, value)) {
      return value;
    }
    return null;
  }

  Data? _latestItemJob(ContentItem item) => ws.goals
      .where((g) => g['projectId'] == item.workspaceId && g['itemId'] == item.id)
      .firstOrNull;

  String? _itemVideoPath(ContentItem item) {
    final revision = _visibleRevision(item);
    for (final row in revision?.outputManifest ?? const <Data>[]) {
      final path = _itemFile(item, row['path']);
      if (path != null && isVideoFile(path)) return path;
    }
    for (final artifact in ws.artifacts) {
      if (artifact['projectId'] != item.workspaceId ||
          artifact['itemId'] != item.id) {
        continue;
      }
      final path = _itemFile(item, artifact['path']);
      if (path != null && isVideoFile(path)) return path;
    }
    return null;
  }

  String? _itemCoverPath(ContentItem item) {
    final revision = _visibleRevision(item);
    for (final row in revision?.outputManifest ?? const <Data>[]) {
      final path = _itemFile(item, row['path']);
      if (path != null && isImageFile(path)) return path;
    }
    for (final artifact in ws.artifacts) {
      if (artifact['projectId'] != item.workspaceId ||
          artifact['itemId'] != item.id) {
        continue;
      }
      final path = _itemFile(item, artifact['path']);
      if (path != null && isImageFile(path)) return path;
    }
    final videoPath = _itemVideoPath(item);
    if (videoPath == null) return null;
    final sep = Platform.pathSeparator;
    final slash = videoPath.lastIndexOf(RegExp(r'[/\\]'));
    final name = slash >= 0 ? videoPath.substring(slash + 1) : videoPath;
    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    final dir = File(videoPath).parent;
    String norm(String p) =>
        Platform.isWindows ? p.replaceAll('/', sep).toLowerCase() : p;
    final cleanRoot = norm(
      _workspaceOutput(item.workspaceId).absolute.path,
    ).replaceAll(RegExp(r'[/\\]+$'), '');
    final cleanDir = norm(dir.absolute.path).replaceAll(RegExp(r'[/\\]+$'), '');
    final inSubdir = cleanDir != cleanRoot;
    final candidates = <String>[
      for (final ext in const ['.png', '.jpg', '.jpeg', '.webp']) ...[
        if (stem.isNotEmpty) ...[
          '${dir.path}$sep$stem$ext',
          '${dir.path}$sep$stem-cover$ext',
          '${dir.path}$sep${stem}_cover$ext',
          '${dir.path}$sep$stem-thumb$ext',
          '${dir.path}$sep${stem}_thumb$ext',
          '${dir.path}$sep$stem-poster$ext',
          '${dir.path}$sep${stem}_poster$ext',
        ],
        if (inSubdir) ...[
          '${dir.path}${sep}cover$ext',
          '${dir.path}${sep}thumb$ext',
          '${dir.path}${sep}thumbnail$ext',
          '${dir.path}${sep}poster$ext',
        ],
      ],
    ];
    for (final candidate in candidates) {
      final verified = _itemFile(item, candidate);
      if (verified != null && isImageFile(verified)) return verified;
    }
    return null;
  }

  bool _itemHasRunningJob(ContentItem item) {
    final job = _latestItemJob(item);
    if (job != null) {
      if (job['status'] == 'running') return true;
      final steps =
          (job['steps'] as List?)?.whereType<Data>() ?? const <Data>[];
      if (steps.any((s) => s['status'] == 'running')) return true;
    }
    final active = ctrl.activeRunFor('${item.workspaceId}/0');
    if (active != null && active.studioConfig != null) {
      final project = ws.find(item.workspaceId);
      if (active.assignedItemId == item.id ||
          (active.assignedItemId == null &&
              project?['workingItemId'] == item.id)) {
        return true;
      }
    }
    return false;
  }

  bool _itemIsCancelledWithoutDeliverable(ContentItem item) {
    if (item.archived) return false;
    final job = _latestItemJob(item);
    return job != null &&
        job['status'] == 'cancelled' &&
        _itemVideoPath(item) == null;
  }

  (String, Color) _itemStageBadge(ContentItem item) {
    if (_itemHasRunningJob(item) || item.stage == 'production') {
      return ('Rendering', iris);
    }
    if (_itemIsCancelledWithoutDeliverable(item)) return ('Stopped', muted);
    if (_itemVideoPath(item) != null || item.stage == 'review') {
      return ('Ready', mint);
    }
    if (item.stage == 'research_only') return ('Research', iris);
    if (item.stage == 'planning') return ('Planning', muted);
    if (item.archived || item.stage == 'archived') return ('Archived', muted);
    return (_recordLabel(item.stage), muted);
  }

  Widget _itemStagePill(String text, Color tint) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: tint.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(99),
      border: Border.all(color: tint.withValues(alpha: 0.18)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 5,
          height: 5,
          decoration: BoxDecoration(color: tint, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: caption.copyWith(
            color: tint,
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            height: 1.1,
          ),
        ),
      ],
    ),
  );

  String _itemNextAction(ContentItem item) {
    final job = _latestItemJob(item);
    final videoPath = _itemVideoPath(item);
    if (_itemHasRunningJob(item)) return 'Working in chat';
    if (job != null && job['status'] == 'cancelled' && videoPath == null) {
      return 'Stopped';
    }
    if (job != null &&
        (job['status'] == 'needs_input' || job['status'] == 'failed')) {
      return job['reason']?.toString() ?? 'Check the work status';
    }
    if (item.stage == 'production') return 'Working in chat';
    if (videoPath != null || item.stage == 'review') return 'Play or upload';
    if (job != null && job['status'] == 'awaiting_review') {
      return 'Review draft';
    }
    if (item.stage == 'research_only') {
      return item.sourceRefs.isEmpty ? 'Waiting for sources' : 'Review sources';
    }
    if (item.stage == 'planning' &&
        item.objective.trim().isEmpty &&
        item.sourceRefs.isEmpty &&
        item.currentRevisionId == null) {
      return 'Waiting for brief';
    }
    if (item.currentRevisionId != null) return 'Review draft';
    return item.sourceRefs.isEmpty ? 'Waiting for brief' : 'Review sources';
  }

  Future<void> workspaceContent(Data project) => panel<void>('Content', (c, _) {
    final items = ws
        .itemsForWorkspace(project['id'] as String)
        .where((item) => !_itemIsCancelledWithoutDeliverable(item))
        .toList();
    return [
      if (items.isEmpty) const Text('No content items yet.'),
      for (final item in items)
        ListTile(
          leading: _itemThumbnail(item),
          title: Text(item.title),
          subtitle: Text(
            [
              'Stage: ${_itemStageBadge(item).$1}',
              if (_visibleRevision(item) case final revision?)
                if (revision.verificationResults.isNotEmpty)
                  'Last verified change: v${revision.version} · ${revision.changeNotes.isEmpty ? revision.createdAt : revision.changeNotes}'
                else
                  'Latest change: v${revision.version} · not verified',
              'Next: ${_itemNextAction(item)}',
              if (item.deadline case final deadline?) 'Deadline: $deadline',
            ].join('\n'),
          ),
          onTap: () {
            Navigator.pop(c);
            _openWorkspaceItem(item.id);
          },
        ),
      workspaceHistoryLinks(project, beforeOpen: () => Navigator.pop(c)),
    ];
  });

  Widget? _itemThumbnail(
    ContentItem item, {
    double width = 52,
    double height = 44,
  }) {
    final cover = _itemCoverPath(item);
    if (cover != null) {
      return Image.file(
        File(cover),
        width: width,
        height: height,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
      );
    }
    if (_itemVideoPath(item) != null) {
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: mint.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: mint.withValues(alpha: 0.24)),
        ),
        alignment: Alignment.center,
        child: Icon(Icons.play_arrow_rounded, size: 22, color: mint),
      );
    }
    return null;
  }

  ContentRevision? _visibleRevision(ContentItem item) => item
      .activeVariantIds
      .values
      .expand(ws.revisionsForVariant)
      .where((revision) => revision.id == item.currentRevisionId)
      .firstOrNull;

  Future<void> _itemDetails(ContentItem item) => panel<void>(item.title, (
    c,
    _,
  ) {
    final releases = ws.releaseIntents.where(
      (r) => r.workspaceId == item.workspaceId && r.itemId == item.id,
    );
    final approvals = ws.approvals.where(
      (a) => a['projectId'] == item.workspaceId && a['itemId'] == item.id,
    );
    final readyVideo = _itemVideoPath(item);
    return [
      Text('Stage: ${_itemStageBadge(item).$1} · ${item.privacy}', style: label),
      if (item.objective.isNotEmpty) Text(item.objective),
      productionLink(ctrl, item.workspaceId, item.id) ?? Text('Next: ${_itemNextAction(item)}'),
      if (item.deadline case final deadline?) Text('Deadline: $deadline'),
      gap,
      Text('Versions & previews', style: label),
      if (readyVideo != null && item.activeVariantIds.isEmpty)
        ListTile(
          leading: Icon(Icons.play_circle_outline_rounded, color: mint),
          title: const Text('Rendered video'),
          subtitle: Text(
            readyVideo.substring(readyVideo.lastIndexOf(RegExp(r'[/\\]')) + 1),
          ),
          onTap: () => openMedia(readyVideo),
        ),
      if (item.activeVariantIds.isEmpty && readyVideo == null)
        const Text('No versions yet.'),
      for (final entry in item.activeVariantIds.entries) ...[
        Text(entry.key, style: small),
        for (final revision in ws.revisionsForVariant(entry.value).reversed)
          _itemVersion(item, revision),
      ],
      gap,
      Text('Source packet', style: label),
      if (item.sourceRefs.isEmpty) const Text('No saved sources.'),
      for (final source in item.sourceRefs)
        ListTile(
          title: Text('${source['title'] ?? source['url'] ?? 'Saved source'}'),
          subtitle: source['url'] == null ? null : Text('${source['url']}'),
        ),
      gap,
      Text('Scene changes', style: label),
      if (item.shots.isEmpty) const Text('No saved scenes.'),
      for (final (index, scene) in item.shots.indexed)
        ListTile(
          title: Text(
            'Scene ${index + 1} · ${scene['title'] ?? scene['visual'] ?? 'Saved scene'}',
          ),
          subtitle: scene['narration'] == null
              ? null
              : Text('${scene['narration']}'),
        ),
      gap,
      Text('Review & approvals', style: label),
      if (releases.isEmpty && approvals.isEmpty)
        const Text('No release or approval records.'),
      for (final release in releases)
        ListTile(
          title: Text(release.destination),
          subtitle: Text(
            '${_recordLabel(release.state.toWire())} · v${release.revisionVersion} · ${release.visibility}',
          ),
        ),
      for (final approval in approvals)
        ListTile(
          title: Text(approvalTitle(approval)),
          subtitle: Text(_recordLabel('${approval['status']}')),
        ),
      if (approvals.any((a) => a['status'] == 'pending'))
        TextButton(
          onPressed: () {
            Navigator.pop(c);
            approvalsDialog();
          },
          child: const Text('Open approval queue'),
        ),
    ];
  });

  Widget _itemVersion(
    ContentItem item,
    ContentRevision revision,
  ) => ExpansionTile(
    title: Text(
      'Version ${revision.version}${revision.id == item.currentRevisionId ? ' · Current' : ''}',
    ),
    subtitle: Text(
      revision.stale ? 'Stale' : _recordLabel(revision.approvalState.toWire()),
    ),
    children: [
      if (revision.changeNotes.isNotEmpty) Text(revision.changeNotes),
      for (final result in revision.verificationResults.entries)
        ListTile(
          title: Text(_recordLabel(result.key)),
          subtitle: Text('${result.value}'),
        ),
      if (revision.outputManifest.isEmpty) const Text('No saved previews.'),
      for (final output in revision.outputManifest)
        _workspacePreview(item, output),
    ],
  );

  Widget _workspacePreview(ContentItem item, Data output) {
    final path = _itemFile(item, output['path']);
    return ListTile(
      title: Text(
        _recordLabel('${output['kind'] ?? output['name'] ?? 'Output'}'),
      ),
      subtitle: path == null
          ? const Text('Not available in this item’s local files')
          : null,
      onTap: path == null ? null : () => openMedia(path),
    );
  }

  String _recordLabel(String raw) {
    final text = raw
        .replaceAllMapped(
          RegExp(r'([a-z])([A-Z])'),
          (m) => '${m[1]} ${m[2]!.toLowerCase()}',
        )
        .replaceAll('_', ' ');
    return text.isEmpty ? '' : '${text[0].toUpperCase()}${text.substring(1)}';
  }

  Future<void> _workspaceResearch(Data project) async {
    final pid = project['id'] as String;
    final selected = ws.itemForThread('$pid/0');
    var question = '';
    final draft = await panel<String>('Research & Insights', (c, update) {
      final records = ws.evidenceRecords(
        workspaceId: pid,
        itemId: selected?.id,
        revisionId: selected?.currentRevisionId,
        includeAllItems: selected == null,
      );
      final assignments = ctrl.researchCheckpoints.where(
        (row) => row['workspaceId'] == pid,
      );
      return [
        const Text(
          'Ask the manager a focused question. You can review it in chat before sending.',
        ),
        field(
          'Research question',
          (value) => update(() => question = value),
          lines: 2,
        ),
        FilledButton(
          onPressed: question.trim().isEmpty
              ? null
              : () => Navigator.pop(c, question.trim()),
          child: const Text('Draft in manager chat'),
        ),
        OutlinedButton.icon(
          onPressed: () => unawaited(_monitorTopic(project)),
          icon: const Icon(Icons.notifications_active_outlined),
          label: const Text('Monitor this topic'),
        ),
        gap,
        Text('Saved research', style: label),
        if (records.isEmpty && assignments.isEmpty)
          const Text('No research assignments or findings yet.'),
        for (final row in assignments)
          ListTile(
            title: Text('${row['question'] ?? 'Research assignment'}'),
            subtitle: Text(_recordLabel('${row['state'] ?? ''}')),
          ),
        for (final record in records)
          ExpansionTile(
            title: Text(record.title),
            subtitle: Text(
              '${record.linkLabel} · ${_recordLabel(record.status)}'
              '${record.platform == null ? '' : ' · ${record.platform}'}',
            ),
            children: [
              if (record.canonicalUrl case final url?)
                ListTile(title: Text(url)),
              if (record.supportedClaim case final claim?)
                ListTile(title: Text(claim)),
              if (record.excerpt case final excerpt?)
                ListTile(title: Text(excerpt)),
              if (!record.isLinked && selected != null)
                TextButton(
                  onPressed: () => _linkEvidencePreview(record, selected),
                  child: const Text('Link to this item'),
                ),
            ],
          ),
      ];
    });
    if (!mounted || draft == null) return;
    enter(project, role: 0);
    input.text = [
      if (input.text.trim().isNotEmpty) input.text,
      draft,
    ].join('\n\n');
    (ws.data['drafts'] as Map)[thread] = input.text;
    refresh();
    focus.requestFocus();
  }

  Future<void> _monitorTopic(Data project) async {
    var topic = '';
    var channels = '';
    var platform = ResearchPlatform.youtube;
    var itemId = '';
    var cadence = 'daily';
    var time = '09:00';
    var quietStart = '22:00';
    var quietEnd = '07:00';
    var budget = 4;
    var delivery = 'brief';
    final value = await panel<Map<String, dynamic>>(
      'Monitor this topic',
      (c, update) => [
        const Text('Optional public checks run only while this device is on.'),
        const SizedBox(height: 8),
        DropdownButtonFormField<ResearchPlatform>(
          initialValue: platform,
          decoration: const InputDecoration(labelText: 'Network'),
          items: [
            for (final entry in TopicWatches.platforms.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: (next) =>
              update(() => platform = next ?? ResearchPlatform.youtube),
        ),
        Text(switch (platform) {
          ResearchPlatform.linkedin => 'Enter a public member or company link, and leave the topic blank.',
          ResearchPlatform.reddit => 'Search for a topic or enter public subreddit links.',
          ResearchPlatform.tiktok => 'Search for a topic or enter public profile links.',
          ResearchPlatform.x || ResearchPlatform.instagram => 'Enter a public topic; profile watches are not available on this network.',
          _ => 'Search for a topic or enter public YouTube channels.',
        }),
        field('Public topic', (text) => update(() => topic = text), lines: 1),
        field(
          'Public channels (comma-separated, optional)',
          (text) => update(() => channels = text),
        ),
        DropdownButtonFormField<String>(
          initialValue: itemId,
          items: [
            const DropdownMenuItem(value: '', child: Text('No item binding')),
            for (final item in ws.itemsForWorkspace(project['id'].toString()))
              DropdownMenuItem(
                value: item.id,
                child: Text(item.title, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (next) => update(() => itemId = next ?? ''),
        ),
        DropdownButtonFormField<String>(
          initialValue: cadence,
          items: const [
            DropdownMenuItem(value: 'daily', child: Text('Daily')),
            DropdownMenuItem(value: 'weekly', child: Text('Weekly')),
          ],
          onChanged: (next) => update(() => cadence = next ?? 'daily'),
        ),
        field('Local time (HH:mm)', (text) => update(() => time = text)),
        DropdownButtonFormField<int>(
          initialValue: budget,
          items: [
            for (final n in [4, 5, 6, 7, 8])
              DropdownMenuItem(value: n, child: Text('$n calls per run')),
          ],
          onChanged: (next) => update(() => budget = next ?? 4),
        ),
        field(
          'Quiet hours start (HH:mm)',
          (text) => update(() => quietStart = text),
        ),
        field(
          'Quiet hours end (HH:mm)',
          (text) => update(() => quietEnd = text),
        ),
        DropdownButtonFormField<String>(
          initialValue: delivery,
          items: const [
            DropdownMenuItem(
              value: 'brief',
              child: Text('Bundle into next first-message brief'),
            ),
            DropdownMenuItem(
              value: 'notify',
              child: Text('Notify only for time-sensitive findings'),
            ),
          ],
          onChanged: (next) => update(() => delivery = next ?? 'brief'),
        ),
        FilledButton(
          onPressed: topic.trim().isEmpty && channels.trim().isEmpty
              ? null
              : () => Navigator.pop(c, {
                  'topic': topic,
                  'channels': channels,
                  'itemId': itemId,
                  'cadence': cadence,
                  'time': time,
                  'quietStart': quietStart,
                  'quietEnd': quietEnd,
                  'budget': budget,
                  'delivery': delivery,
                }),
          child: const Text('Create monitor'),
        ),
      ],
    );
    if (value == null) return;
    int? minutes(String text) {
      final match = RegExp(r'^([01]\d|2[0-3]):([0-5]\d)$').firstMatch(text);
      return match == null
          ? null
          : int.parse(match[1]!) * 60 + int.parse(match[2]!);
    }

    final minute = minutes('${value['time']}');
    final quietFrom = minutes('${value['quietStart']}');
    final quietTo = minutes('${value['quietEnd']}');
    if (minute == null || quietFrom == null || quietTo == null) {
      tell('Use HH:mm for the schedule and quiet hours.');
      return;
    }
    try {
      ctrl.createMonitor(
        projectId: project['id'].toString(),
        topic: '${value['topic']}',
        channels: '${value['channels']}'
            .split(',')
            .map((entry) => entry.trim())
            .where((entry) => entry.isNotEmpty)
            .toList(),
        cadence: '${value['cadence']}',
        minute: minute,
        itemId: '${value['itemId'] ?? ''}'.isEmpty
            ? null
            : '${value['itemId']}',
        callBudget: value['budget'] as int,
        quietStart: quietFrom,
        quietEnd: quietTo,
        delivery: '${value['delivery']}',
        platform: platform,
      );
      tell('Topic monitor created.');
    } on FormatException catch (error) {
      tell(error.message);
    }
  }

  Future<void> _linkEvidencePreview(
    EvidenceRecord record,
    ContentItem item,
  ) async {
    final current = ws.contentItem(item.id);
    if (current == null ||
        current.archived ||
        current.workspaceId != item.workspaceId ||
        ws.find(item.workspaceId)?['closed'] == true) {
      return;
    }
    final linked = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Link ${record.title} to ${item.title}?'),
        content: Text(
          [
            record.canonicalUrl ?? 'No public link',
            record.supportedClaim ?? record.excerpt ?? 'No saved excerpt',
            'Status: ${_recordLabel(record.status)}',
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Link to this item'),
          ),
        ],
      ),
    );
    if (linked != true) return;
    final latest = ws.contentItem(item.id);
    if (latest == null ||
        latest.archived ||
        latest.workspaceId != item.workspaceId ||
        ws.find(item.workspaceId)?['closed'] == true) {
      return;
    }
    final url = record.canonicalUrl;
    if (url != null &&
        latest.sourceRefs.any(
          (source) =>
              (source['canonicalUrl'] ?? source['url'])?.toString() == url,
        )) {
      return;
    }
    ws.updateContentItem(
      latest.copyWith(
        sourceRefs: [
          ...latest.sourceRefs,
          {
            ...record.toJson(),
            'url': record.canonicalUrl,
            'claim': record.supportedClaim,
          },
        ],
      ),
    );
    refresh();
  }

  Future<void> _workspaceCalendar(Data project) => panel<void>('Calendar', (
    context,
    update,
  ) {
    final pid = project['id'];
    final seen = <String>{};
    final monitors = ctrl.schedules
        .where((row) => row['kind'] == 'monitor' && row['projectId'] == pid)
        .toList();
    final entries = [
      if (!ctrl.phoneLink.isReader)
        for (final job in ctrl.releaseDesk.jobs.where((j) => j['scope'] == pid))
          ListTile(
            title: Text('${job['variant']} · ${job['account']} · ${job['mode']}'),
            subtitle: Text('${job['wall']} · ${job['state']}'),
            onTap: () => _releaseDetail(job),
          ),
      for (final item in ws.itemsForWorkspace(pid as String))
        if (item.deadline case final deadline?)
          ListTile(
            title: Text(item.title),
            subtitle: Text('Deadline · $deadline'),
          ),
      for (final row in [
        ...ws.creatorSchedules,
        ...ws.routines,
        ...ws.publicationSchedules,
      ])
        if (row['kind'] != 'monitor' &&
            (row['projectId'] == pid || row['workspaceId'] == pid) &&
            seen.add('${row['id'] ?? row['name'] ?? row['title']}'))
          ListTile(
            title: Text(
              '${row['title'] ?? row['label'] ?? row['destination'] ?? 'Scheduled work'}',
            ),
            subtitle: Text(
              [
                row['when'] ?? row['nextDue'],
                row['status'],
              ].whereType<String>().join(' · '),
            ),
          ),
      for (final monitor in monitors)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Monitor · ${['${monitor['topic'] ?? ''}'.trim(), ...((monitor['channels'] as List? ?? const []).map((channel) => '$channel'))].where((value) => value.isNotEmpty).join(' · ')}',
                  style: label,
                ),
                Text(
                  [
                    monitor['cadence'] == 'check_in' ? 'When a check-in has no answer' : '${monitor['cadence']} · ${_minuteLabel(monitor['minute'])} local',
                    'Status: ${monitor['status']}',
                    if (monitor['reason'] case final String reason) reason,
                    if (monitor['nextAction'] case final String nextAction)
                      nextAction,
                    if (ctrl.monitorNetwork(monitor) case final network?
                        when monitor['platform'] != null)
                      'Network: $network',
                    if (monitor['lastSuccessfulCheck'] != null)
                      'Last successful check: ${monitor['lastSuccessfulCheck']}',
                    if (monitor['coverage'] != null)
                      'Coverage: ${monitor['coverage']}',
                    if (monitor['nextRun'] != null)
                      'Next run: ${monitor['nextRun']}',
                  ].join('\n'),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: monitor['enabled'] == true
                          ? () {
                              ctrl.stopMonitor(monitor);
                              refresh();
                            }
                          : null,
                      child: const Text('Stop'),
                    ),
                    TextButton(
                      onPressed: monitor['enabled'] == true
                          ? () async {
                              await ctrl.runMonitorNow(monitor);
                              if (context.mounted) update(() {});
                              refresh();
                            }
                          : null,
                      child: const Text('Run now'),
                    ),
                    TextButton(
                      onPressed: () {
                        ctrl.deleteMonitor(monitor);
                        refresh();
                      },
                      child: const Text('Delete'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      for (final release in ws.releaseIntents)
        if (release.workspaceId == pid && release.scheduledAt != null)
          ListTile(
            title: Text(release.destination),
            subtitle: Text(
              '${release.scheduledAt} · ${_recordLabel(release.state.toWire())}',
            ),
          ),
    ];
    return entries.isEmpty
        ? [const Text('No deadlines or scheduled work.')]
        : entries;
  });

  String _minuteLabel(Object? value) {
    final minute = value is num ? value.toInt() : 0;
    return '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';
  }

  Future<void> workspaceFiles(Data project) {
    final pid = project['id'] as String;
    final assets = ws.assetsForWorkspace(pid);
    return panel<void>(
      'Files',
      (_, _) => [
        Text('Reusable workspace assets', style: label),
        if (assets.isEmpty) const Text('No reusable assets.'),
        for (final asset in assets)
          ListTile(title: Text(asset.name), subtitle: Text(asset.relativePath)),
        Text('Workspace outputs', style: label),
        TextButton(
          onPressed: () => panel<void>(
            'Workspace outputs',
            (_, _) => [_buildProjectFilesList(pid)],
          ),
          child: const Text('Browse output files'),
        ),
        workspaceHistoryLinks(project),
      ],
    );
  }
}
