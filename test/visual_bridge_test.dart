import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/production/deliverables.dart';
import 'package:creator_agent/engine/production/timeline.dart';
import 'package:creator_agent/engine/production/timeline_store.dart';
import 'package:creator_agent/engine/tool_routing.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';

const covers = [
  {
    'id': 'lens',
    'family': 'type',
    'title': 'Night portraits',
    'body': 'Keep the streetlights in the frame.',
    'altText': 'Night portrait tip about streetlights.',
  },
  {
    'id': 'speed',
    'family': 'number',
    'title': 'My shutter speed',
    'number': '1/60',
    'altText': 'My starting point for portraits is one sixtieth of a second.',
  },
];

void main() {
  late Directory root;
  late Workspace ws;
  late CreatorToolkit kit;
  setUp(() {
    root = (Directory(
      'build',
    )..createSync()).createTempSync('visual chat ').absolute;
    ws = Workspace.disk(root.path);
    kit = CreatorToolkit(
      dataDir: root.path,
      scriptOverride: File('toolkit/creator_toolkit.py').absolute.path,
    );
  });
  tearDown(() {
    ws.dispose();
    root.deleteSync(recursive: true);
  });
  void retain(File file, String name) {
    if (Platform.environment['VISUAL_PROOF'] == '1') {
      final dir = Directory('build/visual-review')..createSync();
      file.copySync('${dir.path}/$name');
    }
  }

  test('Main Chat requests private covers, revises one page, chooses, reviews, exports and reopens', () async {
    final link = FakeLink();
    link.onFrame = (f) {
      if (f['method'] == 'chat.send') {
        link.push({
          'type': 'res',
          'id': f['id'],
          'ok': true,
          'payload': {'runId': 'design', 'status': 'started'},
        });
      }
    };
    final engine = FakeEngine(link);
    final ctrl = AgentController(
      workspace: ws,
      dataDir: root.path,
      engine: engine,
      toolkit: kit,
      autoStart: false,
    );
    try {
      await engine.connect();
      ws.chatMode = chatModeDirect;
      ws.data['activeOpenClawModel'] = 'openai/default';
      ws.profile['visualPreferences'] = 'twilight, serif, mark: FIELD / 08';
      const request =
          'Design two covers for my night portrait tutorial, revise the first, choose the second and export my reviewed private package.';
      expect(
        routeCreatorTurn(request, 'creator-manager').tools,
        contains('ca_visuals'),
      );
      final turn = await ctrl.sendMessage(
        rawText: request,
        threadKey: 'home',
        forceAi: true,
      );
      expect(turn.outcome, SendOutcome.sentToAi);
      final session = ws.sessionKeyFor('home');
      Future<Data> ask(String action, Data args) async {
        final result = await ctrl.runProviderTool(session, 'ca_visuals', {
          'action': action,
          'channel': 'YouTube',
          ...args,
        });
        expect(result['ok'], true, reason: '$result');
        return result;
      }

      final first = await ask('render', {'kind': 'cover', 'pages': covers});
      final saved = {'postId': first['postId']};
      final post = ws.rows('posts').single;
      expect(ws.projects, isEmpty);
      final data = Deliverables(ws, kit).current(post, 'YouTube');
      expect(data['design']['style'], {
        'palette': 'twilight',
        'type': 'serif',
        'mark': 'FIELD / 08',
      });
      final revised = await ask('revise', {
        ...saved,
        'revision': 1,
        'page': {...covers.first, 'title': 'City light portraits'},
      });
      expect(revised['files'][1], first['files'][1]);
      expect(revised['files'][0], isNot(first['files'][0]));
      final chosen = await ask('choose', {
        ...saved,
        'revision': 2,
        'pageId': 'speed',
      });
      expect(chosen['selected'], 'speed');
      expect(chosen['approval'], 'review');
      ws.reviewDraft(post, 'YouTube', keep: true);
      final exported = await ask('export', {...saved, 'revision': 3});
      final replay = await ask('export', {...saved, 'revision': 3});
      expect(replay['packagePath'], exported['packagePath']);
      expect(
        ws.messages('home').where((m) => m['body'] == 'YouTube · Private package ready'),
        hasLength(1),
      );
      final opened = await ask('open', {
        'itemId': first['itemId'],
        'packagePath': exported['packagePath'],
      });
      expect(opened['verifiedFiles'], exported['fileCount']);
      final output = kit.outputDirFor(null);
      final manifest = jsonDecode(
        projectFile(
          output,
          "${opened['folder']}/manifest.json",
        ).readAsStringSync(),
      );
      final variant = manifest['variants'].single;
      expect(variant['cover'], variant['assets'][1]['path']);
      expect(variant['revision'], 3);
      for (final (index, path) in [
        first['files'][0],
        first['files'][1],
        revised['files'][0],
      ].indexed) {
        retain(projectFile(output, path), 'chat-$index.png');
      }
      retain(projectFile(output, exported['packagePath']), 'chat.zip');
    } finally {
      ctrl.dispose();
    }
  });

  test('Project manager uses linked artwork; forged grants and revoked rights fail', () async {
    final project = ws.create('Photo notes', 'Street photography', 0);
    final pid = project['id'] as String;
    final item = ws.startBrief(project, 'Night portraits').id;
    project['style'] = 'crimson, mono, mark: ATELIER';
    final bridge = CreatorBridgeServer(
      workspace: ws,
      dataDir: root.path,
      toolkit: kit,
      assignmentItem: ws.itemForThread,
    );
    Future<Data> call(Data args) => bridge.dispatch(
      'ca_visuals',
      {'projectId': pid, 'channel': 'Instagram', 'itemId': item, ...args},
      {'sessionKey': ws.sessionKeyFor('$pid/0'), 'agentId': 'project-manager'},
    );
    final output = kit.outputDirFor(pid);
    final first = await kit.invoke('visual_render', {
      'projectId': pid,
      'itemId': item,
      'kind': 'still',
      'pages': [covers.first],
    }, projectId: pid);
    expect(first['ok'], true, reason: '$first');
    final picture = first['assets'].first;
    final source = ws.addWorkspaceAsset(
      workspaceId: pid,
      name: 'Portrait notes',
      relativePath: picture['path'],
      sha256: picture['sha256'],
    );
    ws.linkAssetToItem(source.id, item);
    final layout = {
      'action': 'render',
      'kind': 'feed',
      'pages': [
        {
          'id': 'feed',
          'family': 'split',
          'title': 'City at night',
          'imageId': source.id,
          'altText': 'A night photography lesson.',
        },
      ],
    };
    expect(
      (await call({
        ...layout,
        'rightsStatus': 'creatorOwned',
        'allowExport': true,
      }))['ok'],
      false,
    );
    expect((await call(layout))['ok'], false);
    void review(String? status) => Deliverables(ws, kit).reviewPicture(
      projectId: pid,
      itemId: item,
      assetId: source.id,
      sha256: source.sha256,
      status: status,
      allowExport: true,
    );
    review('creatorOwned');
    final result = await call(layout);
    expect(result['ok'], true, reason: '$result');
    final post = ws.rows('posts').single;
    expect(
      Deliverables(
        ws,
        kit,
      ).current(post, 'Instagram')['design']['style']['mark'],
      'ATELIER',
    );
    final export = {
      'action': 'export',
      'revision': 1,
      'postId': result['postId'],
    };
    expect((await call(export))['ok'], false);
    ws.reviewDraft(post, 'Instagram', keep: true);
    expect((await call(export))['ok'], true);
    review(null);
    expect((await call(export))['ok'], false);
    retain(projectFile(output, picture['path']), 'source.png');
    retain(projectFile(output, result['files'].first), 'project.png');
  });

  test(
    'TimelineStore, real clean render, captions and private archive round trip',
    () async {
      final project = ws.create('Camera', 'Photography', 0);
      final pid = project['id'] as String;
      final item = ws.startBrief(project, 'Night portraits').id;
      final output = kit.outputDirFor(pid);
      final studio = Deliverables(ws, kit);
      final art = await studio.render(
        projectId: pid,
        itemId: item,
        layout: {'kind': 'thumbnail', 'pages': covers},
        canUse: (_) => false,
      );
      expect(art['ok'], true, reason: '$art');
      final images = (art['assets'] as List).cast<Data>();
      final store = TimelineStore(output);
      final timeline = store.save(
        Timeline.fromJson({
          'schema': 'creator-timeline',
          'schemaVersion': 1,
          'projectId': pid,
          'itemId': item,
          'rate': '24/1',
          'version': 1,
          'sampleRate': 48000,
          'canvas': {'width': 640, 'height': 360},
          'assets': [
            for (final image in images) {...image, 'kind': 'image'},
          ],
          'tracks': [
            {'id': 'art', 'kind': 'video', 'role': 'graphics', 'order': 0},
            {'id': 'cc', 'kind': 'captions', 'role': 'captions', 'order': 1},
          ],
          'clips': [
            for (final (i, asset) in images.indexed)
              {
                'id': 'page$i',
                'assetId': asset['id'],
                'trackId': 'art',
                'start': i * 24,
                'end': (i + 1) * 24,
                'hold': true,
              },
          ],
          'chapters': [
            {'id': 'intro', 'title': 'Exposure', 'start': 0, 'end': 48},
          ],
          'captions': [
            {
              'id': 'cue',
              'trackId': 'cc',
              'start': 0,
              'end': 24,
              'text': 'Night portraits',
            },
          ],
        }),
      );
      final timelinePath =
          'production/$item/timeline_v${timeline.version}.json';
      final args = {'timelinePath': timelinePath, 'captions': 'clean'};
      final movie = await kit.invoke('timeline_render', args, projectId: pid);
      expect(movie['ok'], true, reason: '$movie');
      expect(movie['frames'], 48);
      final captions = await kit.invoke(
        'captions_export',
        args,
        projectId: pid,
      );
      expect(captions['ok'], true, reason: '$captions');
      Data asset(String path, String role) => {
        'path': path,
        'role': role,
        'rightsStatus': 'creatorOwned',
        'sha256': sha256
            .convert(projectFile(output, path).readAsBytesSync())
            .toString(),
      };
      final files = [
        ...images,
        asset(timelinePath, 'timeline'),
        asset(movie['path'], 'clean'),
        asset(captions['srtPath'], 'captions'),
      ];
      final post = studio.save(
        source: 'Night portraits',
        projectId: pid,
        itemId: item,
        variants: [
          Deliverable(
            channel: 'YouTube',
            text: 'Photography notes',
            format: 'long_video',
            accountRef: 'private-local',
            assets: files,
            cover: images.first['path'],
            captions: captions['srtPath'],
          ),
        ],
      );
      ws.reviewDraft(post, 'YouTube', keep: true);
      final result = await studio.export(
        post,
        ['YouTube'],
        grantCurrent: (v, a) =>
            v['itemId'] == item &&
            store.load(item)?.version == timeline.version &&
            (a == null ||
                files.any(
                  (f) => f['path'] == a['path'] && f['sha256'] == a['sha256'],
                )),
      );
      expect(result['ok'], true, reason: '$result');
      final opened = await studio.open(
        projectId: pid,
        itemId: item,
        path: result['path'],
      );
      expect(opened['ok'], true, reason: '$opened');
      final folder = Directory.fromUri(
        output.uri.resolve(opened['path'] as String),
      );
      final exported = (opened['manifest']['variants'].single['assets'] as List)
          .cast<Data>();
      File select(String role) => projectFile(
        folder,
        exported.singleWhere((a) => a['role'] == role)['path'],
      );
      final restored = Timeline.fromJson(
        jsonDecode(select('timeline').readAsStringSync()),
      );
      expect(restored.frames, 48);
      for (final a in restored.assets) {
        await checkMediaHash(folder, a.path, a.sha256);
      }
      expect(
        select('captions').readAsStringSync(),
        contains('Night portraits'),
      );
      final probe = await kit.invoke('media_probe', {
        'path': select('clean').path,
        'decode': true,
      }, projectId: pid);
      expect(probe['decodeOk'], true, reason: '$probe');
      for (final (index, a) in images.indexed) {
        retain(projectFile(output, a['path']), 'cut-$index.png');
      }
      retain(projectFile(output, result['path']), 'joined.zip');
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
