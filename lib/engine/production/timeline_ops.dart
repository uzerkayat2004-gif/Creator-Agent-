import 'dart:math' as math;

import 'timeline.dart';

typedef FrameRange = ({int start, int end});

bool _linked(TimelineClip a, TimelineClip b) =>
    a.id == b.id || a.syncGroup != null && a.syncGroup == b.syncGroup;

TimelineClip _slice(
  Timeline t,
  TimelineClip c,
  int start,
  int end, {
  int shift = 0,
}) {
  final audio = t.track(c.trackId).kind == 'audio';
  return c.withChanges({
    'start': start + shift,
    'end': end + shift,
    if (!c.hold && c.assetId != null)
      'sourceIn': sourceOffset(c.sourceIn, start - c.start, t.timebase),
    if (audio) ...{
      'startSample':
          t.sampleAt(start + shift) +
          (start == c.start
              ? (c.startSample ?? t.sampleAt(start)) - t.sampleAt(start)
              : 0),
      'endSample':
          t.sampleAt(end + shift) +
          (end == c.end
              ? (c.endSample ?? t.sampleAt(end)) - t.sampleAt(end)
              : 0),
    },
    if (start != c.start) 'transitionIn': null,
  });
}

/// Enforce locks on the complete result, including indirectly changed clips.
Timeline _commit(
  Timeline t,
  String reason, {
  Iterable<TimelineClip>? clips,
  List<TimelineJson>? captions,
  TimelineJson changes = const {},
}) {
  final rows = (clips ?? t.clips).toList();
  final cues = captions ?? [for (final c in t.captions) c.data];
  for (final track in t.tracks.where((tr) => tr.locked)) {
    String key(List<TimelineClip> clips, List<TimelineJson> captions) =>
        timelineDigest({
          for (final c in clips.where((c) => c.trackId == track.id))
            c.id: c.data,
          for (final c in captions.where((c) => c['trackId'] == track.id))
            c['id']: c,
        });
    requireEdit(
      key(rows, cues) == key(t.clips, [for (final c in t.captions) c.data]),
      'Unlock the affected track first.',
      'locked',
    );
  }
  final variants = <String, dynamic>{};
  for (final variant in t.variants.entries) {
    final layouts = variant.value['layouts'] as Map? ?? {};
    variants[variant.key] = {
      ...variant.value as Map<String, dynamic>,
      'layouts': {
        for (final c in rows)
          if (layouts.containsKey(c.id) ||
              layouts.containsKey(c.data['splitFrom']))
            c.id: layouts[c.id] ?? layouts[c.data['splitFrom']],
      },
    };
  }
  return t.withChanges({
    'reason': reason,
    'clips': [for (final c in rows) c.data],
    'captions': cues,
    'variants': variants,
    ...changes,
  });
}

String _unique(String base, Set<String> taken) {
  final stem = base.length > 98 ? base.substring(0, 98) : base;
  for (var i = 2; ; i++) {
    final id = '$stem-$i';
    if (taken.add(id)) return id;
  }
}

Timeline split(Timeline t, String id, int frame) {
  final target = t.clip(id);
  requireEdit(
    frame > target.start && frame < target.end,
    'Choose a split inside the shot.',
  );
  final taken = {
    for (final c in t.clips) c.id,
    for (final c in t.clips)
      if (c.syncGroup != null) c.syncGroup!,
  };
  final group = target.syncGroup == null
      ? null
      : _unique('group-${target.syncGroup}', taken);
  final rows = <TimelineClip>[];
  for (final c in t.clips) {
    if (!_linked(target, c) || c.end <= frame) {
      rows.add(c);
      continue;
    }
    if (c.start >= frame) {
      rows.add(c.withChanges({'syncGroup': group}));
      continue;
    }
    rows.add(_slice(t, c, c.start, frame));
    rows.add(
      _slice(t, c, frame, c.end).withChanges({
        'id': _unique(c.id, taken),
        'splitFrom': c.id,
        'syncGroup': group,
      }),
    );
  }
  return _commit(
    t,
    'Split shot',
    clips: rows,
    captions: [
      for (final cue in t.captions)
        if (group != null &&
            cue.data['syncGroup'] == target.syncGroup &&
            cue.start >= frame)
          {...cue.data, 'syncGroup': group}
        else
          cue.data,
    ],
  );
}

