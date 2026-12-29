import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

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
  }
}
