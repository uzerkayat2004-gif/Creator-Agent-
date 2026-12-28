import 'dart:convert';
import 'dart:io';

import '../../data/workspace.dart';
import '../../data/workspace_contracts.dart';
import '../../engine/agent_controller.dart';
import '../../tools/creator_toolkit.dart';
import '../video_view.dart';
import 'review.dart';

/// The one binding point for TimelineStore and deliverables. Use the same
/// project output root as production. No editing on load or on job updates.
ReviewStore productionReviewStore(AgentController ctrl, ReviewScope scope) =>
    WorkspaceReviewStore(ctrl, scope);

/// Supply these two functions from the production service. The reader maps
/// TimelineStore.load(itemId, version).toJson() through ReviewTimeline.fromJson
/// and advertises only supported operations per deliverable. The writer must
/// recheck permissions and version atomically before committing an operation.
typedef ReviewEdits = ({
  Future<List<ReviewVariant>> Function(ReviewScope scope) variants,
  Future<ReviewResult> Function(ReviewCommand command) write,
});

ReviewScope? reviewScope(Data job) {
  final project = job['workspaceId'] ?? job['projectId'];
  final item = job['itemId'];
  final id = job['id'];
  if (project is! String ||
      project.isEmpty ||
      item is! String ||
      item.isEmpty ||
      id is! String ||
      id.isEmpty ||
      job['replaced'] == true ||
      job['work'] != true ||
      (job['projectId'] != null && job['projectId'] != project) ||
      ReviewPhase.read(job['phase']) == null) {
    return null;
  }
  return (projectId: project, itemId: item, jobId: id);
}

class WorkspaceReviewStore implements ReviewStore {
  WorkspaceReviewStore(this.ctrl, this.scope, {this.edits});

  final AgentController ctrl;
  final ReviewScope scope;
  final ReviewEdits? edits;
  Workspace get ws => ctrl.workspace;
  Directory get root =>
      (ctrl.bridge?.toolkit ?? CreatorToolkit(dataDir: ctrl.dataDir))
          .outputDirFor(scope.projectId);

  ContentItem get item {
    final item = ws.contentItem(scope.itemId);
    final project = ws.find(scope.projectId);
    if (item == null ||
        item.archived ||
        item.workspaceId != scope.projectId ||
        project == null ||
        project['closed'] == true) {
      throw StateError('Item unavailable');
    }
    return item;
  }

  Data get job {
    final latest = ctrl.work.jobs.firstWhere(
      (j) => j['itemId'] == scope.itemId && j['replaced'] != true,
    );
    if (reviewScope(latest) != scope) throw StateError('Job changed');
    return latest;
  }

  @override
  ReviewStatus status() {
    final data = job;
    final state = data['status'];
    final phase = state == 'failed'
        ? ReviewPhase.failed
        : ReviewPhase.read(data['phase'])!;
    final paused = state == 'paused' || state == 'interrupted';
    final cancelled = state == 'cancelled';
    final raw = data['progress'];
    final progress = raw is Map ? raw : data;
    final done = progress['done'];
    final total = progress['total'];
    final fraction = done is num && total is num && total > 0
        ? done / total
        : raw is num
        ? raw.toDouble()
        : null;
    final steps = (data['steps'] as List? ?? []).whereType<Map>();
    final waiting =
        phase == ReviewPhase.footage ||
        phase == ReviewPhase.blocked ||
        phase == ReviewPhase.failed ||
        state == 'needs_input';
    final question = paused || cancelled
        ? ''
        : plain(
            data['decision'] ??
                data['question'] ??
                (waiting ? data['reason'] : null),
          );
    final detail = plain(
      progress['message'] ?? data['detail'],
      question.isNotEmpty || cancelled || paused
          ? ''
          : switch (phase) {
              ReviewPhase.footage =>
                'Add the requested footage in chat to continue.',
              ReviewPhase.blocked => 'Check the missing inputs in chat.',
              ReviewPhase.failed => 'This attempt stopped before it finished.',
              _ => '',
            },
    );
    final current = item;
    return ReviewStatus(
      scope: scope,
      title: plain(current.title, 'Private work'),
      phase: phase,
      paused: paused,
      cancelled: cancelled,
      revision: (
        current.currentRevisionId,
        data['revisionId'],
        data['version'],
      ),
      progress: fraction?.clamp(0, 1).toDouble(),
      decision: question,
      detail: detail == question ? '' : detail,
      steps: [
        for (final step in steps)
          if (plain(step['title']).isNotEmpty &&
              plain(step['title']) != question &&
              plain(step['title']) != detail)
            (title: plain(step['title']), done: step['status'] == 'done'),
      ],
      controls: {
        if (ctrl.work.canStop(data) && !waiting && !paused) ReviewAction.pause,
        if (ctrl.work.canContinue(data))
          phase == ReviewPhase.failed || cancelled
              ? ReviewAction.retry
              : ReviewAction.resume,
        if (ctrl.work.canStop(data) || state == 'failed') ReviewAction.cancel,
      },
    );
  }