Timeline trim(Timeline t, String id, int start, int end) {
  final target = t.clip(id);
  requireEdit(
    start >= target.start && end <= target.end && start < end,
    'Choose trim points inside the shot.',
  );
  return _commit(
    t,
    'Trim shot',
    clips: [
      for (final c in t.clips)
        if (!_linked(target, c))
          c
        else if (c.end > start && c.start < end)
          _slice(t, c, math.max(start, c.start), math.min(end, c.end)),
    ],
    captions: [
      for (final cue in t.captions)
        if (target.syncGroup == null ||
            cue.data['syncGroup'] != target.syncGroup)
          cue.data
        else if (cue.end > start && cue.start < end)
          {
            ...cue.data,
            'start': math.max(start, cue.start),
            'end': math.min(end, cue.end),
          },
    ],
  );
}

/// Apply the same splice map to every track, caption and annotation. Chunks
/// refer to the old timeline. No conversion through floating-point seconds.
Timeline _splice(
  Timeline t,
  List<({int start, int end, int shift})> chunks,
  String reason, {
  List<TimelineClip> incoming = const [],
  int? insertAt,
  int inserted = 0,
}) {
  final rows = <TimelineClip>[...incoming];
  final ids = {
    for (final c in [...t.clips, ...incoming]) c.id,
    for (final c in t.captions) c.id,
    for (final c in t.chapters) c.id,
  };
  final groups = <String, String>{};
  final cues = <TimelineJson>[],
      markers = <TimelineJson>[],
      intents = <TimelineJson>[],
      chapters = <TimelineJson>[];
  Iterable<({int start, int end, int shift, int index})> parts(
    int start,
    int end,
  ) sync* {
    for (final (i, chunk) in chunks.indexed) {
      final from = math.max(chunk.start, start), to = math.min(chunk.end, end);
      if (from < to) yield (start: from, end: to, shift: chunk.shift, index: i);
    }
  }

  for (final c in t.clips) {
    var first = true;
    for (final p in parts(c.start, c.end)) {
      final sync = c.syncGroup;
      final piece = p.start == c.start && p.end == c.end && p.shift == 0
          ? c
          : _slice(t, c, p.start, p.end, shift: p.shift);
      rows.add(
        first
            ? piece
            : piece.withChanges({
                'id': _unique(c.id, ids),
                'splitFrom': c.id,
                if (sync != null)
                  'syncGroup': groups.putIfAbsent(
                    '$sync-${p.index}',
                    () => _unique(sync, ids),
                  ),
              }),
      );
      first = false;
    }
  }
  for (final c in t.captions) {
    var first = true;
    for (final p in parts(c.start, c.end)) {
      cues.add({
        ...c.data,
        'id': first ? c.id : _unique(c.id, ids),
        'start': p.start + p.shift,
        'end': p.end + p.shift,
        'syncGroup':
            ?groups['${c.data['syncGroup']}-${p.index}'] ?? c.data['syncGroup'],
      });
      first = false;
    }
  }
  for (final m in t.markers) {
    final frame = m['frame'] as int;
    for (final p in parts(frame, frame + 1)) {
      markers.add({...m, 'frame': frame + p.shift});
    }
  }
  for (final intent in t.intents) {
    for (final p in parts(intent['start'], intent['end'])) {
      intents.add({
        ...intent,
        'start': p.start + p.shift,
        'end': p.end + p.shift,
      });
    }
  }
  for (final chapter in t.chapters) {
    if (insertAt != null) {
      chapters.add({
        ...chapter.data,
        'start': chapter.start + (chapter.start > insertAt ? inserted : 0),
        'end':
            chapter.end +
            (chapter.end > insertAt || chapter.end == t.frames ? inserted : 0),
      });
    } else {
      var first = true;
      for (final p in parts(chapter.start, chapter.end)) {
        chapters.add({
          ...chapter.data,
          'id': first ? chapter.id : _unique(chapter.id, ids),
          'start': p.start + p.shift,
          'end': p.end + p.shift,
          'origin': chapter.id,
        });
        first = false;
      }
    }
  }
  chapters.sort((a, b) => (a['start'] as int).compareTo(b['start']));
  final merged = <TimelineJson>[];
  for (final ch in chapters) {
    if (ch['origin'] != null && merged.lastOrNull?['origin'] == ch['origin']) {
      merged.last['end'] = ch['end'];
    } else {
      merged.add(ch);
    }
  }
  for (final ch in merged) {
    ch.remove('origin');
  }
  return _commit(
    t,
    reason,
    clips: rows,
    captions: cues,
    changes: {'chapters': merged, 'markers': markers, 'intents': intents},
  );
}

