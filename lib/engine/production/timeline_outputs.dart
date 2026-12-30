import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../data/workspace.dart';
import '../../data/workspace_contracts.dart';
import 'timeline.dart';
import 'timeline_store.dart';

/// Final-cut companions share the primary job's scope, cancellation and retry
/// budget. Keep the player pointed at one MP4, not a list of ancillary files.
class TimelineOutputs {
  TimelineOutputs(
    this.store,
    this.timeline,
    this.job,
    this.common,
    this.invoke,
  );
  final TimelineStore store;
  final Timeline timeline;
  final TimelineJson job, common;
  final Future<TimelineJson> Function(String, TimelineJson) invoke;
  final assets = <TimelineJson>[];
  final subtitles = <String, String>{};

  static bool hasCues(Timeline t) =>
      t.captions.any((cue) => !t.track(cue.trackId).muted);

  /// Part of the draft digest: changing a companion also invalidates review.
  static String bindingVersion(ConnectionBinding binding) =>
      sha256.convert(utf8.encode(jsonEncode(binding.toJson()))).toString();

  static void attach(
    Workspace ws,
    Data post,
    String channel,
    Data job,
    Timeline t,
  ) {
    final row = post['versions'][channel] as Data;
    final old = row['production'] as Data? ?? {};
    final assets = (job['timelineAssets'] as List).cast<Data>();
    final account = row['account'] ?? job['accountRef'] ?? 'private-local';
    final binding = ws
        .rows('connectionBindings')
        .where((b) => b['id'] == account)
        .singleOrNull;
    final selected = assets.where((a) => a['role'] == 'captions').toList();
    final useVtt = old['captions']?.toString().endsWith('.vtt') == true;
    final production = <String, dynamic>{
      ...old,
      'timelineJobId': job['id'],
      'timelineVariant': job['variant'],
      'accountRef': account,
      'bindingVersion': account == 'private-local'
          ? 'local'
          : binding == null
          ? null
          : bindingVersion(ConnectionBinding.fromJson(binding)),
      'format': old['format'] ?? post['format'] ?? 'video',
      'visibility': 'private',
      'chapters': [
        for (final ch in t.chapters)
          {
            'title': ch.data['title'] ?? ch.id,
            'start': ch.start,
            'end': ch.end,
            'timestamp': Duration(
              milliseconds: (1000 * ch.start / t.timebase.rate).round(),
            ).toString().split('.').first,
          },
      ],
      'assets': [
        for (final a in old['assets'] ?? const [])
          if (!const {
            'video',
            'cut',
            'reel',
            'clean',
            'stem',
            'captions',
            'timeline',
          }.contains(a['role']))
            a,
        ...assets,
      ],
    };
    production.remove('captions');
    if (selected.isNotEmpty) {
      production['captions'] = selected.firstWhere(
        (a) => a['id'] == (useVtt ? 'vtt' : 'srt'),
      )['path'];
    }
    row['account'] = account;
    row['production'] = jsonDecode(jsonEncode(production));
  }

  static Data? _job(Workspace ws, Data variant) => ws.goals
      .where(
        (job) =>
            job['id'] == variant['timelineJobId'] &&
            job['timelineJob'] == true &&
            job['quality'] == 'finish' &&
            job['workspaceId'] == variant['projectId'] &&
            job['itemId'] == variant['itemId'] &&
            job['variant'] == variant['timelineVariant'] &&
            const {'awaiting_review', 'reviewed'}.contains(job['status']),
      )
      .singleOrNull;

  /// Only allow the immutable render set and source dependencies recorded by
  /// the job. File hashes and current plan rights are rechecked during export.
  static bool owns(Workspace ws, Data variant, Data asset) {
    final job = _job(ws, variant);
    if (job == null) return false;
    final digest = timelineDigest(asset);
    for (final row in job['timelineAssets']) {
      if (timelineDigest(row) == digest) return true;
      for (final dep in row['dependencies'] ?? const []) {
        if (timelineDigest(dep) == digest) return true;
      }
    }
    return false;
  }

