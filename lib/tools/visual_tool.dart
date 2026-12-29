import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../data/workspace.dart';
import '../data/workspace_contracts.dart';
import '../engine/production/deliverables.dart';
import '../engine/production/format_profiles.dart';
import '../engine/production/timeline.dart';
import '../engine/production/timeline_outputs.dart';
import '../engine/production/timeline_store.dart';
import 'creator_toolkit.dart';

/// Only the bridge supplies the item and live capability. Model requests use
/// page IDs and workspace asset IDs, never file records or grants.
final class VisualTool {
  VisualTool(
    this.workspace,
    this.toolkit,
    this.projectId,
    this.activeItem,
    this.allowed,
  ) : studio = Deliverables(workspace, toolkit);

  final Workspace workspace;
  final CreatorToolkit toolkit;
  final Deliverables studio;
  final String? projectId, activeItem;
  final bool Function() allowed;
  String get project => projectId ?? 'general';

  Data _style(Data args) {
    final result = <String, dynamic>{...?args['style'] as Data?};
    final record = workspace.find(projectId);
    // Read only known visual settings. Free-form preference notes stay local.
    for (final raw in [
      workspace.profile['visualPreferences'],
      record?['style'],
      record?['policy']?['style'],
      record?['workspacePolicy']?['style'],
    ]) {
      if (raw == null) continue;
      if (raw is Map) {
        for (final key in [
          'palette',
          'background',
          'ink',
          'accent',
          'type',
          'mark',
        ]) {
          if (raw[key] is String) result[key] = raw[key];
        }
        continue;
      }
      final text = raw.toString();
      final palette = RegExp(
        r'\b(paper|twilight|emerald|crimson)\b',
        caseSensitive: false,
      ).firstMatch(text);
      final face = RegExp(
        r'\b(sans|serif|mono)\b',
        caseSensitive: false,
      ).firstMatch(text);
      if (palette != null) result['palette'] = palette[1]!.toLowerCase();
      if (face != null) result['type'] = face[1]!.toLowerCase();
      for (final match in RegExp(
        r'\b(background|ink|accent)\s*[:=]\s*(#[0-9a-f]{6})\b',
        caseSensitive: false,
      ).allMatches(text)) {
        result[match[1]!.toLowerCase()] = match[2];
      }
      final mark = RegExp(
        r'\bmark\s*[:=]\s*([^,;\n]+)',
        caseSensitive: false,
      ).firstMatch(text);
      if (mark != null) result['mark'] = mark[1]!.trim();
    }
    return result;
  }

  String _binding(String account, String destination) {
    if (account == 'private-local') return 'local';
    final scope = workspace.find(projectId);
    final row = workspace
        .rows('connectionBindings')
        .where((b) => b['id'] == account)
        .firstOrNull;
    if (scope == null ||
        row == null ||
        !WorkspacePolicy.fromLegacyProject(scope).channelBindingIds
            .contains(account)) {
      throw StateError('Select a current account for this project.');
    }
    final binding = ConnectionBinding.fromJson(row);
    if (!binding.active ||
        binding.workspaceId != projectId ||
        binding.provider.toLowerCase() != destination ||
        binding.expiresAt != null &&
            DateTime.tryParse(binding.expiresAt!)
                    ?.isAfter(workspace.readClock()) !=
                true) {
      throw StateError('Select a current account for this destination.');
    }
    return sha256.convert(utf8.encode(jsonEncode(binding.toJson()))).toString();
  }

  Data _picture(String item, String assetId, {bool export = false}) {
    final content = workspace.contentItem(item);
    final row = workspace
        .rows('workspaceAssets')
        .where((a) => a['id'] == assetId && a['workspaceId'] == projectId)
        .firstOrNull;
    final review = row?['visualGrants']?[item] as Data?;
    if (row == null ||
        review == null ||
        review['sha256'] != row['sha256'] ||
        export && review['allowExport'] != true ||
        content == null ||
        content.workspaceId != projectId ||
        content.archived ||
        !content.reusableAssetRefs.contains(assetId) ||
        !(row['linkedItemIds'] as List).contains(item) ||
        !{
          'creatorOwned',
          'publicDomain',
          'ccLicensed',
        }.contains(review['rightsStatus']) ||
        row['revoked'] == true) {
      throw StateError('Link a rights-cleared picture to this item first.');
    }
    return {
      'id': assetId,
      'itemId': item,
      'projectId': project,
      'path': row['relativePath'],
      for (final key in ['sha256', 'rightsStatus', 'attribution', 'license'])
        key: ?review[key],
    };
  }

  bool _canUse(String item, Data asset, {bool export = false}) {
    if (!allowed() || asset['id'] is! String) return false;
    final current = _picture(item, asset['id'], export: export);
    return current.keys.every((k) => current[k] == asset[k]);
  }

