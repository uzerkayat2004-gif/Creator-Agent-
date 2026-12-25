import 'dart:io';

import 'package:creator_agent/agent_controller.dart';
import 'package:creator_agent/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'openclaw_test.dart' show FakeGatewaySocket, buildFakeClient;

void main() {
  test('Failed model patch prevents submission. Google pairs save, clearing selection resets pinned session.', () async {
    final sock = FakeGatewaySocket();
    final client = buildFakeClient(sock);
    final dir = Directory.systemTemp.createTempSync('ca-route-test-');
    final ws = Workspace(sqlite3.openInMemory());
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      client: client,
      autoStartRuntime: false,
    );
    try {
      await client.connect();
      ws.data['activeOpenClawModel'] = 'antigravity-cli/gemini-helium-low';
      final original = sock.onFrame!;
      bool failPatch = true;
      sock.onFrame = (frame) {
        if (frame['method'] == 'sessions.patch' && failPatch) {
          sock.push({
            'type': 'res',
            'id': frame['id'],
            'ok': false,
            'error': {'message': 'missing model', 'code': 'INVALID_REQUEST'},
          });
        } else if (frame['method'] == 'chat.send') {
          sock.push({
            'type': 'res',
            'id': frame['id'],
            'ok': true,
            'payload': {'runId': 'test-one', 'status': 'started'},
          });
        } else {
          original(frame);
        }
      };
      final failed = await ctrl.sendMessage(
        rawText: 'Answer a harmless question',
        threadKey: 'home',
      );
      expect(failed.outcome, SendOutcome.failed);
      expect(sock.sent.where((f) => f['method'] == 'chat.send'), isEmpty);
      expect(ctrl.isBusy('home'), false);
      failPatch = false;
      await ctrl.sendMessage(
        rawText: 'Story:\nExample\n\nLesson:\nValue',
        threadKey: 'home',
        forceAi: true,
        isPairDraft: true,
      );
      sock.push({
        'type': 'event',
        'event': 'chat',
        'payload': {
          'runId': 'test-one',
          'state': 'final',
          'sessionKey': 'agent:creator-manager:main',
          'seq': 1,
          'message': {
            'role': 'assistant',
            'content': [
              {
                'type': 'text',
                'text': '{"X":"Short thought","LinkedIn":"A longer lesson"}',
              },
            ],
          },
        },
      });
      await Future<void>.delayed(Duration.zero);
      expect(ws.rows('posts').single['X'], ['Short thought']);
      expect(ws.rows('posts').single['source'], 'Example');
      expect(
        ws.data['lastSuccessfulRoute'],
        'antigravity-cli/gemini-helium-low',
      );
      ws.data['activeOpenClawModel'] = '';
      await ctrl.sendMessage(rawText: 'New question', threadKey: 'home');
      final reset =
          sock.sent.lastWhere((m) => m['method'] == 'sessions.patch')['params']
              as Map;
      expect(reset.containsKey('model'), true);
      expect(reset['model'], isNull);
    } finally {
      ctrl.dispose();
      ws.dispose();
      dir.deleteSync(recursive: true);
    }
  });
}
