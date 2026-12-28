import 'dart:io';

import '../footage_analysis.dart';
import 'timeline.dart';
import 'timeline_store.dart';

class PlanImport {
  PlanImport(this.projectDir)
    : service = FootageAnalysisService(
        projectsRoot: projectDir.absolute.parent,
      );
  final Directory projectDir;
  final FootageAnalysisService service;
  String get projectId => TimelineStore(projectDir).projectId;

  RoughEditPlan _current(String id, int version) {
    final plan = service.loadPlan(projectId: projectId, itemId: id);
    requireEdit(
      plan != null && plan.planVersion == version,
      'Analyze the current recordings and choose the latest plan.',
      'stale_plan',
    );
    requireEdit(
      !plan!.analyzeOnly,
      'This is an analysis only. Request a new edit plan first.',
      'analysis_only',
    );
    return plan;
  }

  /// Resolve only the current, item-scoped Phase 2 records. No paths or
  /// rights are accepted from a caller requesting an edit.
  Future<Timeline> load(
    String itemId,
    int planVersion, {
    TimelineJson canvas = const {'width': 1920, 'height': 1080},
  }) async {
    try {
      final plan = _current(itemId, planVersion);
      final inventory = service.inventory(projectId: projectId, itemId: itemId);
      final guidance = service.guidance(plan);
      final director = guidance == null
          ? null
          : DirectorShotList.fromJson(guidance['directorShotList']);
      final rights = guidance == null
          ? null
          : VisualRightsManifest.fromJson(guidance['visualRightsManifest']);
      final timeline = convert(
        plan,
        inventory,
        director: director,
        rights: rights,
        canvas: canvas,
      );
      await verify(timeline, includeAlternates: true);
      return timeline;
    } on TimelineRefusal {
      rethrow;
    } catch (_) {
      throw const TimelineRefusal(
        'bad_plan',
        'Analyze these sources again to refresh the edit plan.',
      );
    }
  }

  Future<void> verify(Timeline t, {bool includeAlternates = false}) async {
    requireEdit(
      t.projectId == projectId,
      'Choose this project’s timeline.',
      'scope',
    );
    final used = t.clips.map((c) => c.assetId).toSet();
    for (final asset in t.assets) {
      if (!includeAlternates && !used.contains(asset.id)) continue;
      await checkMediaHash(projectDir, asset.path, asset.sha256);
      final transcript = asset.data['transcriptPath'];
      if (transcript != null) {
        await checkMediaHash(
          projectDir,
          transcript,
          asset.data['transcriptHash'],
        );
      }
    }
    if (t.planVersion == null) return;
    final plan = _current(t.itemId, t.planVersion!);
    final inventory = service.inventory(projectId: projectId, itemId: t.itemId);
    final guidance = service.guidance(plan);
    requireEdit(
      t.data['planKey'] == timelineDigest([plan.toJson(), guidance]),
      'The plan or permissions changed. Review the latest plan.',
      'stale_plan',
    );
    for (final asset in t.assets) {
      final record = inventory.assets
          .where((a) => a.assetId == asset.id)
          .singleOrNull;
      requireEdit(
        record != null &&
            record.rightsStatus.eligibleForEdit &&
            record.rightsStatus.name == asset.rightsStatus,
        'Confirm permission for this recording.',
        'rights',
      );
      requireEdit(
        record!.evidenceRef == asset.data['evidenceRef'] &&
            record.relativePath.replaceAll('\\', '/') == asset.path &&
            record.contentHash == asset.sha256 &&
            record.shotRole == asset.data['shotRole'] &&
            record.durationSec == asset.durationSec,
        'Analyze the changed recording first.',
        'stale_source',
      );
    }
  }

