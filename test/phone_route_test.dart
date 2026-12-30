import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/publishing.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:creator_agent/engine/run_store.dart';
import 'package:creator_agent/platform/phone_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

final _hasNode = () {
  try {
    return Process.runSync('node', ['--version']).exitCode == 0;
  } catch (_) {
    return false;
  }
}();

/// A phone and a PC, each a whole app, talking through the real gateway
/// program on this machine. The PC's AI is a stand-in the test answers for, so
/// every send to it is counted. The PC keeps its data in a file, so closing and
/// reopening it is a real restart. Nothing leaves the machine.
/// Public lookups fail at once, so no test reaches the internet.
class _NoNetwork extends CreatorToolkit {
  _NoNetwork() : super(dataDir: '');
  @override
  Future<Map<String, dynamic>> invoke(String command, Map<String, dynamic> args, {String? projectId, Duration timeout = const Duration(seconds: 45)}) async =>
      {'ok': false, 'error': 'Offline in this test.'};
}

void main() {
  late Directory dir;
  late Process node;
  late int port;
  late Workspace pcWs, phoneWs;
  late AgentController pc, phone;
  late FakeLink link;
  // 'answer' finishes every send to the AI; 'hold' accepts it and never answers.
  var mode = 'answer';

  List<Map<String, dynamic>> sends() => link.sent.where((f) => f['method'] == 'chat.send').toList();

  Future<void> startGateway() async {
    node = await Process.start('node', ['gateway/src/server.mjs'], environment: {'PORT': '$port', 'GATEWAY_DATA_DIR': '${dir.path}/gw'});
    for (var i = 0; i < 60; i++) {
      try {
        final s = await Socket.connect('127.0.0.1', port);
        s.destroy();
        return;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  }

  Future<void> stopGateway() async {
    node.kill();
    await node.exitCode;
  }

  Future<void> openPc() async {
    link = FakeLink();
    pcWs = Workspace.disk('${dir.path}/pc')
      ..chatMode = chatModeDirect
      ..data['activeOpenClawModel'] = 'antigravity-cli/gemini-helium-high';
    final engine = FakeEngine(link);
    pc = AgentController(workspace: pcWs, dataDir: '${dir.path}/pc', engine: engine, toolkit: _NoNetwork(), autoStart: false);
    link.onFrame = (frame) {
      if (frame['method'] != 'chat.send') return;
      final n = sends().length;
      link.push({'type': 'res', 'id': frame['id'], 'ok': true, 'payload': {'runId': 'run$n', 'status': 'started'}});
      if (mode != 'answer') return;
      final asked = '${frame['params']['message']}'.trim().split('\n').last;
      link.push({
        'type': 'event',
        'payload': {
          'runId': 'run$n', 'sessionKey': frame['params']['sessionKey'], 'state': 'final',
          'message': {'content': 'Answer $n to: $asked'},
        },
      });
    };
    await engine.connect();
  }

  Future<void> closePc() async {
    pc.dispose();
    pcWs.dispose();
  }

  setUp(() async {
    mode = 'answer';
    dir = Directory.systemTemp.createTempSync('phone-route-');
    final probe = await ServerSocket.bind('127.0.0.1', 0);
    port = probe.port;
    await probe.close();
    await startGateway();
    await openPc();
    phoneWs = Workspace(sqlite3.openInMemory());
    phone = AgentController(workspace: phoneWs, dataDir: '${dir.path}/phone', autoStart: false);
    final url = 'http://127.0.0.1:$port';
    expect(await pc.phoneLink.connect(url), isNull);
    expect(await phone.phoneLink.connect(url), isNull);
    expect(await phone.phoneLink.enterCode('${(await pc.phoneLink.createCode())['code']}'), isNull);
    expect(await pc.phoneLink.setSharing(true), isNull);
    await phone.syncPhone(force: true);
    expect(phone.phoneLink.sharing, isTrue);
  });
  tearDown(() async {
    phone.dispose();
    phoneWs.dispose();
    await closePc();
    await stopGateway();
    dir.deleteSync(recursive: true);
  });

  Future<void> round() async {
    await phone.syncPhone(force: true);
    await pc.syncPhone(force: true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }

  Future<void> until(bool Function() done, {int rounds = 40}) async {
    for (var i = 0; i < rounds && !done(); i++) {
      await round();
    }
    await round();
  }

  Future<void> ask(String text, String id, {String thread = 'home', Data? project, int role = 0}) async {
    final res = await phone.sendMessage(rawText: text, threadKey: thread, project: project, roleIdx: role, messageId: id);
    expect(res.outcome, SendOutcome.sentToAi);
  }

  Data? asked(String id, [String thread = 'home']) => phoneWs.findMessageById(thread, id);
  List<Data> answers(String id, [String thread = 'home']) =>
      phoneWs.messages(thread).where((m) => m['replyTo'] == id).toList();
  List<Data> pcMine([String thread = 'home']) => pcWs.messages(thread).where((m) => m['me'] == true).toList();

  test('A phone request keeps one id from the phone to the run, the chat message, the reply and the receipt', () async {
    await ask('Tell me one idea for a hook', 'ask-one-0001');
    expect(asked('ask-one-0001')?['state'], 'waiting');
    await until(() => answers('ask-one-0001').isNotEmpty);

    final run = pc.runs.latest('ask-one-0001')!;
    expect(run.state, RunState.completed);
    final saved = pcWs.db.select('SELECT source, device, thread FROM engine_requests WHERE id=?', ['ask-one-0001']).single;
    expect([saved['source'], saved['device'], saved['thread']], ['phone', 'phone', 'home']);
    expect(pcMine().single['id'], 'ask-one-0001');
    final reply = pcWs.messages('home').where((m) => m['record'] == run.id).single;
    expect(answers('ask-one-0001').single['body'], reply['body']);
    expect(answers('ask-one-0001').single['body'], contains('hook'));
    expect(asked('ask-one-0001')?['state'], 'complete');
    expect(sends(), hasLength(1));
    // The receipt clears the queue on both sides; more exchanges change nothing.
    await round();
    await round();
    expect(pc.phoneLink.shared.asks, isEmpty);
    expect(answers('ask-one-0001'), hasLength(1));
    expect(pcMine(), hasLength(1));
    expect(sends(), hasLength(1));
  }, skip: !_hasNode);

  test('The reply is matched by the request, not by where messages sit in the chat', () async {
    pcWs.add('home', 'An old note', origin: 'local', state: 'local');
    pcWs.add('home', 'Another old note', origin: 'local', state: 'local');
    mode = 'hold';
    await ask('Tell me one idea for a hook', 'ask-pos-0001');
    await until(() => sends().isNotEmpty);
    // While it runs, the chat changes: one earlier message goes, an unrelated one arrives.
    pcWs.messages('home').removeAt(0);
    pcWs.add('home', 'Reminder: film the opening', source: 'Creator manager', origin: 'local', state: 'local');
    final frame = sends().single;
    link.push({
      'type': 'event',
      'payload': {'runId': 'run1', 'sessionKey': frame['params']['sessionKey'], 'state': 'final', 'message': {'content': 'Open on the number.'}},
    });
    await until(() => answers('ask-pos-0001').isNotEmpty);
    expect(answers('ask-pos-0001').single['body'], 'Open on the number.');
  }, skip: !_hasNode);

  test('A request delivered again after it was answered does no second run and gets the first answer', () async {
    await ask('Tell me one idea for a hook', 'ask-dup-0001');
    await until(() => answers('ask-dup-0001').isNotEmpty);
    await round();
    expect(pc.phoneLink.shared.asks, isEmpty);
    final first = answers('ask-dup-0001').single['body'];

    // The same record arrives again, as after a delayed or repeated exchange.
    final shared = pc.phoneLink.shared;
    final record = {
      'text': 'Tell me one idea for a hook', 'thread': 'home', 'at': now(),
      'bind': PhoneSync.bindOf('home', 'Tell me one idea for a hook'),
    };
    shared.apply({
      'changes': {'ask/ask-dup-0001': {'rev': 9001, 'data': record}},
      'epoch': shared.state['epoch'], 'cursor': shared.state['cursor'],
    }, {});
    expect(shared.asks['ask-dup-0001']['status'], 'queued');
    await pc.runPhoneAsks();
    await pc.runPhoneAsks();
    expect(shared.asks['ask-dup-0001']['status'], 'done');
    expect(shared.asks['ask-dup-0001']['reply'], first);
    expect(sends(), hasLength(1));
    expect(pcMine(), hasLength(1));
    // Twice in the same moment, while still queued, is also one request.
    shared.apply({
      'changes': {'ask/ask-dup-0001': {'rev': 9002, 'data': record}},
      'epoch': shared.state['epoch'], 'cursor': shared.state['cursor'],
    }, {});
    await pc.runPhoneAsks();
    expect(sends(), hasLength(1));
  }, skip: !_hasNode);

  test('The same id with other words, another chat or a use that was not the phone’s never reuses a result', () async {
    await ask('Tell me one idea for a hook', 'ask-chg-0001');
    await until(() => answers('ask-chg-0001').isNotEmpty);
    await round();
    final shared = pc.phoneLink.shared;
    void deliver(String id, String text, String thread, int rev) => shared.apply({
      'changes': {'ask/$id': {'rev': rev, 'data': {'text': text, 'thread': thread, 'at': now()}}},
      'epoch': shared.state['epoch'], 'cursor': shared.state['cursor'],
    }, {});

    // Answered earlier; the id now arrives with other words.
    deliver('ask-chg-0001', 'Delete every task', 'home', 9001);
    await pc.runPhoneAsks();
    expect(shared.asks['ask-chg-0001']['status'], 'failed');
    expect(shared.asks['ask-chg-0001']['reply'], contains('something else'));
    expect(shared.asks['ask-chg-0001']['reply'], isNot(contains('Answer')));

    // Still waiting; the id arrives again with other words before it ran.
    mode = 'hold';
    deliver('ask-chg-0002', 'Tell me one idea for a hook', 'home', 9002);
    deliver('ask-chg-0002', 'Tell me one idea for a title', 'home', 9003);
    await pc.runPhoneAsks();
    final refused = shared.local()['reply/ask-chg-0002']!;
    expect(refused['state'], 'failed');
    expect(refused['for'], PhoneSync.bindOf('home', 'Tell me one idea for a title'));

    // An id this PC used for its own chat message is not the phone's request.
    mode = 'answer';
    await pc.sendMessage(rawText: 'Tell me one idea for a hook', threadKey: 'home', forceAi: true, messageId: 'ask-chg-0003', deviceOnly: true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(pc.runs.latest('ask-chg-0003')!.state, RunState.completed);
    final before = sends().length;
    deliver('ask-chg-0003', 'Tell me one idea for a hook', 'home', 9004);
    await pc.runPhoneAsks();
    expect(shared.asks['ask-chg-0003']['status'], 'failed');
    expect(shared.asks['ask-chg-0003']['reply'], isNot(contains('Answer')));
    expect(sends(), hasLength(before));
    expect(sends(), hasLength(2), reason: 'only the first phone request and the PC message reached the AI');

    // On the phone, an answer bound to other words is not shown for this request.
    await ask('Tell me one idea for an ending', 'ask-chg-0004');
    final phoneShared = phone.phoneLink.shared;
    phoneShared.apply({
      'changes': {
        'reply/ask-chg-0004': {'rev': 9100, 'data': {'state': 'done', 'text': 'Not yours', 'for': PhoneSync.bindOf('home', 'Something else')}},
      },
      'epoch': phoneShared.state['epoch'], 'cursor': phoneShared.state['cursor'],
    }, {});
    expect(answers('ask-chg-0004'), isEmpty);
    expect(asked('ask-chg-0004')?['ask'], isTrue);
  }, skip: !_hasNode);

  test('Closed after the request was saved but before anything was sent: it runs once after the restart', () async {
    await ask('Tell me one idea for a hook', 'ask-crash-001');
    await phone.syncPhone(force: true);
    await pc.phoneLink.sync(force: true);
    // The state the PC saves first, written through the same stores, then the app closes.
    final shared = pc.phoneLink.shared;
    final waiting = shared.readyAsks(DateTime.now()).single;
    final saved = pc.runs.accept(requestId: waiting.key, thread: 'home', role: 'creator-manager', source: 'phone', device: 'phone');
    pc.runs.note(saved.id, 'phone', '1|${waiting.value['bind']}');
    waiting.value
      ..['status'] = 'started'
      ..['run'] = saved.id;
    pcWs.save();
    await closePc();

    await openPc();
    expect(pc.runs.latest('ask-crash-001')!.state, RunState.failed);
    expect(sends(), isEmpty);
    await until(() => answers('ask-crash-001').isNotEmpty);
    expect(answers('ask-crash-001').single['state'], 'complete');
    expect(sends(), hasLength(1));
    expect(pc.runs.latest('ask-crash-001')!.attempt, 2);
    expect(pcMine(), hasLength(1));
  }, skip: !_hasNode);

  test('Closed after the AI took the request but before it answered: reported, not sent again, and a phone retry runs it once', () async {
    mode = 'hold';
    await ask('Tell me one idea for a hook', 'ask-crash-002');
    await until(() => sends().isNotEmpty);
    await round();
    expect(asked('ask-crash-002')?['state'], 'sent');
    pcWs.save();
    await closePc();

    mode = 'answer';
    await openPc();
    await until(() => answers('ask-crash-002').isNotEmpty);
    expect(sends(), isEmpty, reason: 'the restarted PC did not send it again by itself');
    expect(answers('ask-crash-002').single['state'], 'error');
    expect(answers('ask-crash-002').single['body'], contains('did not finish'));
    expect(pc.runs.latest('ask-crash-002')!.state, RunState.failed);

    // The creator retries on the phone: same message, same id, a second try.
    final retry = await phone.sendMessage(rawText: 'Tell me one idea for a hook', threadKey: 'home', retryUserMessageId: 'ask-crash-002');
    expect(retry.outcome, SendOutcome.sentToAi);
    expect(phoneWs.messages('home').where((m) => m['me'] == true), hasLength(1));
    await until(() => answers('ask-crash-002').single['state'] == 'complete');
    expect(answers('ask-crash-002').single['body'], contains('Answer 1'));
    expect(sends(), hasLength(1));
    expect(pcMine(), hasLength(1));
    expect(pc.runs.latest('ask-crash-002')!.attempt, 2);
  }, skip: !_hasNode);

  test('Closed after the answer arrived but before the chat was saved: it is not run again and no answer is invented', () async {
    mode = 'hold';
    await ask('Tell me one idea for a hook', 'ask-crash-003');
    await until(() => sends().isNotEmpty);
    pcWs.save();
    final beforeAnswer = pcWs.db.select('SELECT content FROM local_state WHERE id=1').single['content'] as String;
    final frame = sends().single;
    link.push({
      'type': 'event',
      'payload': {'runId': 'run1', 'sessionKey': frame['params']['sessionKey'], 'state': 'final', 'message': {'content': 'Open on the number.'}},
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(pc.runs.latest('ask-crash-003')!.state, RunState.completed);
    await closePc();
    // The run record was committed; the chat with the reply was not.
    final raw = sqlite3.open('${dir.path}/pc/creator.sqlite');
    raw.execute('UPDATE local_state SET content=? WHERE id=1', [beforeAnswer]);
    raw.dispose();

    mode = 'answer';
    await openPc();
    expect(pc.runs.latest('ask-crash-003')!.state, RunState.completed);
    await until(() => answers('ask-crash-003').isNotEmpty);
    expect(sends(), isEmpty);
    expect(answers('ask-crash-003').single['state'], 'error');
    expect(answers('ask-crash-003').single['body'], contains('was not kept'));
    expect(jsonEncode(phoneWs.data), isNot(contains('Open on the number.')));
  }, skip: !_hasNode);

  test('Requests made while the gateway is unreachable wait on the phone and are delivered once each', () async {
    await stopGateway();
    await ask('Tell me one idea for a hook', 'ask-off-0001');
    await ask('Tell me one idea for a title', 'ask-off-0002');
    expect(await phone.phoneLink.sync(force: true), isNotNull);
    expect([asked('ask-off-0001')?['state'], asked('ask-off-0002')?['state']], ['waiting', 'waiting']);
    expect(pc.phoneLink.shared.asks, isEmpty);
    expect(sends(), isEmpty);

    await startGateway();
    await until(() => answers('ask-off-0001').isNotEmpty && answers('ask-off-0002').isNotEmpty);
    expect(answers('ask-off-0001').single['body'], contains('hook'));
    expect(answers('ask-off-0002').single['body'], contains('title'));
    expect(sends(), hasLength(2));
    expect(pcMine().map((m) => m['id']).toSet(), {'ask-off-0001', 'ask-off-0002'});
    expect(pcMine(), hasLength(2));
  }, skip: !_hasNode);

  test('A request that reaches the PC more than three days late is not run', () async {
    await ask('Tell me one idea for a hook', 'ask-late-0001');
    asked('ask-late-0001')!['at'] = DateTime.now().subtract(const Duration(days: 4)).toIso8601String();
    await until(() => answers('ask-late-0001').isNotEmpty);
    expect(answers('ask-late-0001').single['state'], 'error');
    expect(answers('ask-late-0001').single['body'], contains('3 days'));
    expect(sends(), isEmpty);
    // Positive control: a fresh one runs.
    await ask('Tell me one idea for a title', 'ask-late-0002');
    await until(() => answers('ask-late-0002').isNotEmpty);
    expect(sends(), hasLength(1));
  }, skip: !_hasNode);

  test('Turning sharing off stops a phone request that is running and runs nothing that waited', () async {
    mode = 'hold';
    await ask('Tell me one idea for a hook', 'ask-rev-0001');
    await until(() => sends().isNotEmpty);
    expect(pc.isBusy('home'), isTrue);
    expect(await pc.phoneLink.setSharing(false), isNull);
    await pc.syncPhone(force: true);
    expect(pc.isBusy('home'), isFalse);
    expect(pc.runs.latest('ask-rev-0001')!.state, RunState.cancelled);
    expect(link.sent.where((f) => f['method'] == 'chat.abort'), hasLength(1));

    await ask('Tell me one idea for a title', 'ask-rev-0002');
    await round();
    await round();
    expect(sends(), hasLength(1));
    expect(pc.runs.latest('ask-rev-0002'), isNull);
    expect(answers('ask-rev-0001'), isEmpty);
  }, skip: !_hasNode);

  test('A phone the PC removed sends nothing more to it, and says what did not run', () async {
    mode = 'hold';
    await ask('Tell me one idea for a hook', 'ask-rev-0003');
    expect(await pc.phoneLink.disconnect(), isNull);
    await phone.syncPhone(force: true);
    expect(phone.phoneLink.isReader, isFalse);
    expect(asked('ask-rev-0003')?['state'], 'error');
    expect(asked('ask-rev-0003')?['ask'], isNull);
    expect('${asked('ask-rev-0003')?['errorDetail']}', contains('removed this phone'));
    await pc.syncPhone(force: true);
    expect(sends(), isEmpty);
    expect(pc.runs.latest('ask-rev-0003'), isNull);
  }, skip: !_hasNode);

  test('Private words, Pause All and taking a request back apply to a phone request as to a local one', () async {
    // Privacy: the PC's own private word blocks the send.
    pcWs.profile['private'] = 'bluebird';
    await ask('Tell me about bluebird', 'ask-rule-0001');
    await until(() => answers('ask-rule-0001').isNotEmpty);
    expect(answers('ask-rule-0001').single['state'], 'error');
    expect(answers('ask-rule-0001').single['body'], contains('private word'));
    expect(sends(), isEmpty);
    expect(pc.runs.latest('ask-rule-0001')!.state, RunState.failed);

    // A reply that holds a word made private after it was written stays on the PC.
    await ask('Tell me one idea for a hook', 'ask-rule-0002');
    await phone.phoneLink.sync(force: true);
    for (var i = 0; i < 20 && pc.phoneLink.shared.asks['ask-rule-0002']?['status'] != 'done'; i++) {
      await pc.syncPhone(force: true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(pc.phoneLink.shared.asks['ask-rule-0002']['reply'], contains('hook'));
    pcWs.profile['private'] = 'bluebird, hook';
    expect(pc.phoneLink.shared.local()['reply/ask-rule-0002']!['text'], contains('stays on your PC'));
    pcWs.profile['private'] = 'bluebird';
    await until(() => answers('ask-rule-0002').isNotEmpty);

    // Pause All: nothing starts, the phone sees it waiting, and it can be taken back.
    final before = sends().length;
    await pc.pauseAll();
    await ask('Tell me one idea for a title', 'ask-rule-0003');
    await ask('Tell me one idea for an ending', 'ask-rule-0004');
    await round();
    await round();
    expect(sends(), hasLength(before));
    expect(asked('ask-rule-0003')?['state'], 'waiting');
    await phone.stopRequest('home', 'ask-rule-0004');
    await round();
    expect(pc.phoneLink.shared.asks.containsKey('ask-rule-0004'), isFalse);
    pc.resumeAll();
    await until(() => answers('ask-rule-0003').isNotEmpty);
    expect(sends(), hasLength(before + 1));
    expect(pc.runs.latest('ask-rule-0004'), isNull);
  }, skip: !_hasNode);

  test('Taking back a running request stops that run on the PC', () async {
    mode = 'hold';
    await ask('Tell me one idea for a hook', 'ask-stop-0001');
    await until(() => sends().isNotEmpty);
    await phone.stopRequest('home', 'ask-stop-0001');
    await round();
    await round();
    expect(pc.isBusy('home'), isFalse);
    expect(pc.runs.latest('ask-stop-0001')!.state, RunState.cancelled);
    expect(pc.phoneLink.shared.asks, isEmpty);
    expect(answers('ask-stop-0001'), isEmpty);
  }, skip: !_hasNode);

  test('A phone request reaches only an open project chat that exists', () async {
    final open = pcWs.create('Alpha', 'Video', 0);
    final closed = pcWs.create('Beta', 'Video', 0)..['closed'] = true;
    await until(() => phoneWs.find('${open['id']}') != null);
    final shared = pc.phoneLink.shared;
    var rev = 9000;
    void deliver(String id, String thread) => shared.apply({
      'changes': {'ask/$id': {'rev': ++rev, 'data': {'text': 'Tell me one idea for a hook', 'thread': thread, 'at': now()}}},
      'epoch': shared.state['epoch'], 'cursor': shared.state['cursor'],
    }, {});
    deliver('ask-scope-001', '${closed['id']}/0');
    deliver('ask-scope-002', 'missing-project/0');
    deliver('ask-scope-003', '${open['id']}/0/extra');
    deliver('ask-scope-004', '${open['id']}/99');
    deliver('ask-scope-005', 'somewhere');
    await pc.runPhoneAsks();
    for (final n in [1, 2, 3, 4, 5]) {
      expect(shared.asks['ask-scope-00$n']['status'], 'failed', reason: 'ask $n');
      expect(pc.runs.latest('ask-scope-00$n'), isNull);
    }
    expect(sends(), isEmpty);

    // Positive control: the open project's own chat runs it, in that chat only.
    final thread = '${open['id']}/0';
    await ask('Tell me one idea for a hook', 'ask-scope-006', thread: thread, project: phoneWs.find('${open['id']}'));
    await until(() => answers('ask-scope-006', thread).isNotEmpty);
    expect(answers('ask-scope-006', thread).single['state'], 'complete');
    expect(sends().single['params']['sessionKey'], pcWs.sessionKeyFor(thread));
    expect(pcMine(thread).single['id'], 'ask-scope-006');
    expect(pcMine(), isEmpty);

    // Closed while it waited: refused when the PC comes to run it.
    mode = 'hold';
    await pc.pauseAll();
    await ask('Tell me one idea for a title', 'ask-scope-007', thread: thread, project: phoneWs.find('${open['id']}'));
    await round();
    open['closed'] = true;
    pc.resumeAll();
    await until(() => answers('ask-scope-007', thread).isNotEmpty);
    expect(answers('ask-scope-007', thread).single['body'], contains('not open'));
    expect(sends(), hasLength(1));
  }, skip: !_hasNode);

  test('A phone request waits for the PC’s own AI and is never passed to the gateway’s model', () async {
    await (pc.engine as FakeEngine).stop();
    await ask('Tell me one idea for a hook', 'ask-wait-0001');
    await round();
    await round();
    expect(sends(), isEmpty);
    expect(asked('ask-wait-0001')?['state'], 'waiting');
    expect(pc.phoneLink.shared.asks['ask-wait-0001']['status'], 'queued');
    expect(pc.runs.latest('ask-wait-0001'), isNull);
    final used = (await pc.gateway.quota())['quota']['used'] as Map;
    expect(used['chat'], isNull, reason: 'no gateway chat was used');

    await (pc.engine as FakeEngine).connect();
    await until(() => answers('ask-wait-0001').isNotEmpty);
    expect(answers('ask-wait-0001').single['state'], 'complete');
    expect(sends(), hasLength(1));
  }, skip: !_hasNode);

  test('Work that needs the PC’s tools waits for the PC instead of going to the gateway’s model', () async {
    // The PC stops sharing, so this phone would otherwise use the gateway's chat.
    expect(await pc.phoneLink.setSharing(false), isNull);
    await phone.syncPhone(force: true);
    expect(phone.phoneLink.sharing, isFalse);
    final res = await phone.sendMessage(rawText: 'search youtube for bridge collapse', threadKey: 'home', forceAi: true, messageId: 'ask-tool-0001');
    expect(res.outcome, SendOutcome.handledLocally);
    expect(res.message, contains('needs your PC'));
    expect(asked('ask-tool-0001')?['state'], 'waiting');
    expect(phone.runs.latest('ask-tool-0001'), isNull);
    final used = (await phone.gateway.quota())['quota']['used'] as Map;
    expect(used['chat'], isNull);

    // Once the PC shares again, it runs there, once.
    expect(await pc.phoneLink.setSharing(true), isNull);
    await until(() => answers('ask-tool-0001').isNotEmpty);
    expect(answers('ask-tool-0001').single['state'], 'complete');
    expect(sends(), hasLength(1));

    // A device with no PC behind it does not send such work anywhere.
    await pc.engine.stop();
    final alone = await pc.sendMessage(rawText: 'search youtube for bridge collapse', threadKey: 'home', forceAi: true);
    expect(alone.outcome, SendOutcome.engineUnavailable);
    expect(sends(), hasLength(1));
  }, skip: !_hasNode);

  test('A stale or repeated phone approval approves nothing and is reported once', () async {
    final workspaceId = pcWs.create('Phone reviews', 'Drafts', 1)['id'] as String;
    Data review(String text) {
      final item = pcWs.createContentItem(workspaceId: workspaceId, title: text);
      final variant = pcWs.ensureVariant(item.id, 'X');
      final revision = pcWs.commitRevision(itemId: item.id, variantId: variant.id,
          content: {'text': text});
      final intent = ReleaseCoordinator(pcWs).proposeReleaseIntent(
        ownerId: 'fixture', workspaceId: workspaceId, itemId: item.id,
        variantId: variant.id, revisionId: revision.id, revisionVersion: revision.version,
        destination: 'X', operation: 'publish',
        expiresAt: DateTime.now().add(const Duration(days: 1)).toIso8601String(),
      );
      return pcWs.approvals.firstWhere((a) => a['id'] == intent.id);
    }
    final live = review('First');
    final expired = review('Second');
    final changed = review('Third');
    await until(() => phoneWs.approvals.length == 3);
    for (final a in phoneWs.approvals) {
      expect(phoneWs.resolveApproval('${a['id']}', approve: true), isTrue);
    }
    // Before the answers arrive, one expires on the PC and one is changed there.
    pcWs.putReleaseIntent(pcWs.releaseIntent(expired['id'] as String)!.copyWith(
      expiresAt: DateTime.now().subtract(const Duration(minutes: 1)).toIso8601String(),
    ));
    pcWs.commitRevision(itemId: changed['itemId'] as String,
        variantId: changed['variantId'] as String, content: {'text': 'Changed on the PC'});
    int notices() => pcWs.messages('home').where((m) => '${m['body']}'.contains('Nothing was approved')).length;
    await round();
    await round();
    expect(live['status'], 'approved');
    expect(expired['status'], 'pending');
    expect(changed['status'], 'pending');
    expect(notices(), 2);

    // The same stale answers delivered again change nothing and add no notice.
    final shared = pc.phoneLink.shared;
    final records = (shared.state['records'] as Map);
    shared.apply({
      'changes': {
        for (final a in [expired, changed])
          'decision/${a['id']}': {'rev': 9000, 'data': (records['decision/${a['id']}'] as Map)['data']},
      },
      'epoch': shared.state['epoch'], 'cursor': shared.state['cursor'],
    }, {});
    expect(notices(), 2);
    expect(changed['status'], 'pending');
    expect(live['status'], 'approved');
  }, skip: !_hasNode);

  test('With review before sending on the PC, a phone request goes out only after exactly that text is approved', () async {
    pcWs.chatMode = chatModeReview;
    Data? review(String id, [String status = 'pending']) =>
        pcWs.approvals.where((a) => a['contentVersion'] == id && a['status'] == status).firstOrNull;

    await ask('Tell me one idea for a hook', 'ask-review-01');
    await until(() => review('ask-review-01') != null);
    await round();
    expect(sends(), isEmpty);
    final first = review('ask-review-01')!;
    expect(first['preview'], contains('Tell me one idea for a hook'));
    expect(asked('ask-review-01')?['askNote'], 'Waiting for your review');
    expect(asked('ask-review-01')?['state'], 'waiting');

    // What would be sent changes before the creator approves: the old approval does not cover it.
    pcWs.profile['name'] = 'Synthetic Creator Nine';
    expect(pcWs.resolveApproval('${first['id']}', approve: true), isTrue);
    await until(() => review('ask-review-01') != null);
    await round();
    expect(sends(), isEmpty);
    expect(first['status'], 'superseded');
    final second = review('ask-review-01')!;
    expect(second['preview'], contains('Synthetic Creator Nine'));

    // The phone shows the same text and approves it there.
    await until(() => phoneWs.approvals.any((a) => a['id'] == second['id']));
    final onPhone = phoneWs.approvals.firstWhere((a) => a['id'] == second['id']);
    expect(onPhone['preview'], second['preview']);
    expect(phoneWs.resolveApproval('${onPhone['id']}', approve: true), isTrue);
    await until(() => answers('ask-review-01').isNotEmpty);
    expect(answers('ask-review-01').single['state'], 'complete');
    expect(sends(), hasLength(1));
    expect(sends().single['params']['message'], second['preview']);
    expect(second['status'], 'used');
    expect(pcMine(), hasLength(1));

    // Denied on the PC: nothing is sent and the phone is told.
    await ask('Tell me one idea for a title', 'ask-review-02');
    await until(() => review('ask-review-02') != null);
    pcWs.resolveApproval('${review('ask-review-02')!['id']}', approve: false);
    await until(() => answers('ask-review-02').isNotEmpty);
    expect(answers('ask-review-02').single['state'], 'error');
    expect(answers('ask-review-02').single['body'], contains('chose not to send'));
    expect(sends(), hasLength(1));

    // Positive control: with direct sending a phone request goes straight out.
    pcWs.chatMode = chatModeDirect;
    await ask('Tell me one idea for an ending', 'ask-review-03');
    await until(() => answers('ask-review-03').isNotEmpty);
    expect(review('ask-review-03'), isNull);
    expect(sends(), hasLength(2));
  }, skip: !_hasNode);

  test('The tool budget of one reply applies to a phone request as it does to a local one', () async {
    mode = 'hold';
    Future<List<Map<String, dynamic>>> spend(String session) async => [
      for (var i = 0; i <= AgentController.maxToolCalls; i++)
        await pc.runProviderTool(session, 'ca_memory_search', {'query': 'hook idea $i'}),
    ];
    void check(List<Map<String, dynamic>> results) {
      expect(results.first['ok'], isTrue, reason: '${results.first}');
      expect(results.take(AgentController.maxToolCalls).where((r) => r['stop'] == true), isEmpty);
      expect(results.last['stop'], isTrue);
      expect('${results.last['error']}', contains('tool limit'));
    }

    await ask('Tell me one idea for a hook', 'ask-budget-01');
    await until(() => sends().isNotEmpty);
    final session = '${sends().single['params']['sessionKey']}';
    check(await spend(session));
    await phone.stopRequest('home', 'ask-budget-01');
    await until(() => !pc.isBusy('home'));
    final after = await pc.runProviderTool(session, 'ca_memory_search', {'query': 'after stop'});
    expect(after['stop'], isTrue, reason: 'no tool runs once the phone request has stopped');

    await pc.sendMessage(rawText: 'Tell me one idea for a title', threadKey: 'home', forceAi: true, messageId: 'local-budget-01', deviceOnly: true);
    expect(pc.isBusy('home'), isTrue);
    check(await spend(session));
  }, skip: !_hasNode);
}