  @override
  Future<ReviewResult> apply(ReviewCommand command) async {
    if (command.scope != scope) throw StateError('Wrong item');
    final statusNow = status();
    final requested = command.variant;
    if (requested != null && edits != null) {
      final variants = await load();
      final latest = variants.where((v) => v.id == requested.id).singleOrNull;
      if (latest == null ||
          latest.accountRef != requested.accountRef ||
          latest.destination != requested.destination ||
          latest.current.id != requested.current.id ||
          latest.current.number != requested.current.number ||
          !latest.actions.contains(command.action)) {
        throw StateError('Refresh this version');
      }
      if (latest.current.missingMedia &&
          const {
            ReviewAction.approve,
            ReviewAction.export,
            ReviewAction.cover,
            ReviewAction.revise,
          }.contains(command.action)) {
        throw StateError('Missing media');
      }
      if (command.action == ReviewAction.cover &&
          (command.cover == null ||
              command.cover! < 0 ||
              command.cover! >= latest.current.covers.length)) {
        throw StateError('Unknown cover');
      }
      if (command.slide case final index?) {
        if (index < 0 || index >= latest.current.slides.length) {
          throw StateError('Unknown slide');
        }
      }
      status();
      return edits!.write(command);
    }
    if (requested != null || !statusNow.controls.contains(command.action)) {
      throw StateError('Refresh this review');
    }
    switch (command.action) {
      case ReviewAction.pause:
        ctrl.work.pause(job);
      case ReviewAction.cancel:
        ctrl.work.stop(job);
      case ReviewAction.resume:
      case ReviewAction.retry:
        if (ctrl.allPaused) {
          return const ReviewResult(
            message: 'Turn off Pause all work in Settings first.',
          );
        }
        ctrl.work.resume(job);
      default:
        throw StateError('Unavailable action');
    }
    return const ReviewResult();
  }

  @override
  Future<List<ReviewVariant>> load() async {
    if (edits case final service?) {
      // Resolve the original item and job again after every controller update.
      status();
      return service.variants(scope);
    }
    final variants = <ReviewVariant>[];
    for (final entry in item.activeVariantIds.entries) {
      final variant = ws.contentVariant(entry.value);
      if (variant == null ||
          variant.itemId != scope.itemId ||
          variant.workspaceId != scope.projectId ||
          variant.destination != entry.key) {
        continue;
      }
      final revisions = ws
          .revisionsForVariant(variant.id)
          .where(
            (r) =>
                !r.stale &&
                r.itemId == scope.itemId &&
                r.workspaceId == scope.projectId &&
                r.destination == entry.key,
          );
      final current = revisions
          .where((r) => r.id == variant.currentRevisionId)
          .firstOrNull;
      if (current == null) continue;
      final before = revisions
          .where((r) => r.id == current.parentRevisionId)
          .firstOrNull;
      variants.add(
        ReviewVariant(
          id: variant.id,
          destination: plain(entry.key, 'Private draft'),
          current: await _version(current),
          before: before == null ? null : await _version(before),
          accountRef: current.content['accountRef'] as String? ?? '',
          accountLabel: plain(current.content['accountLabel']),
        ),
      );
    }
    return variants;
  }

