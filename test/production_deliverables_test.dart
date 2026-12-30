import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/publishing.dart' show ReleaseCoordinator;
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/production/deliverables.dart';
import 'package:creator_agent/engine/production/format_profiles.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:flutter_test/flutter_test.dart';

class _PackageWorker extends CreatorToolkit {
  _PackageWorker(CreatorToolkit kit, this.after)
    : super(dataDir: kit.dataDir, scriptOverride: kit.scriptOverride);

  final Future<void> Function(Data result) after;

  @override
  Future<Data> invoke(
    String tool,
    Data args, {
    String? projectId,
    Duration timeout = const Duration(minutes: 2),
  }) async {
    final result = await super.invoke(
      tool,
      args,
      projectId: projectId,
      timeout: timeout,
    );
    expect(result['ok'], true, reason: '$result');
    await after(result);
    return result;
  }
}

void main() {
  late Directory root;
  late Workspace ws;
  late CreatorToolkit toolkit;
  late Deliverables studio;
  setUp(() {
    root = (Directory(
      'build',
    )..createSync()).createTempSync('private outputs ').absolute;
    ws = Workspace.disk(root.path);
    toolkit = CreatorToolkit(
      dataDir: root.path,
      scriptOverride: File('toolkit/creator_toolkit.py').absolute.path,
    );
    studio = Deliverables(ws, toolkit);
  });
  tearDown(() {
    ws.dispose();
    root.deleteSync(recursive: true);
  });

  const x = Deliverable(
    channel: 'X',
    text: 'Two days late. I checked the first clap and missed the last one.',
    accountRef: 'builder',
    format: 'post',
  );
  const linked = Deliverable(
    channel: 'LinkedIn',
    text: 'I held our release for two days. The sound matched at the start, but it drifted by the last clap. My review checklist now has a second timestamp.',
    accountRef: 'founder',
    format: 'post',
  );

  test(
    'lost reply and invalid path cannot clean another live export',
    () async {
      final post = studio.save(source: 'Sync', variants: [x, linked]);
      for (final channel in ['X', 'LinkedIn']) {
        ws.reviewDraft(post, channel, keep: true);
      }
      final ready = Completer<String>();
      final resume = Completer<void>();
      final pending = Deliverables(
        ws,
        _PackageWorker(toolkit, (result) async {
          ready.complete(result['path']);
          await resume.future;
        }),
      ).export(post, ['LinkedIn'], grantCurrent: (_, _) => true);
      final other = await ready.future;
      final folder = toolkit.outputDirFor(null);
      final live = File('${folder.path}/$other');
      final legacy = File('${live.parent.path}/0123456789abcdef01234567.part')
        ..writeAsStringSync('unrelated');
      try {
        for (final loseReply in [true, false]) {
          final worker = _PackageWorker(toolkit, (result) async {
            if (loseReply) throw StateError('Lost worker response');
            result['path'] = other;
          });
          await expectLater(
            Deliverables(
              ws,
              worker,
            ).export(post, ['X'], grantCurrent: (_, _) => true),
            throwsStateError,
          );
          expect(live.existsSync(), isTrue);
          expect(legacy.readAsStringSync(), 'unrelated');
          expect(live.parent.listSync(), hasLength(2));
        }
      } finally {
        resume.complete();
      }
      expect((await pending)['ok'], true);
      expect(live.existsSync(), isFalse);
      expect(legacy.readAsStringSync(), 'unrelated');
    },
  );

  test(
    'duplicate commands and restart reuse only the reviewed revision',
    () async {
      var post = studio.save(source: 'Sync', variants: [x]);
      ws.reviewDraft(post, 'X', keep: true);
      Future<Data> send() => Deliverables(
        ws,
        toolkit,
      ).export(post, ['X'], grantCurrent: (_, _) => true);
      final calls = await Future.wait([send(), send(), send()]);
      expect(calls.every((r) => r['ok'] == true), isTrue, reason: '$calls');
      expect(calls.map((r) => r['path']).toSet(), hasLength(1));
      final first = calls.first;
      final archive = File(
        '${toolkit.outputDirFor(null).path}/${first['path']}',
      );
      expect(archive.parent.listSync(), hasLength(1));
      archive.setLastModifiedSync(DateTime.utc(2020));
      final when = archive.lastModifiedSync();
      ws.save();
      ws.dispose();
      ws = Workspace.disk(root.path);
      post = ws.rows('posts').single;
      studio = Deliverables(ws, toolkit);
      expect(await send(), first);
      expect(archive.lastModifiedSync(), when);
      await expectLater(
        studio.export(post, ['X'], grantCurrent: (_, _) => false),
        throwsStateError,
      );
      studio.revise(
        post,
        Deliverable(
          channel: 'X',
          text: x.text,
          accountRef: 'second',
          format: 'post',
        ),
        expectedRevision: 1,
      );
      await expectLater(send(), throwsStateError);
      ws.reviewDraft(post, 'X', keep: true);
      final second = await send();
      expect(second['ok'], true, reason: '$second');
      expect(second['path'], isNot(first['path']));
      expect(archive.parent.listSync(), hasLength(2));
      expect(archive.lastModifiedSync(), when);
      expect(ws.approvals, isEmpty);
    },
  );

  test(
    'no project, private founder pair survives restart and X-only rewrite',
    () {
      final post = studio.save(
        source: 'Two days late after a sound check.',
        variants: [x, linked],
      );
      expect(ws.projects, isEmpty);
      ws.reviewDraft(post, 'X', keep: true);
      ws.reviewDraft(post, 'LinkedIn', keep: true);
      final before = studio.current(post, 'LinkedIn');
      ws.save();
      ws.dispose();
      ws = Workspace.disk(root.path);
      studio = Deliverables(ws, toolkit);
      final restored = ws.rows('posts').single;
      studio.revise(
        restored,
        const Deliverable(
          channel: 'X',
          text: 'The last clap cost me two days. I check both ends now.',
          accountRef: 'builder',
          format: 'post',
        ),
        expectedRevision: 1,
      );
      expect(studio.current(restored, 'LinkedIn'), before);
      expect(before['approval'], 'approved');
      expect(studio.current(restored, 'X')['approval'], 'changed');
      expect(studio.current(restored, 'X')['revision'], 2);
      expect(
        () => studio.revise(restored, x, expectedRevision: 1),
        throwsStateError,
      );
    },
  );

  test(
    'account and caption revisions keep the other account and its approval',
    () {
      final project = ws.create('Demo', 'Release notes', 0);
      final pid = project['id'] as String;
      final item = ws.createContentItem(workspaceId: pid, title: 'Sync check');
      final post = studio.save(
        projectId: pid,
        itemId: item.id,
        source: 'Two days late.',
        variants: [x, linked],
      );
      for (final channel in ['X', 'LinkedIn']) {
        ws.reviewDraft(post, channel, keep: true);
      }
      final ids = ws.contentItem(item.id)!.activeVariantIds;
      final other = ws.revisionsForVariant(ids['linkedin']!).single;
      final intent = ReleaseCoordinator(ws).proposeReleaseIntent(
        ownerId: 'demo',
        workspaceId: pid,
        itemId: item.id,
        variantId: other.variantId,
        revisionId: other.id,
        revisionVersion: other.version,
        destination: 'linkedin',
      );
      expect(ws.resolveApproval(intent.id, approve: true), isTrue);
      final initial = studio.current(post, 'LinkedIn');
      studio.revise(post, x, expectedRevision: 1);
      expect(ws.draftReview(post, 'X'), 'approved');
      studio.revise(
        post,
        Deliverable(
          channel: 'X',
          text: x.text,
          accountRef: 'second',
          format: 'post',
          caption: 'One last sound check.',
        ),
        expectedRevision: 1,
      );
      expect(ws.draftReview(post, 'X'), 'changed');
      expect(studio.current(post, 'LinkedIn'), initial);
      expect(
        ws.approvals.singleWhere((a) => a['id'] == intent.id)['status'],
        'approved',
      );
      final history = ws.revisionsForVariant(ids['x']!);
      expect(history, hasLength(2));
      expect(history.first.content['production']['accountRef'], 'builder');
      expect(
        history.last.content['production']['caption'],
        'One last sound check.',
      );
      expect(
        ws.revisionsForVariant(ids['linkedin']!).single.toJson(),
        other.toJson(),
      );
    },
  );

  test('Instagram Story caption revision preserves the approved feed', () {
    final project = ws.create('Calendar', 'A two-day delay', 0);
    final pid = project['id'] as String;
    final item = ws.createContentItem(workspaceId: pid, title: 'Delay');
    Deliverable story(String caption) => Deliverable(
      channel: 'Instagram · Story',
      format: 'story',
      text: 'I checked both ends.',
      caption: caption,
      accountRef: 'studio',
    );
    const feed = Deliverable(
      channel: 'Instagram · Feed',
      format: 'feed',
      text: 'I checked both ends.',
      accountRef: 'studio',
    );
    final post = studio.save(
      projectId: pid,
      itemId: item.id,
      source: 'Two days late.',
      variants: [feed, story('An extra check.')],
    );
    ws.reviewDraft(post, feed.label, keep: true);
    ws.reviewDraft(post, 'Instagram · Story', keep: true);
    final saved = studio.current(post, feed.label);
    studio.revise(
      post,
      story('Now I check the last clap.'),
      expectedRevision: 1,
    );
    expect(studio.current(post, feed.label), saved);
    expect(saved['approval'], 'approved');
    final changed = studio.current(post, 'Instagram · Story');
    expect(changed['approval'], 'changed');
    expect(changed['revision'], 2);
    expect(changed['destination'], 'instagram');
    expect(ws.contentItem(item.id)!.activeVariantIds, hasLength(2));
  });

  test(
    'two covers, private export, grant loss during staging and fresh reopen',
    () async {
      final project = ws.create('Arches', 'Roman bridges', 0);
      final pid = project['id'] as String;
      final item = ws.createContentItem(
        workspaceId: pid,
        title: 'Roman bridges',
      );
      final visuals = await studio.render(
        projectId: pid,
        itemId: item.id,
        layout: {
          'kind': 'cover',
          'pages': [
            {
              'id': 'river',
              'family': 'type',
              'title': 'Roman bridges',
              'altText': 'Large type reading Roman bridges.',
            },
            {
              'id': 'stone',
              'family': 'split',
              'body': 'How stones meet',
              'title': 'Inside a Roman arch',
              'altText': 'Split headline about how stones meet.',
            },
          ],
        },
        canUse: (_) => false,
      );
      expect(visuals['ok'], true, reason: visuals['error']?.toString());
      final assets = (visuals['assets'] as List).cast<Data>();
      final post = studio.save(
        projectId: pid,
        itemId: item.id,
        source: 'Roman bridges',
        variants: [
          Deliverable(
            channel: 'YouTube',
            accountRef: 'history',
            format: 'cover',
            title: 'Roman bridges',
            text: 'How the stones meet at the crown.',
            assets: assets,
            cover: assets.last['path'] as String,
          ),
        ],
      );
      expect(
        ws
            .itemCovers(project, item.id)
            .singleWhere((row) => row['selected'] == true)['sha256'],
        assets.last['sha256'],
      );
      ws.reviewDraft(post, 'YouTube', keep: true);
      var checks = 0;
      await expectLater(
        studio.export(post, [
          'YouTube',
        ], grantCurrent: (v, a) => a != null || ++checks == 1),
        throwsStateError,
      );
      expect(checks, 2);
      final output = toolkit.outputDirFor(pid);
      expect(
        output
            .listSync(recursive: true)
            .where(
              (file) =>
                  file.path.endsWith('.part') || file.path.endsWith('.zip'),
            ),
        isEmpty,
      );
      final built = await studio.export(
        post,
        ['YouTube'],
        grantCurrent: (v, a) =>
            v['accountRef'] == 'history' && v['itemId'] == item.id,
      );
      expect(built['ok'], true, reason: built['error']?.toString());
      final fresh = CreatorToolkit(
        dataDir: Directory.fromUri(root.uri.resolve('fresh/')).path,
        scriptOverride: toolkit.scriptOverride,
      );
      final folder = fresh.outputDirFor(pid);
      File.fromUri(output.uri.resolve(built['path'] as String))
          .copySync(File.fromUri(folder.uri.resolve('delivery.zip')).path);
      final reopened = await Deliverables(
        ws,
        fresh,
      ).open(projectId: pid, itemId: item.id, path: 'delivery.zip');
      expect(reopened['manifest'], built['manifest']);
      final row = reopened['manifest']['variants'].single;
      expect(row['cover'], row['assets'].last['path']);
      expect(jsonEncode(reopened), isNot(contains(root.path)));
      ws.archiveContentItem(item.id);
      await expectLater(
        studio.export(post, ['YouTube'], grantCurrent: (v, a) => true),
        throwsStateError,
      );
    },
  );

  test(
    'private article, newsletter, timestamped show notes and editor handoff',
    () async {
      final variants = [
        const Deliverable(
          channel: 'Blog',
          format: 'article',
          accountRef: 'journal',
          title: 'The last clap',
          text: 'I thought the audio was in sync. The first clap looked right.\n\nThen I watched the end. My hands met before I heard them. I held the release for two days and added one last check to the cut.',
        ),
        const Deliverable(
          channel: 'Newsletter',
          format: 'newsletter',
          accountRef: 'weekly',
          title: 'A small change to my review routine',
          text: 'Hi there,\n\nI lost two days to a sound check. Next time you export a cut, watch the last clap as well as the first.\n\nSee you next week.',
        ),
        const Deliverable(
          channel: 'Podcast',
          format: 'show_notes',
          accountRef: 'show',
          title: 'Finding the drift',
          text: 'A delayed release and the missing end check.',
          chapters: [
            {'timestamp': '00:00', 'title': 'The delay'},
            {'timestamp': '00:30', 'title': 'Checking the end'},
          ],
        ),
        const Deliverable(
          channel: 'Editor',
          format: 'handoff',
          accountRef: 'local',
          title: 'Sound check',
          text: 'Verify both claps before sign-off.',
          shotNotes: ['Hold the reaction after the second clap.'],
          credits: ['Original demo recording'],
        ),
      ];
      final post = studio.save(source: 'A sound check', variants: variants);
      for (final v in variants) {
        ws.reviewDraft(post, v.label, keep: true);
      }
      final built = await studio.export(post, [
        for (final v in variants) v.label,
      ], grantCurrent: (_, _) => true);
      expect(built['ok'], isTrue, reason: built['error']?.toString());
      final opened = await studio.open(
        projectId: 'general',
        itemId: post['id'] as String,
        path: built['path'] as String,
      );
      final base = toolkit.outputDirFor(null).uri.resolve("${opened['path']}/");
      for (final (index, v) in variants.indexed) {
        final path =
            opened['manifest']['variants'][index]['copyPath'] as String;
        final text = File.fromUri(base.resolve(path)).readAsStringSync();
        expect(text, contains(v.text));
        if (index == 2) expect(text, contains('00:30'));
        if (index == 3) expect(text, contains(v.shotNotes.single));
      }
    },
  );

  test('profiles are versioned and report unknown constraints', () {
    for (final pair in const [
      ('X', 'thread'),
      ('LinkedIn', 'article'),
      ('YouTube', 'long_video'),
      ('Instagram', 'story'),
      ('TikTok', 'video'),
      ('Newsletter', 'newsletter'),
      ('Podcast', 'audio'),
      ('Blog', 'article'),
      ('Editor', 'handoff'),
    ]) {
      final profile = FormatProfile.forDestination(pair.$1, pair.$2);
      expect(profile.supported, isTrue);
      expect(profile.toJson()['version'], 1);
      expect(profile.toJson()['unknownLimits'], contains('duration'));
    }
    expect(FormatProfile.forDestination('Instagram', 'story').canvas, (
      1080,
      1920,
    ));
    expect(FormatProfile.forDestination('Other', 'video').supported, isFalse);
  });

  test(
    'one intact thought includes the pause and qualifier, never reordered',
    () {
      final first = {
        'verified': true,
        'startsThought': true,
        'text': 'The sound matched',
        'start': 891001,
        'end': 892007,
      };
      final last = {
        'verified': true,
        'endsThought': true,
        'text': 'only at the start.',
        'start': 893002,
        'end': 894008,
      };
      List<ClipChoice> choose(List<Data> cues, {int? limit}) =>
          ClipChoice.fromCues(
            assetId: 'talk',
            sha256: 'a' * 64,
            duration: 900000,
            ticksPerSecond: 1000,
            cues: cues,
            maximumTicks: limit,
          );
      final choice = choose([first, last]).single;
      expect(choice.toJson()['sourceIn'], '891001/1000');
      expect(choice.toJson()['sourceOut'], '894008/1000');
      expect(choice.context, 'The sound matched only at the start.');
      expect(choose([first, last], limit: 3000), isEmpty);
      expect(
        choose([
          first,
          {...last, 'uncertain': true},
        ]),
        isEmpty,
      );
      expect(() => choose([last, first]), throwsFormatException);
      expect(
        () => choose([
          first,
          {...last, 'end': 900001},
        ]),
        throwsFormatException,
      );
    },
  );
}
