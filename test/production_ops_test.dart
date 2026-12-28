import 'package:creator_agent/engine/production/timeline.dart';
import 'package:creator_agent/engine/production/timeline_ops.dart';
import 'package:creator_agent/engine/production/revision_request.dart';
import 'package:flutter_test/flutter_test.dart';

Timeline reaction() => Timeline.fromJson({
  'schema': 'creator-timeline',
  'schemaVersion': 1,
  'projectId': 'demo',
  'itemId': 'reaction',
  'version': 1,
  'rate': '30/1',
  'sampleRate': 48000,
  'canvas': {'width': 1920, 'height': 1080},
  'assets': [
    for (final id in ['take-1', 'take-2', 'take-b', 'mic', 'source'])
      {
        'id': id,
        'path': '$id.mp4',
        'sha256': timelineDigest(id),
        'kind': id == 'mic' ? 'audio' : 'video',
        'durationSec': 30,
        'rightsStatus': 'creatorOwned',
        'shotRole': id.startsWith('take') ? 'reaction' : id,
      },
  ],
  'tracks': [
    for (final (i, role) in [
      'screen',
      'camera',
      'dialogue',
      'voice',
      'broll',
      'captions',
    ].indexed)
      {
        'id': role,
        'order': i,
        'role': role,
        'kind': i == 5
            ? 'captions'
            : i == 2 || i == 3
            ? 'audio'
            : 'video',
      },
  ],
  'clips': [
    {
      'id': 'screen',
      'trackId': 'screen',
      'start': 0,
      'end': 600,
      'assetId': 'source',
    },
    for (final role in ['camera', 'dialogue'])
      {
        'id': role,
        'trackId': role,
        'assetId': 'take-1',
        'start': 30,
        'end': 570,
        'sourceIn': '1/1',
        'syncGroup': 'camera',
      },
    {
      'id': 'mic',
      'trackId': 'voice',
      'start': 40,
      'end': 560,
      'assetId': 'mic',
    },
  ],
  'chapters': [
    {'id': 'a', 'title': 'First', 'start': 0, 'end': 300},
    {'id': 'b', 'title': 'Second', 'start': 300, 'end': 600},
  ],
  'markers': [
    {'id': 'marker', 'frame': 450, 'label': 'clap'},
  ],
  'intents': [
    {'kind': 'pause', 'start': 30, 'end': 60, 'why': 'Reaction'},
  ],
  'captions': [
    {
      'id': 'one',
      'trackId': 'captions',
      'start': 90,
      'end': 150,
      'text': 'It works',
      'syncGroup': 'camera',
    },
  ],
  'variants': {
    'square': {
      'canvas': {'width': 1080, 'height': 1080},
      'layouts': {
        'camera': {'fit': 'contain'},
      },
    },
  },
});

