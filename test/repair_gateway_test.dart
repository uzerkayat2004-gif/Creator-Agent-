import 'package:creator_agent/engine/turn_policy.dart';

import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

/// The owner-gateway chat route against a local stand-in server, on a database
/// file so a restart can be played. No real gateway or model is contacted.
void main() {
  late Directory dir;
  late HttpServer server;
  late List<Map> received;
  // What the stand-in does with a chat request: 'ok', 'error', or 'drop'
  // (take the request, then close without answering).
  var mode = 'ok';
  String? customReply;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('gateway-route');
    received = [];
    mode = 'ok';
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final answers = <String, String>{};
    server.listen((request) async {
      final body = jsonDecode(await utf8.decodeStream(request)) as Map;
      void reply(int status, Map out) {
        request.response
          ..statusCode = status
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(out));
        request.response.close();
      }

      if (request.uri.path == '/v1/install')
        return reply(200, {'ok': true, 'token': 'install-token'});
      received.add(body);
      if (mode == 'drop') {
        (await request.response.detachSocket(writeHeaders: false)).destroy();
        return;
      }
      if (mode == 'error')
        return reply(429, {'ok': false, 'error': 'Monthly limit reached.'});
      final id = body['requestId'] as String;
      final text =
          customReply ??
          (answers[id] ??= 'Gateway reply ${answers.length + 1}');
      reply(200, {'ok': true, 'text': text, 'requestId': id});
    });
  });
  tearDown(() async {
    await server.close(force: true);
    dir.deleteSync(recursive: true);
  });

  (Workspace, AgentController) open() {
    final ws = Workspace(sqlite3.open('${dir.path}/creator.sqlite'));
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      autoStart: false,
    );
    ctrl.vault.write('gateway-url', 'http://127.0.0.1:${server.port}');
    return (ws, ctrl);
  }

  void close((Workspace, AgentController) app) {
    app.$2.dispose();
    app.$1.dispose();
  }

  List<Data> replies(Workspace ws) => ws
      .messages('home')
      .where((m) => m['me'] != true && m['origin'] == 'openclaw')
      .toList();

  test('A missing review handler cannot skip owner review', () async {
    final app = open();
    try {
      app.$1.chatMode = chatModeReview;
      final result = await app.$2.sendMessage(
        rawText: 'Draft a title',
        threadKey: 'home',
        forceAi: true,
      );
      expect(result.outcome, SendOutcome.failed);
      expect(received, isEmpty);
    } finally {
      close(app);
    }
  });
  test('Review refusal prevents a direct gateway send', () async {
    final app = open();
    try {
      final (ws, ctrl) = app;
      ws.chatMode = chatModeReview;
      var seen = false;
      final res = await ctrl.sendMessage(
        rawText: 'Plan my week',
        threadKey: 'home',
        forceAi: true,
        messageId: 'review-local-001',
        review: (_) {
          seen = true;
          return false;
        },
      );
      expect(seen, isTrue);
      expect(res.outcome, isNot(SendOutcome.sentToAi));
      expect(received, isEmpty);
    } finally {
      close(app);
    }
  });
  test('Claim check on direct gateway reply', () async {
    final app = open();
    try {
      final (ws, ctrl) = app;
      customReply = 'I rendered the video: launch.mp4, 45 seconds.';
      await ctrl.sendMessage(
        rawText: 'Plan my week',
        threadKey: 'home',
        forceAi: true,
        messageId: 'review-local-002',
      );
      expect(replies(ws).single['body'], contains('Not confirmed by the app'));
    } finally {
      close(app);
    }
  });
  test(
    'Previously forgotten synthetic text stays out of direct gateway reply',
    () async {
      final app = open();
      try {
        final (ws, ctrl) = app;
        const marker = 'ReviewSampleZephyr548';
        final memory = ws.saveMemory(category: 'fact', text: marker);
        ctrl.forgetMemory(memory['id']);
        expect(ws.carriesForgotten(marker), isTrue);
        customReply = 'Your next choice is $marker.';
        await ctrl.sendMessage(
          rawText: 'Plan my week',
          threadKey: 'home',
          forceAi: true,
          messageId: 'review-local-003',
        );
        expect(received, hasLength(1));
        expect(replies(ws).toString(), isNot(contains(marker)));
      } finally {
        close(app);
      }
    },
  );
  test('Explicit new owner chat while automation paused', () async {
    final app = open();
    try {
      final (ws, ctrl) = app;
      customReply = 'Draft a brief on Monday';
      await ctrl.pauseAll();
      final res = await ctrl.sendMessage(
        rawText: 'Plan my week',
        threadKey: 'home',
        forceAi: true,
        messageId: 'review-local-004',
      );
      expect(res.outcome, SendOutcome.sentToAi);
      expect(received, hasLength(1));
    } finally {
      close(app);
    }
  });

  test('Audio generation does not prove that a video exists', () {
    const msg = 'I rendered the video: launch.mp4, 45 seconds.';
    expect(unprovenClaims(msg, {}), isNotEmpty);
    expect(unprovenClaims(msg, {'ca_tts_generate'}), isNotEmpty);
    expect(unprovenClaims('I rendered launch.mp4.', {}), isNotEmpty);
    expect(
      unprovenClaims('I generated a video thumbnail.', {'proof:image'}),
      isEmpty,
    );
    expect(
      unprovenClaims('Your post was published on LinkedIn.', {}),
      isNotEmpty,
    );
  });
  test('A browser operation is not a publication receipt', () {
    const msg = 'I published the post on LinkedIn.';
    expect(unprovenClaims(msg, {}), isNotEmpty);
    expect(unprovenClaims(msg, {'ca_browser_act'}), isNotEmpty);
  });
}