  static bool current(
    Workspace ws,
    TimelineStore store,
    Data post,
    String channel,
    Data variant,
  ) {
    final job = _job(ws, variant);
    final project = ws.find(variant['projectId']);
    if (job == null ||
        project == null ||
        job['postId'] != post['id'] ||
        job['channel'] != FounderDrafts.draftLabel(channel) ||
        job['accountRef'] != project['accountRef'] ||
        (job['accountRef'] != null &&
            job['accountRef'] != variant['accountRef']) ||
        job['policyVersion'] !=
            WorkspacePolicy.fromLegacyProject(project).policyVersion ||
        job['inputVersion'] !=
            ws.goalInputVersion(ws.contentItem(job['itemId'])!) ||
        !usable(job, store)) {
      return false;
    }
    final rows = (job['timelineAssets'] as List).cast<Data>();
    return ws
            .draftFiles(post, job['channel'])
            .any(
              (f) =>
                  f['role'] == 'cut' &&
                  f['sha256'] == rows.first['sha256'] &&
                  f['path'] == job['files'].first,
            ) &&
        rows.every(
          (a) => (variant['assets'] as List).any(
            (row) => timelineDigest(row) == timelineDigest(a),
          ),
        ) &&
        !rows.any(
          (a) => (a['dependencies'] as List? ?? []).any(
            (dep) => dep['allowExport'] == false,
          ),
        );
  }

  static bool usable(TimelineJson job, TimelineStore store) {
    final assets = job['timelineAssets'] as List?;
    if (assets == null || assets.isEmpty) return false;
    return assets.every((a) {
      final file = projectFile(store.projectDir, a['path']);
      final stat = file.statSync();
      return stat.size > 0 &&
          stat.size == a['bytes'] &&
          stat.modified.microsecondsSinceEpoch == a['modified'];
    });
  }

  File _file(String path, String extension) {
    requireEdit(
      path.startsWith('production/${timeline.itemId}/renders/') &&
          path.endsWith('.$extension'),
      'Choose a render from this item.',
      'scope',
    );
    return projectFile(store.projectDir, path);
  }

  Future<void> _add(String role, String path, {String? id}) async {
    final file = projectFile(store.projectDir, path);
    final before = file.statSync();
    requireEdit(
      before.size > 0 && !assets.any((a) => a['path'] == path),
      'The output is missing or duplicated.',
      'quality',
    );
    final digest = await sha256.bind(file.openRead()).first;
    final stat = file.statSync();
    requireEdit(
      before.size == stat.size && before.modified == stat.modified,
      'An output changed while checking it.',
      'quality',
    );
    assets.add({
      'role': role,
      'id': ?id,
      'path': path,
      'sha256': digest.toString(),
      'projectId': timeline.projectId,
      'itemId': timeline.itemId,
      'rightsStatus': 'creatorOwned',
      'bytes': stat.size,
      'modified': stat.modified.microsecondsSinceEpoch,
    });
  }

  Future<TimelineJson> _produce(
    String name,
    String tool,
    TimelineJson args,
    Iterable<File> Function(TimelineJson) files,
  ) async {
    final receipt = store.file(
      timeline.itemId,
      'receipt-${job['id']}-$name.json',
    );
    if (receipt.existsSync()) {
      final prior = jsonDecode(receipt.readAsStringSync()) as TimelineJson;
      if (prior['ok'] == true &&
          files(prior).every((f) => f.existsSync() && f.lengthSync() > 0)) {
        return prior;
      }
      receipt.deleteSync();
    }
    final result = await invoke(tool, {
      ...common,
      ...args,
      'receiptPath': receipt.path,
    });
    requireEdit(
      result['ok'] == true,
      'Could not finish the $name files. Check space and permissions.',
      result['code'] ?? 'encode_failed',
    );
    requireEdit(
      files(result).every((f) => f.existsSync() && f.lengthSync() > 0),
      'The $name files are incomplete.',
      'quality',
    );
    writeTimelineRecord(receipt, result);
    return result;
  }

