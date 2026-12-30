part of 'workspace.dart';

// The contract models are immutable; the stored JSON must remain mutable for
// the workspace's existing forget-and-restore flow.
Data _mutableWorkspaceRecord(Data json) => jsonDecode(jsonEncode(json)) as Data;

extension WorkspaceItems on Workspace {
  List<Data> get _items => rows('contentItems');
  List<Data> get _variants => rows('contentVariants');
  List<Data> get _revisions => rows('contentRevisions');
  List<Data> get _assets => rows('workspaceAssets');
  List<Data> get _releaseIntents => rows('releaseIntents');

  List<ReleaseIntent> get releaseIntents =>
      _releaseIntents.map(ReleaseIntent.fromJson).toList(growable: false);

  ReleaseIntent? releaseIntent(String intentId) {
    final row = _record(_releaseIntents, intentId);
    return row == null ? null : ReleaseIntent.fromJson(row);
  }

  void putReleaseIntent(ReleaseIntent intent) => _put(_releaseIntents, intent.toJson());

  Data? _record(List<Data> list, String id) =>
      list.where((row) => row['id'] == id).firstOrNull;

  void _put(List<Data> list, Data json) {
    final record = _mutableWorkspaceRecord(json);
    final index = list.indexWhere((row) => row['id'] == record['id']);
    if (index < 0) {
      list.add(record);
    } else {
      // A stage-only update must keep open source/scene editors attached.
      for (final key in ['sourceRefs','shots']) {
        if (record[key] is List && jsonEncode(record[key]) == jsonEncode(list[index][key])) {
          record[key] = list[index][key];
        }
      }
      list[index] = record;
    }
  }

  Data _requireActiveWorkspace(String workspaceId) {
    final project = find(workspaceId);
    if (project == null || project['closed'] == true) {
      throw ArgumentError('An active workspace is required');
    }
    return project;
  }

  ContentItem _requireActiveItem(String itemId) {
    final item = contentItem(itemId);
    if (item == null || item.archived) {
      throw ArgumentError('An active content item is required');
    }
    _requireActiveWorkspace(item.workspaceId);
    return item;
  }

  void _checkRemoved(Data record) {
    if (carriesForgotten(record)) {
      throw ArgumentError('This record contains details you removed');
    }
  }

  ContentItem createContentItem({
    required String workspaceId,
    required String title,
    String objective = '',
    List<String> ownerFacts = const [],
    String privacy = 'private',
    String format = '',
    int? targetDurationSec,
    String stopPoint = 'private_review',
    String? deadline,
  }) {
    _requireActiveWorkspace(workspaceId);
    if (title.trim().isEmpty) throw ArgumentError('Item title is required');
    final time = now();
    final item = ContentItem(
      id: id(),
      workspaceId: workspaceId,
      title: title.trim(),
      objective: objective,
      ownerFacts: ownerFacts,
      privacy: privacy,
      format: format,
      targetDurationSec: targetDurationSec,
      stopPoint: stopPoint,
      deadline: deadline,
      createdAt: time,
      updatedAt: time,
    );
    _checkRemoved(item.toJson());
    _put(_items, item.toJson());
    save();
    return item;
  }

  List<ContentItem> itemsForWorkspace(
    String workspaceId, {
    bool includeArchived = false,
  }) => [
    for (final item in _items)
      if (item['workspaceId'] == workspaceId &&
          (includeArchived || item['archived'] != true))
        ContentItem.fromJson(item),
  ];

  ContentItem? contentItem(String itemId) {
    final row = _record(_items, itemId);
    return row == null ? null : ContentItem.fromJson(row);
  }

  ContentItem updateContentItem(ContentItem item) {
    final stored = _requireActiveItem(item.id);
    if (stored.workspaceId != item.workspaceId) {
      throw ArgumentError('An item cannot move to another workspace');
    }
    if (item.title.trim().isEmpty) {
      throw ArgumentError('Item title is required');
    }
    final updated = item.copyWith(
      activeVariantIds: stored.activeVariantIds,
      currentRevisionId: stored.currentRevisionId,
      reusableAssetRefs: stored.reusableAssetRefs,
      createdAt: stored.createdAt,
      archived: stored.archived,
      updatedAt: now(),
    );
    _checkRemoved(updated.toJson());
    _put(_items, updated.toJson());
    save();
    return updated;
  }

  /// Makes a saved revision of this item the one later changes build on.
  void setCurrentRevision(String itemId, String revisionId) {
    final item = _requireActiveItem(itemId);
    if (item.currentRevisionId == revisionId) return;
    if (!_revisions.any((r) => r['id'] == revisionId && r['itemId'] == itemId)) {
      throw ArgumentError('That version belongs to another item');
    }
    _put(_items, item.copyWith(currentRevisionId: revisionId, updatedAt: now()).toJson());
    save();
  }

