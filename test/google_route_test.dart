import 'dart:io';

import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

void main() {
  test('A refused send leaves the chat free. Google pairs save, and clearing the model uses the ChatGPT default.', () async {
    final sock = FakeLink();
    final client = buildFakeEngine(sock);
    final dir = Directory.systemTemp.createTempSync('ca-route-test-');
    final ws = Workspace(sqlite3.openInMemory());
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      engine: client,
      autoStart: false,
    );
    try {
      await client.connect();
      ws.data['activeOpenClawModel'] = 'antigravity-cli/gemini-helium-low';
      bool refuse = true;
      sock.onFrame = (frame) {
        if (refuse) {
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
        }
      };
      final failed = await ctrl.sendMessage(
        rawText: 'Answer a harmless question',
        threadKey: 'home',
      );
      expect(failed.outcome, SendOutcome.failed);
      expect(ctrl.isBusy('home'), false);
      refuse = false;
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
      expect(sock.sent.last['params']['model'], '');
    } finally {
      ctrl.dispose();
      ws.dispose();
      dir.deleteSync(recursive: true);
    }
  });
}
