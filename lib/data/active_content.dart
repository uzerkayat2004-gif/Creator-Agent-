part of 'workspace.dart';

extension ActiveContent on Workspace {
  Data? workingRecord(Data p) {
    final key = p['workingItemId'];
    if (key == null || p['closed'] == true) return null;
    return rows('contentItems')
        .where(
          (m) =>
              m['id'] == key &&
              m['workspaceId'] == p['id'] &&
              m['archived'] != true,
        )
        .firstOrNull;
  }

  ContentItem? itemForThread(String thread) {
    if (!thread.endsWith('/0') && !thread.endsWith('/1')) return null;
    final project = find(thread.substring(0, thread.length - 2));
    if (project == null) return null;
    final record = workingRecord(project);
    return record == null ? null : ContentItem.fromJson(record);
  }

  List<Data> activeInputs(Data p, String field, String old) {
    final r = workingRecord(p);
    return (((r == null ? p : r)[r == null ? old : field] ??= <Data>[]) as List)
        .cast<Data>();
  }

  void focusContent(String pid, String? itemId) {
    final project = find(pid);
    if (project == null || project['closed'] == true) return;
    final item = itemId == null ? null : contentItem(itemId);
    if (itemId != null &&
        (item == null || item.archived || item.workspaceId != pid)) {
      throw ArgumentError('Choose an active item from this workspace.');
    }
    if (project['workingItemId'] == itemId) return;
    if (itemId == null) {
      project.remove('workingItemId');
    } else {
      project['workingItemId'] = itemId;
    }
    save();
  }

  ContentItem startBrief(
    Data p,
    String objective, {
    String stop = 'private_review',
    bool takeLegacyInputs = false,
  }) {
    final pid = p['id'] as String;
    final copyInputs =
        takeLegacyInputs &&
        itemsForWorkspace(pid, includeArchived: true).isEmpty;
    final sources = copyInputs ? projectSources(p) : const <Data>[];
    final shots = copyInputs ? projectShots(p) : const <Data>[];
    final item = createContentItem(
      workspaceId: pid,
      title: clip(objective, 100),
      objective: objective,
      format: kinds[p['kind'] as int],
      stopPoint: stop,
    );
    final created = updateContentItem(
      item.copyWith(
        stage: stop == 'research_only' ? 'research_only' : 'planning',
        sourceRefs: sources,
        shots: shots,
      ),
    );
    if (copyInputs) {
      // Move the legacy editor's lists to the first brief so a pending
      // source review still updates that brief and no subsequent one.
      final saved = rows('contentItems')
          .firstWhere((r) => r['id'] == created.id);
      saved['sourceRefs'] = sources;
      saved['shots'] = shots;
      p['sources'] = <Data>[];
      p['shots'] = <Data>[];
    }
    focusContent(pid, created.id);
    return created;
  }

  /// Keep the original draft editor and versioned library consistent. Older
  /// pairs are indexed lazily on edit, never attributed to an unrelated project.
  void indexFounderDraft(Data post) {
    final pid = post['projectId'];
    if (pid is! String || find(pid) == null || find(pid)?['closed'] == true)
      return;
    if (containsProtectedContent(jsonEncode(post)) || carriesForgotten(post))
      return;
    final key = post['itemId'];
    ContentItem? item = key is String ? contentItem(key) : null;
    if (key != null &&
        (item == null || item.workspaceId != pid || item.archived))
      return;
    // Reuse an intentionally selected, empty founder brief once. Another
    // post always gets a new item, and only a revision updates the old pair.
    if (item == null) {
      final focused = itemForThread('$pid/0');
      if (focused != null &&
          focused.format == 'Founder story' &&
          focused.stage == 'planning' &&
          focused.activeVariantIds.isEmpty &&
          !rows('posts').any((p) => p['itemId'] == focused.id)) {
        item = focused;
        post['itemId'] = focused.id;
      }
    }
    if (item == null) {
      final source = '${post['source'] ?? ''}'.trim();
      item = createContentItem(
        workspaceId: pid,
        title: source.isEmpty ? 'Founder post' : clip(source, 90),
        format: 'Founder story',
        ownerFacts: source.isEmpty ? [] : [source],
      );
      post['itemId'] = item.id;
      item = updateContentItem(item.copyWith(stage: 'planning'));
    }
    for (final channel in ['X', 'LinkedIn']) {
      final versions = post[channel];
      if (versions is! List || versions.isEmpty) continue;
      final variant = ensureVariant(item.id, channel.toLowerCase());
      final previous = revisionsForVariant(variant.id);
      for (final text in versions.skip(previous.length)) {
        commitRevision(
          itemId: item.id,
          variantId: variant.id,
          content: {'text': text, 'postId': post['id']},
          changeNotes: '$channel draft',
        );
      }
    }
  }
}