  void _unlinkItemFromAssets(String itemId) {
    for (final row in _assets.toList()) {
      if (!(row['linkedItemIds'] as List).contains(itemId)) continue;
      final asset = WorkspaceAsset.fromJson(row);
      _put(
        _assets,
        asset
            .copyWith(
              linkedItemIds: asset.linkedItemIds
                  .where((id) => id != itemId)
                  .toList(),
            )
            .toJson(),
      );
    }
  }

  void archiveContentItem(String itemId) {
    final item = contentItem(itemId);
    if (item == null || item.archived) return;
    _unlinkItemFromAssets(itemId);
    _put(
      _items,
      item
          .copyWith(
            archived: true,
            reusableAssetRefs: const [],
            updatedAt: now(),
          )
          .toJson(),
    );
    save();
  }

  void deleteContentItem(String itemId) {
    if (contentItem(itemId) == null) return;
    _unlinkItemFromAssets(itemId);
    _variants.removeWhere((variant) => variant['itemId'] == itemId);
    _revisions.removeWhere((revision) => revision['itemId'] == itemId);
    final project=find(contentItem(itemId)!.workspaceId);
    (project?['itemCovers'] as Map?)?.remove(itemId);
    if(project?['workingItemId']==itemId)project?.remove('workingItemId');
    rows('researchRecords').removeWhere((r)=>r['itemId']==itemId);
    rows('researchAssignments').removeWhere((r)=>r['itemId']==itemId);
    _items.removeWhere((item) => item['id'] == itemId);
    save();
  }

  ContentVariant? contentVariant(String variantId) {
    final row = _record(_variants, variantId);
    return row == null ? null : ContentVariant.fromJson(row);
  }

  ContentVariant ensureVariant(String itemId, String destination) {
    final item = _requireActiveItem(itemId);
    final label = destination.trim();
    if (label.isEmpty) throw ArgumentError('A destination is required');
    final existing = _variants
        .where((row) => row['itemId'] == itemId && row['destination'] == label)
        .firstOrNull;
    if (existing != null) return ContentVariant.fromJson(existing);

    final time = now();
    final variant = ContentVariant(
      id: id(),
      itemId: itemId,
      workspaceId: item.workspaceId,
      destination: label,
      createdAt: time,
      updatedAt: time,
    );
    _checkRemoved(variant.toJson());
    _put(_variants, variant.toJson());
    _put(
      _items,
      item
          .copyWith(
            activeVariantIds: {...item.activeVariantIds, label: variant.id},
            updatedAt: time,
          )
          .toJson(),
    );
    save();
    return variant;
  }

  ContentRevision commitRevision({
    required String itemId,
    required String variantId,
    required Data content,
    Map<String, String> assetChecksums = const {},
    String changeNotes = '',
    List<Data> outputManifest = const [],
    String? baseRevisionId,
    PublicationState approvalState = PublicationState.draft,
  }) {
    final item = _requireActiveItem(itemId);
    final variant = contentVariant(variantId);
    if (variant == null ||
        variant.itemId != itemId ||
        variant.workspaceId != item.workspaceId) {
      throw ArgumentError('The variant does not belong to this item');
    }
    final revisions = revisionsForVariant(variantId);
    if (baseRevisionId != null &&
        !revisions.any((revision) => revision.id == baseRevisionId)) {
      throw ArgumentError('The base revision does not belong to this variant');
    }
    final current = variant.currentRevisionId;
    final stale =
        baseRevisionId != null && current != null && baseRevisionId != current;
    final time = now();
    final revision = ContentRevision(
      id: id(),
      itemId: itemId,
      variantId: variantId,
      workspaceId: item.workspaceId,
      destination: variant.destination,
      version: revisions.fold(0, (highest, r) => max(highest, r.version)) + 1,
      parentRevisionId: baseRevisionId ?? current,
      content: content,
      assetChecksums: assetChecksums,
      changeNotes: changeNotes,
      approvalState: stale ? PublicationState.stale : approvalState,
      outputManifest: outputManifest,
      createdAt: time,
      stale: stale,
    );
    _checkRemoved(revision.toJson());
    _put(_revisions, revision.toJson());
    _put(
      _variants,
      variant
          .copyWith(
            revisionIds: [...variant.revisionIds, revision.id],
            currentRevisionId: stale ? current : revision.id,
            updatedAt: time,
          )
          .toJson(),
    );
    if (!stale) {
      _put(
        _items,
        item.copyWith(currentRevisionId: revision.id, updatedAt: time).toJson(),
      );
    }
    save();
    return revision;
  }

  List<ContentRevision> revisionsForVariant(String variantId) => [
    for (final revision in _revisions)
      if (revision['variantId'] == variantId)
        ContentRevision.fromJson(revision),
  ]..sort((a, b) => a.version.compareTo(b.version));

