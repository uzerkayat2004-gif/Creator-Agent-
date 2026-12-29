import 'dart:io';

import 'package:creator_agent/data/evidence.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/production/automatic_covers.dart';
import 'package:flutter_test/flutter_test.dart';

import 'private_work_support.dart';

void main() {
  EvidenceRecord source(String id, String text, {bool checked = true}) =>
      EvidenceRecord(
        workspaceId: 'workspace',
        id: id,
        title: 'Source label',
        excerpt: text,
        status: 'checked',
        reviewedByOwner: checked,
      );

  test('use complete checked copy, not internal labels or speculative claims', () {
    for (final (subject, detail) in [
      ('Night portraits', 'A streetlamp lights the face'),
      ('Sourdough', 'The starter doubled overnight'),
      ('Battery test', 'The light lasted 6 hours'),
    ]) {
      final options = automaticCovers(
        title: subject,
        shots: [
          for (final line in [
            'ALTERNATE—hook!',
            'Scene 3: Insert title',
            'Draft only',
            'Confidential',
            'The light lasted 60 hours',
            'The light is safe',
            'The biggest in the world',
            '$subject  $subject',
            '${subject.toUpperCase()}!',
            detail,
          ])
            {
              'caption': line,
              'sourceIds': ['a'],
            },
        ],
        evidence: [
          source(
            'a',
            '$subject. Alternate hook. Scene 3: Insert title. Draft only. Confidential. The light is safe only indoors. $detail.',
          ),
          source('b', 'The light lasted 60 hours.'),
          source('a', 'The biggest in the world.', checked: false),
        ],
        blocked: (s) => s == 'Confidential',
        seconds: 30,
      )!;
      expect(options.first['title'], subject);
      expect(options.first['subtitle'], isEmpty);
      expect(options.alternate['title'], detail);
      expect(options.alternate['subtitle'], subject);
      expect(options.first['layout'], isNot(options.alternate['layout']));
    }
  });

  test(
    'legacy title only: use cut length, not an unchecked caption or statistic',
    () {
      ({Data first, Data alternate})? plan(String title) => automaticCovers(
        title: title,
        shots: [
          {'caption': 'Invented claim'},
        ],
        evidence: [],
        blocked: (_) => false,
        seconds: 28,
      );
      expect(
        plan('Kitchen lighting')!.alternate['title'],
        'Kitchen lighting in 28 seconds',
      );
      for (final bad in [
        '100% guaranteed',
        'Insert headline',
        'Alternate hook',
        'Alt hook',
        'Editor notes: second cut',
        'Make it two seconds shorter',
        'Thumbnail text: summer',
        'HTTPS://example.org',
        'Birds — BIRDS!',
        'Title: Dawn',
        'A truncated word…',
      ]) {
        expect(plan(bad), isNull, reason: bad);
      }
    },
  );

  test(
    'do not drop a qualifier, fuse sentences or trust a rejected source',
    () {
      final record = source(
        'a',
        'Home insulation. It sometimes saves power. Bills vary. Heat loss depends on the weather.',
      );
      ({Data first, Data alternate})? plan(EvidenceRecord evidence) =>
          automaticCovers(
            title: 'Home insulation',
            shots: [
              {'caption': 'Saves power'},
              {'caption': 'Vary heat loss'},
              {
                'caption': 'Heat loss',
                'sourceIds': ['unrelated'],
              },
            ],
            evidence: [evidence],
            blocked: (_) => false,
            seconds: 15,
          );
      expect(plan(record)!.alternate['title'], 'Home insulation in 15 seconds');
      expect(plan(source('a', record.excerpt!, checked: false)), isNull);
      expect(
        plan(
          EvidenceRecord.fromJson({
            ...record.toJson(),
            'conflicts': ['Contradictory measurements'],
          }, workspaceId: 'workspace'),
        ),
        isNull,
      );
    },
  );

  test('respect job canvas, including legacy jobs with no canvas', () {
    expect(coverFormat(null), 'short');
    expect(coverFormat({'width': 1080, 'height': 1920}), 'short');
    expect(coverFormat({'width': 1920, 'height': 1080}), 'landscape');
    expect(coverFormat({'width': 1080, 'height': 1080}), 'square');
    expect(coverFormat({'width': 1080, 'height': 1350}), 'feed');
  });

  test(
    'review options use the rendered copy even on a duration revision',
    () async {
      final root = Directory.systemTemp.createTempSync('covers-');
      final p = WorkProfile(root);
      addTearDown(() {
        p.close();
        root.deleteSync(recursive: true);
      });
      final project = p.ws.create('Arches', 'History', 0);
      await p.say(bridgeRequest, project: project);
      await p.settle();
      for (final (request, duration) in [
        ('I checked the sources', 30),
        ('Make it two seconds shorter', 28),
      ]) {
        p.toolkit.length = duration;
        await p.say(request, project: project);
        await p.settle();
        expect(p.job['status'], 'awaiting_review', reason: p.job['reason']);
        final covers = p.ws
            .itemCovers(project, p.job['itemId'])
            .where((row) => row['revisionId'] == p.job['revisionId']);
        expect(covers.map((row) => row['title']), [
          'Roman bridges',
          'Wedge-shaped stone',
        ]);
        expect(covers.map((row) => row['hook']), ['', 'Roman bridges']);
        expect(covers.map((row) => row['selected']), [true, false]);
      }
    },
  );
}
