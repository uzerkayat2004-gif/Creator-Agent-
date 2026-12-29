import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../data/workspace.dart';
import '../../tools/creator_toolkit.dart';
import 'format_profiles.dart';
import 'plan_import.dart';
import 'timeline.dart';
import 'timeline_outputs.dart';
import 'timeline_store.dart';

/// Host authority. Check the current item and account when asset is null,
/// then each use (including dependencies). Never sourced from model arguments.
typedef CurrentGrant = bool Function(Data variant, Data? asset);

Data _copy(Data row) => jsonDecode(jsonEncode(row)) as Data;

Iterable<Data> _uses(Data asset) sync* {
  yield asset;
  for (final source
      in (asset['dependencies'] as List? ?? const []).cast<Data>()) {
    yield* _uses(source);
  }
}

/// Copy and approval live on the post. The usual revision index snapshots
/// these production settings with the words their creator reviewed.
final class Deliverable {
  const Deliverable({
    required this.channel,
    required this.text,
    required this.accountRef,
    required this.format,
    this.assets = const [],
    this.design,
    this.bindingVersion,
    this.title = '',
    this.description = '',
    this.altText = '',
    this.caption = '',
    this.tags = const [],
    this.cover,
    this.captions,
    this.crop = const {'fit': 'contain'},
    this.chapters = const [],
    this.titleAlternatives = const [],
    this.thread = const [],
    this.shotNotes = const [],
    this.credits = const [],
    this.sources = const [],
    this.language = '',
    this.audience = '',
  });

  final String channel,
      text,
      accountRef,
      format,
      title,
      description,
      altText,
      caption,
      language,
      audience;
  final List<Data> assets, chapters;
  final List<String> tags,
      titleAlternatives,
      thread,
      shotNotes,
      credits,
      sources;
  final Data crop;
  final Data? design;
  final String? bindingVersion;
  final String? cover, captions;

  String get label => FounderDrafts.draftLabel(channel);
  FormatProfile get profile => FormatProfile.forDestination(channel, format);
  String get _coverRole =>
      assets.any((a) => a['path'] == cover && a['role'] == 'thumbnail')
      ? 'thumbnail'
      : 'cover';
  Data get metadata => _copy({
    'profileVersion': FormatProfile.version,
    'design': ?design,
    'bindingVersion': ?bindingVersion,
    'destination': profile.destination,
    'format': profile.format,
    'accountRef': accountRef,
    'title': title,
    'description': description,
    'tags': tags,
    'crop': crop,
    'altText': altText,
    'caption': caption,
    'assets': assets,
    _coverRole: ?cover,
    'captions': ?captions,
    'chapters': chapters,
    'titleAlternatives': titleAlternatives,
    'thread': thread,
    'shotNotes': shotNotes,
    'credits': credits,
    'sources': sources,
    'language': language,
    'audience': audience,
    'visibility': 'private',
  });

  void validate() {
    if ([channel, text, accountRef, format].any((s) => s.trim().isEmpty)) {
      throw const FormatException(
        'Choose a destination, account, format and copy.',
      );
    }
    try {
      validateLayout(crop);
    } on TimelineRefusal {
      throw const FormatException('Choose how to frame the picture.');
    }
    final paths = <String>{};
    for (final asset in assets) {
      final path = asset['path'] as String;
      if (!paths.add(path) ||
          path.contains(RegExp(r'[:\\]')) ||
          path.split('/').any((p) => p.isEmpty || p == '.' || p == '..') ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(asset['sha256'].toString()) ||
          !{
            'creatorOwned',
            'ccLicensed',
            'publicDomain',
          }.contains(asset['rightsStatus'])) {
        throw const FormatException('Check each file, version and permission.');
      }
    }
    for (final entry in {_coverRole: cover, 'captions': captions}.entries) {
      if (entry.value != null &&
          !assets.any(
            (a) => a['role'] == entry.key && a['path'] == entry.value,
          )) {
        throw const FormatException(
          'Choose the exact cover and caption files.',
        );
      }
    }
  }
}

final class Deliverables {
  Deliverables(this.workspace, this.toolkit);
  final Workspace workspace;
  final CreatorToolkit toolkit;

  // POSIX file locks are process-wide. Queue duplicate calls in this isolate
  // too, including calls from different Deliverables instances.
  static final _exports = <String, Future<void>>{};