  WorkspaceAsset addWorkspaceAsset({
    required String workspaceId,
    required String name,
    required String relativePath,
    required String sha256,
    String mimeType = '',
  }) {
    final project = _requireActiveWorkspace(workspaceId);
    _validateRelativeFilename(relativePath);
    final asset = WorkspaceAsset(
      id: id(),
      workspaceId: workspaceId,
      name: name,
      relativePath: relativePath,
      sha256: sha256,
      mimeType: mimeType,
      createdAt: now(),
    );
    _checkRemoved(asset.toJson());
    final policy = WorkspacePolicy.fromLegacyProject(project);
    project['policy'] = _mutableWorkspaceRecord(
      policy
          .copyWith(reusableAssetIds: [...policy.reusableAssetIds, asset.id])
          .toJson(),
    );
    _put(_assets, asset.toJson());
    save();
    return asset;
  }

  void linkAssetToItem(String assetId, String itemId) {
    final item = _requireActiveItem(itemId);
    final row = _record(_assets, assetId);
    if (row == null || row['workspaceId'] != item.workspaceId) {
      throw ArgumentError('The asset does not belong to this workspace');
    }
    final asset = WorkspaceAsset.fromJson(row);
    if (asset.linkedItemIds.contains(itemId) &&
        item.reusableAssetRefs.contains(assetId)) {
      return;
    }
    _put(
      _assets,
      asset
          .copyWith(linkedItemIds: {...asset.linkedItemIds, itemId}.toList())
          .toJson(),
    );
    _put(
      _items,
      item
          .copyWith(
            reusableAssetRefs: {...item.reusableAssetRefs, assetId}.toList(),
            updatedAt: now(),
          )
          .toJson(),
    );
    save();
  }

  List<WorkspaceAsset> assetsForWorkspace(String workspaceId) => [
    for (final asset in _assets)
      if (asset['workspaceId'] == workspaceId) WorkspaceAsset.fromJson(asset),
  ];

  void _validateRelativeFilename(String value) {
    if (value.isEmpty ||
        value.contains(RegExp(r'[:\\\x00-\x1f]')) ||
        value
            .split('/')
            .any((part) => part.isEmpty || part == '.' || part == '..')) {
      throw ArgumentError('A canonical relative path is required');
    }
  }

  File resolveItemOutputFile(
    String workspaceOutputRoot,
    String itemId,
    String relativeFilename,
  ) {
    _validateRelativeFilename(relativeFilename);
    final directory = WorkspaceContractCompat.itemOutputDir(
      workspaceOutputRoot,
      itemId,
    );
    final file = File(
      '$directory${Platform.pathSeparator}${relativeFilename.replaceAll('/', Platform.pathSeparator)}',
    );
    if (!WorkspaceContractCompat.isCanonicalItemPath(
      workspaceOutputRoot,
      itemId,
      file.path,
    )) {
      throw ArgumentError(
        'The file is outside the content item output directory',
      );
    }
    return file;
  }

  ContentItem? _scopedItem(String workspaceId, String itemId) {
    final project = find(workspaceId);
    if (project == null || project['closed'] == true) return null;
    final row = _items
        .where(
          (row) =>
              row['workspaceId'] == workspaceId &&
              row['id'] == itemId &&
              row['archived'] != true,
        )
        .firstOrNull;
    return row == null ? null : ContentItem.fromJson(row);
  }

  bool _canShareContent(Data row) =>
      !containsProtectedContent(jsonEncode(row)) && !carriesForgotten(row);

  bool _shareableEvidence(Data row) =>
      row['private'] != true &&
      row['privacy'] != 'private' &&
      _canShareContent(row);

  List<Data> recallContentEvidence(String workspaceId, String itemId) {
    final item = _scopedItem(workspaceId, itemId);
    if (item == null) return const [];
    return [
      for (final row in [...item.sourceRefs, ...item.evidence])
        if (_shareableEvidence(row)) row,
    ];
  }

  String? exportContentItem(String workspaceId, String itemId, {String? variantId}) {
    final item = _scopedItem(workspaceId, itemId);
    if (item == null) return null;
    if (variantId != null && !_variants.any((row) =>
        row['id'] == variantId && row['itemId'] == itemId &&
        row['workspaceId'] == workspaceId)) {
      return null;
    }
    final scoped = {
      'item': item
          .copyWith(
            activeVariantIds: variantId == null ? item.activeVariantIds : {
              for (final entry in item.activeVariantIds.entries)
                if (entry.value == variantId) entry.key: entry.value,
            },
            currentRevisionId: variantId == null
                ? item.currentRevisionId : contentVariant(variantId)?.currentRevisionId,
            sourceRefs: item.sourceRefs.where(_shareableEvidence).toList(),
            evidence: item.evidence.where(_shareableEvidence).toList(),
          )
          .toJson(),
      'variants': [
        for (final row in _variants)
          if (row['itemId'] == itemId && row['workspaceId'] == workspaceId &&
              (variantId == null || row['id'] == variantId)) row,
      ],
      'revisions': [
        for (final row in _revisions)
          if (row['itemId'] == itemId && row['workspaceId'] == workspaceId &&
              (variantId == null || row['variantId'] == variantId)) row,
      ],
    };
    return _canShareContent(scoped) ? jsonEncode(scoped) : null;
  }
}