Timeline insert(Timeline t, List<TimelineClip> clips) {
  requireEdit(clips.isNotEmpty, 'Choose clips to insert.');
  final frame = clips.map((c) => c.start).reduce(math.min);
  final length = clips.map((c) => c.end).reduce(math.max) - frame;
  requireEdit(
    frame >= 0 && frame <= t.frames && length > 0,
    'Choose an insertion point inside this cut.',
  );
  return _splice(
    t,
    [
      (start: 0, end: frame, shift: 0),
      (start: frame, end: t.frames, shift: length),
    ],
    'Insert shot',
    incoming: clips,
    insertAt: frame,
    inserted: length,
  );
}

Timeline rippleDelete(Timeline t, int start, int end) {
  requireEdit(
    start >= 0 && end <= t.frames && end > start && end - start < t.frames,
    'Choose a shorter range to remove.',
  );
  return _splice(t, [
    (start: 0, end: start, shift: 0),
    (start: end, end: t.frames, shift: start - end),
  ], 'Remove range');
}

/// Move the whole time interval, including its sound, to an original boundary.
Timeline reorder(Timeline t, String id, int before) {
  final c = t.clip(id);
  requireEdit(
    before >= 0 && before <= t.frames && (before < c.start || before > c.end),
    'Choose a new position outside this shot.',
  );
  final left = math.min(c.start, before), right = math.max(c.end, before);
  final middle = before < c.start ? c.start : c.end;
  return _splice(t, [
    (start: 0, end: left, shift: 0),
    (start: left, end: middle, shift: right - middle),
    (start: middle, end: right, shift: left - middle),
    (start: right, end: t.frames, shift: 0),
  ], 'Move shot');
}

Timeline replaceTake(
  Timeline t,
  String id,
  String assetId, {
  int? start,
  int? end,
  String sourceIn = '0/1',
}) {
  final target = t.clip(id);
  final from = start ?? target.start, to = end ?? target.end;
  requireEdit(
    from >= target.start && to <= target.end && from < to,
    'Choose one exact shot range.',
  );
  if (from > target.start) {
    final before = t.clips.map((c) => c.id).toSet();
    t = split(t, id, from);
    id = t.clips
        .singleWhere(
          (c) => !before.contains(c.id) && c.trackId == target.trackId,
        )
        .id;
  }
  if (to < target.end) t = split(t, id, to);
  final selected = t.clip(id);
  final asset = t.asset(assetId);
  return _commit(
    t,
    'Replace take',
    clips: [
      for (final c in t.clips)
        if (_linked(selected, c) && c.assetId == target.assetId)
          c.withChanges({
            'assetId': assetId,
            'sourceIn': sourceOffset(sourceIn, c.start - from, t.timebase),
            'evidenceRef': asset.data['evidenceRef'],
            'confidence': null,
          })
        else
          c,
    ],
  );
}

Timeline hold(Timeline t, String id, int start, int end) {
  final c = t.clip(id);
  requireEdit(
    t.track(c.trackId).kind == 'video' &&
        c.assetId != null &&
        start >= c.start &&
        end <= c.end &&
        end > start,
    'Choose a picture range to freeze.',
  );
  final ids = t.clips.map((c) => c.id).toSet();
  return _commit(
    t,
    'Hold picture',
    clips: [
      for (final row in t.clips)
        if (row != c)
          row
        else ...[
          if (start > c.start) _slice(t, c, c.start, start),
          _slice(t, c, start, end).withChanges({
            'id': start == c.start ? id : _unique(id, ids),
            'hold': true,
            'splitFrom': id,
          }),
          if (end < c.end)
            _slice(
              t,
              c,
              end,
              c.end,
            ).withChanges({'id': _unique(id, ids), 'splitFrom': id}),
        ],
    ],
  );
}

Timeline audioOnly(
  Timeline t,
  String id, {
  int? start,
  int? end,
  num? gainDb,
  int? fadeInSamples,
  int? fadeOutSamples,
}) {
  final c = t.clip(id);
  requireEdit(t.track(c.trackId).kind == 'audio', 'Choose a sound clip.');
  final adjusted = _slice(t, c, start ?? c.start, end ?? c.end);
  final audio = {
    ...?c.audio,
    'gainDb': ?gainDb,
    'fadeInSamples': ?fadeInSamples,
    'fadeOutSamples': ?fadeOutSamples,
  };
  return _commit(
    t,
    'Adjust sound',
    clips: [
      for (final row in t.clips)
        if (row == c) adjusted.withChanges({'audio': audio}) else row,
    ],
  );
}

