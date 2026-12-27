part of '../main.dart';

extension _WorkspaceViews on _DeskState {
  ContentItem? _activeWorkspaceItem(Data project) {
    final pid = project['id'] as String;
    final item = ws.contentItem(_workspaceItemIds[pid] ?? '');
    return item?.workspaceId == pid && item?.archived == false ? item : null;
  }

  void _openWorkspaceItem(String itemId) {
    final item = ws.contentItem(itemId);
    final owner = item == null ? null : ws.find(item.workspaceId);
    if (item == null ||
        item.archived ||
        owner == null ||
        owner['closed'] == true) {
      tell('This item is no longer active.');
      return;
    }
    if (project?['id'] != owner['id'] || agent != 0) enter(owner, role: 0);
    _selectWorkspaceItem(item.workspaceId, item.id);
    unawaited(_itemDetails(item));
  }

  Widget _workspaceNavigation(Data project) {
    final selected = _activeWorkspaceItem(project);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Frosted(
        radius: 32,
        color: glassStrong,
        child: SingleChildScrollView(
          key: const ValueKey('workspace-navigation'),
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final entry in [
                ('Content', () => _workspaceContent(project)),
                ('Research', () => _workspaceResearch(project)),
                ('Calendar', () => _workspaceCalendar(project)),
                ('Files', () => _workspaceFiles(project)),
              ])
                TextButton(
                  onPressed: entry.$2,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(76, 42),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    foregroundColor: muted,
                    shape: const StadiumBorder(),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(entry.$1),
                ),
              IconButton(
                tooltip: 'Project settings',
                onPressed: projectSettings,
                style: IconButton.styleFrom(
                  minimumSize: const Size(42, 42),
                  foregroundColor: muted,
                ),
                icon: const Icon(Icons.tune_rounded),
              ),
              if (selected != null)
                InputChip(
                  key: const ValueKey('active-workspace-item'),
                  label: Text(
                    selected.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  tooltip: 'Open active item',
                  onPressed: () => _openWorkspaceItem(selected.id),
                  onDeleted: () =>
                      _selectWorkspaceItem(selected.workspaceId, null),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _workspaceSidebar(Data project) {
    final pid = project['id'] as String;
    final items = ws.itemsForWorkspace(pid);
    final selected = _activeWorkspaceItem(project);
    final projects = ws.active;
    return Container(
      decoration: BoxDecoration(
        color: tone(0x14304050, 0x2E05080E),
        border: Border(right: BorderSide(color: glassEdge)),
      ),
      child: Stack(
        children: [
          EdgeFade(
            top: 58,
            topInset: 18,
            bottom: 26,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 78, 16, 22),
              children: [
                railCard([
                  cardTitle(Icons.movie_outlined, 'Items'),
                  if (items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                      child: Text('No items yet', style: small),
                    ),
                  for (final item in items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Material(
                        color: selected?.id == item.id
                            ? tone(0x183C70B8, 0x404B78C0)
                            : Colors.transparent,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(
                            color: selected?.id == item.id ? iris : studioLine,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => _openWorkspaceItem(item.id),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 7,
                            ),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 42,
                                  height: 42,
                                  child: FittedBox(
                                    fit: BoxFit.cover,
                                    child: _itemThumbnail(item) ??
                                        Icon(Icons.movie_outlined, color: muted),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          item.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: small.copyWith(color: ink),
                                        ),
                                      ),
                                      const SizedBox(width: 5),
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxWidth: 62,
                                        ),
                                        child: Text(
                                          item.stage,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: caption,
                                        ),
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
                ]),
                gap,
                railCard([
                  cardTitle(Icons.folder_outlined, 'Projects'),
                  for (final other in projects)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: KeyedSubtree(
                        key: other['id'] == pid
                            ? const ValueKey('current-workspace-project')
                            : ValueKey('workspace-project-${other["id"]}'),
                        child: innerTile(
                          selected: other['id'] == pid,
                          onTap: other['id'] == pid
                              ? null
                              : () => enter(other),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                other['name'].toString(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: small.copyWith(
                                  color: ink,
                                  fontWeight: other['id'] == pid
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                              bar(other),
                            ],
                          ),
                        ),
                      ),
                    ),
                ]),
              ],
            ),
          ),
          Positioned(
            left: 16,
            top: 16,
            child: roundButton(
              Icons.home_outlined,
              'Home',
              () => go(Scene.chat),
              solid: true,
              size: 46,
            ),
          ),
        ],
      ),
    );
  }

  Directory _workspaceOutput(String pid) =>
      ctrl.bridge?.toolkit.outputDirFor(pid) ??
      Directory(
        '${ctrl.dataDir}${Platform.pathSeparator}Outputs${Platform.pathSeparator}${WorkspaceContractCompat.safeSegment(pid)}',
      );

  String? _itemFile(ContentItem item, Object? value) {
    if (value is! String || value.isEmpty) return null;
    final root = _workspaceOutput(item.workspaceId).path;
    return WorkspaceContractCompat.isCanonicalItemPath(root, item.id, value) &&
            File(value).existsSync()
        ? value
        : null;
  }

  String _itemNextAction(ContentItem item) {
    final job = ws.goals
        .where(
          (g) => g['projectId'] == item.workspaceId && g['itemId'] == item.id,
        )
        .firstOrNull;
    if (job != null) {
      final steps =
          (job['steps'] as List?)?.whereType<Data>() ?? const <Data>[];
      final running = steps
          .where((s) => s['status'] == 'running')
          .firstOrNull?['title'];
      if (running != null) return '$running';
      if (job['status'] == 'awaiting_review') {
        return 'Review the private preview';
      }
      if (job['status'] == 'needs_input' || job['status'] == 'failed') {
        return job['reason']?.toString() ?? 'Check the work status';
      }
    }
    if (item.currentRevisionId != null) return 'Open the current version';
    return item.sourceRefs.isEmpty
        ? 'Add sources or give the manager a brief'
        : 'Review the source packet';
  }

  Future<void> _workspaceContent(Data project) => panel<void>('Content', (
    c,
    _,
  ) {
    final items = ws.itemsForWorkspace(project['id'] as String);
    return [
      if (items.isEmpty) const Text('No content items yet.'),
      for (final item in items)
        ListTile(
          leading: _itemThumbnail(item),
          title: Text(item.title),
          subtitle: Text(
            [
              'Stage: ${item.stage}',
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

  Widget? _itemThumbnail(ContentItem item) {
    final revision = _visibleRevision(item);
    for (final row in revision?.outputManifest ?? const <Data>[]) {
      final path = _itemFile(item, row['path']);
      if (path != null && isImageFile(path)) {
        return Image.file(
          File(path),
          width: 52,
          height: 44,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
        );
      }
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
    return [
      Text('Stage: ${item.stage} · ${item.privacy}', style: label),
      if (item.objective.isNotEmpty) Text(item.objective),
      Text('Next: ${_itemNextAction(item)}'),
      if (item.deadline case final deadline?) Text('Deadline: $deadline'),
      gap,
      Text('Versions & previews', style: label),
      if (item.activeVariantIds.isEmpty) const Text('No versions yet.'),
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
          title: Text('${approval['action'] ?? 'Approval'}'),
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
    final pid = project['id'];
    var question = '';
    final draft = await panel<String>('Research & Insights', (c, update) {
      final records = ws
          .rows('researchRecords')
          .where((row) => row['workspaceId'] == pid)
          .map(ResearchRecord.fromJson);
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
            title: Text(record.question),
            children: [
              for (final text in [
                ...record.observations,
                ...record.inferences,
                ...record.conflicts,
                record.uncertainty,
                record.recommendation,
                record.stopReason,
              ])
                if (text.isNotEmpty) ListTile(title: Text(text)),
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

  Future<void> _workspaceCalendar(Data project) => panel<void>('Calendar', (
    _,
    _,
  ) {
    final pid = project['id'];
    final entries = [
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
        if (row['projectId'] == pid || row['workspaceId'] == pid)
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

  Future<void> _workspaceFiles(Data project) {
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
