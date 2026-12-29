import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';

import 'private_work_support.dart';

void main() {
  late Directory root;
  late WorkProfile profile;

  setUp(() {
    root = Directory.systemTemp.createTempSync('auto-plan-');
    profile = WorkProfile(root);
  });
  tearDown(() {
    profile.close();
    root.deleteSync(recursive: true);
  });

  void setPlan(List<num> durations) {
    profile.model.answers = [
      jsonEncode({
        'scenes': [
          for (final duration in durations)
            {
              'visual': 'A stone arch over a river',
              'narration': duration < 1
                  ? 'Stone'
                  : List.filled(
                      (duration / 6).round(),
                      'Roman bridges were usually built from stone and concrete.',
                    ).join(' '),
              'caption': 'Round arches',
              'seconds': duration,
              'sources': [1],
            },
        ],
      }),
    ];
  }

  test('Main Chat plans a full landscape documentary and retains every boundary after restart', () async {
    final durations = [0.5, 59.5, ...List.filled(14, 60)];
    setPlan(durations);
    await profile.say('Make a 15-minute YouTube video about Roman bridges.');
    await profile.settle();
    expect(profile.job['kind'], 'video');
    expect(profile.job['format'], 'long_video');
    expect(profile.job['gate'], 'sources', reason: profile.job['reason']);
    expect(profile.model.prompts.single, contains('1920×1080'));
    expect(profile.model.prompts.single, contains('900 seconds'));
    expect(profile.toolkit.rendered, isFalse);
    profile.restart();
    final job = profile.job;
    expect(job['canvas'], {'width': 1920, 'height': 1080});
    final item = profile.ws.contentItem(job['itemId'])!;
    expect(item.targetDurationSec, 900);
    expect(item.shots.map((s) => s['durationSec']), durations);
    expect((job['direction']['beats'] as List).length, durations.length);
    expect(job['timelineCues'].last['end'], 27000);
    expect(
      item.shots.map((s) => s['narration']).join(' ').length,
      greaterThan(5000),
    );
    profile.toolkit
      ..length = 900
      ..measuredCanvas = (1920, 1080);
    await profile.say('I checked the sources');
    await profile.settle();
    expect(profile.job['id'], job['id']);
    expect(
      profile.job['status'],
      'awaiting_review',
      reason: profile.job['reason'],
    );
    expect(profile.toolkit.count('tts_generate'), 2);
    expect(profile.toolkit.count('fit_narration'), 1);
    expect(profile.toolkit.rendered, isTrue);
  });

  for (final timed in [false, true]) {
    test(
      'explicit fractional pause survives approval (all scenes timed: $timed)',
      () async {
        final plan = scriptedPlan();
        if (timed) {
          for (final row in plan['scenes']) {
            row['seconds'] = 10;
          }
        }
        (plan['scenes'] as List).insert(1, {
          'visual': 'Hold on the bridge',
          'seconds': 1.5,
          'intentionalPause': true,
          'narration': '',
        });
        profile.model.answers = [jsonEncode(plan)];
        await profile.say(bridgeRequest);
        await profile.settle();
        await profile.say('I checked the sources');
        await profile.settle();
        expect(
          profile.job['status'],
          'awaiting_review',
          reason: profile.job['reason'],
        );
        final shots = profile.ws.contentItem(profile.job['itemId'])!.shots;
        expect(shots[1]['durationSec'], 1.5);
        expect(shots[1]['intentionalPause'], true);
        expect(shots[2]['intentionalPause'], isNull);
        final rendered = profile.toolkit.renderArgs!['shots'] as List;
        expect(rendered[1]['intentionalPause'], true);
        expect(rendered[1]['durationSec'], 1.5);
      },
    );
  }

  test(
    'Main Chat passes the long plan to the renderer after source approval',
    () async {
      final durations = [0.5, 29.5, ...List.filled(8, 30)];
      setPlan(durations);
      await profile.say(
        'Make a 4 minute and 30 second YouTube video about Roman bridges.',
      );
      await profile.settle();
      expect(profile.job['gate'], 'sources', reason: profile.job['reason']);
      expect(profile.job['direction']['format'], 'long_video');
      profile.restart();
      profile.toolkit
        ..length = 270
        ..measuredCanvas = (1920, 1080);
      await profile.say('I checked the sources');
      await profile.settle();
      final args = profile.toolkit.renderArgs;
      expect(args, isNotNull, reason: profile.job['reason']);
      expect(args!['width'], 1920);
      expect(args['height'], 1080);
      expect(args['fps'], 30);
      expect((args['shots'] as List).map((s) => s['durationSec']), durations);
      expect(
        profile.job['status'],
        'awaiting_review',
        reason: profile.job['reason'],
      );
    },
  );

  test(
    'a portrait render of a requested square video cannot pass review',
    () async {
      await profile.say('Make a 30-second square video about Roman bridges.');
      await profile.settle();
      await profile.say('I checked the sources');
      await profile.settle();
      expect(profile.toolkit.renderArgs?['height'], 1080);
      expect(profile.job['reason'], contains('square'));
      expect(profile.job['revisionId'], isNull);
    },
  );

  test(
    'a long video project keeps its format when no runtime is specified',
    () async {
      final project = profile.ws.create('History', 'Format: Long video', 7);
      setPlan(List.filled(10, 60));
      await profile.say(
        'Make a video about Roman bridges. Do not render.',
        project: project,
      );
      await profile.settle();
      expect(profile.job['format'], 'long_video');
      expect(profile.job['direction']['format'], 'long_video');
      expect(profile.job['canvas'], {'width': 1920, 'height': 1080});
      expect(
        profile.ws.contentItem(profile.job['itemId'])!.targetDurationSec,
        600,
      );
      expect(profile.model.prompts.single, contains('600 seconds'));
      expect(
        profile.job['status'],
        'awaiting_review',
        reason: profile.job['reason'],
      );
      expect(profile.toolkit.rendered, isFalse);
    },
  );

  test(
    'an oversized request asks for separate cuts instead of shortening it',
    () async {
      await profile.say(
        'Make a 1 hour and 15 minute video about Roman bridges.',
      );
      await profile.settle();
      expect(
        profile.ws.contentItem(profile.job['itemId'])!.targetDurationSec,
        4500,
      );
      expect(profile.job['reason'], contains('separate cuts'));
      expect(profile.model.prompts, isEmpty);
      expect(profile.toolkit.rendered, isFalse);
    },
  );

  for (final (format, width, height) in [
    ('square', 1080, 1080),
    ('4:5', 1080, 1350),
    ('landscape', 1920, 1080),
    ('portrait', 1080, 1920),
  ]) {
    test(
      'a single-shot $format video honors the request over the project',
      () async {
        final project = profile.ws.create('History', 'Format: Long video', 7);
        final plan = scriptedPlan();
        final scenes = (plan['scenes'] as List).cast<Data>();
        profile.model.answers = [
          jsonEncode({
            'scenes': [
              {
                ...scenes.first,
                'narration': scenes.map((s) => s['narration']).join(' '),
                'sources': [1, 2],
              },
            ],
          }),
        ];
        await profile.say(
          'Make a 30-second $format video about Roman bridges. Do not render.',
          project: project,
        );
        await profile.settle();
        expect(
          profile.job['status'],
          'awaiting_review',
          reason: profile.job['reason'],
        );
        expect(profile.job['canvas'], {'width': width, 'height': height});
        expect(
          profile.ws
              .contentItem(profile.job['itemId'])!
              .shots
              .single['durationSec'],
          30,
        );
      },
    );
  }

  test(
    'malformed or over-budget plans retry without saving a truncated cut',
    () async {
      final scenes = scriptedPlan()['scenes'] as List;
      profile.model.answers = [
        jsonEncode({
          'scenes': [...scenes, null],
        }),
        jsonEncode({'scenes': List.filled(201, scenes.first)}),
      ];
      await profile.say(bridgeRequest);
      await profile.settle();
      expect(profile.job['status'], 'failed');
      expect(profile.job['reason'], contains('200'));
      expect(profile.ws.contentItem(profile.job['itemId'])!.shots, isEmpty);
      expect(profile.toolkit.rendered, isFalse);
    },
  );
}
