import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../data/workspace.dart';
import '../../data/workspace_contracts.dart';
import '../../engine/agent_controller.dart';
import '../../engine/capability_policy.dart';
import '../../engine/production/plan_import.dart';
import '../../engine/production/private_handoff.dart';
import '../../engine/production/timeline.dart';
import '../../engine/production/timeline_ops.dart' show diff;
import '../../engine/production/timeline_store.dart';
import '../../tools/visual_tool.dart';
import '../video_view.dart';
import 'review.dart';

part 'review_drafts.dart';
part 'review_timeline.dart';
part 'review_visuals.dart';

/// Keep reading a review separate from requesting edits or renders.
ReviewStore productionReviewStore(AgentController ctrl, ReviewScope scope) =>
    WorkspaceReviewStore(ctrl, scope);

/// Destination-specific operations supplied by the delivery service. It
/// rechecks grants, source hashes and revision before editing or packaging.
typedef ReviewDelivery = ({
  Set<ReviewAction> Function(String variantId) actions,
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
  WorkspaceReviewStore(this.ctrl, this.scope, {this.delivery});

  final AgentController ctrl;
  ReviewScope scope;
  late final timelines = TimelineStore(root);
  final ReviewDelivery? delivery;
  Workspace get ws => ctrl.workspace;
  Directory get root => ctrl.toolkit.workspaceOutputDir(scope.projectId);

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
    if (_artworkOnly) {
      final post = _artworkPost;
      return ReviewStatus(
        scope: scope,
        title: plain(post['source'], 'Private artwork'),
        phase: ReviewPhase.ready,
        revision: post['updatedAt'],
      );
    }
    final data = job;
    final state = data['status'];
    final phase = state == 'superseded'
        ? ReviewPhase.editing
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
        scope.jobId,
        state,
        data['fileVersion'],
        current.currentRevisionId,
        current.updatedAt,
        data['revisionId'],
        data['version'],
        data['timelineVersion'],
        data['previewPath'],
        data['videoPath'],
      ),
      progress: state == 'superseded' ? null : fraction?.clamp(0, 1).toDouble(),
      decision: question,
      detail: detail == question ? '' : detail,
      steps: [
        for (final step in steps)
          if (state != 'superseded' &&
              plain(step['title']).isNotEmpty &&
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
    if (command.scope != scope || ctrl.phoneLink.isReader) {
      throw StateError('Wrong item or read-only device');
    }
    final statusNow = status();
    final requested = command.variant;
    if (requested != null) {
      final variants = await load();
      final latest = variants.where((v) => v.id == requested.id).singleOrNull;
      if (latest == null ||
          latest.accountRef != requested.accountRef ||
          latest.destination != requested.destination ||
          latest.draftDigest != requested.draftDigest ||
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
      if (command.action == ReviewAction.feedback) return _note(command);
      if (latest.id.startsWith('visual:')) return _editVisual(command, latest);
      if (requested.id == _mainCut) return _manager(command);
      if (command.action == ReviewAction.finish) {
        if (requested.renderTarget == null ||
            latest.renderTarget != requested.renderTarget) {
          throw StateError('Layout changed');
        }
        return _manager(command);
      }
      if (latest.current.timeline != null &&
          latest.current.video != null &&
          (command.action == ReviewAction.approve ||
              command.action == ReviewAction.export && delivery == null)) {
        return _reviewCut(command.action, latest);
      }
      if (requested.draftDigest != null &&
          (command.action == ReviewAction.approve ||
              command.action == ReviewAction.export && delivery == null)) {
        return _reviewDraft(command);
      }
      if (command.action == ReviewAction.cover && delivery == null) {
        return _selectCover(command);
      }
      return delivery!.write(command);
    }
    if (!statusNow.controls.contains(command.action)) {
      throw StateError('Refresh this review');
    }
    if (job['timelineJob'] == true) return _manager(command);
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
    status();
    if (_artworkOnly) return _visuals(_artworkPost);
    final variants = <ReviewVariant>[];
    final main = timelines.load(scope.itemId);
    final draft = _post;
    final channels = draft == null
        ? <String>[]
        : (FounderDrafts.draftChannels(draft)
            ..removeWhere((c) => _isDesign(draft, c)));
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
      if (current.content['production']?['design'] != null) continue;
      if (current.content['postId'] != null &&
          current.content['postId'] != draft?['id']) {
        continue;
      }
      final before = revisions
          .where((r) => r.id == current.parentRevisionId)
          .firstOrNull;
      final channel = channels
          .where((c) => c.toLowerCase() == entry.key.toLowerCase())
          .singleOrNull;
      if (channel != null) channels.remove(channel);
      variants.add(
        await _destination(
          main,
          variant.id,
          channel ?? entry.key,
          channel == null ? null : draft,
          current,
          before,
        ),
      );
    }
    for (final channel in channels) {
      variants.add(
        await _destination(
          main,
          'draft:${draft!['id']}:$channel',
          channel,
          draft,
          null,
          null,
        ),
      );
    }
    for (final post in ws.rows('posts')) {
      final visualScope = artworkScope(ws, post);
      if (visualScope?.projectId == scope.projectId &&
          visualScope?.itemId == scope.itemId) {
        variants.addAll(_visuals(post));
      }
    }
    if (main != null) variants.insert(0, _mainVariant(main));
    return variants;
  }

  static const _mainCut = 'timeline:main';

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
    final prefix = '${dir.path}${Platform.pathSeparator}';
    final relative = value.startsWith(prefix)
        ? value.substring(prefix.length).replaceAll(Platform.pathSeparator, '/')
        : value;
    final parts = relative.split('/');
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

  Future<ReviewVersion> _version(
    ContentRevision? revision, {
    Data? draft,
    String? channel,
    int? previous,
  }) async {
    final content = revision?.content ?? const <String, dynamic>{};
    final covers = <ReviewImage>[], slides = <ReviewImage>[];
    String? video;
    var missingMedia = false;
    final paths = <String>{};
    final visual = content['visual'] is Map
        ? content['visual'] as Map
        : content;
    final files = visual['files'];
    final assets = visual['assets'];
    final checks = visual['checks'];
    final notes = <String>{};
    if (checks is List) {
      for (final check in checks) {
        final message = plain(check is Map ? check['message'] : check);
        if (message.isNotEmpty) notes.add(message);
      }
    }
    final metadata = <String, Map>{
      if (revision != null)
        for (final row in revision.outputManifest)
          if (row['path'] is String) row['path'] as String: row,
    };
    if (assets is List) {
      for (final asset in assets.whereType<Map>()) {
        if (asset['path'] case final String path) {
          metadata[path] = {...?metadata[path], ...asset};
        }
      }
    }
    for (final row in [
      if (files is List)
        for (final file in files.whereType<String>())
          {
            'kind': visual['kind'] == 'cover' ? 'cover' : 'slide',
            'path': file,
            if (metadata[file] case final asset?) ...{
              'alt': asset['alt'],
              'sha256': asset['sha256'],
              if (asset['kind'] == 'cover') 'kind': 'cover',
              'rightsStatus': asset['rightsStatus'],
            },
          },
      ...?revision?.outputManifest,
      if (draft != null && previous == null)
        for (final f in ws.draftFiles(draft, channel!))
          {...f, 'kind': f['role'] == 'cover' ? 'cover' : 'image'},
    ]) {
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
      final expected =
          row['sha256'] ?? revision?.checksumForAsset('${row['path']}');
      if (path == null ||
          const {
            'revoked',
            'unknown',
            'denied',
            'expired',
            'not confirmed',
          }.contains(row['rightsStatus'] ?? row['rights']) ||
          (expected != null &&
              (await sha256.bind(File(path).openRead()).first).toString() !=
                  expected)) {
        missingMedia = true;
      } else if (!paths.add(path)) {
        continue;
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
    ReviewTimeline? cues;
    var captionsBurned = false;
    final warnings = <String>[];
    if (revision?.approvalState == PublicationState.stale) {
      warnings.add(
        'The cut changed. Render this version again before approval.',
      );
    }
    final number = content['timelineVersion'];
    if (number is int && number > 0) {
      try {
        final cut = timelines.load(scope.itemId, number)!;
        cues = ReviewTimeline.fromJson(cut.toJson());
        final render = ctrl.work.jobs
            .where(
              (j) =>
                  j['timelineJob'] == true &&
                  j['id'] == content['jobId'] &&
                  j['workspaceId'] == scope.projectId &&
                  j['itemId'] == scope.itemId &&
                  j['timelineVersion'] == number,
            )
            .firstOrNull;
        if (video != null &&
            (render == null || _checkedVideo(render) != video)) {
          missingMedia = true;
        }
        captionsBurned = _captionsBurned(render);
        warnings.addAll(_warnings(cut, render));
        notes.addAll(_measurements(render));
      } on TimelineRefusal {
        missingMedia = true;
      }
    }
    // Do not expose a second manifest entry for a rejected asset or shift
    // indexes when an earlier slide is missing.
    if (missingMedia) {
      covers.clear();
      slides.clear();
      video = null;
    }
    final words = draft?[channel] as List?;
    final n = previous ?? words?.length;
    return ReviewVersion(
      id: revision?.id ?? '${draft!['id']}:$channel:$n',
      number: revision?.version ?? n!,
      changed: plain(revision?.changeNotes),
      copy: plain(
        words != null && n != null
            ? words[n - 1]
            : content['text'] ?? content['copy'],
      ),
      title: plain(content['title']),
      description: plain(content['description']),
      notes: notes.toList(),
      warnings: warnings,
      video: video,
      captionsBurned: captionsBurned,
      timeline: cues,
      durationMs: ((content['durationSec'] as num? ?? 0) * 1000).round(),
      slides: slides,
      covers: covers,
      cover: content['selectedCover'] as int?,
      missingMedia: missingMedia,
      cut: number is int && number > 0 ? number : null,
    );
  }
}
