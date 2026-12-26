part of 'main.dart';

const _sceneTabs = [
  (Scene.chat, 'Chat', Icons.chat_bubble_outline_rounded),
  (Scene.list, 'Projects', Icons.grid_view_rounded),
  (Scene.activity, 'Activity', Icons.timeline_rounded),
];

/// Top-level frame: navigation, page header, and the today rail.
extension _Shell on _DeskState {
  Widget global() {
    final sidebar = !compact && !_browserOpen;
    final page = Column(
      children: [
        _pageHeader(sidebar: sidebar),
        Expanded(child: _page()),
        if (compact) _bottomNav(),
      ],
    );
    return ColoredBox(
      key: isHome ? _mainChatSkyKey : null,
      color: studioBg,
      child: SafeArea(
        child: Row(
          children: [
            if (sidebar) SizedBox(width: 252, child: _sidebar()),
            Expanded(child: page),
            if (isHome && !_browserOpen && MediaQuery.sizeOf(context).width >= 1180)
              SizedBox(
                width: 304,
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    border: Border(left: BorderSide(color: line)),
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: today(),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _page() {
    final inset = compact ? 16.0 : 28.0;
    return switch (scene) {
      Scene.activity => Padding(
        padding: EdgeInsets.symmetric(horizontal: inset),
        child: ActivityPanel(
          workspace: ws,
          controller: ctrl,
          onOpenThread: _openThreadKey,
          onOpenTools: tools,
          onOpenModels: modelSettings,
          onOpenApprovals: approvalsDialog,
          onChanged: refresh,
        ),
      ),
      Scene.list => projectsPage(),
      _ => Padding(
        padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 24),
        child: conversation(),
      ),
    };
  }

  Widget _pageHeader({required bool sidebar}) {
    final approvals = ws.pendingApprovals.length;
    return Container(
      height: 56,
      padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 20),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: sidebar || compact
                ? Text(
                    switch (scene) {
                      Scene.list => 'All projects',
                      Scene.activity => 'Runs and approvals',
                      _ => 'Creator manager',
                    },
                    style: label.copyWith(fontSize: 16),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  )
                : Align(
                    alignment: Alignment.centerLeft,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        children: [
                          for (final t in _sceneTabs)
                            TextButton(
                              key: ValueKey('nav-${t.$1.name}'),
                              onPressed: () => go(t.$1),
                              style: TextButton.styleFrom(
                                foregroundColor: scene == t.$1 ? iris : muted,
                              ),
                              child: Text(t.$2),
                            ),
                        ],
                      ),
                    ),
                  ),
          ),
          if (approvals > 0)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: InkWell(
                onTap: approvalsDialog,
                borderRadius: BorderRadius.circular(99),
                child: statusBadge(
                  compact ? '$approvals' : '$approvals to approve',
                  color: amber,
                  icon: Icons.shield_outlined,
                ),
              ),
            ),
          if (!sidebar) action(Icons.search, 'Search', search, color: muted),
          if (isHome && MediaQuery.sizeOf(context).width < 1180)
            action(Icons.today_outlined, 'Today summary', todayDialog, color: muted),
          if (isHome && Platform.isWindows && !_browserOpen)
            action(Icons.language_rounded, 'Open browser', () => _showBrowser(), color: muted),
          if (!sidebar) _avatar(),
        ],
      ),
    );
  }

  Widget _bottomNav() => DecoratedBox(
    decoration: const BoxDecoration(
      border: Border(top: BorderSide(color: line)),
    ),
    child: Row(
      children: [
        for (final t in _sceneTabs)
          Expanded(
            child: Semantics(
              selected: scene == t.$1,
              button: true,
              child: InkWell(
                key: ValueKey('nav-${t.$1.name}'),
                onTap: () => go(t.$1),
                child: SizedBox(
                  height: 58,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Badge(
                        isLabelVisible: t.$1 == Scene.activity && ctrl.activeRunCount > 0,
                        backgroundColor: mint,
                        label: Text('${ctrl.activeRunCount}'),
                        child: Icon(t.$3, size: 21, color: scene == t.$1 ? iris : dim),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        t.$2,
                        style: caption.copyWith(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: scene == t.$1 ? iris : dim,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _avatar() => IconButton(
    onPressed: settings,
    tooltip: 'Settings (Ctrl+,)',
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 40, height: 40),
    icon: CircleAvatar(
      radius: 15,
      backgroundColor: irisSoft,
      child: Text(
        (ws.profile['name'] as String? ?? '').trim().isEmpty
            ? 'U'
            : ws.profile['name'].toString().characters.first.toUpperCase(),
        style: const TextStyle(
          color: iris,
          fontWeight: FontWeight.w700,
          fontSize: 13.5,
        ),
      ),
    ),
  );

  Widget _navRow(
    IconData icon,
    String text,
    VoidCallback tap, {
    Key? key,
    bool selected = false,
    String? trailing,
    Color? trailingColor,
  }) => Semantics(
    key: key,
    selected: selected,
    button: true,
    child: Material(
      color: selected ? studioSelected : Colors.transparent,
      borderRadius: BorderRadius.circular(radiusSm),
      child: InkWell(
        onTap: tap,
        borderRadius: BorderRadius.circular(radiusSm),
        hoverColor: studioHover,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Row(
            children: [
              Icon(icon, size: 18, color: selected ? iris : muted),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    letterSpacing: -.2,
                    color: selected ? iris : ink,
                  ),
                ),
              ),
              if (trailing != null)
                Text(
                  trailing,
                  style: caption.copyWith(
                    color: trailingColor ?? dim,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _navHeading(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 20, 10, 6),
    child: Text(text, style: caption.copyWith(fontWeight: FontWeight.w600)),
  );

  Widget _sidebar() {
    final due = ws.dueChecks(DateTime.now()).length;
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: studioRail,
        border: Border(right: BorderSide(color: line)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
            child: Row(
              children: [
                const Expanded(child: Text('Creator Agent', style: label)),
                action(Icons.search, 'Search (Ctrl+K)', search, color: muted, size: 34),
                action(Icons.add_rounded, 'New project (Ctrl+N)', newProject, color: muted, size: 34),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              children: [
                for (final t in _sceneTabs)
                  _navRow(
                    t.$3,
                    t.$2,
                    () => go(t.$1),
                    key: ValueKey('nav-${t.$1.name}'),
                    selected: scene == t.$1,
                    trailing: t.$1 == Scene.activity && ctrl.activeRunCount > 0
                        ? '${ctrl.activeRunCount}'
                        : null,
                    trailingColor: mint,
                  ),
                if (ws.active.isNotEmpty) ...[
                  _navHeading('Recent projects'),
                  for (final p in ws.active.take(6))
                    _navRow(
                      Icons.folder_outlined,
                      p['name'],
                      () => enter(p),
                      trailing: Workspace.progress(p) == null
                          ? null
                          : '${Workspace.progress(p)}%',
                    ),
                ],
                _navHeading('Library'),
                _navRow(
                  Icons.insights_rounded,
                  'Channel review',
                  metrics,
                  trailing: due > 0 ? '$due due' : null,
                  trailingColor: amber,
                ),
                _navRow(
                  Icons.edit_note_rounded,
                  'Private drafts',
                  draftLibrary,
                  trailing: ws.rows('posts').isEmpty ? null : '${ws.rows("posts").length}',
                ),
                _navRow(Icons.lightbulb_outline_rounded, 'Ideas', ideasDialog),
                _navRow(Icons.auto_awesome_motion_outlined, 'Memory & routines', memoryAndRoutines),
                if (Platform.isWindows)
                  _navRow(
                    Icons.movie_creation_outlined,
                    'Local video',
                    cuts,
                    trailing: cut == null ? null : 'Rendering…',
                    trailingColor: mint,
                  ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 14, 10),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: line)),
            ),
            child: Row(
              children: [
                _avatar(),
                const SizedBox(width: 4),
                Expanded(
                  child: Tooltip(
                    message: 'Models and engine (Ctrl+M)',
                    child: InkWell(
                      onTap: modelSettings,
                      borderRadius: BorderRadius.circular(radiusSm),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: statusBadge(_gatewayShortLabel(), color: _gatewayColor()),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget today() {
    final open = ws.tasks.where((t) => t['done'] != true).toList()
      ..sort(
        (a, b) => (a['due'] ?? '9999').toString().compareTo(b['due'] ?? '9999'),
      );
    final waiting = ws.pendingApprovals;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            Expanded(child: Text(dateLabel(DateTime.now()), style: label)),
            action(Icons.add, 'New task', () => addTask(), size: 34, color: muted),
          ],
        ),
        if (waiting.isNotEmpty) ...[
          gap,
          pane(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${waiting.length} decision${waiting.length == 1 ? "" : "s"} waiting',
                  style: label.copyWith(fontSize: 14.5),
                ),
                const SizedBox(height: 4),
                Text(
                  '${waiting.first["action"]} · ${waiting.first["destination"]}',
                  style: small,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 10),
                FilledButton(
                  onPressed: approvalsDialog,
                  child: const Text('Review approvals'),
                ),
              ],
            ),
            color: const Color(0xFFFFF8EC),
            borderColor: const Color(0xFFF0DDBB),
          ),
        ],
        const SizedBox(height: 6),
        if (open.isEmpty)
          const Text('No tasks due. Add a deadline or a reminder.', style: small),
        for (final t in open.take(5)) checkTask(t),
        Align(
          alignment: Alignment.centerLeft,
          child: Wrap(
            children: [
              TextButton(
                onPressed: tasksDialog,
                child: Text('Tasks (${ws.tasks.length})'),
              ),
              TextButton(
                onPressed: () => unawaited(send('/brief')),
                child: const Text('My brief'),
              ),
            ],
          ),
        ),
        managerCard(),
        if (ws.active.isNotEmpty) ...[
          const SizedBox(height: 24),
          const Text('In progress', style: label),
          const SizedBox(height: 4),
          for (final p in ws.active.take(4))
            InkWell(
              onTap: () => enter(p),
              borderRadius: BorderRadius.circular(radiusSm),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      p['name'],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                    ),
                    bar(p),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget projectsPage() {
    final projects = matches;
    final inset = compact ? 16.0 : 28.0;
    return CustomScrollView(
      key: const PageStorageKey('projects-list'),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 20, inset, 16),
          sliver: SliverToBoxAdapter(
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: compact ? double.infinity : 320,
                  child: TextField(
                    onChanged: _filterProjects,
                    decoration: const InputDecoration(
                      hintText: 'Search projects',
                      prefixIcon: Icon(Icons.search, size: 19),
                    ),
                  ),
                ),
                FilledButton.icon(
                  onPressed: newProject,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('New project'),
                ),
                TextButton(
                  onPressed: _toggleArchive,
                  child: Text(archive ? 'Show active' : 'Show archived'),
                ),
              ],
            ),
          ),
        ),
        if (projects.isEmpty)
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: inset, vertical: 24),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    archive
                        ? 'No archived projects'
                        : filter.isNotEmpty
                        ? 'No projects match “$filter”'
                        : 'No projects yet',
                    style: label.copyWith(fontSize: 18),
                  ),
                  const SizedBox(height: 6),
                  if (!archive && filter.isEmpty)
                    const Text(
                      'Create one for a video, post or stream. Its brief, drafts and team conversations stay together.',
                      style: small,
                    ),
                ],
              ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(inset, 0, inset, 28),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 420,
                mainAxisExtent: 204,
                mainAxisSpacing: 14,
                crossAxisSpacing: 14,
              ),
              itemCount: projects.length,
              itemBuilder: (context, i) => _projectCard(projects[i]),
            ),
          ),
      ],
    );
  }

  Widget _projectCard(Data p) {
    final goal = (p['goal'] as String? ?? '').trim();
    return Material(
      color: shade,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radiusLg),
        side: const BorderSide(color: line),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => archive ? reopen(p) : enter(p),
        hoverColor: studioHover,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      p['name'],
                      style: label.copyWith(fontSize: 16.5),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    archive
                        ? 'Reopen'
                        : Workspace.progress(p) == null
                        ? 'Planning'
                        : '${Workspace.progress(p)}%',
                    style: caption.copyWith(color: iris, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(kinds[p['kind'] as int], style: caption),
              const SizedBox(height: 10),
              Expanded(
                child: Text(
                  goal.isEmpty ? 'No brief yet.' : goal,
                  style: small,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Row(
                children: [
                  for (final int r in p['team'])
                    Padding(
                      padding: const EdgeInsets.only(right: 5),
                      child: Tooltip(message: roles[r], child: symbol(r, size: 20)),
                    ),
                ],
              ),
              bar(p),
            ],
          ),
        ),
      ),
    );
  }
}
