part of '../main.dart';

extension _WorkspaceHistory on _DeskState {
  Widget workspaceHistoryLinks(Data project, {VoidCallback? beforeOpen}) {
    final pid = project['id'] as String;
    final past =
        (project['previousWork'] as List?)?.whereType<Data>().toList() ?? [];
    final threads = historicalSpecialistThreads(ws, pid);
    if (past.isEmpty && threads.isEmpty) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        icon: const Icon(Icons.history),
        label: const Text('Previous work'),
        onPressed: () {
          beforeOpen?.call();
          panel<void>(
            'Previous work',
            (c, _) => [
              const Text(
                'Private, on this device. Earlier work is not approved for release.',
              ),
              for (final key in threads)
                ListTile(
                  title: Text(roles[int.parse(key.split('/').last)]),
                  subtitle: const Text('Read-only history'),
                  onTap: () {
                    Navigator.pop(c);
                    unawaited(showHistoricalThread(project, key));
                  },
                ),
              for (final row in past)
                ListTile(
                  title: Text(row['label']?.toString() ?? 'Earlier work'),
                  subtitle: Text(switch (row['kind']) {
                    'file' => '${row['path']}',
                    'draft' =>
                      (ws.data['drafts'] as Map)[row['thread']]?.toString() ??
                          'Saved draft',
                    'approval' => 'Earlier review; does not authorize release',
                    _ => 'Kept in this workspace',
                  }),
                ),
            ],
          );
        },
      ),
    );
  }

  Future<void> showHistoricalThread(Data project, String key) async {
    final pid = project['id'] as String;
    final role = int.parse(key.split('/').last);
    final originalName = ws
        .messages(key)
        .where((m) => m['me'] != true && m['source'] is String)
        .firstOrNull?['source'];
    var query = '';
    String? itemId;
    final items = ws.itemsForWorkspace(pid);
    await panel<void>(
      '${originalName ?? roles[role]} · Read-only history',
      (c, update) => [
        const Text(
          'This saved thread cannot run tools or receive new messages.',
        ),
        if (project['closed'] != true) ...[
          if (items.isNotEmpty)
            DropdownButton<String>(
              isExpanded: true,
              value: itemId,
              hint: const Text('Workspace context (no item)'),
              items: [
                for (final item in items)
                  DropdownMenuItem(value: item.id, child: Text(item.title)),
              ],
              onChanged: (value) => update(() => itemId = value),
            ),
          TextButton(
            onPressed: () {
              continueWithManager(ws, key, targetItemId: itemId);
              if (itemId != null) _workspaceItemIds[pid] = itemId!;
              Navigator.pop(c);
              enter(project, role: 0);
            },
            child: const Text('Continue with manager'),
          ),
        ],
        field(
          'Search this history',
          (s) => update(() => query = s.toLowerCase()),
        ),
        for (final m in ws.messages(key))
          if (query.isEmpty ||
              '${m['body'] ?? ''}'.toLowerCase().contains(query))
            ListTile(
              title: SelectableText(m['body']?.toString() ?? ''),
              subtitle: Text(
                '${m['me'] == true ? 'You' : m['source'] ?? roles[role]} · ${m['at'] ?? ''} · ${m['origin'] ?? ''}',
              ),
              trailing: m['artifactPath'] is String
                  ? IconButton(
                      tooltip: 'Open saved attachment',
                      onPressed: () => openMedia(m['artifactPath'] as String),
                      icon: const Icon(Icons.attach_file),
                    )
                  : null,
            ),
      ],
    );
  }
}
