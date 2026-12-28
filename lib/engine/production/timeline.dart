import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import '../footage_analysis.dart';

typedef TimelineJson = Map<String, dynamic>;

class TimelineRefusal implements Exception {
  const TimelineRefusal(this.code, this.message);
  final String code, message;
  @override
  String toString() => message;
}

void requireEdit(bool ok, String message, [String code = 'bad_timeline']) {
  if (!ok) throw TimelineRefusal(code, message);
}

bool safeTimelineId(String id) =>
    RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(id) &&
    !RegExp(
      r'^(con|aux|nul|prn|com\d|lpt\d)$',
      caseSensitive: false,
    ).hasMatch(id);

bool safeMediaPath(String path) => path
    .split('/')
    .every(
      (s) =>
          s.isNotEmpty &&
          !s.endsWith('.') &&
          !s.endsWith(' ') &&
          !RegExp(r'[\\<>:"|?*\x00-\x1f]').hasMatch(s) &&
          !RegExp(
            r'^(browser-profiles|shared-browser|site-data|footage_analysis|con|aux|nul|prn|com\d|lpt\d)(\.|$)',
            caseSensitive: false,
          ).hasMatch(s),
    );

dynamic _frozen(dynamic value) {
  if (value is Map) {
    return Map<String, dynamic>.unmodifiable({
      for (final e in value.entries) e.key as String: _frozen(e.value),
    });
  }
  if (value is List) return List.unmodifiable(value.map(_frozen));
  return value;
}

String timelineDigest(Object? value) {
  dynamic sort(dynamic v) {
    if (v is List) return v.map(sort).toList();
    if (v is Map) {
      return {
        for (final k in v.keys.cast<String>().toList()..sort()) k: sort(v[k]),
      };
    }
    return v;
  }

  return sha256.convert(utf8.encode(jsonEncode(sort(value)))).toString();
}

/// Add a frame offset without repeatedly rounding the original seek time.
String sourceOffset(String source, int frames, Timebase rate) {
  final parts = source.split('/');
  requireEdit(
    RegExp(r'^\d{1,64}/[1-9]\d{0,63}$').hasMatch(source),
    'Choose a valid source time.',
  );
  final a = BigInt.parse(parts.first), b = BigInt.parse(parts.last);
  final n =
      a * BigInt.from(rate.numerator) +
      BigInt.from(frames) * BigInt.from(rate.denominator) * b;
  final d = b * BigInt.from(rate.numerator);
  requireEdit(n >= BigInt.zero, 'The edit starts before the recording.');
  final gcd = n.gcd(d);
  return '${n ~/ gcd}/${d ~/ gcd}';
}

String sourceSeconds(num seconds) {
  requireEdit(seconds.isFinite && seconds >= 0, 'Check the recording time.');
  final parts = seconds.toString().toLowerCase().split('e');
  final digits = parts.first.split('.');
  final scale =
      (digits.length == 1 ? 0 : digits.last.length) -
      (parts.length == 1 ? 0 : int.parse(parts.last));
  final n =
      BigInt.parse(digits.join()) * BigInt.from(10).pow(math.max(0, -scale));
  final d = BigInt.from(10).pow(math.max(0, scale));
  return sourceOffset('$n/$d', 0, const Timebase(1, 1));
}

abstract class _Record {
  _Record(TimelineJson json) : data = _frozen(json);
  final TimelineJson data;
  TimelineJson toJson() => {...data};
  String get id => data['id'] as String;
  void validate() =>
      requireEdit(safeTimelineId(id), 'Check the selection identifier.');
}

class TimelineAsset extends _Record {
  TimelineAsset.fromJson(super.json);
  String get path => data['path'];
  String get sha256 => data['sha256'];
  String get kind => data['kind'];
  String get rightsStatus => data['rightsStatus'];
  double? get durationSec => (data['durationSec'] as num?)?.toDouble();
  @override
  void validate() {
    super.validate();
    requireEdit(
      safeMediaPath(path) &&
          RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256) &&
          const {'video', 'audio', 'image'}.contains(kind),
      'Use the original project media.',
      'stale_source',
    );
    requireEdit(
      RightsStatus.values.asNameMap()[rightsStatus]?.eligibleForEdit == true,
      'Confirm permission to use this recording.',
      'rights',
    );
    requireEdit(
      durationSec == null || (durationSec!.isFinite && durationSec! > 0),
      'Check the recording length.',
    );
  }
}