  bool canExport(Data variant, Data? asset) {
    final item = variant['itemId'] as String;
    final binding = _binding(variant['accountRef'], variant['destination']);
    if (!allowed() ||
        variant['projectId'] != project ||
        activeItem != null && item != activeItem ||
        binding !=
            (variant['bindingVersion'] ??
                (variant['accountRef'] == 'private-local' ? 'local' : null))) {
      return false;
    }
    if (asset == null) return true;
    if (variant['timelineJobId'] != null &&
        TimelineOutputs.owns(workspace, variant, asset)) {
      return true;
    }
    final generated = (variant['assets'] as List).any(
      (a) => a['path'] == asset['path'] && a['sha256'] == asset['sha256'],
    );
    if (!generated) return _canUse(item, asset, export: true);
    _verifiedFile(item, asset);
    return asset['rightsStatus'] == 'creatorOwned' &&
        asset['projectId'] == project &&
        asset['itemId'] == item;
  }

  Data _page(String item, Data data) {
    final page = Map<String, dynamic>.from(data);
    final assetId = page.remove('imageId');
    if (assetId is String) page['image'] = _picture(item, assetId);
    return page;
  }

  File _verifiedFile(String item, Data asset) {
    final path = asset['path'] as String;
    final base = 'production/$item/visuals/';
    if (!path.startsWith(base) ||
        !RegExp(r'^[a-f0-9]{24}\.(png|jpe?g|pdf|layout\.json)$')
            .hasMatch(path.substring(base.length))) {
      throw StateError('Check the saved artwork location.');
    }
    final root = toolkit.outputDirFor(projectId);
    final file = projectFile(root, path);
    if (sha256.convert(file.readAsBytesSync()).toString() != asset['sha256']) {
      throw StateError('A picture changed. Review it again.');
    }
    return file;
  }

  /// Host-side review uses the same binding and source grants as rendering.
  void verifyReview(Data variant) {
    final item = variant['itemId'] as String;
    if (!allowed() ||
        item != activeItem ||
        variant['projectId'] != project ||
        variant['bindingVersion'] !=
            _binding(variant['accountRef'], variant['destination'])) {
      throw StateError('Review the current item and account.');
    }
    for (final asset in (variant['assets'] as List).cast<Data>()) {
      if (asset['itemId'] != item ||
          asset['projectId'] != project ||
          asset['rightsStatus'] != 'creatorOwned') {
        throw StateError('Review the current artwork.');
      }
      _verifiedFile(item, asset);
      for (final dep
          in (asset['dependencies'] as List? ?? const []).cast<Data>()) {
        if (!_canUse(item, dep)) throw StateError('Check picture rights.');
      }
    }
  }

  Future<Data> run(Data args) async {
    try {
      return await _handle(args);
    } on StateError catch (e) {
      return {'ok': false, 'error': e.message};
    } on TimelineRefusal catch (e) {
      return {'ok': false, 'error': e.message};
    } on FormatException catch (e) {
      return {'ok': false, 'error': e.message};
    } on FileSystemException {
      return {'ok': false, 'error': 'Check the saved visual files.'};
    } on ArgumentError {
      return {'ok': false, 'error': 'Check the selected channel and revision.'};
    } on TypeError {
      return {
        'ok': false,
        'error': 'Check the requested layout and required fields.',
      };
    }
  }

