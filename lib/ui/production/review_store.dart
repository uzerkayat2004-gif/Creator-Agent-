import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../data/workspace.dart';
import '../../data/workspace_contracts.dart';
import '../../engine/agent_controller.dart';
import '../../tools/creator_toolkit.dart';
import '../../tools/tool_catalog.g.dart';
import '../video_view.dart';
import 'review.dart';
import 'review_timeline.dart';

part 'review_drafts.dart';

/// The one binding point for TimelineStore and deliverables. Use the same
/// project output root as production. No editing on load or on job updates.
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
  WorkspaceReviewStore(this.ctrl, this.scope, {this.timeline, this.delivery});

  final AgentController ctrl;
  final ReviewScope scope;
  final ReviewTimelineStore? timeline;
  bool get _managerAvailable =>
      timeline != null &&
      ctrl.bridge != null &&
      toolCatalog.containsKey('ca_timeline');
  final ReviewDelivery? delivery;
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
        current.updatedAt,
        data['revisionId'],
        data['version'],
        data['timelineVersion'],
        data['previewPath'],
        data['videoPath'],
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
      if (requested.id == _mainCut) {
        if (command.action == ReviewAction.preview) {
          return _manager(command);
        }
        return timeline!.apply(command);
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
    if (_managerAvailable) return _manager(command);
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

  Future<ReviewResult> _manager(ReviewCommand command) async {
    if (ctrl.allPaused &&
        !{ReviewAction.cancel, ReviewAction.pause}.contains(command.action)) {
      return const ReviewResult(
        message: 'Turn off Pause all work in Settings first.',
      );
    }
    final thread = HomeWork.isHome(scope.projectId)
        ? 'home'
        : '${scope.projectId}/0';
    final result = await ctrl.bridge!.dispatch(
      'ca_timeline',
      {
        'action': command.action.name,
        'projectId': scope.projectId,
        'itemId': scope.itemId,
        'jobId': scope.jobId,
        if (command.variant case final variant?)
          'version': variant.current.number,
      },
      {
        'agentId': routeForThread(thread).agentId,
        'sessionKey': ws.sessionKeyFor(thread),
      },
    );
    if (result['ok'] != true) throw StateError('Job unavailable');
    return ReviewResult(
      question: plain(result['question']),
      message: plain(result['message']),
    );
  }

  @override
  Future<List<ReviewVariant>> load() async {
    status();
    final variants = <ReviewVariant>[];
    final draft = _post;
    final channels = draft == null
        ? <String>[]
        : FounderDrafts.draftChannels(draft);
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
          'draft:${draft!['id']}:$channel',
          channel,
          draft,
          null,
          null,
        ),
      );
    }
    final main = timeline?.read(scope);
    if (main != null) {
      final parent = main['basedOn'] as int?;
      final before = parent == null ? null : timeline!.read(scope, parent);
      final number = main['version'] as int;
      variants.insert(
        0,
        ReviewVariant(
          id: _mainCut,
          destination: 'Main cut',
          current: _cut(main),
          before: before == null ? null : _cut(before),
          pinned: timeline!.pinned(scope.itemId) == number,
          feedback: _feedback(_mainCut, 'timeline:$number', null, ''),
          actions: {
            ReviewAction.feedback,
            if (_managerAvailable) ReviewAction.preview,
            ReviewAction.pin,
            ReviewAction.revise,
            if (parent != null) ReviewAction.undo,
            ReviewAction.redo,
          },
        ),
      );
    }
    return variants;
  }

  static const _mainCut = 'timeline:main';

  // An edit can start a new job. Only use an earlier picture for the
  // exact immutable version and destination that produced it.
  String? _pictureFor(int version) {
    final active = job;
    for (final candidate in ctrl.work.jobs) {
      if (candidate['timelineVersion'] != version ||
          candidate['variantId'] != active['variantId'] ||
          candidate['accountRef'] != active['accountRef'] ||
          candidate['status'] == 'failed' ||
          candidate['status'] == 'cancelled') {
        continue;
      }
      final owner = reviewScope(candidate);
      if (owner == null ||
          owner.projectId != scope.projectId ||
          owner.itemId != scope.itemId) {
        continue;
      }
      if (owner != scope &&
          candidate['phase'] != ReviewPhase.ready.key &&
          candidate['phase'] != ReviewPhase.preview.key) {
        continue;
      }
      final path = localFile(candidate['previewPath'] ?? candidate['videoPath']);
      return path != null && isVideoFile(path) ? path : null;
    }
    return null;
  }

  ReviewVersion _cut(Data data) {
    final number = data['version'] as int;
    final path = _pictureFor(number);
    final cues = ReviewTimeline.fromJson(data);
    return ReviewVersion(
      id: 'timeline:$number',
      number: number,
      timeline: cues,
      changed: plain(data['reason']),
      durationMs: cues.chapters.lastOrNull?.endMs ?? 0,
      video: path,
      description: path == null && !_managerAvailable
          ? 'Request a preview of this cut in chat.'
          : '',
    );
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
