import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/run_store.dart';
import 'package:creator_agent/engine/turn_policy.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'routing_trials_test.dart' show Box, boot;

/// A media maker that reports success whatever happened. Reading a file's
/// details still goes to the real toolkit, so the check is the real one.
class _Lying extends CreatorToolkit {
  _Lying(String dir) : super(dataDir: dir);
  Map<String, dynamic> says = {'ok': true};

  @override
  Future<Map<String, dynamic>> invoke(String command, Map<String, dynamic> args, {String? projectId, Duration timeout = const Duration(seconds: 45)}) async =>
      command == 'media_probe' ? super.invoke(command, args, projectId: projectId, timeout: timeout) : says;
}

void main() {
  group('a step is checked against what is saved', () {
    late Workspace ws;
    late Directory dir;
    late _Lying kit;
    late CreatorBridgeServer host;
    late RunStore runs;
    late Data p;
    Future<Map<String, dynamic>> call(String tool, Map<String, dynamic> args, {int role = 3}) {
      final key = '${p['id']}/$role';
      final run = runs.accept(requestId: id(), thread: key, role: roleAgentIds[role], source: 'chat', project: '${p['id']}');
      runs.move(run.id, RunState.running);
      return host.dispatch(tool, args, {'sessionKey': ws.sessionKeyFor(key), 'run': run.id});
    }

    setUp(() {
      dir = Directory.systemTemp.createTempSync('ca_verify_');
      ws = Workspace(sqlite3.openInMemory());
      p = ws.create('Alpha launch', 'Video', 0)
        ..remove('policy')
        ..['team'] = [0, 1, 2, 3, 4, 5, 6];
      ws.data['migrationState'] = {'status': 'legacy'};
      kit = _Lying(dir.path);
      runs = RunStore(ws.db);
      host = CreatorBridgeServer(workspace: ws, toolkit: kit, dataDir: dir.path, runs: runs);
      addTearDown(() {
        ws.dispose();
        dir.deleteSync(recursive: true);
      });
    });

    String media(String name, {double seconds = 1}) {
      final out = '${dir.path}/$name';
      final made = Process.runSync('ffmpeg', ['-v', 'error', '-f', 'lavfi', '-i', 'sine=frequency=440:duration=$seconds', '-y', out]);
      expect(made.exitCode, 0, reason: '${made.stderr}');
      return out;
    }

    test('a saved draft is confirmed by id and version', () async {
      final made = await call('ca_record_draft', {'source': 'Launch story', 'xText': 'x one', 'linkedInText': 'l one'});
      expect(made['ok'], isTrue, reason: '$made');
      expect(made['verified'], 'draft ${made['postId']} version 1 is saved');
      final rev = await call('ca_revise_draft', {'postId': made['postId'], 'channel': 'X', 'text': 'x two', 'baseVersion': 1});
      expect(rev['verified'], 'draft ${made['postId']} X version 2 is saved');
    });

    Future<Map<String, dynamic>> check(String tool, Map<String, dynamic> args, Map<String, dynamic> claimed) => verifySaved(
      tool,
      args,
      claimed,
      posts: ws.rows('posts'),
      sources: (id) => ws.projectSources(ws.find(id)!),
      probe: (path) => kit.invoke('media_probe', {'path': path}),
    );

    test('a draft id that is not saved is not counted as done', () async {
      final res = await check('ca_record_draft', {'xText': 'x'}, {'ok': true, 'postId': 'made-up'});
      expect(res, containsPair('ok', false));
      expect(res['unverified'], isTrue);
    });

    test('a revision number or text that is not the saved one is not counted as done', () async {
      final made = await call('ca_record_draft', {'source': 'Launch story', 'xText': 'x one', 'linkedInText': 'l one'});
      final args = {'postId': made['postId'], 'channel': 'X', 'text': 'x two', 'baseVersion': 1};
      expect((await check('ca_revise_draft', args, {'ok': true, 'postId': made['postId'], 'channel': 'X', 'version': 2}))['unverified'], isTrue);
      expect((await check('ca_revise_draft', {...args, 'text': 'x one'}, {'ok': true, 'postId': made['postId'], 'channel': 'X', 'version': 1}))['ok'], isTrue);
      expect((await check('ca_revise_draft', args, {'ok': true, 'postId': made['postId'], 'channel': 'X', 'version': 1}))['unverified'], isTrue);
    });

    test('a saved source is confirmed with its link, and one without a link says so', () async {
      final a = await call('ca_add_source', {'title': 'Report', 'url': 'https://example.com/report', 'claim': 'c'}, role: 0);
      expect(a['ok'], isTrue, reason: '$a');
      expect(a['verified'], 'source saved with its link');
      expect(ws.projectSources(p).single['url'], 'https://example.com/report');
      final b = await call('ca_add_source', {'title': 'Hearsay', 'claim': 'c'}, role: 0);
      expect(b['hasLink'], isFalse);
      expect(b['verified'], 'source saved without a usable link');
    });

    test('a source reported with a link the saved record does not hold is not counted as done', () async {
      final a = await call('ca_add_source', {'title': 'Report', 'url': 'https://example.com/report'}, role: 0);
      final saved = Map<String, dynamic>.from(a['source'] as Map);
      final args = {'title': 'Report', 'url': 'https://example.com/other', 'projectId': p['id']};
      expect((await check('ca_add_source', args, {'ok': true, 'source': saved}))['unverified'], isTrue);
      expect((await check('ca_add_source', args, {'ok': true, 'source': {...saved, 'id': 'made-up'}}))['unverified'], isTrue);
      expect((await check('ca_add_source', {...args, 'url': 'https://example.com/report'}, {'ok': true, 'source': saved}))['ok'], isTrue);
    });

    test('a real voice-over is confirmed with its length and size', () async {
      final path = media('voice.wav', seconds: 2);
      kit.says = {'ok': true, 'path': path, 'durationSec': 2};
      final res = await call('ca_tts_generate', {'text': 'Hello there'}, role: 4);
      expect(res['ok'], isTrue, reason: '$res');
      expect(res['verified'], 'media file readable');
      expect(res['seconds'], closeTo(2, 0.2));
      expect(res['bytes'], File(path).lengthSync());
      expect(ws.artifacts.where((a) => a['path'] == path), hasLength(1));
    });

    test('a voice-over file that is not audio is not counted as done or kept as a project file', () async {
      final path = '${dir.path}/voice.mp3';
      File(path).writeAsStringSync('this is not audio, only a file with the right name');
      kit.says = {'ok': true, 'path': path, 'durationSec': 30};
      final res = await call('ca_tts_generate', {'text': 'Hello there'}, role: 4);
      expect(res, containsPair('ok', false));
      expect(res['unverified'], isTrue);
      expect(ws.artifacts.where((a) => a['path'] == path), isEmpty);
      final step = ws.db.select("SELECT state FROM engine_steps WHERE tool='ca_tts_generate'").single;
      expect(step['state'], 'failed');
    });
  });

  group('a reply that says something was done with no step behind it', () {
    late Box b;
    Future<Map<String, dynamic>> reply(String text, {List<(String, Map<String, dynamic>)> steps = const []}) async {
      expect((await b.ctrl.sendMessage(rawText: 'Please sort out the launch material', threadKey: 'home', forceAi: true)).outcome, SendOutcome.sentToAi);
      for (final (tool, args) in steps) {
        expect((await b.model(tool, args))['ok'], isTrue);
      }
      b.link.push({
        'type': 'event',
        'event': 'chat',
        'payload': {
          'runId': 'trial',
          'sessionKey': b.session,
          'seq': 1,
          'state': 'final',
          'message': {'role': 'assistant', 'content': [{'type': 'text', 'text': text}]},
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 40));
      return b.ws.messages('home').last;
    }

    setUp(() async => b = await boot());

    for (final (name, text, what) in const [
      ('draft', 'I saved the draft as version 3.', 'a draft was saved or revised'),
      ('source', 'I have added the source with its link.', 'a source was saved'),
      ('media', 'I rendered the video: launch.mp4, 45 seconds.', 'a video, voice-over or image was made'),
      ('task', 'Done. I added a task for tomorrow.', 'a task was saved'),
    ]) {
      test('false $name claim is marked as not confirmed', () async {
        final m = await reply(text);
        expect(m['unproven'], [what]);
        expect(m['body'], allOf(startsWith(text), contains('Not confirmed by the app')));
        expect(b.effects, 0);
      });
    }

    test('a true claim, backed by a finished step, is left alone', () async {
      final m = await reply('Done. I added a task for tomorrow.', steps: [('ca_add_task', {'text': 'Film the intro'})]);
      expect(m['unproven'], isNull);
      expect(m['body'], 'Done. I added a task for tomorrow.');
      expect(b.ws.tasks, hasLength(1));
    });

    test('a step that was refused does not back the claim', () async {
      expect((await b.ctrl.sendMessage(rawText: 'No tools please, just tell me about the launch plan', threadKey: 'home', forceAi: true)).outcome, SendOutcome.sentToAi);
      expect((await b.model('ca_add_task', {'text': 'Film the intro'}))['ok'], isFalse);
      b.link.push({
        'type': 'event',
        'event': 'chat',
        'payload': {
          'runId': 'trial',
          'sessionKey': b.session,
          'seq': 1,
          'state': 'final',
          'message': {'role': 'assistant', 'content': [{'type': 'text', 'text': 'I added a task for tomorrow.'}]},
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(b.ws.messages('home').last['unproven'], ['a task was saved']);
      expect(b.ws.tasks, isEmpty);
    });

    test('plans, offers, questions and refusals are not claims', () {
      for (final text in [
        'I can save the draft once you approve it.',
        'Shall I add a task for tomorrow?',
        'I could not save the source because the link is missing.',
        'Next I will render the video.',
        'The draft has not been saved yet.',
        'A good post is short and specific.',
      ]) {
        expect(unprovenClaims(text, const {}), isEmpty, reason: text);
      }
    });
  });
}
