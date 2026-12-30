import 'dart:async';
import 'dart:io';

import 'package:creator_agent/engine/accounts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/engine.dart';
import 'package:creator_agent/platform/voice_call.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakePrograms extends AccountBackend {
  const _FakePrograms(this.log);
  final String log;

  @override
  File? locate(Account account) => File('provider');

  @override
  Future<Process> start(Account account, List<String> args, {String? directory, Map<String, String> extra = const {}}) =>
      Process.start(
        Platform.isWindows ? 'python' : 'python3',
        ['${Directory.current.path}/test/fake_provider.py', ...args],
        workingDirectory: directory,
        environment: {'FAKE_PROVIDER_LOG': log, ...extra},
      );
}

class _FakeVoice implements VoiceIO {
  String? problem;
  bool on = false;
  int cutOff = 0;
  final spoken = <String>[];
  late void Function() drop;
  Completer<void>? _talk;

  @override
  Future<String?> listen(void Function(String) onPhrase, void Function() onDropped) async {
    drop = onDropped;
    on = problem == null;
    return problem;
  }

  @override
  Future<void> stopListening() async => on = false;
  @override
  Future<void> speak(String text) {
    spoken.add(text);
    return (_talk = Completer()).future;
  }

  @override
  Future<void> hush() async {
    if (!talking) return;
    cutOff++;
    _talk!.complete();
  }

  bool get talking => _talk?.isCompleted == false;
}

void main() {
  late Directory dir;
  late Workspace ws;
  late AgentController app;
  late _FakeVoice io;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('call-');
    ws = Workspace.disk(dir.path)
      ..chatMode = chatModeDirect
      ..data['activeOpenClawModel'] = 'antigravity-cli/gemini-helium-high';
    app = AgentController(
      workspace: ws,
      dataDir: dir.path,
      engine: CreatorEngine(dataDir: dir.path, backend: _FakePrograms('${dir.path}/provider.log')),
      autoStart: false,
    );
    await app.startEngine();
    io = _FakeVoice();
  });
  tearDown(() async {
    await app.engine.stop();
    app.dispose();
    ws.dispose();
    dir.deleteSync(recursive: true);
  });

  VoiceCall open() => VoiceCall(ctrl: app, thread: 'home', io: io);
  int asked() => ws.messages('home').where((m) => m['me'] == true).length;
  Future<void> until(bool Function() ok) async {
    for (var i = 0; i < 200 && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    expect(ok(), isTrue);
  }

  const draft = 'I cut setup from eight steps to three. Draft X and LinkedIn.';

  test('VOX-01 a refused microphone says so, mute and end stop capture', () async {
    io.problem = 'No microphone';
    final call = open();
    await call.start();
    expect(call.phase, CallPhase.unavailable);
    io.problem = null;
    await call.start();
    expect(call.phase, CallPhase.listening);
    await call.toggleMute();
    expect(io.on, isFalse);
    await call.onPhrase(draft);
    expect(asked(), 0);
    await call.toggleMute();
    expect(io.on, isTrue);
    await call.end();
    expect(io.on, isFalse);
  });

  test('manager requests sent from a call are marked via call', () async {
    await CallManager.ask(
      ctrl: app,
      thread: 'home',
      project: null,
      role: 0,
      request: draft,
    );
    expect(
      ws.messages('home').lastWhere((m) => m['me'] == true)['via'],
      'call',
    );
    expect(
      ws.messages('home').lastWhere(
        (m) =>
            m['me'] != true &&
            m['body']?.toString().trim().isNotEmpty == true,
      )['via'],
      'call',
    );
  });

  test('VOX-02 speaking over the reply stops it, and its own voice does not', () async {
    final call = open();
    await call.start();
    await call.onPhrase(draft);
    await until(() => call.phase == CallPhase.speaking);
    expect(io.spoken.last, 'Saved two private drafts.');
    await call.onPhrase(io.spoken.last.split(' ').take(3).join(' '));
    expect(io.talking, isTrue);
    unawaited(call.onPhrase('Wait, draft only'));
    await until(() => asked() == 2);
    expect(io.cutOff, 1);
    expect(ws.messages('home').lastWhere((m) => m['me'] == true)['body'], 'Wait, draft only');
    expect(ws.rows('publishingJobs'), isEmpty);
    expect(ws.pendingApprovals, isEmpty);
    await until(() => !app.isBusy('home'));
    expect(
      ws.messages('home').lastWhere((m) => m['me'] == true)['via'],
      'call',
    );
    expect(
      ws.messages('home').lastWhere(
        (m) =>
            m['me'] != true &&
            m['body']?.toString().trim().isNotEmpty == true,
      )['via'],
      'call',
    );
    await call.end();
  });

  test('VOX-02 stop ends the request that is running', () async {
    final call = open();
    await call.start();
    unawaited(call.onPhrase(draft));
    await until(() => app.activeRunFor('home') != null);
    await until(() => call.phase == CallPhase.thinking);
    await call.onPhrase('How is it going');
    expect(asked(), 1);
    await call.onPhrase('stop');
    expect(app.activeRunFor('home'), isNull);
    expect(call.job, isNull);
    expect(call.phase, CallPhase.listening);
    await call.end();
  });

  test('VOX-04 a spoken yes approves nothing and is not sent', () async {
    for (final v in ['v1', 'v2']) {
      ws.createApproval(action: 'publish', destination: 'X', contentVersion: v, preview: v);
    }
    final call = open();
    await call.start();
    for (final yes in ['Yes', 'okay, publish it', 'Go ahead.', 'approve both']) {
      unawaited(call.onPhrase(yes));
      await until(() => io.talking);
      expect(io.spoken.last, CallManager.approvalRefusal);
      await io.hush();
    }
    expect(ws.pendingApprovals, hasLength(2));
    expect(asked(), 0);
    await call.end();
  });

  test('VOX-05 a dropped call returns to the same request without repeating it', () async {
    final call = open();
    await call.start();
    unawaited(call.onPhrase(draft));
    await until(() => app.activeRunFor('home') != null);
    final task = call.job!['id'];
    io.drop();
    expect(call.phase, CallPhase.dropped);
    call.dispose();
    final again = open();
    await again.start();
    expect(again.job?['id'], task);
    expect(again.phase, CallPhase.thinking);
    await until(() => io.talking);
    expect(asked(), 1);
    expect(io.spoken, hasLength(1));
    await again.end();
    final later = open();
    await later.start();
    expect(io.spoken, hasLength(1), reason: 'nothing is said twice');
    expect(dir.listSync(recursive: true).where((f) => RegExp(r'\.(wav|mp3|ogg|m4a)$').hasMatch(f.path)), isEmpty);
    await later.end();
  });
}