  Future<Data> _withExportLock(File lock, Future<Data> Function() run) async {
    final done = Completer<void>();
    final previous = _exports[lock.path];
    _exports[lock.path] = done.future;
    try {
      if (previous != null) await previous;
      lock.parent.createSync(recursive: true);
      final handle = lock.openSync(mode: FileMode.append);
      try {
        await handle.lock(FileLock.blockingExclusive);
        return await run();
      } finally {
        handle.closeSync();
      }
    } finally {
      done.complete();
      if (_exports[lock.path] == done.future) _exports.remove(lock.path);
    }
  }

  /// Host-only picture review. The manager contract exposes no grant operation.
  /// Passing a null status revokes the use on this item.
  void reviewPicture({
    required String projectId,
    required String itemId,
    required String assetId,
    required String sha256,
    required String? status,
    bool allowExport = false,
    String? attribution,
    String? license,
  }) {
    _scope(projectId, itemId);
    final row = workspace
        .rows('workspaceAssets')
        .where((a) => a['workspaceId'] == projectId && a['id'] == assetId)
        .singleOrNull;
    if (row == null ||
        !(row['linkedItemIds'] as List).contains(itemId) ||
        row['sha256'] != sha256) {
      throw StateError('Choose the current linked picture.');
    }
    final grants = (row['visualGrants'] ??= <String, dynamic>{}) as Data;
    if (status == null) {
      grants.remove(itemId);
    } else {
      if (!{'creatorOwned', 'publicDomain', 'ccLicensed'}.contains(status) ||
          status == 'ccLicensed' &&
              ((license ?? '').trim().isEmpty ||
                  (attribution ?? '').trim().isEmpty)) {
        throw StateError('Confirm the image rights and required credit.');
      }
      grants[itemId] = {
        'rightsStatus': status,
        'sha256': sha256,
        'allowExport': allowExport,
        'attribution': ?attribution,
        'license': ?license,
      };
    }
    workspace.save();
  }

  void _scope(String? projectId, String? itemId) {
    if (projectId == null) return;
    final item = itemId == null ? null : workspace.contentItem(itemId);
    final project = workspace.find(projectId);
    if (project == null ||
        project['closed'] == true ||
        item == null ||
        item.archived ||
        item.workspaceId != projectId) {
      throw StateError('Choose an active item from this project.');
    }
  }

  void _check(Deliverable variant) {
    variant.validate();
    final data = {'text': variant.text, ...variant.metadata};
    if (workspace.containsProtectedContent(jsonEncode(data)) ||
        workspace.carriesForgotten(data)) {
      throw StateError('Remove private details from the selected version.');
    }
  }

  /// [source] is the approved story summary. It is never sent to the exporter.
  Data save({
    required String source,
    required List<Deliverable> variants,
    String? projectId,
    String? itemId,
  }) {
    _scope(projectId, itemId);
    final labels = <String>{};
    for (final variant in variants) {
      _check(variant);
      if (!labels.add(variant.label.toLowerCase())) {
        throw ArgumentError(
          'Give each version a distinct channel or format label.',
        );
      }
      if (projectId != null &&
          workspace
              .contentItem(itemId!)!
              .activeVariantIds
              .containsKey(variant.label.toLowerCase())) {
        throw StateError('Revise the existing version for this channel.');
      }
    }
    if (workspace.containsProtectedContent(source) ||
        workspace.carriesForgotten(source)) {
      throw StateError('Use a summary without private details.');
    }
    final post = workspace.saveDrafts(
      source: source,
      drafts: {for (final v in variants) v.label: v.text},
      production: {for (final v in variants) v.label: v.metadata},
      projectId: projectId,
      itemId: itemId,
      origin: 'Private production',
      key: projectId == null ? 'home' : '$projectId/0',
      emitBubble: false,
    );
    for (final v in variants) {
      _covers(post, v);
    }
    workspace.save();
    return post;
  }