void main() {
  final t = reaction();
  final refused = throwsA(isA<TimelineRefusal>());
  test('trim, split, hold preserve rational offsets, stable IDs and linked samples', () {
    final cut = trim(t, 'camera', 120, 400);
    expect(cut.clip('camera').sourceIn, '4/1');
    expect(cut.clip('dialogue').startSample, 192000);
    expect(cut.captions.single.start, 120);
    final halves = split(t, 'camera', 240);
    expect(halves.clip('camera').end, 240);
    expect(halves.clip('camera-2').sourceIn, '8/1');
    expect(
      halves.clip('camera-2').syncGroup,
      halves.clip('dialogue-2').syncGroup,
    );
    expect(halves.variants['square']['layouts']['camera-2'], {
      'fit': 'contain',
    });
    final frozen = hold(t, 'camera', 100, 111);
    expect(frozen.clips.singleWhere((c) => c.hold).sourceIn, '10/3');
    expect(frozen.clip('dialogue').data, t.clip('dialogue').data);
    expect(
      sourceOffset(
        '1/1000',
        30000,
        t.withChanges({'rate': '30000/1001'}).timebase,
      ),
      '1001001/1000',
    );
  });
  final extra = TimelineClip.fromJson({
    'id': 'insert',
    'trackId': 'broll',
    'assetId': 'source',
    'start': 210,
    'end': 225,
  });
  test('insert and ripple shift whole groups, chapters and markers with subsecond insert', () {
    final longer = insert(t, [extra]);
    expect(longer.frames, 615);
    expect(longer.markers.single['frame'], 465);
    expect(longer.chapters.first.end, 315);
    expect(longer.clip('camera-2').start, 225);
    expect(longer.clip('dialogue-2').startSample, 360000);
    final back = rippleDelete(longer, 210, 225);
    expect(back.frames, 600);
    expect(back.chapters.last.start, 300);
    expect(back.markers, t.markers);
    expect(diff(t, back).ranges, isEmpty);
    expect(rippleDelete(t, 60, 90).captions.single.start, 60);
  });
  test('reorder moves speech, cues, pause and shot together', () {
    final moved = reorder(t, 'camera', 0);
    expect(moved.clip('camera').start, 0);
    expect(moved.clip('dialogue').startSample, 0);
    expect(moved.captions.single.start, 60);
    expect(moved.intents.single['start'], 0);
    expect(moved.frames, 600);
  });
  test('audio-only levels, J and L edits and marker alignment', () {
    expect(jCut(t, 'dialogue', 10).clip('dialogue').sourceIn, '2/3');
    expect(lCut(t, 'dialogue', 12).clip('dialogue').end, 582);
    expect(
      audioOnly(t, 'dialogue', gainDb: -3).clip('dialogue').audio!['gainDb'],
      -3,
    );
    final aligned = align(t, 'mic', sourceMarker: 70, targetMarker: 60);
    expect(aligned.clip('mic').startSample, 48000);
    expect(aligned.clip('mic').endSample, 880000);
    expect(
      align(t, 'mic', offsetSec: -1 / 3, confidence: 0.95).clip('mic').start,
      30,
    );
    final fine = align(t, 'mic', offsetSec: 0.003125, confidence: 0.96);
    expect(fine.clip('mic').start, 40);
    expect(fine.clip('mic').startSample, 64150);
    expect(fine.clip('mic').endSample, 896150);
    expect(() => align(t, 'mic', offsetSec: 1, confidence: 0.5), refused);
  });
  test('cutaway, overlay, split-screen and inset use compositing tracks', () {
    expect(cutaway(t, extra).clip('insert').layout!['rect'], [0, 0, 1, 1]);
    expect(overlay(t, extra).clips, hasLength(5));
    expect(
      pictureInPicture(t, 'camera').clip('camera').layout!['fit'],
      'contain',
    );
    expect(splitScreen(t, 'camera', 'screen').clip('screen').layout!['rect'], [
      0.5,
      0,
      0.5,
      1,
    ]);
    expect(() => overlay(t, extra.withChanges({'trackId': 'camera'})), refused);
  });
  test('locks protect indirectly affected members too', () {
    final locked = t.withChanges({
      'tracks': [
        for (final tr in t.tracks) {...tr.data, 'locked': tr.id == 'dialogue'},
      ],
    });
    expect(locked.payloadKey(), t.payloadKey());
    final inset = pictureInPicture(t, 'camera');
    expect(inset.payloadKey(), isNot(t.payloadKey()));
    expect(inset.payloadKey('square'), t.payloadKey('square'));
    expect(() => replaceTake(locked, 'camera', 'take-b'), refused);
    expect(() => split(locked, 'camera', 80), refused);
    expect(() => rippleDelete(locked, 30, 90), refused);
    expect(() => insert(locked, [extra]), refused);
    expect(() => jCut(locked, 'dialogue', 1), refused);
    expect(
      () => align(locked, 'camera', sourceMarker: 50, targetMarker: 51),
      refused,
    );
    expect(() => trim(locked, 'camera', 60, 400), refused);
  });
  for (final text in [
    'Replace 00:08–00:12 with take B, leave the rest alone',
    'Swap in take B from 8 seconds to 12 seconds',
    'Use take B between 00:08 and 00:12',
    'Change 0:08-0:12 to take B',
  ]) {
    test(text, () {
      final result = RevisionRequest.parse(t, text);
      expect(result.question, isNull);
      final updated = result.timeline!;
      expect(diff(t, updated).ranges, [(start: 240, end: 360)]);
      expect(updated.clips.where((c) => c.assetId == 'take-b'), hasLength(2));
      expect(updated.clip('mic').data, t.clip('mic').data);
      expect(updated.clip('screen').data, t.clip('screen').data);
      expect(updated.captions.single.data, t.captions.single.data);
    });
  }
  for (final text in [
    'Use take two, keep the pause before my reaction, make the captions smaller and leave LinkedIn alone',
    'Switch to the second take, preserve the silence, shrink subtitles, skip LinkedIn',
    'Pick take #2, retain my pause, smaller captions, do not change LinkedIn',
  ]) {
    test(text, () {
      final result = RevisionRequest.parse(t, text);
      expect(result.question, isNull);
      expect(result.excluded, {'linkedin'});
      expect(result.timeline!.clip('camera').end, 60);
      expect(result.timeline!.clip('camera-2').assetId, 'take-2');
      expect(result.timeline!.data['captionStyle']['scale'], 0.85);
    });
  }
  test('ambiguous requests ask one question with no edit', () {
    for (final text in [
      'Use take Z',
      'Use take B or take two',
      'Replace 00:03 with take B',
      'Do not replace with take B',
      'Use take B from 00:20 to 00:22',
    ]) {
      final result = RevisionRequest.parse(t, text);
      expect(result.timeline, isNull);
      expect('?'.allMatches(result.question!), hasLength(1));
    }
  });
  test('structured fallback validates atomic operations against version, scope and locks', () {
    Timeline revise(TimelineJson op, {int version = 1}) =>
        RevisionRequest.structured(t, {
          'version': version,
          'ops': [op],
        });
    final edit = {'op': 'caption', 'id': 'one', 'text': 'It works!'};
    expect(revise(edit).captions.single.text, 'It works!');
    expect(() => revise(edit, version: 2), refused);
    expect(() => revise({...edit, 'projectId': 'other'}), refused);
    expect(
      () => revise({
        'op': 'insert',
        'assetId': 'unknown',
        'trackId': 'screen',
        'start': 5,
        'end': 6,
        'id': 'foreign',
      }),
      refused,
    );
    expect(() => revise({'op': 'delete', 'start': 3, 'end': 999}), refused);
    expect(() => revise({'op': 'publish'}), refused);
    expect(t.captions.single.text, 'It works');
  });
  test('900 second landscape storyboard changes a single middle chapter', () {
    final long = t.withChanges({
      'markers': [],
      'intents': [],
      'captions': [],
      'variants': {},
      'clips': [
        for (var i = 0; i < 15; i++)
          {
            'id': 'shot-$i',
            'trackId': 'screen',
            'start': i * 1800,
            'end': (i + 1) * 1800,
            'generator': {
              'type': 'title',
              'props': {'text': 'Chapter $i'},
            },
          },
      ],
      'chapters': [
        for (var i = 0; i < 15; i++)
          {
            'id': 'section-$i',
            'title': 'Chapter $i',
            'start': i * 1800,
            'end': (i + 1) * 1800,
          },
      ],
    });
    final revised = overlay(
      long,
      extra.withChanges({'start': 13000, 'end': 13015}),
    );
    expect(revised.frames, 27000);
    expect(diff(long, revised).ranges, [(start: 13000, end: 13015)]);
    expect(revised.data['assets'], long.data['assets']);
    expect(revised.data['chapters'], long.data['chapters']);
  });
}