Timeline jCut(Timeline t, String audioId, int frames) {
  requireEdit(frames > 0, 'Choose a positive lead.');
  return audioOnly(t, audioId, start: t.clip(audioId).start - frames);
}

Timeline lCut(Timeline t, String audioId, int frames) {
  requireEdit(frames > 0, 'Choose a positive tail.');
  return audioOnly(t, audioId, end: t.clip(audioId).end + frames);
}

/// An explicit marker pair wins over measured correlation. The caller must
/// not supply a guessed offset as a marker.
Timeline align(
  Timeline t,
  String id, {
  int? sourceMarker,
  int? targetMarker,
  double? offsetSec,
  double? confidence,
}) {
  final c = t.clip(id);
  final int delta;
  final int sampleDelta;
  if (sourceMarker != null && targetMarker != null) {
    requireEdit(
      sourceMarker >= c.start &&
          sourceMarker < c.end &&
          targetMarker >= 0 &&
          targetMarker < t.frames,
      'Choose markers within both recordings.',
    );
    delta = targetMarker - sourceMarker;
    sampleDelta = t.sampleAt(targetMarker) - t.sampleAt(sourceMarker);
  } else {
    requireEdit(
      offsetSec != null &&
          offsetSec.isFinite &&
          confidence != null &&
          confidence >= 0.85 &&
          confidence <= 1,
      'Which clap or marker should I line up?',
      'sync',
    );
    delta = (offsetSec! * t.timebase.rate).round();
    sampleDelta = (offsetSec * t.sampleRate).round();
  }
  TimelineClip shifted(TimelineClip row) {
    final moved = _slice(t, row, row.start, row.end, shift: delta);
    if (t.track(row.trackId).kind != 'audio') return moved;
    return moved.withChanges({
      'startSample': (row.startSample ?? t.sampleAt(row.start)) + sampleDelta,
      'endSample': (row.endSample ?? t.sampleAt(row.end)) + sampleDelta,
    });
  }

  return _commit(
    t,
    'Align recording',
    clips: [
      for (final row in t.clips)
        if (_linked(c, row)) shifted(row) else row,
    ],
    captions: [
      for (final cue in t.captions)
        if (c.syncGroup != null && cue.data['syncGroup'] == c.syncGroup)
          {...cue.data, 'start': cue.start + delta, 'end': cue.end + delta}
        else
          cue.data,
    ],
  );
}

Timeline overlay(Timeline t, TimelineClip clip) {
  requireEdit(
    t.track(clip.trackId).kind == 'video' && !t.track(clip.trackId).locked,
    'Choose an unlocked picture track.',
  );
  return _commit(t, 'Add overlay', clips: [...t.clips, clip]);
}

Timeline cutaway(Timeline t, TimelineClip clip) => overlay(
  t,
  clip.withChanges({
    'layout': {
      'fit': 'pad',
      'rect': [0, 0, 1, 1],
    },
  }),
);

Timeline pictureInPicture(
  Timeline t,
  String id, {
  List<num> rect = const [0.68, 0.06, 0.28, 0.28],
}) {
  final c = t.clip(id);
  return _commit(
    t,
    'Picture in picture',
    clips: [
      for (final row in t.clips)
        if (c == row)
          c.withChanges({
            'layout': {'fit': 'contain', 'rect': rect},
          })
        else
          row,
    ],
  );
}

Timeline splitScreen(Timeline t, String left, String right) {
  requireEdit(left != right, 'Choose two separate shots.');
  return pictureInPicture(
    pictureInPicture(t, left, rect: [0, 0, 0.5, 1]),
    right,
    rect: [0.5, 0, 0.5, 1],
  );
}

Timeline captionText(Timeline t, String id, String text) {
  requireEdit(
    t.captions.any((c) => c.id == id),
    'Which caption should I change?',
  );
  return _commit(
    t,
    'Correct caption',
    captions: [
      for (final c in t.captions)
        if (c.id == id)
          {...c.data, 'text': text, 'uncertain': false}
        else
          c.data,
    ],
  );
}