  /// Only allow finished files from this item's production tree. Legacy
  /// workspace revisions can instead have canonical absolute item paths.
  String? localFile(Object? value) {
    if (value is! String || value.isEmpty) return null;
    final dir = root.absolute;
    if (WorkspaceContractCompat.isCanonicalItemPath(
      dir.path,
      scope.itemId,
      value,
    )) {
      return File(value).existsSync() ? value : null;
    }
    final parts = value.split('/');
    if (parts.length < 3 ||
        parts.first != 'production' ||
        parts[1] != scope.itemId ||
        parts.any(
          (p) =>
              p.isEmpty ||
              p.startsWith('.') ||
              p.endsWith('.') ||
              p.endsWith(' ') ||
              p.contains(RegExp(r'[\\<>:"|?*\x00-\x1f]')),
        )) {
      return null;
    }
    var path = dir.path;
    for (final part in parts) {
      path += '${Platform.pathSeparator}$part';
      if (FileSystemEntity.isLinkSync(path)) return null;
    }
    if (!File(path).existsSync()) return null;
    final actual = File(path).resolveSymbolicLinksSync();
    return actual.startsWith(
          '${dir.resolveSymbolicLinksSync()}${Platform.pathSeparator}production${Platform.pathSeparator}${scope.itemId}${Platform.pathSeparator}',
        )
        ? actual
        : null;
  }

  Future<ReviewVersion> _version(ContentRevision revision) async {
    final content = revision.content;
    final covers = <ReviewImage>[], slides = <ReviewImage>[];
    String? video;
    var missingMedia = false;
    for (final row in revision.outputManifest) {
      final kind = row['kind'];
      if (!const {
        'video',
        'preview',
        'cover',
        'alternate_cover',
        'slide',
        'image',
        'still',
      }.contains(kind)) {
        continue;
      }
      final path = localFile(row['path']);
      if (path == null) {
        missingMedia = true;
      } else if (isVideoFile(path)) {
        video ??= path;
      } else if (isImageFile(path)) {
        final images = kind == 'cover' || kind == 'alternate_cover'
            ? covers
            : slides;
        images.add((path: path, alt: plain(row['alt'])));
      } else {
        missingMedia = true;
      }
    }
    ReviewTimeline? timeline;
    final number = content['timelineVersion'];
    if (number is int && number > 0) {
      final path = localFile(
        'production/${scope.itemId}/timeline_v$number.json',
      );
      if (path != null) {
        final json = jsonDecode(await File(path).readAsString()) as Data;
        if (json['projectId'] != scope.projectId ||
            json['itemId'] != scope.itemId ||
            json['version'] != number ||
            json['schema'] != 'creator-timeline' ||
            json['schemaVersion'] != 1) {
          throw StateError('Timeline mismatch');
        }
        timeline = ReviewTimeline.fromJson(json);
      } else {
        missingMedia = true;
      }
    }
    return ReviewVersion(
      id: revision.id,
      number: revision.version,
      changed: plain(revision.changeNotes),
      copy: plain(content['text'] ?? content['copy']),
      title: plain(content['title']),
      description: plain(content['description']),
      video: video,
      timeline: timeline,
      durationMs: ((content['durationSec'] as num? ?? 0) * 1000).round(),
      slides: slides,
      covers: covers,
      cover: content['selectedCover'] as int?,
      missingMedia: missingMedia,
    );
  }
}
