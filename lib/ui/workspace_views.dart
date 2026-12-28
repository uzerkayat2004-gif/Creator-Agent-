part of '../main.dart';

extension _WorkspaceViews on _DeskState {
  ContentItem? _activeWorkspaceItem(Data project) {
    final pid = project['id'] as String;
    return ws.itemForThread('$pid/0');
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

  Widget _workspaceSidebar(Data project, {bool drawer = false}) {
    final pid = project['id'] as String;
    final items = ws.itemsForWorkspace(pid);
    final selected = _activeWorkspaceItem(project);
    final showResearcher =
        effectiveProjectRoles(ws, project).activeRoles.contains(1);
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
          VoidCallback action,
        ) => SizedBox(
          width: 98,
          child: innerTile(
            onTap: () => runFromSidebar(action),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 8),
            child: Row(
              children: [
                Icon(icon, size: 17, color: iris),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: small.copyWith(color: ink),
                  ),
                ),
              ],
            ),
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
                      if (items.isNotEmpty) ...[
                        gap,
                        railCard([
                          cardTitle(Icons.movie_outlined, 'Items'),
                          for (final item in items)
                            KeyedSubtree(
                              key: selected?.id == item.id
                                  ? const ValueKey('active-workspace-item')
                                  : ValueKey('workspace-item-${item.id}'),
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Material(
                                  color: selected?.id == item.id
                                      ? tone(0x183C70B8, 0x404B78C0)
                                      : Colors.transparent,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    side: BorderSide(
                                      color: selected?.id == item.id
                                          ? iris
                                          : studioLine,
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
                                                  Icon(
                                                    Icons.movie_outlined,
                                                    color: muted,
                                                  ),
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
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: small.copyWith(
                                                      color: ink,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 5),
                                                ConstrainedBox(
                                                  constraints:
                                                      const BoxConstraints(
                                                        maxWidth: 62,
                                                      ),
                                                  child: Text(
                                                    item.stage,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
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
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      navigationTile(
                        'Content',
                        Icons.dashboard_outlined,
                        () => unawaited(_workspaceContent(project)),
                      ),
                      navigationTile(
                        'Research',
                        Icons.travel_explore_outlined,
                        () => unawaited(_workspaceResearch(project)),
                      ),
                      navigationTile(
                        'Calendar',
                        Icons.calendar_month_outlined,
                        () => unawaited(_workspaceCalendar(project)),
                      ),
                      navigationTile(
                        'Files',
                        Icons.folder_open_outlined,
                        () => unawaited(_workspaceFiles(project)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  innerTile(
                    onTap: () => runFromSidebar(() => go(Scene.chat)),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.home_outlined, size: 18),
                        const SizedBox(width: 8),
                        Text('Main chat', style: small.copyWith(color: ink)),
                      ],
                    ),
                  ),
                ]),
              ),
            ],
          ),
        );
      },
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
        content: Text([
          record.canonicalUrl ?? 'No public link',
          record.supportedClaim ?? record.excerpt ?? 'No saved excerpt',
          'Status: ${_recordLabel(record.status)}',
        ].join('\n\n')),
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
