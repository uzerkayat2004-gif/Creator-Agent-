import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../data/workspace_contracts.dart';
import '../engine/footage_analysis.dart';
import '../platform/footage_runtime.dart';

class FootageTool {
  FootageTool(String dataDir, {FootageRuntime? runtime})
    : _service = FootageAnalysisService(
        runtime: runtime,
        projectsRoot: Directory('$dataDir${Platform.pathSeparator}Outputs'),
      );

  final FootageAnalysisService _service;

  static final _privateSegment = RegExp(
    r'^(?:shared-browser|browser-profiles|site-data|footage_analysis)$',
    caseSensitive: false,
  );

  static String _normalized(String path) {
    final value = path.replaceAll(r'\', '/');
    return Platform.isWindows ? value.toLowerCase() : value;
  }

  String _assetPath(Directory project, String raw, String? goalItemId) {
    final parts = raw.split(RegExp(r'[\\/]'));
    if (parts.any(
      (part) =>
          part.isEmpty ||
          part == '.' ||
          part.endsWith('.') ||
          part.endsWith(' ') ||
          _privateSegment.hasMatch(part) ||
          part.contains(RegExp(r'[<>:"|?*\x00-\x1f]')),
    )) {
      throw ArgumentError('Use existing project-relative media and SRT files.');
    }
    final path =
        '${project.path}${Platform.pathSeparator}${parts.join(Platform.pathSeparator)}';
    final file = File(path);
    if (!file.existsSync()) {
      throw ArgumentError('Use existing project-relative media and SRT files.');
    }
    final actual = file.resolveSymbolicLinksSync();
    final root = _normalized(project.path);
    final resolved = _normalized(actual);
    if (!resolved.startsWith('$root/') ||
        resolved
            .substring(root.length + 1)
            .split('/')
            .any(_privateSegment.hasMatch) ||
        (goalItemId != null &&
            !WorkspaceContractCompat.isCanonicalItemPath(
              project.path,
              goalItemId,
              path,
            ))) {
      throw ArgumentError('Use existing project-relative media and SRT files.');
    }
    return actual;
  }

  Future<FootageJson> run(
    FootageJson args, {
    required String projectId,
    required String itemId,
    required bool restrictToItem,
    required void Function() checkScope,
  }) async {
    if (!RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(projectId)) {
      throw ArgumentError('Use the active project ID.');
    }
    final root = _service.projectsRoot.absolute;
    final expected = Directory(
      '${root.path}${Platform.pathSeparator}$projectId',
    );
    for (final directory in [root, expected]) {
      final kind = FileSystemEntity.typeSync(
        directory.path,
        followLinks: false,
      );
      if (kind != FileSystemEntityType.notFound &&
          (kind != FileSystemEntityType.directory ||
              _normalized(directory.resolveSymbolicLinksSync()) !=
                  _normalized(directory.path))) {
        throw ArgumentError('Footage storage must be inside this project.');
      }
    }
    final media = [
      for (final asset in (args['assets'] as List).cast<FootageJson>())
        (
          path: _assetPath(
            expected,
            asset['path'] as String,
            restrictToItem ? itemId : null,
          ),
          id: asset['assetId'] as String?,
          role: (asset['role'] as String?)?.trim() ?? 'main',
          srt: asset['srtPath'] == null
              ? null
              : _assetPath(
                  expected,
                  asset['srtPath'] as String,
                  restrictToItem ? itemId : null,
                ),
          rights:
              RightsStatus.values.asNameMap()[asset['rightsStatus']] ??
              RightsStatus.unknownReviewRequired,
        ),
    ];
    final ids = [
      for (final asset in media)
        asset.id ??
            'asset-${sha256.convert(utf8.encode(_normalized(asset.path).substring(_normalized(expected.path).length + 1)))}',
    ];
    if (ids.toSet().length != ids.length ||
        ids.any((id) => !RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(id))) {
      throw ArgumentError('Asset IDs must be unique safe identifiers.');
    }
    checkScope();
    expected.createSync(recursive: true);
    for (final (index, asset) in media.indexed) {
      await _service.analyzeAsset(
        projectId: projectId,
        itemId: itemId,
        assetId: ids[index],
        path: asset.path,
        shotRole: asset.role,
        transcriptPath: asset.srt,
        rightsStatus: asset.rights,
        checkScope: checkScope,
      );
    }
    checkScope();
    final brief = args['brief'] as FootageJson? ?? const {};
    final shots = [
      for (final shot in brief['shots'] as List? ?? const [])
        DirectorShotItem.fromJson(shot as FootageJson),
    ];
    final inventory = _service.inventory(projectId: projectId, itemId: itemId);
    final beats = [
      for (final beat in args['plannedBeats'] as List? ?? const [])
        (beat as String).trim(),
    ];
    final roles = {
      ...beats,
      ...shots.map((shot) => shot.shotRole.trim()),
      if (beats.isEmpty && shots.isEmpty)
        ...inventory.assets.map((asset) => asset.shotRole),
    };
    final rights = VisualRightsManifest([
      for (final row
          in (args['visualReferences'] as List? ?? const [])
              .cast<FootageJson>())
        _service.assessVisualRights(
          sourceLink: row['sourceLink'] as String,
          sceneSupported: row['sceneSupported'] as String,
          suggestedUse: row['suggestedUse'] as String,
          attribution: row['attribution'] as String?,
          license: row['license'] as String?,
          primaryRightsEvidence: row['primaryRightsEvidence'] as String?,
          evidenceRef: row['evidenceRef'] as String?,
          documentedStatus: RightsStatus.values
              .asNameMap()[row['documentedStatus']],
          competitorClip: row['competitorClip'] == true,
          restrictions: List<String>.from(
            row['restrictions'] as List? ?? const [],
          ),
          alternatives: List<String>.from(
            row['alternatives'] as List? ?? const [],
          ),
        ),
    ]);
    final director = _service.buildDirectorShotList(
      projectId: projectId,
      itemId: itemId,
      workingBrief: [
        for (final role in roles)
          shots.where((shot) => shot.shotRole.trim() == role).firstOrNull ??
              _shotFor(role),
      ],
      visualRights: rights,
      includeFullScript: args['includeFullScript'] == true,
      fullScript: brief['fullScript'] as String?,
    );
    final plan = _service.buildRoughEditPlan(
      projectId: projectId,
      itemId: itemId,
      requiredShotRoles: roles,
      analyzeOnly: args['analyzeOnly'] != false,
      reuseUnchanged: true,
    );
    checkScope();
    _service.saveGuidance(plan, director, rights);
    return {
      'ok': true,
      'projectId': projectId,
      'itemId': itemId,
      'artifactKind': plan.artifactKind,
      'analyzeOnly': plan.analyzeOnly,
      ..._service.artifactPaths(plan),
      'clipIndex': inventory.toJson(),
      'directorShotList': director.toJson(),
      'visualRightsManifest': rights.toJson(),
      'roughEditPlan': plan.toJson(),
    };
  }

  static DirectorShotItem _shotFor(String role) {
    final screen = RegExp(r'screen|demo', caseSensitive: false).hasMatch(role);
    final reaction = RegExp(
      r'reaction|face',
      caseSensitive: false,
    ).hasMatch(role);
    return DirectorShotItem(
      shotRole: role,
      purpose: 'Cover the $role beat.',
      framing: screen
          ? 'Capture the needed interface at readable size.'
          : 'Start with an eye-level medium shot.',
      action: reaction
          ? 'Respond in your own words; do not stage a reaction.'
          : 'Record one distinct action with a short pause at each end.',
      durationSec: 6,
      lighting: screen
          ? 'Avoid glare or reflections.'
          : 'Use soft, even light facing the subject.',
      microphone: 'Check a short sample; keep speech clear and below clipping.',
      separateScreenAndFaceTracks: screen || reaction,
    );
  }
}