  Future<Data> _handle(Data args) async {
    final channel = FounderDrafts.draftLabel(args['channel'] as String);
    final thread = projectId == null ? 'home' : '$projectId/0';
    final action = args['action'];
    final kind = args['kind'] as String?;
    if (action == 'profile') {
      return {
        'ok': true,
        'profile': FormatProfile.forDestination(
          channel,
          kind ?? 'post',
        ).toJson(),
      };
    }
    final post = workspace
        .rows('posts')
        .where((p) => p['id'] == args['postId'] && p['projectId'] == projectId)
        .firstOrNull;
    final item =
        post?['itemId'] as String? ??
        activeItem ??
        args['itemId'] as String? ??
        id();
    if ((args['itemId'] != null && args['itemId'] != item) ||
        (activeItem != null && item != activeItem) ||
        (projectId != null &&
            (workspace.contentItem(item)?.workspaceId != projectId ||
                workspace.contentItem(item)?.archived == true)) ||
        !RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(item)) {
      throw StateError('Choose the active item in this project.');
    }
    if (action == 'open') {
      final path = args['packagePath'] as String;
      projectFile(toolkit.workspaceOutputDir(project), path);
      final opened = await studio.open(
        projectId: project,
        itemId: item,
        path: path,
      );
      if (!allowed()) throw StateError('The active scope changed.');
      if (opened['ok'] != true) return opened;
      return {
        'ok': true,
        'folder': opened['path'],
        'verifiedFiles': opened['manifest']['files'].length,
      };
    }
    if ((action == 'render') != (args['postId'] == null) ||
        action != 'render' && post == null) {
      throw StateError('Choose a saved visual version from this chat.');
    }
    final old = post == null ? null : studio.current(post, channel);
    final cut = action == 'export' && old?['timelineJobId'] != null;
    if (old != null &&
        (!cut && old['design'] == null ||
            old['revision'] != args['revision'])) {
      throw StateError('Choose the current visual revision.');
    }
    final account =
        old?['accountRef'] as String? ??
        args['accountRef'] as String? ??
        'private-local';
    final destination = FormatProfile.forDestination(
      channel,
      kind ?? 'post',
    ).destination;
    final binding = _binding(account, destination);
    if (old != null &&
        (binding != old['bindingVersion'] ||
            args['accountRef'] != null && args['accountRef'] != account)) {
      throw StateError('Review the account again.');
    }
    bool current() => allowed() && _binding(account, destination) == binding;
    if (action == 'export') {
      final result = await studio.export(post!, [
        channel,
      ], grantCurrent: canExport);
      if (result['ok'] != true) return result;
      final artifact = projectFile(
        toolkit.workspaceOutputDir(project),
        result['path'],
      ).path;
      if (!workspace.messages(thread).any((m) => m['artifactPath'] == artifact)) {
        workspace.add(
          thread,
          '$channel · Private package ready',
          project: projectId,
          origin: 'local',
          source: 'Visuals',
          artifactPath: artifact,
        );
        workspace.save();
      }
      return {
        'ok': true,
        'itemId': item,
        'packagePath': result['path'],
        'fileCount': result['manifest']['files'].length,
      };
    }
    final layout = old == null
        ? <String, dynamic>{
            'kind': kind,
            'format': args['format'] ?? 'png',
            'style': _style(args),
            'pages': [
              for (final p in (args['pages'] as List).cast<Data>())
                _page(item, p),
            ],
          }
        : old['design'] as Data;
    final pages = (layout['pages'] as List).cast<Data>();
    if (pages.isEmpty || layout['kind'] == null) {
      throw StateError('Provide a format and at least one designed page.');
    }
    if (action == 'revise') {
      final replacement = _page(item, args['page'] as Data);
      final index = pages.indexWhere((p) => p['id'] == replacement['id']);
      if (index < 0) throw StateError('Choose an existing page.');
      pages[index] = replacement;
    }
    final previousAssets = (old?['assets'] as List? ?? []).cast<Data>();
    final previousCover = previousAssets
        .where((a) => a['path'] == (old?['cover'] ?? old?['thumbnail']))
        .firstOrNull;
    final isCover = {'cover', 'thumbnail'}.contains(layout['kind']);
    final selection = action == 'choose'
        ? args['pageId']
        : previousCover?['id'] ??
              (isCover && pages.length == 1 ? pages.first['id'] : null);
    if (action == 'choose' &&
        (!isCover || !pages.any((p) => p['id'] == selection))) {
      throw StateError('Choose an available cover.');
    }
    final result = await studio.render(
      projectId: projectId,
      itemId: item,
      layout: layout,
      canUse: (asset) => _canUse(item, asset),
    );
    if (result['ok'] != true) return result;
    if (!current()) throw StateError('The active scope changed.');
    final images = (result['assets'] as List).cast<Data>();
    final assets = <Data>[
      ...images,
      result['layoutAsset'],
      if (result['pdfAsset'] != null) result['pdfAsset'],
    ];
    for (final asset in assets) {
      _verifiedFile(item, asset);
    }
    final selected = images.where((a) => a['id'] == selection).firstOrNull;
    final preview = selected ?? images.first;
    final variant = Deliverable(
      channel: channel,
      format: layout['kind'],
      accountRef: account,
      bindingVersion: binding,
      design: layout,
      text: action == 'choose'
          ? old!['text']
          : args['text'] ?? old?['text'] ?? pages.first['title'],
      title: pages.firstWhere((p) => p['id'] == preview['id'])['title'],
      caption: action == 'choose'
          ? old!['caption']
          : args['caption'] ?? old?['caption'] ?? '',
      assets: assets,
      cover: selected?['path'],
      altText: preview['altText'],
    );
    final saved =
        post ??
        studio.save(
          source: variant.title,
          variants: [variant],
          projectId: projectId,
          itemId: item,
        );
    if (post != null) {
      studio.revise(post, variant, expectedRevision: args['revision']);
    }
    final version = studio.current(saved, channel);
    for (final (i, image) in images.indexed) {
      if (action == 'choose' && image != selected) continue;
      if (action == 'revise' && image['id'] != args['page']['id']) continue;
      final label = action == 'choose' ? 'Selected cover' : pages[i]['title'];
      workspace.add(
        thread,
        '$channel · $label',
        project: projectId,
        post: saved['id'],
        origin: 'local',
        source: 'Visuals',
        artifactPath: projectFile(
          toolkit.workspaceOutputDir(project),
          image['path'],
        ).path,
      );
    }
    workspace.save();
    return {
      'ok': true,
      'postId': saved['id'],
      'itemId': item,
      'channel': channel,
      'revision': version['revision'],
      'approval': version['approval'],
      'files': result['files'],
      'checks': result['checks'],
      'pdfPath': ?result['pdfPath'],
      'selected': ?selected?['id'],
      'verified': 'decoded artwork',
    };
  }
}