Timeline captionSize(Timeline t, num scale, {String? variant}) {
  requireEdit(
    t.captions.isNotEmpty &&
        t.captions.every((c) => !t.track(c.trackId).locked),
    'Choose an unlocked caption track.',
  );
  requireEdit(
    scale >= 0.5 && scale <= 2,
    'Choose a caption scale between half and double.',
  );
  TimelineJson styled(TimelineJson data) => {
    ...data,
    'captionStyle': {...?data['captionStyle'] as Map?, 'scale': scale},
  };
  if (variant == null) {
    return t.withChanges({...styled(t.data), 'reason': 'Resize captions'});
  }
  requireEdit(
    t.variants.containsKey(variant),
    'Choose a destination for these captions.',
  );
  return t.withChanges({
    'variants': {...t.variants, variant: styled(t.variants[variant])},
    'reason': 'Resize captions',
  });
}

class TimelineDiff {
  const TimelineDiff(this.clips, this.captions, this.ranges);
  final List<String> clips, captions;
  final List<FrameRange> ranges;
  TimelineJson toJson() => {
    'clips': clips,
    'captions': captions,
    'ranges': [
      for (final r in ranges) [r.start, r.end],
    ],
  };
}

TimelineDiff diff(Timeline a, Timeline b) {
  requireEdit(
    a.projectId == b.projectId && a.itemId == b.itemId,
    'Compare versions of the same item.',
  );
  final ranges = <FrameRange>[];
  final changed = <String>[], cues = <String>[];
  final ids = {for (final c in a.clips) c.id: c};
  final next = {for (final c in b.clips) c.id: c};
  for (final id in {...ids.keys, ...next.keys}) {
    if (timelineDigest(ids[id]?.data) != timelineDigest(next[id]?.data)) {
      changed.add(id);
    }
  }
  // Compare source mappings on each interval, ignoring purely structural
  // splits. This avoids invalidating an entire clip for a four-second retake.
  final points = {
    for (final c in [...a.clips, ...b.clips]) ...[c.start, c.end],
  }.toList()..sort();
  String visible(Timeline t, int frame) => timelineDigest({
    for (final c in t.clips.where((c) => c.start <= frame && frame < c.end))
      c.trackId: {
        'asset': c.assetId == null ? null : t.asset(c.assetId!).sha256,
        'source': c.hold
            ? c.sourceIn
            : sourceOffset(c.sourceIn, frame - c.start, t.timebase),
        'hold': c.hold,
        'audio': c.audio,
        'layout': c.layout,
        'generator': c.generator,
        'track': t.track(c.trackId).data,
        'offset': (c.startSample ?? t.sampleAt(c.start)) - t.sampleAt(c.start),
        'tail': (c.endSample ?? t.sampleAt(c.end)) - t.sampleAt(c.end),
        'transition': c.transitionIn,
      },
  });
  for (var i = 1; i < points.length; i++) {
    final start = points[i - 1], end = points[i];
    if (visible(a, start) != visible(b, start)) {
      ranges.add((start: start, end: end));
    }
  }
  final previous = {for (final c in a.captions) c.id: c};
  final current = {for (final c in b.captions) c.id: c};
  final restyled =
      timelineDigest(a.data['captionStyle']) !=
      timelineDigest(b.data['captionStyle']);
  // Splitting a take can reassign a sync group without changing its captions.
  String? shown(CaptionCueEdit? cue) => cue == null
      ? null
      : timelineDigest({...cue.data}..remove('syncGroup'));
  for (final id in {...previous.keys, ...current.keys}) {
    if (!restyled && shown(previous[id]) == shown(current[id])) {
      continue;
    }
    cues.add(id);
    for (final c in [previous[id], current[id]].nonNulls) {
      ranges.add((start: c.start, end: c.end));
    }
  }
  if (a.rate != b.rate ||
      timelineDigest(a.canvas) != timelineDigest(b.canvas)) {
    ranges.add((start: 0, end: math.max(a.frames, b.frames)));
  }
  ranges.sort((a, b) => a.start.compareTo(b.start));
  final merged = <FrameRange>[];
  for (final r in ranges) {
    if (merged.isEmpty || merged.last.end < r.start) {
      merged.add(r);
    } else {
      final p = merged.removeLast();
      merged.add((start: p.start, end: math.max(p.end, r.end)));
    }
  }
  return TimelineDiff(changed, cues, merged);
}