  void _covers(Data post, Deliverable variant) {
    if (post['projectId'] == null) return;
    final project = workspace.find(post['projectId'] as String)!;
    final covers = workspace.itemCovers(project, post['itemId'] as String);
    for (final row in covers.where((c) => c['channel'] == variant.label)) {
      row['selected'] = false;
    }
    for (final asset in variant.assets.where(
      (a) => a['role'] == 'cover' || a['role'] == 'thumbnail',
    )) {
      final existing = covers
          .where(
            (c) =>
                c['channel'] == variant.label &&
                c['sha256'] == asset['sha256'] &&
                c['path'] == asset['path'],
          )
          .firstOrNull;
      final row =
          existing ??
          <String, dynamic>{
            'id': id(),
            'at': now(),
            'channel': variant.label,
            'title': variant.title,
            'hook': asset['altText'] ?? variant.altText,
            'sha256': asset['sha256'],
            'path': asset['path'],
          };
      row['selected'] = asset['path'] == variant.cover;
      if (existing == null) covers.add(row);
    }
  }

  Data _row(Data post, String label) {
    if (!workspace.rows('posts').contains(post) ||
        !FounderDrafts.draftChannels(post).contains(label)) {
      throw StateError('Choose a saved version.');
    }
    _scope(post['projectId'] as String?, post['itemId'] as String?);
    return ((post['versions'] as Map?)?[label] as Data?) ?? {};
  }

  Data current(Data post, String channel) {
    final label = FounderDrafts.draftLabel(channel);
    final row = _row(post, label);
    final record = row['production'] as Data?;
    return _copy({
      ...?record,
      'destination':
          record?['destination'] ??
          FormatProfile.forDestination(label, 'post').destination,
      'format': record?['format'] ?? post['format'] ?? 'post',
      'accountRef': row['account'] ?? '',
      'text': FounderDrafts.draftOf(post, label),
      'projectId': post['projectId'] ?? 'general',
      'itemId': post['itemId'] ?? post['id'],
      'revision': (post[label] as List).length,
      'approval': workspace.draftReview(post, label),
    });
  }

  /// Save only this channel. Metadata-only changes also receive a revision.
  void revise(Data post, Deliverable next, {required int expectedRevision}) {
    _check(next);
    final label = next.label;
    final row = _row(post, label);
    if ((post[label] as List).length != expectedRevision) {
      throw StateError('Review the newer version before editing.');
    }
    if (FounderDrafts.draftOf(post, label) == next.text.trim() &&
        jsonEncode(row['production']) == jsonEncode(next.metadata) &&
        row['account'] == next.accountRef) {
      return;
    }
    if (post['projectId'] == null && row.containsKey('production')) {
      // Main Chat has no project index. Keep earlier settings on its own post.
      ((row['previousSettings'] ??= <dynamic>[]) as List).add({
        'revision': expectedRevision,
        'production': row['production'],
      });
    }
    (post['versions'] ??= <String, dynamic>{})[label] = row;
    row['production'] = next.metadata;
    row['account'] = next.accountRef;
    _covers(post, next);
    workspace.reviseDraftChannel(post, label, next.text.trim());
    workspace.save();
  }

  Future<Data> render({
    required String? projectId,
    required String itemId,
    required Data layout,
    required bool Function(Data asset) canUse,
  }) async {
    _scope(projectId, itemId);
    final args = _copy({
      ...layout,
      'projectId': projectId ?? 'general',
      'itemId': itemId,
    });
    void check() {
      _scope(projectId, itemId);
      if (workspace.containsProtectedContent(jsonEncode(args)) ||
          workspace.carriesForgotten(args)) {
        throw StateError('Remove private details from this design.');
      }
      for (final page in args['pages'] as List) {
        if (page['image'] case final Data asset) {
          if (_uses(asset).any((use) => !canUse(_copy(use)))) {
            throw StateError('Check permission to use this image.');
          }
        }
      }
    }

    check();
    final result = await toolkit.invoke(
      'visual_render',
      args,
      projectId: projectId,
    );
    check();
    return result;
  }