class TimelineTrack extends _Record {
  TimelineTrack.fromJson(super.json);
  String get kind => data['kind'];
  String get role => data['role'];
  int get order => data['order'];
  bool get locked => data['locked'] ?? false;
  bool get muted => data['muted'] ?? false;
  num get gainDb => data['gainDb'] ?? 0;
  @override
  void validate() {
    super.validate();
    const roles = {
      'video': {'camera', 'screen', 'broll', 'graphics', 'titles'},
      'audio': {'dialogue', 'voice', 'room', 'music', 'sfx'},
      'captions': {'captions'},
    };
    requireEdit(
      roles[kind]?.contains(role) == true &&
          order >= 0 &&
          gainDb.isFinite &&
          gainDb <= 24,
      'Check the track role, order and level.',
    );
  }
}

abstract class _Span extends _Record {
  _Span(super.json);
  int get start => data['start'];
  int get end => data['end'];
  @override
  void validate() {
    super.validate();
    requireEdit(
      start >= 0 && end > start,
      'Use a positive range inside the cut.',
    );
  }
}

void validateLayout(TimelineJson layout) {
  final rect = List<num>.from(layout['rect'] ?? [0, 0, 1, 1]);
  final focus = List<num>.from(layout['focus'] ?? [0.5, 0.5]);
  requireEdit(
    const {'contain', 'pad', 'cover'}.contains(layout['fit'] ?? 'pad') &&
        rect.length == 4 &&
        focus.length == 2 &&
        [...rect, ...focus].every((x) => x >= 0 && x <= 1) &&
        rect[2] > 0 &&
        rect[3] > 0 &&
        rect[0] + rect[2] <= 1 &&
        rect[1] + rect[3] <= 1,
    'Keep the picture inside the canvas.',
  );
}

class TimelineClip extends _Span {
  TimelineClip.fromJson(super.json);
  String get trackId => data['trackId'];
  String? get assetId => data['assetId'];
  String? get syncGroup => data['syncGroup'];
  String get sourceIn => data['sourceIn'] ?? '0/1';
  bool get hold => data['hold'] ?? false;
  int? get startSample => data['startSample'];
  int? get endSample => data['endSample'];
  TimelineJson? get layout => data['layout'];
  TimelineJson? get audio => data['audio'];
  TimelineJson? get generator => data['generator'];
  TimelineJson? get transitionIn => data['transitionIn'];
  TimelineClip withChanges(TimelineJson changes) => TimelineClip.fromJson(
    {...data, ...changes}..removeWhere((_, v) => v == null),
  );
  @override
  void validate() {
    super.validate();
    requireEdit(
      (assetId != null) != (generator != null),
      'Choose one recording or graphic per clip.',
    );
    if (generator != null) {
      requireEdit(
        const {
          'title',
          'lower_third',
          'label',
          'map',
          'diagram',
          'card',
          'color',
        }.contains(generator!['type']),
        'Choose a supported graphic.',
      );
    }
    if (syncGroup != null) {
      requireEdit(
        safeTimelineId(syncGroup!),
        'Check which tracks should stay together.',
      );
    }
    if (layout != null) validateLayout(layout!);
    if (transitionIn != null) {
      final frames = transitionIn!['frames'] as int;
      requireEdit(
        const {'cut', 'dissolve', 'dip'}.contains(transitionIn!['type']) &&
            frames >= 0 &&
            frames <= end - start,
        'Shorten the transition to fit the shot.',
      );
    }
    sourceOffset(sourceIn, 0, const Timebase(1, 1));
  }
}

class CaptionCueEdit extends _Span {
  CaptionCueEdit.fromJson(super.json);
  String get trackId => data['trackId'];
  String get text => data['text'];
  String? get speaker => data['speaker'];
  bool get uncertain => data['uncertain'] ?? false;
  @override
  void validate() {
    super.validate();
    requireEdit(text.trim().isNotEmpty, 'Supply the caption wording.');
  }
}

class Chapter extends _Span {
  Chapter.fromJson(super.json);
  String get title => data['title'];
}

