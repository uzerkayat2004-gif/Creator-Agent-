import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/monid_client.dart';
import 'package:creator_agent/engine/research/treg_client.dart';
import 'package:creator_agent/tools/browser_service.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../fake_engine.dart';

typedef Answer = Map<String, dynamic> Function(Map<String, dynamic> args);
typedef Step = (String, Map<String, dynamic>);

/// Every tool transport records its calls and answers from the test. Nothing
/// leaves the machine and nothing unscripted succeeds.
class RecordingKit extends CreatorToolkit {
  RecordingKit(this.log, {required super.dataDir});
  final List<Step> log;
  final Map<String, Answer> answers = {};
  Completer<void>? gate;

  @override
  Future<Map<String, dynamic>> invoke(String command, Map<String, dynamic> args, {String? projectId, Duration timeout = const Duration(seconds: 45)}) async {
    log.add((command, Map.of(args)));
    if (gate != null) await gate!.future;
    return answers[command]?.call(args) ?? {'ok': false, 'error': 'Offline in this test.'};
  }
}

class RecordingBrowser extends BrowserServiceClient {
  RecordingBrowser(this.log, {required super.dataDir});
  final List<Step> log;
  Answer? answer;

  @override
  Future<Map<String, dynamic>> call(Map<String, dynamic> payload, {bool allowLazyStart = true, Duration timeout = const Duration(seconds: 60)}) async {
    log.add(('browser:${payload['action']}', Map.of(payload)));
    return answer?.call(payload) ?? {'ok': true, 'awake': true, 'url': payload['url'] ?? '', 'title': 'Page', 'text': 'Page text', 'tabs': const []};
  }
}

class Bench {
  Bench(this.dir);
  final Directory dir;
  final List<Step> log = [];
  late Workspace ws;
  late AgentController ctrl;
  late FakeLink link;
  late RecordingKit kit;
  late RecordingBrowser browser;
  DateTime now = DateTime(2026, 3, 10, 10);

  /// What the stand-in model does on each send: the tools it asks for and the
  /// words it answers with.
  List<Step> Function(int turn) asks = (_) => const [];
  String Function(int turn) reply = (_) => 'All right.';
  final results = <Map<String, dynamic>>[];
  final started = <({String text, String? itemId, String? projectId, String requestId, String goal})>[];
  int turns = 0;

  /// Public Monid answers by endpoint, when connected.
  Object? Function(String endpoint, Map input) monidRows = (_, _) => const [];
  int monidStatus = 200;
  String? monidRaw;
  FutureOr<TregReply> Function(Uri url) tregReply = (_) => const TregReply(200, '{}', {'x-treg-result-state': 'empty', 'x-treg-cost-micro': '0'});

  List<Map<String, dynamic>> get sends => [for (final f in link.sent) if (f['method'] == 'chat.send') f];
  List<String> get calls => [for (final (c, _) in log) c];
  Map<String, dynamic> get last => ws.messages('home').last;
  Map<String, dynamic> lastIn(String key) => ws.messages(key).lastWhere((m) => m['me'] != true);

  Future<(int, String)> _monid(String method, Uri url, Map<String, String> headers, Object? body, {required bool followRedirects}) async {
    if (url.path == '/v1/inspect') {
      return (
        200,
        jsonEncode({
          'provider': 'sft',
          'endpoint': (body as Map)['endpoint'],
          'price': {'type': 'PER_CALL', 'amount': {'value': 0, 'currency': 'USD'}},
          'tags': ['free'],
          'offer': {'label': 'Free tier'},
        }),
      );
    }
    final b = body as Map;
    final endpoint = '${b['endpoint']}', input = (b['input'] as Map?)?['body'] as Map? ?? const {};
    log.add(('monid:$endpoint', Map<String, dynamic>.from(input)));
    if (monidRaw != null) return (200, monidRaw!);
    if (monidStatus != 200) return (monidStatus, '{}');
    return (200, jsonEncode({'status': 'COMPLETED', 'providerResponse': {'httpStatus': 200}, 'output': monidRows(endpoint, input)}));
  }

  Future<void> open({bool monid = false}) async {
    ws = Workspace(sqlite3.open('${dir.path}/workspace.sqlite'));
    link = FakeLink();
    kit = RecordingKit(log, dataDir: dir.path);
    browser = RecordingBrowser(log, dataDir: dir.path);
    link.onFrame = (f) {
      if (f['method'] != 'chat.send') return;
      final turn = turns++;
      final run = 'run-$turn-${identityHashCode(this)}';
      link.push({'type': 'res', 'id': f['id'], 'ok': true, 'payload': {'runId': run, 'status': 'started'}});
      unawaited(() async {
        await Future<void>.delayed(const Duration(milliseconds: 2));
        for (final (tool, args) in asks(turn)) {
          results.add(await ctrl.runProviderTool('${f['params']['sessionKey']}', tool, args));
        }
        link.push({
          'type': 'event',
          'event': 'chat',
          'payload': {
            'runId': run,
            'sessionKey': f['params']['sessionKey'],
            'seq': 1,
            'state': 'final',
            'message': {'role': 'assistant', 'content': [{'type': 'text', 'text': reply(turn)}]},
          },
        });
      }());
    };
    ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      engine: FakeEngine(link),
      toolkit: kit,
      browser: browser,
      clock: () => now,
      monidTransport: _monid,
      tregTransport: (method, url, headers, body, {required followRedirects}) async {
        log.add(('treg:${url.path}', body is Map ? Map<String, dynamic>.from(body) : url.queryParameters));
        return tregReply(url);
      },
      autoStart: false,
    );
    ctrl.timeNow = () => now;
    await ctrl.engine.start();
    ws.chatMode = chatModeDirect;
    ws.data['activeOpenClawModel'] = 'openai/default';
    if (monid) ctrl.vault.write(MonidClient.keyName, 'monid_test_SYNTHETIC123');
  }

  void acceptWork() => ctrl.startPrivateWork = ({required text, required intent, required brief, required threadKey, required requestId, projectId}) async {
    started.add((text: text, itemId: intent.itemId, projectId: projectId, requestId: requestId, goal: intent.goal.name));
    return {'id': 'job-$requestId', 'status': 'running'};
  };

  Future<SendResult> say(String text, {String thread = 'home', String? id, bool wait = true}) async {
    final p = thread == 'home' ? null : ws.find(thread.split('/').first);
    final res = await ctrl.sendMessage(rawText: text, threadKey: thread, project: p, roleIdx: p == null ? 0 : int.parse(thread.split('/').last), messageId: id);
    if (wait) await settle(thread);
    return res;
  }

  Future<void> settle([String thread = 'home']) async {
    for (var i = 0; i < 400 && ctrl.isBusy(thread); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(ctrl.isBusy(thread), isFalse, reason: 'the turn must end');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }

  void close() {
    ws.save();
    ctrl.dispose();
    ws.dispose();
  }

  Future<void> restart({bool monid = false}) async {
    close();
    await open(monid: monid);
  }
}

Future<Bench> bench({bool monid = false, bool brief = false}) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final b = Bench(Directory.systemTemp.createTempSync('ca_p1_'));
  await b.open(monid: monid);
  b.ws.data['offerDailyBrief'] = brief;
  b.ws.data['localAlerts'] = false;
  addTearDown(() {
    b.close();
    b.dir.deleteSync(recursive: true);
  });
  return b;
}
