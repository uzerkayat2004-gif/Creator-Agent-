import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/creator_bridge.dart';
import 'package:creator_agent/intent.dart';
import 'package:creator_agent/openclaw_secrets.dart';
import 'package:creator_agent/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  group('Intent routing regressions', () {
    test('greeting-prefixed substantive requests ALWAYS go to chat', () {
      for (final prompt in [
        'Hey, give me three original hooks about Roman bridges.',
        'Hi! Can you critique my opening line?',
        'Hello, what are two angles for a founder story?',
        "Good morning, let's brainstorm a Short about aqueducts",
        "What's up with my YouTube retention hook?",
      ]) {
        expect(
          classifyMessage(prompt, inProject: false).kind,
          MessageKind.chat,
          reason: 'Should route to OpenClaw chat: $prompt',
        );
      }
    });

    test('briefly adverb is NOT mistaken for daily brief command', () {
      for (final prompt in [
        'Briefly explain Roman roads.',
        'Briefly summarize the tradeoff in three bullets',
        'Can you give a brief explanation of arch compression?',
      ]) {
        expect(
          classifyMessage(prompt, inProject: false).kind,
          MessageKind.chat,
          reason: 'Should route to OpenClaw chat: $prompt',
        );
      }
    });

    test('explicit brief commands return MessageKind.brief', () {
      for (final cmd in [
        '/brief',
        'brief',
        'Brief',
        'daily brief',
        'morning brief',
        'show my brief',
        'Show my daily brief.',
        "What's my daily brief?",
      ]) {
        expect(
          classifyMessage(cmd, inProject: false).kind,
          MessageKind.brief,
          reason: 'Should trigger explicit brief: $cmd',
        );
      }
    });

    test('standalone greetings stay conversational (not brief)', () {
      for (final g in ['Hey', 'hi!', 'Hello', 'Good morning', "What's up?"]) {
        expect(
          classifyMessage(g, inProject: false).kind,
          MessageKind.greetingOnly,
          reason: 'Should stay greetingOnly: $g',
        );
      }
    });

    test('unambiguous deterministic commands work cleanly', () {
      final proj = classifyMessage(
        'Create a project called Bridge Short to explain Roman bridges.',
        inProject: false,
      );
      expect(proj.kind, MessageKind.createProject);
      expect(proj.name, 'Bridge Short');
      expect(proj.body, 'explain Roman bridges.');

      final task = classifyMessage('Task: record opening hook', inProject: false);
      expect(task.kind, MessageKind.task);
      expect(task.body, 'record opening hook');

      final note = classifyMessage('/note keep this client secret', inProject: false);
      expect(note.kind, MessageKind.privateNote);
      expect(note.body, 'keep this client secret');

      final step = classifyMessage('Milestone: Rough cut', inProject: true);
      expect(step.kind, MessageKind.milestone);
      expect(step.body, 'Rough cut');

      final st = classifyMessage(
        'Status Bridge Short',
        inProject: false,
        activeProjectNames: const ['Bridge Short'],
      );
      expect(st.kind, MessageKind.status);
    });
  });

  group('Workspace v1->v2 migration, memory, approvals, backup', () {
    test('non-destructive migration preserves all v1 data and review preference', () {
      final db = sqlite3.openInMemory();
      db.execute('CREATE TABLE local_state (id INTEGER PRIMARY KEY, content TEXT NOT NULL)');
      db.execute(
        'INSERT INTO local_state(id, content) VALUES(1, ?)',
        [
          jsonEncode({
            'schema': 1,
            'projects': [
              {
                'id': 'p1',
                'name': 'Existing Project',
                'goal': 'Keep me',
                'kind': 0,
                'team': [0, 1],
                'steps': [],
                'at': '2026-12-22T10:00:00',
                'closed': false,
              }
            ],
            'threads': {
              'home': [
                {'id': 'm1', 'at': '2026-12-22T10:00:00', 'body': 'Keep this message', 'me': true}
              ]
            },
            'tasks': [{'id': 't1', 'text': 'Keep task', 'done': false}],
            'drafts': {'home': 'Keep draft'},
            'profile': {'name': 'Founder'},
            'metrics': [],
            'posts': [],
            'history': [],
            'scroll': {},
            'reviewOnEnter': true,
            'first': '2026-12-22T10:00:00',
          }),
        ],
      );
      final ws = Workspace(db);
      expect(ws.data['schema'], 2);
      expect(ws.active.single['name'], 'Existing Project');
      expect(ws.messages('home').single['body'], 'Keep this message');
      expect(ws.data['drafts']['home'], 'Keep draft');
      expect(ws.chatMode, chatModeReview);
      ws.dispose();
    });

    test('memory superseding, privacy filter, project scoping, and forget', () {
      final ws = Workspace(sqlite3.openInMemory());
      final p1 = ws.create('Bridge Short', 'Roman bridges', 0);
      final p2 = ws.create('Founder Post', 'Lessons', 1);

      final old = ws.saveMemory(category: 'preference', text: 'Use formal tone');
      final next = ws.saveMemory(
        category: 'preference',
        text: 'Use conversational tone',
        supersedesId: old['id'].toString(),
      );
      ws.saveMemory(
        category: 'fact',
        text: 'Private personal schedule',
        isPrivate: true,
      );
      ws.saveMemory(
        category: 'decision',
        text: 'Use 5 shots for Bridge Short',
        projectId: p1['id'].toString(),
      );

      final activeGlobal = ws.searchMemory(includePrivate: false);
      expect(activeGlobal.any((m) => m['id'] == next['id']), true);
      expect(activeGlobal.any((m) => m['id'] == old['id']), false);
      expect(activeGlobal.any((m) => m['text'].toString().contains('Private')), false);

      final withHist = ws.searchMemory(includeHistorical: true, includePrivate: false);
      expect(withHist.any((m) => m['id'] == old['id'] && m['status'] == 'historical'), true);

      // Project 2 cannot see Project 1's decision.
      final p2Mem = ws.searchMemory(projectId: p2['id'].toString(), includePrivate: false);
      expect(p2Mem.any((m) => m['text'].toString().contains('5 shots')), false);

      // Forgetting removes from all searches.
      ws.forgetMemory(next['id'].toString());
      expect(ws.searchMemory(includeHistorical: true).any((m) => m['id'] == next['id']), false);
      ws.dispose();
    });

    test('approvals deduplicate and bind to exact hash', () {
      final ws = Workspace(sqlite3.openInMemory());
      final a1 = ws.createApproval(
        action: 'publish',
        destination: 'X',
        contentVersion: 'v1',
        preview: 'Hello world',
      );
      final a2 = ws.createApproval(
        action: 'publish',
        destination: 'X',
        contentVersion: 'v1',
        preview: 'Hello world',
      );
      expect(a1['id'], a2['id']);
      expect(ws.resolveApproval(a1['id'].toString(), approve: false), true);
      expect(a1['status'], 'denied');
      expect(ws.resolveApproval(a1['id'].toString(), approve: true), false);
      ws.dispose();
    });

    test('channelReview distinguishes missing days from observed zero', () {
      final ws = Workspace(sqlite3.openInMemory());
      final asOf = DateTime(2026, 2, 10);
      ws.rows('metrics').add({'day': '2026-02-09', 'channel': 'X', 'count': 0});
      final rev = ws.channelReview(windowDays: 7, asOf: asOf);
      final x = rev['channels']['X'];
      final yt = rev['channels']['YouTube'];
      expect(x['total'], 0);
      expect(x['recordedDays'], 1);
      expect(x['missingDays'], 6);
      expect(x['comparable'], false);
      expect(yt['total'], isNull);
      expect(yt['missingDays'], 7);
      ws.dispose();
    });

    test('archiving project pauses routines without auto-restarting on reopen', () {
      final ws = Workspace(sqlite3.openInMemory());
      final p = ws.create('Bridge Short', 'Goal', 0);
      ws.routines.add({
        'id': 'r1',
        'name': 'Weekly check',
        'projectId': p['id'],
        'enabled': true,
      });
      ws.archiveProject(p, closed: true);
      expect(p['closed'], true);
      expect(ws.routines.single['enabled'], false);
      ws.archiveProject(p, closed: false);
      expect(p['closed'], false);
      expect(ws.routines.single['enabled'], false);
      ws.dispose();
    });

    test('SQLite backup and restore succeeds cleanly', () {
      final dir = Directory.systemTemp.createTempSync('ca-bak-test-');
      try {
        final ws = Workspace.disk(dir.path);
        ws.create('Bridge Short', 'Test backup', 0);
        ws.save();
        final bakPath = '${dir.path}/backup.sqlite';
        ws.backupTo(bakPath);
        ws.dispose();

        final restored = Workspace(sqlite3.open(bakPath));
        expect(restored.active.single['name'], 'Bridge Short');
        restored.dispose();
      } finally {
        dir.deleteSync(recursive: true);
      }
    });
  });

  group('CreatorBridgeServer authentication and project isolation', () {
    test('rejects unauthenticated requests, Origin header, and cross-project reads', () async {
      final dir = Directory.systemTemp.createTempSync('ca-bridge-test-');
      final ws = Workspace(sqlite3.openInMemory());
      final p1 = ws.create('Bridge Short', 'Secret A', 0);
      final p2 = ws.create('Founder Story', 'Secret B', 1);
      final p1ResearchSession = ws.sessionKeyFor('${p1["id"]}/1');

      final bridge = CreatorBridgeServer(
        workspace: ws,
        token: 'bridge-secret-xyz',
        portFile: File('${dir.path}/bridge.port'),
      );
      await bridge.start();
      final client = HttpClient();
      try {
        Future<({int status, Map<String, dynamic> body})> post({
          String? token,
          String? origin,
          required Map<String, dynamic> payload,
        }) async {
          final req = await client.post('127.0.0.1', bridge.port!, '/v1/tool');
          req.headers.contentType = ContentType.json;
          if (token != null) req.headers.set('Authorization', 'Bearer $token');
          if (origin != null) req.headers.set('Origin', origin);
          req.write(jsonEncode(payload));
          final res = await req.close();
          final text = await res.transform(utf8.decoder).join();
          return (status: res.statusCode, body: jsonDecode(text) as Map<String, dynamic>);
        }

        // Missing auth -> 401
        final r401 = await post(payload: {'tool': 'ca_list_projects', 'args': {}, 'caller': {}});
        expect(r401.status, 401);

        // Browser origin -> 403
        final r403 = await post(
          token: 'bridge-secret-xyz',
          origin: 'https://evil.example',
          payload: {'tool': 'ca_list_projects', 'args': {}, 'caller': {}},
        );
        expect(r403.status, 403);

        // Cross-project isolation: Bridge Short Researcher CANNOT read Founder Story.
        final denied = await post(
          token: 'bridge-secret-xyz',
          payload: {
            'tool': 'ca_find_project',
            'args': {'projectId': p2['id']},
            'caller': {'sessionKey': p1ResearchSession, 'agentId': 'researcher'},
          },
        );
        expect(denied.body['ok'], false);

        // Specialist cannot create projects or delegate.
        final noCreate = await post(
          token: 'bridge-secret-xyz',
          payload: {
            'tool': 'ca_create_project',
            'args': {'name': 'Sneaky'},
            'caller': {'sessionKey': p1ResearchSession, 'agentId': 'researcher'},
          },
        );
        expect(noCreate.body['ok'], false);

        final noDel = await post(
          token: 'bridge-secret-xyz',
          payload: {
            'tool': 'ca_delegate_to_role',
            'args': {'projectId': p1['id'], 'role': 'Producer', 'instruction': 'Loop'},
            'caller': {'sessionKey': p1ResearchSession, 'agentId': 'researcher'},
          },
        );
        expect(noDel.body['ok'], false);

        // Global manager CAN list both projects.
        final mgrList = await post(
          token: 'bridge-secret-xyz',
          payload: {
            'tool': 'ca_list_projects',
            'args': {},
            'caller': {'sessionKey': 'agent:creator-manager:main', 'agentId': 'creator-manager'},
          },
        );
        expect(mgrList.body['ok'], true);
        expect((mgrList.body['projects'] as List).length, 2);
      } finally {
        client.close();
        await bridge.stop();
        ws.dispose();
        dir.deleteSync(recursive: true);
      }
    });
  });

  test('SecretVault redacts API keys, bearer tokens, and emails', () {
    final raw = 'key=sk-abcdefghijklmnop1234 Bearer secret_token_12345 user=alice@example.com';
    final clean = SecretVault.redact(raw);
    expect(clean.contains('sk-abcdefghijklmnop'), false);
    expect(clean.contains('secret_token_12345'), false);
    expect(clean.contains('alice@example.com'), false);
    expect(clean.contains('[REDACTED'), true);
  });

  test('SecretVault DPAPI round-trip works on Windows', () {
    final dir = Directory.systemTemp.createTempSync('ca-vault-');
    try {
      final v1 = SecretVault(dir.path);
      final tok = v1.readOrCreate('gateway-token');
      expect(tok.length, greaterThan(20));

      final v2 = SecretVault(dir.path);
      expect(v2.read('gateway-token'), tok);
      // Confirm on-disk file is encrypted, not plaintext.
      final bytes = File('${dir.path}/gateway-token.dpapi').readAsBytesSync();
      expect(utf8.decode(bytes, allowMalformed: true).contains(tok), false);
    } finally {
      dir.deleteSync(recursive: true);
    }
  }, skip: !Platform.isWindows);
}
