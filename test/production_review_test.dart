import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/production/private_handoff.dart';
import 'package:creator_agent/engine/production/timeline.dart'
    show TimelineRefusal;
import 'package:creator_agent/engine/production/timeline_store.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/ui/appearance.dart';
import 'package:creator_agent/ui/production/review.dart';
import 'package:creator_agent/ui/production/review_page.dart';
import 'package:creator_agent/ui/production/review_player.dart';
import 'package:creator_agent/ui/production/review_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'private_work_support.dart';
import 'production_ops_test.dart' show reaction;

const scope = (projectId: 'history', itemId: 'arches', jobId: 'cut');
const timeline = {
  'rate': '30000/1001',
  'tracks': [
    {'id': 'a', 'kind': 'audio', 'role': 'dialogue'},
    {'id': 'v', 'kind': 'video', 'role': 'camera'},
  ],
  'clips': [
    {'trackId': 'a', 'start': 0, 'end': 840},
    {'trackId': 'v', 'start': 240, 'end': 840},
    {'trackId': 'v', 'start': 0, 'end': 240},
  ],
  'chapters': [
    {'title': 'The crossing', 'start': 0, 'end': 450},
    {'title': 'The keystone', 'start': 450, 'end': 840},
  ],
  'captions': [
    {'start': 0, 'end': 240, 'text': 'How does a stone arch stay up?'},
    {'start': 240, 'end': 450, 'text': 'Follow the curve.'},
  ],
};

class TestReview implements ReviewStore {
  TestReview(this.phase, {this.pictures = const []});
  ReviewPhase phase;
  final List<ReviewImage> pictures;
  final commands = <ReviewCommand>[];
  String question = '';
  bool paused = false;
  bool get preview =>
      phase == ReviewPhase.preview || phase == ReviewPhase.ready;

  @override
  ReviewStatus status() => ReviewStatus(
    scope: scope,
    title: 'How Roman bridges stand',
    phase: phase,
    paused: paused,
    controls: preview
        ? {}
        : {
            if (paused)
              ReviewAction.resume
            else if (phase == ReviewPhase.failed)
              ReviewAction.retry
            else if (phase != ReviewPhase.footage &&
                phase != ReviewPhase.blocked)
              ReviewAction.pause,
            ReviewAction.cancel,
          },
    detail: switch (phase) {
      ReviewPhase.planned =>
        'A 30-second story about the arch, from river to keystone.',
      ReviewPhase.analyzing =>
        'Checking the sound and framing of your recordings.',
      ReviewPhase.footage => 'Film the arch straight on. Hold steady for six seconds with the whole curve in view.',
      ReviewPhase.editing =>
        'Trimming the opening and lining up the narration.',
      ReviewPhase.rendering =>
        'Building the second chapter. Your earlier cut is still available.',
      ReviewPhase.checking => 'Checking the sound, captions and final frame.',
      ReviewPhase.blocked => 'The source for the date is missing.',
      ReviewPhase.failed => 'There wasn’t enough space for this cut. Free some space and try again.',
      _ => '',
    },
    decision: switch (phase) {
      ReviewPhase.footage => 'Can you add a wide shot of the arch in chat?',
      ReviewPhase.preview => 'Keep this opening or start on the keystone?',
      ReviewPhase.blocked => 'Which source should I use for the date?',
      _ => '',
    },
    progress: switch (phase) {
      ReviewPhase.analyzing => .18,
      ReviewPhase.editing => .46,
      ReviewPhase.rendering => .63,
      ReviewPhase.checking => .94,
      _ => null,
    },
    steps: [
      (title: 'Choose the opening shot', done: phase != ReviewPhase.planned),
      (
        title: 'Cut the two chapters',
        done: phase.index >= ReviewPhase.preview.index,
      ),
      (title: 'Check the finished video', done: false),
    ],
  );

  ReviewVersion film(int n) => ReviewVersion(
    id: 'film$n',
    number: n,
    video: 'cut $n.mp4',
    durationMs: n == 2 ? 28028 : 30000,
    poster: pictures.firstOrNull?.path,
    timeline: ReviewTimeline.fromJson(timeline),
    covers: pictures,
    cover: 0,
    changed: 'Trimmed two seconds from the opening and kept the pause before the close-up.',
  );

  @override
  Future<List<ReviewVariant>> load() async => !preview
      ? []
      : [
          ReviewVariant(
            id: 'film',
            destination: 'YouTube',
            accountLabel: 'Stone Stories',
            accountRef: 'channel-1',
            current: film(2),
            before: film(1),
            actions: ReviewAction.values.skip(4).toSet()
              ..remove(ReviewAction.finish)
              ..remove(ReviewAction.preview),
          ),
          const ReviewVariant(
            id: 'post',
            destination: 'LinkedIn',
            accountRef: 'channel-2',
            approved: true,
            current: ReviewVersion(
              id: 'post1',
              number: 1,
              title: 'A bridge is a team effort',
              copy: 'I spent the morning tracing a single curve. Every stone depends on the pressure of its neighbours.',
            ),
            actions: {
              ReviewAction.revise,
              ReviewAction.feedback,
              ReviewAction.export,
            },
          ),
          if (pictures.isNotEmpty)
            ReviewVariant(
              id: 'slides',
              destination: 'Instagram',
              current: ReviewVersion(id: 'deck', number: 1, slides: pictures),
              actions: {ReviewAction.revise, ReviewAction.export},
            ),
        ];