class Timeline {
  Timeline._(this.data);
  factory Timeline.fromJson(TimelineJson json) {
    try {
      final t = Timeline._(_frozen(json));
      t.validate();
      return t;
    } on TimelineRefusal {
      rethrow;
    } catch (_) {
      throw const TimelineRefusal(
        'bad_timeline',
        'Check the timeline fields and times.',
      );
    }
  }
  final TimelineJson data;
  TimelineJson toJson() => {...data};
  Timeline withChanges(TimelineJson changes) =>
      Timeline.fromJson({...data, ...changes});
  String get projectId => data['projectId'];
  String get itemId => data['itemId'];
  int get version => data['version'];
  int? get basedOn => data['basedOn'];
  int? get planVersion => data['planVersion'];
  String get reason => data['reason'] ?? '';
  String get rate => data['rate'];
  late final Timebase timebase = Timebase.parse(rate);
  int get sampleRate => data['sampleRate'];
  TimelineJson get canvas => data['canvas'];
  List<T> _read<T>(String key, T Function(TimelineJson) read) =>
      List<T>.unmodifiable(
        (data[key] as List? ?? []).cast<TimelineJson>().map(read),
      );
  late final assets = _read('assets', TimelineAsset.fromJson);
  late final tracks = _read('tracks', TimelineTrack.fromJson);
  late final clips = _read('clips', TimelineClip.fromJson);
  late final captions = _read('captions', CaptionCueEdit.fromJson);
  late final chapters = _read('chapters', Chapter.fromJson);
  late final markers = _read('markers', (j) => j);
  late final intents = _read('intents', (j) => j);
  TimelineJson get variants => data['variants'] ?? const {};
  bool get syncUnverified => clips.any(
    (c) =>
        track(c.trackId).kind == 'audio' &&
        c.assetId != null &&
        asset(c.assetId!).data['syncUnverified'] == true,
  );
  int get frames => chapters.last.end;
  int sampleAt(int frame) =>
      (frame * timebase.denominator * sampleRate / timebase.numerator).round();
  late final _tracks = {for (final t in tracks) t.id: t};
  late final _assets = {for (final a in assets) a.id: a};
  TimelineTrack track(String id) =>
      _tracks[id] ??
      (throw const TimelineRefusal('track', 'Which track should I use?'));
  TimelineAsset asset(String id) =>
      _assets[id] ??
      (throw const TimelineRefusal('asset', 'Which recording should I use?'));
  TimelineClip clip(String id) =>
      clips.where((c) => c.id == id).firstOrNull ??
      (throw const TimelineRefusal('clip', 'Which shot should I change?'));

  /// Version metadata and unused alternatives do not change a rendered payload.
  String payloadKey([String? variant]) {
    final used = clips.map((c) => c.assetId).toSet();
    final selected = variants[variant];
    return timelineDigest({
      for (final key in [
        'projectId',
        'itemId',
        'rate',
        'sampleRate',
        'captions',
        'chapters',
        'intents',
      ])
        key: data[key],
      'canvas': selected?['canvas'] ?? canvas,
      'captionStyle': {
        ...?data['captionStyle'] as Map?,
        ...?selected?['captionStyle'] as Map?,
      },
      'tracks': [for (final tr in tracks) tr.toJson()..remove('locked')],
      'clips': [
        for (final c in clips)
          {...c.data, 'layout': selected?['layouts']?[c.id] ?? c.layout},
      ],
      'assets': [
        for (final a in assets)
          if (used.contains(a.id)) a.data,
      ],
      'variant': ?variant,
    });
  }