  Future<void> collect(String primary, bool burned) async {
    await _add(burned ? 'video' : 'clean', primary);
    if (hasCues(timeline)) {
      final result = await _produce(
        'subtitles',
        'captions_export',
        {},
        (row) => [
          for (final ext in ['srt', 'vtt']) _file(row['${ext}Path'], ext),
        ],
      );
      for (final ext in ['srt', 'vtt']) {
        final path = result['${ext}Path'] as String;
        subtitles['${ext}Path'] = path;
        await _add('captions', path, id: ext);
      }
      if (burned) {
        final clean = await _produce('clean', 'timeline_render', {
          'quality': 'final',
          'captions': 'clean',
        }, (row) => [_file(row['path'], 'mp4')]);
        await _add('clean', clean['path']);
        final checked = await invoke('timeline_check', {
          ...common,
          'quality': 'final',
          'captions': 'clean',
          'videoPath': clean['path'],
        });
        job['cleanMeasured'] = checked['measured'];
        job['cleanFindings'] = checked['findings'];
        requireEdit(
          checked['ok'] == true &&
              checked['measured']?['decodedFrames'] == timeline.frames &&
              checked['findings'] is List &&
              !(checked['findings'] as List).any(
                (f) => const {
                  'error',
                  'fatal',
                  'blocking',
                }.contains(f['severity']),
              ),
          'Check the clean video before review.',
          'quality',
        );
      }
    }

    final roles = <String>{}, restricted = <String>{};
    for (final clip in timeline.clips) {
      final track = timeline.track(clip.trackId);
      if (track.kind != 'audio' || track.muted) continue;
      roles.add(track.role);
      final asset = timeline.asset(clip.assetId!);
      if (asset.rightsStatus == 'ccLicensed' ||
          asset.data['allowExport'] == false ||
          asset.data['allowStems'] == false) {
        restricted.add(track.role);
      }
    }
    job['withheldStems'] = restricted.toList();
    roles.removeAll(restricted);
    if (roles.isNotEmpty) {
      final result = await _produce(
        'stems',
        'timeline_stems',
        {},
        (row) => [for (final s in row['stems']) _file(s['path'], 'wav')],
      );
      for (final stem in result['stems']) {
        requireEdit(
          roles.remove(stem['role']),
          'Unexpected audio stem.',
          'rights',
        );
        final path = stem['path'] as String;
        await _add('stem', path, id: stem['role']);
        final probe = await invoke('media_probe', {
          'path': _file(path, 'wav').path,
        });
        final audio = (probe['info']?['streams'] as List?)?.singleOrNull;
        final duration = double.tryParse('${audio?['duration']}') ?? 0;
        requireEdit(
          probe['ok'] == true &&
              probe['decodeOk'] == true &&
              audio?['codec_type'] == 'audio' &&
              '${audio?['sample_rate']}' == '${timeline.sampleRate}' &&
              (duration * timeline.sampleRate -
                          timeline.sampleAt(timeline.frames))
                      .abs() <=
                  1,
          'Check stem playback and length.',
          'quality',
        );
      }
      requireEdit(roles.isEmpty, 'A permitted stem is missing.', 'quality');
    }
    await _add(
      'timeline',
      'production/${timeline.itemId}/timeline_v${timeline.version}.json',
    );
    final used = timeline.clips.map((c) => c.assetId).toSet();
    assets.last['dependencies'] = [
      for (final source in timeline.assets)
        if (used.contains(source.id))
          {
            'id': source.id,
            'role': 'source',
            'path': source.path,
            'projectId': timeline.projectId,
            'itemId': timeline.itemId,
            'sha256': source.sha256,
            'rightsStatus': source.rightsStatus,
            'allowExport': ?source.data['allowExport'],
            'license': ?source.data['license'],
            'attribution': ?source.data['attribution'],
          },
    ];
  }
}