  Future<Data> export(
    Data post,
    List<String> channels, {
    required CurrentGrant grantCurrent,
    List<Data> Function()? reviewedVariants,
  }) async {
    if (channels.isEmpty ||
        channels.map(FounderDrafts.draftLabel).toSet().length !=
            channels.length) {
      throw ArgumentError('Select each version once.');
    }
    List<Data> read() =>
        reviewedVariants?.call() ??
        [for (final c in channels) current(post, c)];
    final variants = read().map(_copy).toList();
    if (variants.length != channels.length) {
      throw StateError('Choose the reviewed versions again.');
    }
    final project = variants.first['projectId'] as String;
    final item = variants.first['itemId'] as String;
    final grants = <String, Data>{};
    final timelines = <(String, String?)>{};
    void recheck() {
      final currentVersions = read();
      if (currentVersions.length != variants.length) {
        throw StateError('The selected versions changed.');
      }
      for (final (index, v) in variants.indexed) {
        final live = currentVersions[index];
        if (v['timelineJobId'] != null &&
            !TimelineOutputs.current(
              workspace,
              TimelineStore(toolkit.workspaceOutputDir(project)),
              post,
              channels[index],
              v,
            )) {
          throw StateError('Review the current cut and its permissions.');
        }
        if (v['approval'] != 'approved' ||
            v['projectId'] != project ||
            v['itemId'] != item ||
            jsonEncode(live) != jsonEncode(v) ||
            workspace.containsProtectedContent(jsonEncode(v)) ||
            workspace.carriesForgotten(v) ||
            !grantCurrent(_copy(v), null)) {
          throw StateError('Check the current account and private review.');
        }
        final assets = (v['assets'] as List? ?? const []).cast<Data>();
        for (final use in assets.expand(_uses)) {
          if (use['role'] == 'timeline') {
            timelines.add((
              use['path'] as String,
              v['timelineVariant'] as String?,
            ));
          }
          if (!grantCurrent(_copy(v), _copy(use))) {
            throw StateError('Check permission for this file.');
          }
          grants[use['path'] as String] = {
            'projectId': project,
            'itemId': item,
            'path': use['path'],
            'sha256': use['sha256'],
            'rightsStatus': use['rightsStatus'],
            'allowExport': true,
          };
        }
      }
    }

    Future<void> verifyCuts() async {
      for (final (path, layout) in timelines) {
        final store = TimelineStore(toolkit.workspaceOutputDir(project));
        final active = store.load(item);
        final pinned = layout == null
            ? null
            : active?.data['preservedVariants']?[layout];
        final timeline = pinned == null ? active : store.load(item, pinned);
        if (timeline == null ||
            path != 'production/$item/timeline_v${timeline.version}.json') {
          throw StateError('Review the current cut before export.');
        }
        await checkMediaHash(store.projectDir, path, grants[path]!['sha256']);
        await PlanImport(store.projectDir).verify(timeline);
        if (store.load(item)?.version != active?.version) {
          throw StateError('The selected cut changed.');
        }
      }
    }

    if (!safeTimelineId(project) || !safeTimelineId(item)) {
      throw StateError('The private package could not be verified.');
    }
    final root = toolkit.outputDirFor(project);
    final key = timelineDigest(['private-package-v1', post['id'], variants]);
    final base = 'production/$item/packages/$key';
    final lock = projectFile(root, 'production/$item/export-state/$key.lock');
    return _withExportLock(lock, () async {
      try {
        recheck();
        if (timelines.isNotEmpty) await verifyCuts();
        final result = await toolkit.invoke(
          'package_build',
          {
            'projectId': project,
            'itemId': item,
            'variants': variants,
            'grants': grants.values.toList(),
            'stage': true,
            'exportKey': key,
          },
          projectId: project,
          timeout: const Duration(minutes: 30),
        );
        if (result['ok'] != true) return result;
        final path = result['path'];
        if (path != '$base.part' && path != '$base.zip') {
          throw StateError('The private package could not be verified.');
        }
        await checkMediaHash(root, path, result['sha256']);
        if (timelines.isNotEmpty) await verifyCuts();
        recheck();
        final output = projectFile(root, '$base.zip');
        if (path == '$base.part') {
          if (output.existsSync()) {
            throw StateError('The private package already exists.');
          }
          projectFile(root, path).renameSync(output.path);
        }
        return {...result, 'path': '$base.zip'};
      } finally {
        // The worker may have finished even when its response never arrived.
        final staged = projectFile(root, '$base.part');
        if (staged.existsSync()) staged.deleteSync();
      }
    });
  }

  Future<Data> open({
    required String projectId,
    required String itemId,
    required String path,
  }) => toolkit.invoke(
    'package_open',
    {'projectId': projectId, 'itemId': itemId, 'path': path},
    projectId: projectId,
    timeout: const Duration(minutes: 30),
  );
}