  void validate() {
    requireEdit(
      data['schema'] == 'creator-timeline' &&
          data['schemaVersion'] == 1 &&
          safeTimelineId(projectId) &&
          safeTimelineId(itemId) &&
          version >= 0 &&
          (basedOn == null || basedOn! < version) &&
          (planVersion == null || planVersion! > 0),
      'Choose a supported timeline for this item.',
    );
    requireEdit(
      timebase.isValid &&
          timebase.rate >= 1 &&
          timebase.rate <= 240 &&
          timebase.denominator <= 1000000 &&
          sampleRate == 48000,
      'Check the output frame and sample rates.',
    );
    void checkCanvas(TimelineJson size) {
      for (final k in ['width', 'height']) {
        final n = size[k] as int;
        requireEdit(
          n > 0 && n <= 8192 && n.isEven,
          'Choose even picture dimensions up to 8192 pixels.',
        );
      }
    }

    checkCanvas(canvas);
    for (final rows in <List<_Record>>[
      assets,
      tracks,
      clips,
      captions,
      chapters,
    ]) {
      final ids = <String>{};
      for (final row in rows) {
        row.validate();
        requireEdit(
          ids.add(row.id),
          'Each selection needs a distinct identifier.',
        );
      }
    }
    var cursor = 0;
    for (final chapter in chapters) {
      requireEdit(
        chapter.start == cursor,
        'Join consecutive chapters without gaps.',
      );
      cursor = chapter.end;
    }
    requireEdit(
      cursor > 0 && clips.isNotEmpty && cursor <= timebase.rate * 86400,
      'Choose a nonempty cut up to 24 hours long.',
    );
    final spans = <String, List<_Span>>{};
    for (final t in tracks) {
      final duck = t.data['duck'];
      if (duck != null) {
        requireEdit(
          t.kind == 'audio' &&
              duck['under'] != t.id &&
              track(duck['under']).kind == 'audio',
          'Choose another sound track for ducking.',
        );
      }
    }
    for (final c in clips) {
      final kind = track(c.trackId).kind;
      requireEdit(
        kind != 'captions' && c.end <= frames,
        'Place the clip inside its picture or sound track.',
      );
      final audio = kind == 'audio';
      requireEdit(
        audio
            ? (!c.hold && c.generator == null && c.layout == null)
            : (c.startSample == null && c.endSample == null && c.audio == null),
        'Check the media type for this track.',
      );
      final start = c.startSample ?? sampleAt(c.start),
          end = c.endSample ?? sampleAt(c.end);
      requireEdit(
        start >= 0 &&
            end > start &&
            end <= sampleAt(frames) &&
            (start - sampleAt(c.start)).abs() <= sampleAt(1) &&
            (end - sampleAt(c.end)).abs() <= sampleAt(1),
        'Check the sound sample range.',
      );
      if (c.assetId != null) {
        final a = asset(c.assetId!);
        requireEdit(
          audio
              ? a.kind != 'image' && a.data['hasAudio'] != false
              : a.kind != 'audio',
          'The selected recording lacks this stream.',
          'missing_input',
        );
        // Phase 2 flags every muxed recording. Preserve its original common
        // start without inferring lip sync. An alternate take gets the same
        // check as the original selection.
        if (audio && a.data['syncUnverified'] == true) {
          requireEdit(
            a.data['videoStartSec'] is num &&
                a.data['videoStartSec'] == a.data['audioStartSec'],
            'Which clap or marker should I use to line up picture and sound?',
            'sync',
          );
        }
        final seek = c.sourceIn.split('/');
        final from = double.parse(seek.first) / double.parse(seek.last);
        final duration = audio
            ? (end - start) / sampleRate
            : (c.end - c.start) / timebase.rate;
        if (a.durationSec != null && a.kind != 'image') {
          requireEdit(
            from < a.durationSec! &&
                (c.hold || from + duration <= a.durationSec! + 1 / sampleRate),
            'The recording is too short for that range.',
            'bounds',
          );
        }
      }
      (spans[c.trackId] ??= []).add(c);
    }
    for (final c in captions) {
      requireEdit(
        track(c.trackId).kind == 'captions' && c.end <= frames,
        'Place captions inside the caption track.',
      );
      (spans[c.trackId] ??= []).add(c);
    }
    for (final list in spans.values) {
      list.sort((a, b) => a.start.compareTo(b.start));
      var end = 0;
      for (final span in list) {
        requireEdit(
          ((span is TimelineClip ? span.startSample : null) ??
                  sampleAt(span.start)) >=
              end,
          'Use a separate track for overlapping material.',
          'overlap',
        );
        end =
            (span is TimelineClip ? span.endSample : null) ??
            sampleAt(span.end);
      }
    }
    for (final m in markers) {
      requireEdit(
        safeTimelineId(m['id']) && m['frame'] >= 0 && m['frame'] < frames,
        'Place the marker inside the cut.',
      );
    }
    for (final i in intents) {
      requireEdit(
        const {'pause', 'black', 'silence'}.contains(i['kind']) &&
            i['start'] >= 0 &&
            i['end'] > i['start'] &&
            i['end'] <= frames,
        'Check the intentional pause range.',
      );
    }
    for (final entry in variants.entries) {
      checkCanvas(entry.value['canvas']);
      for (final override in (entry.value['layouts'] as Map? ?? {}).entries) {
        clip(override.key);
        validateLayout(override.value);
      }
    }
  }
}