  Timeline convert(
    RoughEditPlan plan,
    FootageInventory inventory, {
    DirectorShotList? director,
    VisualRightsManifest? rights,
    required TimelineJson canvas,
  }) {
    requireEdit(
      plan.projectId == projectId &&
          inventory.projectId == projectId &&
          plan.itemId == inventory.itemId &&
          plan.planVersion > 0,
      'Use the plan and inventory for this item.',
      'scope',
    );
    requireEdit(
      !plan.analyzeOnly,
      'Request an edit plan for these recordings first.',
      'analysis_only',
    );
    requireEdit(
      plan.validationErrors.isEmpty &&
          service
              .validateDecisions(inventory, plan.timebase, plan.decisions)
              .isEmpty,
      'Check the evidence, permissions and times in the latest plan.',
      'bad_plan',
    );
    requireEdit(
      plan.missingInputRequests.isEmpty &&
          plan.decisions.isNotEmpty &&
          plan.shotRoles.length == plan.decisions.length,
      'Supply the missing shot before editing.',
      'missing_input',
    );
    requireEdit(
      inventory.assets.map((a) => a.assetId).toSet().length ==
          inventory.assets.length,
      'Each recording needs a unique identifier.',
    );
    if (director != null) {
      requireEdit(
        director.projectId == projectId && director.itemId == plan.itemId,
        'Use the shot list for this item.',
        'scope',
      );
      requireEdit(
        director.missingShots.isEmpty,
        'Supply the missing directed shot.',
        'missing_input',
      );
      for (final shot in director.shots) {
        requireEdit(
          inventory.assets.any(
            (a) =>
                a.assetId == shot.reuseAssetId &&
                a.shotRole == shot.shotRole &&
                a.rightsStatus.eligibleForEdit,
          ),
          'The shot list needs updated recordings.',
          'stale_source',
        );
      }
    }
    final assets = <TimelineJson>[];
    for (final a in inventory.assets.where(
      (a) => a.rightsStatus.eligibleForEdit,
    )) {
      final references =
          rights?.entries.where(
            (r) =>
                r.evidenceRef == a.evidenceRef ||
                r.sourceLink == a.relativePath ||
                r.evidenceRef == a.assetId,
          ) ??
          [];
      requireEdit(
        references.every(
          (r) => r.status.eligibleForEdit && r.restrictions.isEmpty,
        ),
        'Check the restrictions on the selected visual.',
        'rights',
      );
      final reference = references.firstOrNull;
      requireEdit(
        a.videoCodec != null || a.hasAudio,
        'A recording has no usable stream.',
        'missing_input',
      );
      assets.add({
        'id': a.assetId,
        'path': a.relativePath.replaceAll('\\', '/'),
        'sha256': a.contentHash,
        'kind': a.videoCodec == null ? 'audio' : 'video',
        'durationSec': a.durationSec,
        'shotRole': a.shotRole,
        'rightsStatus': a.rightsStatus.name,
        'evidenceRef': a.evidenceRef,
        'attribution': ?reference?.attribution,
        'license': ?reference?.license,
        'hasAudio': a.hasAudio,
        'sampleRate': ?a.sampleRate,
        'rotationDegrees': a.rotationDegrees,
        'fps': ?a.fps?.toString(),
        'averageFps': ?a.averageFps?.toString(),
        'videoStartSec': ?a.videoStartSec,
        'audioStartSec': ?a.audioStartSec,
        'transcriptPath': ?a.relativeTranscriptPath?.replaceAll('\\', '/'),
        'transcriptHash': ?a.transcriptHash,
      });
    }
    final clips = <TimelineJson>[], captions = <TimelineJson>[];
    final tracks = <String, TimelineJson>{};
    final rate = plan.timebase.rate;
    void addTrack(String role, String kind) {
      tracks.putIfAbsent(
        role,
        () => {
          'id': role,
          'kind': kind,
          'role': role,
          'order': tracks.length,
          'locked': false,
          'muted': false,
          'gainDb': 0,
        },
      );
    }

    var end = 0;
    for (final (i, d) in plan.decisions.indexed) {
      requireEdit(
        d.shotRole.trim().isNotEmpty &&
            d.shotRole == plan.shotRoles[i] &&
            d.confidence.isFinite &&
            d.confidence > 0 &&
            d.confidence <= 1,
        'Confirm the shot order and selection confidence.',
      );
      final a = inventory.assets.singleWhere(
        (a) => a.assetId == d.sourceAssetId,
      );
      requireEdit(
        !a.uncertainObservations.any((o) => o.kind == 'sync'),
        'Which clap or marker should I use to line up picture and sound?',
        'sync',
      );
      final start = (d.timelineInSec * rate).round();
      end = (d.timelineOutSec * rate).round();
      final group = 'shot-$i';
      void add(String role, String kind) {
        addTrack(role, kind);
        clips.add({
          'id': '$group-$role',
          'trackId': role,
          'assetId': a.assetId,
          'start': start,
          'end': end,
          'sourceIn': sourceSeconds(d.sourceInSec),
          'syncGroup': group,
          if (kind == 'audio') ...{
            'startSample': (start * 48000 / rate).round(),
            'endSample': (end * 48000 / rate).round(),
          },
          'shotRole': d.shotRole,
          'confidence': d.confidence,
          'evidenceRef': d.evidenceRef,
        });
      }

      final role = d.shotRole.toLowerCase();
      if (a.videoCodec != null) {
        add(
          RegExp('screen|demo').hasMatch(role)
              ? 'screen'
              : RegExp('b.?roll|cutaway').hasMatch(role)
              ? 'broll'
              : 'camera',
          'video',
        );
      }
      if (a.hasAudio) add(a.videoCodec == null ? 'voice' : 'dialogue', 'audio');
      for (final cue in a.captionCues) {
        if (cue.endSec <= d.sourceInSec || cue.startSec >= d.sourceOutSec) {
          continue;
        }
        int frame(double time) =>
            (start + ((time - d.sourceInSec) * rate).round()).clamp(start, end);
        addTrack('captions', 'captions');
        captions.add({
          'id': '$group-cue-${cue.cue}',
          'trackId': 'captions',
          'start': frame(cue.startSec),
          'end': frame(cue.endSec),
          'text': cue.text,
          'syncGroup': group,
          'uncertain': a.technicalIssues.any(
            (issue) => issue.kind == 'captionConflict',
          ),
        });
      }
    }
    // Round each minute from the origin so fractional rates never drift.
    // A short take remains one chapter. A long lecture can reuse all other
    // chapters after a local edit, even when the source is one continuous shot.
    final chapters = <TimelineJson>[];
    for (var i = 0; (i * 60 * rate).round() < end; i++) {
      chapters.add({
        'id': i == 0 ? 'main' : 'part-${i + 1}',
        'title': end <= 60 * rate ? 'Main' : 'Part ${i + 1}',
        'start': (i * 60 * rate).round(),
        'end': ((i + 1) * 60 * rate).round().clamp(0, end),
      });
    }
    return Timeline.fromJson({
      'schema': 'creator-timeline',
      'schemaVersion': 1,
      'projectId': projectId,
      'itemId': plan.itemId,
      'version': 0,
      'basedOn': null,
      'planVersion': plan.planVersion,
      'planKey': timelineDigest([
        plan.toJson(),
        if (director != null && rights != null)
          {
            'directorShotList': director.toJson(),
            'visualRightsManifest': rights.toJson(),
          }
        else
          null,
      ]),
      'reason': 'Imported edit plan',
      'rate': plan.timebase.toString(),
      'sampleRate': 48000,
      'canvas': canvas,
      'assets': assets,
      'tracks': tracks.values.toList(),
      'clips': clips,
      'captions': captions,
      'chapters': chapters,
      'variants': {},
      'markers': [],
      'intents': [],
      'qualityFlags': plan.qualityFlags,
    });
  }
}