  @override
  Future<ReviewResult> apply(ReviewCommand command) async {
    commands.add(command);
    if (command.action == ReviewAction.pause) paused = true;
    if (command.action == ReviewAction.resume) paused = false;
    return ReviewResult(question: question);
  }
}

class _CaptionReview extends TestReview {
  _CaptionReview(this.video) : super(ReviewPhase.ready);
  final String video;

  @override
  ReviewVersion film(int n) => ReviewVersion(
    id: 'cut$n',
    number: n,
    video: video,
    durationMs: 4000,
    timeline: ReviewTimeline.fromJson({
      'rate': '30/1',
      'captions': [
        {'start': 90, 'end': 120, 'text': 'Blue frame'},
      ],
    }),
  );
}

void retainPackage(String path, String name) {
  if (Platform.environment['REVIEW_CAPTURES'] != '1') return;
  final out = Directory('build/review-captures')..createSync();
  File(path).copySync('${out.path}/$name.zip');
}

void size(WidgetTester t, Size size) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
}

Future<void> show(WidgetTester t, TestReview store) async {
  await t.pumpWidget(
    MaterialApp(
      theme: creatorTheme(),
      home: ReviewPage(store: store),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> press(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

void main() {
  test('desktop startup root reopens saved media in review', () async {
    final local = Directory.systemTemp.createTempSync('review startup ');
    addTearDown(() => local.deleteSync(recursive: true));
    final base = local.resolveSymbolicLinksSync();
    final root = desktopStorageRoot(base);
    expect(root, '$base${Platform.pathSeparator}CreatorAgent');
    expect(desktopStorageRoot('$base/'), root);
    final profile = WorkProfile(Directory(root)..createSync());
    addTearDown(profile.close);
    final item = profile.ws.startBrief(profile.ws.homeWork, 'Saved cut');
    final job =
        profile.ws.createGoal(
          projectId: item.workspaceId,
          title: item.title,
          steps: [],
        )..addAll({
          'work': true,
          'itemId': item.id,
          'status': 'awaiting_review',
          'phase': 'ready_for_review',
        });
    final key = reviewScope(job)!;
    final output = profile.toolkit.workspaceOutputDir(item.workspaceId);
    TimelineStore(output).save(
      reaction().withChanges({
        'projectId': item.workspaceId,
        'itemId': item.id,
      }),
    );
    profile.restart();
    final review = WorkspaceReviewStore(profile.app, key);
    final cut = (await review.load()).first.current;
    expect(cut.timeline!.chapters, hasLength(2));
    expect(
      () => projectFile(review.root, '../outside.mp4'),
      throwsA(isA<TimelineRefusal>()),
    );
  });

  test('frame navigation uses rational time and excludes dialogue clips', () {
    final model = ReviewTimeline.fromJson(timeline);
    expect(model.shots.map((s) => s.startMs), [0, 8008]);
    expect(model.chapters.last.startMs, 15015);
    expect(model.captions.first.endMs, model.captions.last.startMs);
    expect(reviewTime(3661000), '1:01:01');
  });

  testWidgets('status and controls are local and show one decision', (t) async {
    size(t, const Size(360, 720));
    final store = TestReview(ReviewPhase.rendering);
    await show(t, store);
    expect(find.text('63%'), findsOneWidget);
    await press(t, find.text('Pause'));
    expect(find.text('Paused'), findsOneWidget);
    await press(t, find.text('Resume'));
    await press(t, find.text('Cancel'));
    expect(store.commands.map((c) => c.action), [
      ReviewAction.pause,
      ReviewAction.resume,
      ReviewAction.cancel,
    ]);
    expect(
      store.commands.every((c) => c.scope == scope && c.variant == null),
      isTrue,
    );
  });

  test('the last chapter and a half-second insert remain reachable after 15 minutes', () {
    final review = ReviewTimeline.fromJson({
      'rate': '30/1',
      'tracks': [
        {'id': 'v', 'kind': 'video', 'role': 'screen'},
      ],
      'chapters': [
        for (var i = 0; i < 15; i++)
          {'start': i * 1800, 'end': (i + 1) * 1800, 'title': 'Part ${i + 1}'},
      ],
      'clips': [
        for (var i = 0; i < 14; i++)
          {'trackId': 'v', 'start': i * 1800, 'end': (i + 1) * 1800},
        {'trackId': 'v', 'start': 25200, 'end': 26985},
        {'trackId': 'v', 'start': 26985, 'end': 27000},
      ],
    });
    expect(review.chapters.last.startMs, 840000);
    expect(review.shots, hasLength(16));
    expect(review.shots.last.startMs, 899500);
    expect(reviewTime(review.shots.last.endMs), '15:00');
  });

  testWidgets('phone rotation and the keyboard preserve the revision field', (
    t,
  ) async {
    size(t, const Size(360, 760));
    t.platformDispatcher.textScaleFactorTestValue = 1.25;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(t.view.resetViewInsets);
    final store = TestReview(ReviewPhase.ready);
    await show(t, store);
    await t.enterText(find.byType(TextField), 'Keep the pause');
    t.view.viewInsets = const FakeViewPadding(bottom: 360);
    await t.pumpAndSettle();
    expect(find.text('Keep the pause'), findsOneWidget);
    t.view.resetViewInsets();
    t.view.physicalSize = const Size(760, 360);
    await t.pumpAndSettle();
    expect(find.byTooltip('Play'), findsOneWidget);
    await press(t, find.text('Revise'));
    expect(store.commands.single.text, 'Keep the pause');
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'submit one scoped revision or note, keep a clarification private',
    (t) async {
      size(t, const Size(360, 760));
      final store = TestReview(ReviewPhase.ready);
      await show(t, store);
      const edit = 'Replace 00:08–00:12 with take B, leave the rest alone';
      await t.enterText(find.byType(TextField), edit);
      store.question = 'Which recording is take B?';
      await press(t, find.text('Revise'));
      expect(find.text(store.question), findsOneWidget);
      expect(find.text(edit), findsOneWidget);
      final c = store.commands.single;
      expect(c.scope, scope);
      expect(c.variant!.accountRef, 'channel-1');
      expect(c.variant!.current.id, 'film2');
      expect(c.text, edit);
      await press(t, find.text('LinkedIn').first);
      expect(find.text(edit), findsNothing);
      expect(find.text(store.question), findsNothing);
      expect(find.text('A bridge is a team effort'), findsOneWidget);
      expect(find.textContaining('Approved privately'), findsOneWidget);
      expect(find.text(' · Version 1 · Approved'), findsOneWidget);
      expect(find.text(' · Version 2 · Not approved'), findsOneWidget);
      expect(
        find.textContaining('cover LinkedIn · Version 1 only.'),
        findsOneWidget,
      );
      await t.enterText(find.byType(TextField), 'Keep this ending.');
      store.question = '';
      await press(t, find.text('Save private note'));
      expect(store.commands.last.action, ReviewAction.feedback);
      expect(store.commands.last.variant!.id, 'post');
      expect(store.commands.last.variant!.accountRef, 'channel-2');
      expect(find.text('Keep this ending.'), findsNothing);
      await press(t, find.text('Export'));
      expect(store.commands.last.action, ReviewAction.export);
      expect(store.commands.last.variant!.current.id, 'post1');
    },
  );

  test('two destination versions of one film are told apart by timeline', () {
    ReviewVersion version(int? cut) =>
        ReviewVersion(id: 'v', number: 1, cut: cut);
    expect(version(1).label, 'Version 1 · Timeline 1');
    expect(version(2).label, 'Version 1 · Timeline 2');
    expect(version(null).label, 'Version 1');
  });

  testWidgets('version actions target only the current cut', (t) async {
    size(t, const Size(1152, 740));
    final store = TestReview(ReviewPhase.ready);
    await show(t, store);
    await press(t, find.text('Before'));
    expect(find.text('Version 1'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Export'), findsNothing);
    await press(t, find.text('After'));
    await press(t, find.byTooltip('Undo'));
    await press(t, find.byTooltip('Redo'));
    await press(t, find.text('Pin version'));
    await press(t, find.text('Approve privately'));
    await press(t, find.text('Export'));
    expect(store.commands.map((c) => c.action), [
      ReviewAction.undo,
      ReviewAction.redo,
      ReviewAction.pin,
      ReviewAction.approve,
      ReviewAction.export,
    ]);
    expect(store.commands.every((c) => c.variant!.current.number == 2), isTrue);
  });

  testWidgets('burned captions only repeat when the transcript is requested', (
    t,
  ) async {
    Future<void> load(bool burned) async {
      final id = burned ? 'burned' : 'clean';
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReviewPlayer(
              ReviewVersion(
                id: id,
                number: 1,
                video: '$id.mp4',
                captionsBurned: burned,
                timeline: ReviewTimeline.fromJson(timeline),
              ),
            ),
          ),
        ),
      );
      await t.pump();
    }

    final cue = find.text('How does a stone arch stay up?');
    await load(true);
    expect(cue, findsNothing);
    await press(t, find.byTooltip('Show transcript'));
    expect(cue, findsOneWidget);
    await press(t, find.byTooltip('Hide transcript'));
    await load(false);
    expect(cue, findsOneWidget);
    await load(true);
    expect(cue, findsNothing);
  });

  testWidgets(
    'paused Windows caption seek shows the actual frame before Play',
    (t) async {
      size(t, const Size(1160, 750));
      final dir = Directory.systemTemp.createTempSync('review frame ');
      addTearDown(() => dir.deleteSync(recursive: true));
      final video = '${dir.path}${Platform.pathSeparator}cut.mp4';
      await t.runAsync(() async {
        final ffmpeg = await WorkToolkit(dir.path).ffmpeg();
        final result = await Process.run(ffmpeg, [
          '-nostdin',
          '-v',
          'error',
          '-f',
          'lavfi',
          '-i',
          'color=red:s=160x90:r=30:d=4',
          '-vf',
          "drawbox=color=blue:t=fill:enable='gte(t,3)'",
          '-c:v',
          'mpeg4',
          video,
        ]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
      });
      const channel = BasicMessageChannel<String>(
        'studio.creator/player',
        StringCodec(),
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final commands = <String>[];
      messenger.setMockDecodedMessageHandler(channel, (message) async {
        commands.add(message!);
        if (message == 'state') return '0\t0\t4000\t160\t90\tok';
        return 'ok';
      });
      addTearDown(() => messenger.setMockDecodedMessageHandler(channel, null));
      await show(t, _CaptionReview(video));
      await press(t, find.text('Captions · 1'));
      await t.tap(find.text('Blue frame'));
      await t.pump();
      final frame = find.descendant(
        of: find.byType(ReviewPlayer),
        matching: find.byType(RawImage),
      );
      ui.Image? image;
      for (var i = 0; i < 100 && image == null; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump(const Duration(milliseconds: 50));
        image = t.widgetList<RawImage>(frame).firstOrNull?.image;
      }
      expect(image, isNotNull);
      final pixels = await t.runAsync(() => image!.toByteData());
      expect(pixels!.getUint8(2), greaterThan(220));
      expect(pixels.getUint8(0), lessThan(30));
      expect(commands, isEmpty);
      expect(
        t.state<ReviewPlayerState>(find.byType(ReviewPlayer)).positionMs,
        3000,
      );
      await press(t, find.byTooltip('Play'));
      await t.pump(const Duration(milliseconds: 150));
      expect(
        commands,
        containsAllInOrder(['open\t$video', 'pause', 'seek\t3000', 'play']),
      );
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 21));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'the poster stays until the native player presents a frame',
    (t) async {
      size(t, const Size(1160, 750));
      const channel = BasicMessageChannel<String>(
        'studio.creator/player',
        StringCodec(),
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var state = '1\t0\t4000\t160\t90\tok\t0';
      messenger.setMockDecodedMessageHandler(
        channel,
        (message) async => message == 'state' ? state : 'ok',
      );
      addTearDown(() => messenger.setMockDecodedMessageHandler(channel, null));
      await t.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ReviewPlayer(
              ReviewVersion(id: 'v', number: 1, video: 'cut.mp4', poster: 'poster.png'),
            ),
          ),
        ),
      );
      final poster = find.byType(Image);
      await press(t, find.byTooltip('Play'));
      await t.pump(const Duration(milliseconds: 350));
      expect(poster, findsOneWidget);
      state = '1\t20\t4000\t160\t90\tok\t1';
      await t.pump(const Duration(milliseconds: 150));
      expect(poster, findsNothing);
      state = '0\t0\t0\t0\t0\tfailed\t0';
      await t.pump(const Duration(milliseconds: 150));
      expect(find.textContaining('play this video'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'one native surface, scrubbing, timed captions and version switching',
    (t) async {
      size(t, const Size(1160, 750));
      final commands = <String>[];
      const channel = BasicMessageChannel<String>(
        'studio.creator/player',
        StringCodec(),
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      int ms = 0;
      messenger.setMockDecodedMessageHandler(channel, (message) async {
        commands.add(message!);
        if (message.startsWith('seek\t')) {
          ms = int.parse(message.split('\t').last);
        }
        if (message == 'state') return '1\t$ms\t28028\t1080\t1920\tok';
        return 'ok';
      });
      addTearDown(() => messenger.setMockDecodedMessageHandler(channel, null));
      await show(t, TestReview(ReviewPhase.ready));
      expect(commands, isEmpty);
      await press(t, find.byTooltip('Play'));
      await t.pump(const Duration(milliseconds: 150));
      expect(commands.first, 'open\tcut 2.mp4');
      final rect = commands
          .firstWhere((c) => c.startsWith('rect'))
          .split('\t')
          .skip(1)
          .map(int.parse)
          .toList();
      expect(
        rect[1] + rect[3],
        lessThanOrEqualTo(
          t.getTopLeft(find.text('How does a stone arch stay up?')).dy,
        ),
      );
      await press(t, find.text('Shots · 2'));
      await press(t, find.text('Shot 2 · Camera'));
      expect(commands, contains('seek\t8008'));
      expect(find.text('Follow the curve.'), findsOneWidget);
      await press(t, find.byTooltip('Hide captions'));
      expect(find.text('Follow the curve.'), findsNothing);
      await press(t, find.text('Chapters · 2'));
      await press(t, find.text('The keystone'));
      expect(commands, contains('seek\t15015'));
      await t.drag(find.byType(Slider), const Offset(90, 0));
      await t.pumpAndSettle();
      expect(ms, greaterThan(15015));
      final compareAt = ms;
      await press(t, find.text('Before'));
      await t.pump(const Duration(milliseconds: 160));
      expect(
        commands,
        containsAllInOrder([
          'close',
          'open\tcut 1.mp4',
          'pause',
          'seek\t$compareAt',
        ]),
      );
      await t.pumpWidget(const SizedBox());
      expect(commands.last, 'close');
    },
  );

  test(
    'real job resolves only scoped media and rejects stale variant edits',
    () async {
      final p = WorkProfile(
        (Directory(
          'build',
        )..createSync()).createTempSync('review-store-').absolute,
      );
      try {
        final item = p.ws.startBrief(p.ws.homeWork, 'The arch');
        final job = p.ws.createGoal(
          projectId: item.workspaceId,
          title: item.title,
          steps: [],
        );
        job.addAll({
          'work': true,
          'itemId': item.id,
          'status': 'needs_input',
          'phase': 'blocked',
          'reason': r'failed timeline_check C:\private\work.mp4',
        });
        final key = reviewScope(job)!;
        final legacy = WorkspaceReviewStore(p.app, key);
        expect(legacy.status().decision, isEmpty);
        expect(legacy.status().detail, isNot(contains('private')));
        final folder = 'production/${item.id}';
        final dir = Directory('${legacy.root.path}/$folder')
          ..createSync(recursive: true);
        final picture = File('${dir.path}/image.png');
        await File('assets/app_icon.png').copy(picture.path);
        await File('${dir.path}/timeline_v1.json').writeAsString(
          jsonEncode({
            ...reaction().toJson(),
            'projectId': key.projectId,
            'itemId': key.itemId,
            'version': 1,
            'schema': 'creator-timeline',
            'schemaVersion': 1,
          }),
        );
        final variant = p.ws.ensureVariant(item.id, 'Instagram');
        p.ws.commitRevision(
          itemId: item.id,
          variantId: variant.id,
          content: {'timelineVersion': 1},
          outputManifest: [
            {'kind': 'slide', 'path': '$folder/image.png'},
          ],
        );
        final media = (await legacy.load()).single.current;
        expect(media.timeline!.chapters.length, 2);
        expect(
          File(media.slides.single.path).readAsBytesSync(),
          picture.readAsBytesSync(),
        );
        expect(legacy.localFile('$folder/../${item.id}/image.png'), isNull);
        expect(legacy.localFile('$folder/image.png:private'), isNull);
        final other = File('${legacy.root.path}/production/other/other.png')
          ..createSync(recursive: true);
        expect(legacy.localFile('production/other/other.png'), isNull);
        if (!Platform.isWindows) {
          Link('${dir.path}/linked.png').createSync(other.path);
          expect(legacy.localFile('$folder/linked.png'), isNull);
        }
        final remote = TestReview(ReviewPhase.ready);
        final store = WorkspaceReviewStore(
          p.app,
          key,
          delivery: (
            actions: (id) => {ReviewAction.export, ReviewAction.pin},
            write: remote.apply,
          ),
        );
        final current = (await store.load()).first;
        final wrongAccount = ReviewVariant(
          id: current.id,
          destination: current.destination,
          current: current.current,
          accountRef: 'wrong',
        );
        final stale = ReviewVariant(
          id: current.id,
          destination: current.destination,
          current: const ReviewVersion(id: 'older', number: 1),
          accountRef: current.accountRef,
        );
        for (final target in [stale, wrongAccount]) {
          await expectLater(
            store.apply(
              ReviewCommand(key, ReviewAction.export, variant: target),
            ),
            throwsStateError,
          );
        }
        expect(remote.commands, isEmpty);
        await store.apply(
          ReviewCommand(key, ReviewAction.pin, variant: current),
        );
        expect(remote.commands.single.variant!.id, current.id);
        final alternate = await picture.copy('${dir.path}/alternate.png');
        final ordered = ['$folder/alternate.png', '$folder/image.png'];
        void saveVisual(String kind, {String? rights, String? hash}) {
          p.ws.commitRevision(
            itemId: item.id,
            variantId: variant.id,
            content: {
              'visual': {
                'files': ordered,
                'kind': kind,
                'assets': [
                  {'path': ordered.last, 'alt': 'Second'},
                  {
                    'path': ordered.first,
                    'alt': 'First',
                    'rightsStatus': ?rights,
                    'sha256': ?hash,
                  },
                ],
                'layoutPath': '$folder/layout.json',
                'checks': [
                  {'message': 'Check the margin on slide two.'},
                  {'message': 'visual_render failed at /private/images'},
                ],
                'pdfPath': '$folder/slides.pdf',
              },
            },
          );
        }

        saveVisual('carousel');
        final deck = (await legacy.load()).single.current;
        expect(deck.slides.map((s) => s.alt), ['First', 'Second']);
        expect(deck.notes, ['Check the margin on slide two.']);
        expect(deck.slides.first.path, alternate.resolveSymbolicLinksSync());
        saveVisual('cover');
        final covers = (await legacy.load()).single;
        await legacy.apply(
          ReviewCommand(key, ReviewAction.cover, variant: covers, cover: 1),
        );
        final selected = (await legacy.load()).single;
        expect(selected.current.cover, 1);
        expect(selected.before!.id, covers.current.id);
        saveVisual('carousel', rights: 'revoked');
        expect((await legacy.load()).single.current.slides, isEmpty);
        saveVisual('carousel', hash: 'incorrect');
        expect((await legacy.load()).single.current.missingMedia, isTrue);
      } finally {
        p.close();
        p.root.deleteSync(recursive: true);
      }
    },
  );

  test(
    'review edits, reconciles drafts and compares real checked renders',
    () async {
      final root = (Directory(
        'build',
      )..createSync()).createTempSync('review cuts ').absolute;
      final p = WorkProfile(root, media: true);
      addTearDown(() {
        p.close();
        root.deleteSync(recursive: true);
      });
      final project = p.ws.create('Private cuts', 'History', 0);
      final pid = project['id'] as String;
      final item = p.ws.startBrief(project, 'Arches').id;
      final history = TimelineStore(p.toolkit.workspaceOutputDir(pid));
      final base = reaction();
      final assets = <Data>[];
      final ffmpeg = await p.toolkit.ffmpeg();
      for (final (i, asset) in base.assets.indexed) {
        final file = projectFile(history.projectDir, asset.path);
        final made = await Process.run(ffmpeg, [
          '-nostdin',
          '-v',
          'error',
          '-f',
          'lavfi',
          '-i',
          'testsrc2=s=320x180:r=30:d=30,hue=h=${i * 60}',
          '-f',
          'lavfi',
          '-i',
          'sine=frequency=${220 + i * 110}:sample_rate=48000:duration=30',
          '-c:v',
          'mpeg4',
          '-q:v',
          '5',
          '-c:a',
          'aac',
          file.path,
        ]);
        expect(made.exitCode, 0, reason: '${made.stderr}');
        assets.add({
          ...asset.data,
          'sha256': '${sha256.convert(file.readAsBytesSync())}',
          if (asset.id == 'mic') ...{
            'syncUnverified': true,
            'videoStartSec': 0,
            'audioStartSec': 0,
          },
        });
      }
      history.save(
        base.withChanges({
          'projectId': pid,
          'itemId': item,
          'assets': assets,
          'captions': [
            {...base.captions.single.data, 'uncertain': true},
          ],
          'variants': {
            'X': {
              'canvas': {'width': 320, 'height': 180},
              'layouts': {},
            },
          },
        }),
      );
      final post = p.ws.saveDrafts(
        source: 'The arch',
        drafts: {'X': 'First cut', 'LinkedIn': 'A different story'},
        origin: 'private',
        key: '$pid/0',
        projectId: pid,
        itemId: item,
        emitBubble: false,
      );
      await p.say('preview', project: project);
      await p.settle();
      expect(p.job['phase'], 'preview_ready', reason: '${p.job['reason']}');
      final first = p.job;
      final firstPath = first['files'].first;
      final store = productionReviewStore(p.app, reviewScope(first)!);
      final destinations = await store.load();
      final target = destinations.singleWhere((v) => v.destination == 'X');
      expect(target.actions, contains(ReviewAction.finish));
      expect(
        destinations.singleWhere((v) => v.destination == 'LinkedIn').actions,
        isNot(contains(ReviewAction.finish)),
      );
      await store.apply(
        ReviewCommand(
          store.status().scope,
          ReviewAction.feedback,
          variant: destinations.first,
          text: 'Keep the pause.',
        ),
      );
      await store.apply(
        ReviewCommand(
          store.status().scope,
          ReviewAction.finish,
          variant: target,
        ),
      );
      await p.settle();
      expect(store.status().scope.jobId, p.job['id']);
      expect(p.job['variant'], 'X');
      expect(p.job['checked']['width'], 320);
      expect(p.job['phase'], 'ready_for_review', reason: '${p.job['reason']}');
      Future<ReviewVariant> mainCut() async => (await store.load()).first;
      Future<ReviewResult> act(ReviewAction action, [String text = '']) async =>
          store.apply(
            ReviewCommand(
              store.status().scope,
              action,
              variant: await mainCut(),
              text: text,
            ),
          );
      final initial = await mainCut();
      expect(initial.feedback, ['Keep the pause.']);
      expect(initial.current.video, firstPath);
      expect(initial.current.captionsBurned, isTrue);
      expect(initial.current.warnings.join(), contains('Sync not verified'));
      expect(initial.current.warnings.join(), contains('uncertain words'));
      expect(initial.current.notes.join(), contains('600 frames checked'));
      expect(initial.current.notes.join(), contains('2 chapters'));
      expect(
        initial.current.timeline!.captions.single.text,
        contains('check wording'),
      );
      final x = (await store.load()).singleWhere((v) => v.destination == 'X');
      expect(x.current.video, p.job['files'].first);
      expect(x.current.captionsBurned, isTrue);
      final digest = p.job['videoSha256'];
      p.job['videoSha256'] = 'wrong digest';
      await expectLater(
        store.apply(
          ReviewCommand(store.status().scope, ReviewAction.approve, variant: x),
        ),
        throwsStateError,
      );
      expect(p.ws.draftReview(post, 'X'), isNot('approved'));
      p.job['videoSha256'] = digest;
      await expectLater(
        store.apply(
          ReviewCommand(store.status().scope, ReviewAction.export, variant: x),
        ),
        throwsStateError,
      );
      await store.apply(
        ReviewCommand(store.status().scope, ReviewAction.approve, variant: x),
      );
      Future<void> verifyPackage(ReviewVariant variant) async {
        final files = history.projectDir
            .listSync(recursive: true)
            .where((f) => f.path.endsWith('.zip'))
            .map((f) => f.path)
            .toSet();
        expect(variant.approved, isTrue);
        expect(variant.actions, contains(ReviewAction.export));
        await store.apply(
          ReviewCommand(
            store.status().scope,
            ReviewAction.export,
            variant: variant,
          ),
        );
        final path = history.projectDir
            .listSync(recursive: true)
            .singleWhere(
              (f) => f.path.endsWith('.zip') && !files.contains(f.path),
            )
            .path;
        final opened = await PrivateHandoff(p.ws, p.toolkit).open(
          projectId: pid,
          itemId: item,
          path: path
              .substring(history.projectDir.path.length + 1)
              .replaceAll(Platform.pathSeparator, '/'),
        );
        expect(opened['ok'], true, reason: '$opened');
        expect(jsonEncode(opened['manifest']), contains(p.job['videoSha256']));
        retainPackage(
          path,
          variant.draftDigest == null ? 'standalone' : 'linked',
        );
        expect(
          jsonEncode(opened['manifest']),
          isNot(contains('Keep the pause.')),
        );
      }

      await verifyPackage(
        (await store.load()).singleWhere((v) => v.destination == 'X'),
      );
      p.ws.reviewDraft(post, 'LinkedIn', keep: true);
      expect(p.ws.draftReview(post, 'X'), 'approved');
      expect(
        (await act(ReviewAction.revise, 'replace it')).question,
        endsWith('?'),
      );
      expect(history.versions(item), [1]);
      await act(
        ReviewAction.revise,
        'Replace 00:08–00:12 with take B, leave the rest alone',
      );
      expect(
        history
            .load(item)!
            .clips
            .any(
              (c) => c.assetId == 'take-b' && c.start == 240 && c.end == 360,
            ),
        isTrue,
      );
      expect(p.ws.draftReview(post, 'X'), 'changed');
      await expectLater(
        store.apply(
          ReviewCommand(store.status().scope, ReviewAction.approve, variant: x),
        ),
        throwsStateError,
      );
      expect(p.ws.draftReview(post, 'LinkedIn'), 'approved');
      await act(ReviewAction.preview);
      await p.settle();
      expect(
        store.status().phase,
        ReviewPhase.preview,
        reason: '${p.job['reason']}',
      );
      final second = await mainCut();
      expect(second.before!.number, 1);
      expect(second.before!.video, firstPath);
      expect(second.current.video, p.job['files'].first);
      expect(second.current.video, isNot(firstPath));
      expect(second.current.changed, isNotEmpty);
      expect(second.current.changed, contains('Frames 240–359'));
      expect(second.feedback, isEmpty);
      expect(second.beforeFeedback, ['Keep the pause.']);
      await expectLater(
        store.apply(
          ReviewCommand(store.status().scope, ReviewAction.finish, variant: x),
        ),
        throwsStateError,
      );
      expect(p.job['checked']['decoded'], true);
      expect(p.job['checked']['width'], lessThan(1920));
      expect(p.job['measured']['decodedFrames'], 600);
      first['accountRef'] = 'another account';
      expect((await mainCut()).before!.video, isNull);
      first.remove('accountRef');
      await act(ReviewAction.pin);
      expect(history.pinned(item), 2);
      await act(ReviewAction.undo);
      expect(history.load(item)!.version, 1);
      expect((await mainCut()).feedback, ['Keep the pause.']);
      await act(ReviewAction.redo);
      expect(history.load(item)!.version, 2);
      expect((await mainCut()).pinned, isTrue);
      await act(ReviewAction.finish);
      await p.settle();
      final standalone = (await store.load()).singleWhere(
        (v) => v.id == p.job['variantId'],
      );
      expect(standalone.approved, isFalse);
      expect(standalone.draftDigest, isNull);
      expect(standalone.current.cut, 2);
      expect(standalone.current.label, contains('Timeline 2'));
      await store.apply(
        ReviewCommand(
          store.status().scope,
          ReviewAction.approve,
          variant: standalone,
        ),
      );
      final linked = (await store.load()).singleWhere((v) => v.id == x.id);
      expect(linked.approved, isFalse);
      await expectLater(
        store.apply(
          ReviewCommand(
            store.status().scope,
            ReviewAction.export,
            variant: linked,
          ),
        ),
        throwsStateError,
      );
      await verifyPackage(
        (await store.load()).singleWhere((v) => v.id == standalone.id),
      );
      expect(p.model.prompts, isEmpty);
      expect(p.ws.rows('publications'), isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );

  for (final home in [true, false]) {
    test(
      'real ${home ? "Main Chat" : "project"} drafts keep decisions, private notes and exports scoped',
      () async {
        final p = WorkProfile(
          (Directory(
            'build',
          )..createSync()).createTempSync('review-post-').absolute,
        );
        try {
          final project = home
              ? p.ws.homeWork
              : p.ws.create('History', 'Arches', 0);
          final item = p.ws.startBrief(project, 'The keystone');
          final post = p.ws.saveDrafts(
            source: 'Keystones',
            drafts: {
              'X': 'The final stone',
              'LinkedIn': 'The team lifted together.',
            },
            origin: 'private work',
            key: home ? 'home' : '${item.workspaceId}/0',
            projectId: home ? null : item.workspaceId,
            itemId: home ? null : item.id,
            emitBubble: false,
          );
          post['workItemId'] = item.id;
          p.ws.setDraftAccount(post, 'X', 'Workshop');
          final job = p.ws.createGoal(
            projectId: item.workspaceId,
            title: item.title,
            steps: [],
          );
          job.addAll({
            'work': true,
            'itemId': item.id,
            'phase': 'ready_for_review',
            'postId': post['id'],
          });
          final key = reviewScope(job)!;
          final store = WorkspaceReviewStore(p.app, key);
          final variants = await store.load();
          expect(variants.map((v) => v.destination), ['X', 'LinkedIn']);
          final x = variants.first;
          expect(x.accountRef, 'Workshop');
          expect(x.current.copy, 'The final stone');
          await store.apply(
            ReviewCommand(key, ReviewAction.approve, variant: x),
          );
          expect(p.ws.draftReview(post, 'X'), 'approved');
          expect(p.ws.draftReview(post, 'LinkedIn'), 'review');
          await store.apply(
            ReviewCommand(
              key,
              ReviewAction.feedback,
              variant: x,
              text: 'Keep it quiet.',
            ),
          );
          final review = await store.load();
          expect(review.first.feedback, ['Keep it quiet.']);
          expect(review.last.feedback, isEmpty);
          await store.apply(
            ReviewCommand(key, ReviewAction.export, variant: x),
          );
          final files = Directory('${p.app.dataDir}/exports')
              .listSync(recursive: true)
              .whereType<File>();
          final exported = files.map((f) => f.readAsStringSync()).join();
          expect(exported, contains('The final stone'));
          expect(exported, isNot(contains('LinkedIn')));
          expect(exported, isNot(contains('Keep it quiet.')));
          p.ws.setDraftAccount(post, 'X', 'Second account');
          await expectLater(
            store.apply(ReviewCommand(key, ReviewAction.approve, variant: x)),
            throwsStateError,
          );
          expect((await store.load()).first.feedback, isEmpty);
          expect(p.ws.draftReview(post, 'X'), 'changed');
        } finally {
          p.close();
          p.root.deleteSync(recursive: true);
        }
      },
    );
  }

  for (final home in [true, false]) {
    testWidgets(
      'open real ${home ? "home" : "project"} work on a phone and pause it',
      (t) async {
        size(t, const Size(360, 760));
        final p = (await t.runAsync(
          () async => WorkProfile(
            (Directory(
              'build',
            )..createSync()).createTempSync('review-').absolute,
          ),
        ))!;
        try {
          final project = home
              ? p.ws.homeWork
              : p.ws.create('History', 'Private Shorts', 0);
          final pid = project['id'] as String;
          final item = p.ws.startBrief(project, 'The arch');
          final job = p.ws.createGoal(
            projectId: pid,
            title: 'The arch',
            steps: [],
          );
          job.addAll({
            'work': true,
            'status': 'running',
            'phase': 'rendering',
            'workspaceId': pid,
            'itemId': item.id,
            'progress': {'done': 1, 'total': 4},
            'threadKey': home ? 'home' : '$pid/0',
          });
          await t.pumpWidget(CreatorApp(p.ws, controller: p.app));
          await t.pump(const Duration(milliseconds: 400));
          if (!home) {
            await t.tap(find.widgetWithText(TextButton, 'Projects'));
            await t.pump();
            await t.pump(const Duration(milliseconds: 400));
            await t.tap(find.text('History').first);
            await t.pump();
            await t.pump(const Duration(milliseconds: 400));
          }
          await t.tap(find.text('Details').last);
          await t.pump();
          await t.pump(const Duration(milliseconds: 400));
          expect(find.text('25%'), findsOneWidget);
          await t.tap(find.text('Pause'));
          await t.pump();
          expect(job['status'], 'paused');
          expect(p.model.answers, isNotEmpty);
          await t.tap(find.text('Cancel'));
          await t.pump();
          expect(job['status'], 'cancelled');
          final store = WorkspaceReviewStore(p.app, reviewScope(job)!);
          expect(
            store.localFile('production/other/renders/preview.mp4'),
            isNull,
          );
          expect(
            store.localFile('production/${item.id}/../private.mp4'),
            isNull,
          );
        } finally {
          await t.pumpWidget(const SizedBox());
          await t.runAsync(() async => p.close());
          await t.pump(const Duration(seconds: 21));
          p.root.deleteSync(recursive: true);
        }
      },
    );
  }
}
