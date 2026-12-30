import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../engine/agent_controller.dart';
import '../ui/rich_text.dart' show stripMarkdown;
import '../data/workspace.dart';

/// Microphone and speaker for a call. Audio is never written to disk; only the
/// recognised words reach the app.
abstract class VoiceIO {
  /// Starts listening. Returns why it could not, or null.
  Future<String?> listen(void Function(String) onPhrase, void Function() onDropped);
  Future<void> stopListening();

  /// Completes when the words have been spoken or [hush] was called.
  Future<void> speak(String text);
  Future<void> hush();

  factory VoiceIO.device() => Platform.isAndroid ? AndroidVoice() : WindowsVoice();
}

enum CallPhase { connecting, listening, thinking, speaking, muted, dropped, unavailable, ended }

abstract class CallSession implements Listenable {
  CallPhase get phase;
  String get heard;
  String get note;
  String get voiceLabel;
  AgentController get ctrl;
  Future<void> start();
  Future<void> toggleMute();
  Future<void> end();
  Future<void> stopSpeaking();
  void dispose();
}

class CallManager {
  static final _consent = VoiceCall._consent;
  static const approvalRefusal =
      "Approvals can't be given by voice. Open the decision in the app.";

  static String? refusal(Workspace workspace, String said) {
    if (_consent.hasMatch(VoiceCall._words(said)) &&
        workspace.pendingApprovals.isNotEmpty) {
      return approvalRefusal;
    }
    return null;
  }

  static String spoken(String body) => VoiceCall.spoken(body);

  static Future<String> ask({
    required AgentController ctrl,
    required String thread,
    required Data? project,
    required int role,
    required String request,
    Future<String> Function(String)? managerRequest,
  }) async {
    final refusal = CallManager.refusal(ctrl.workspace, request);
    if (refusal != null) {
      return refusal;
    }
    if (managerRequest != null) {
      return managerRequest(request);
    }
    final ws = ctrl.workspace;
    final messageId = id();
    final from = ws.messages(thread).length;
    ws.data['voiceCall'] = {
      'thread': thread,
      'id': messageId,
      'text': request,
      'from': from,
    };
    ws.save();
    final sent = await ctrl.sendMessage(
      rawText: request,
      threadKey: thread,
      project: project,
      roleIdx: role,
      messageId: messageId,
    );
    final user = ws.findMessageById(thread, messageId);
    if (user != null) {
      user['via'] = 'call';
    }
    ws.save();
    if (!const {
      SendOutcome.sentToAi,
      SendOutcome.handledLocally,
    }.contains(sent.outcome)) {
      ws.data.remove('voiceCall');
      ws.save();
      return sent.message ?? 'That could not be sent.';
    }
    final result = Completer<String>();
    var keepFollowing = false;
    void follow() {
      final asked = ws.findMessageById(thread, messageId);
      if (!result.isCompleted && asked?['state'] == 'waiting') {
        result.complete('Your PC will do this when it is on.');
        return;
      }
      final replies = ws.messages(thread)
          .skip(from)
          .where((m) => m['me'] != true && '${m['body']}'.trim().isNotEmpty)
          .toList();
      var tagged = false;
      for (final message in replies) {
        if (message['via'] != 'call') {
          message['via'] = 'call';
          tagged = true;
        }
      }
      if (tagged) ws.save();
      final reply = replies.where((m) => m['state'] == 'complete').lastOrNull ??
          replies.lastOrNull;
      if (!result.isCompleted &&
          reply != null &&
          const {'complete', 'error', 'aborted'}.contains(reply['state'])) {
        result.complete(
          reply['state'] == 'complete'
              ? spoken('${reply['body']}')
              : 'That did not finish. You can try again from the chat.',
        );
      }
    }

    ctrl.addListener(follow);
    follow();
    try {
      final answer = await result.future.timeout(
        const Duration(seconds: 100),
        onTimeout: () {
          keepFollowing = true;
          return 'Still working on it; the result will be in the chat.';
        },
      );
      if (!keepFollowing) {
        ws.data.remove('voiceCall');
        ws.save();
      } else {
        unawaited(result.future.whenComplete(() {
          ctrl.removeListener(follow);
          if ((ws.data['voiceCall'] as Map?)?['id'] == messageId) {
            ws.data.remove('voiceCall');
            ws.save();
          }
        }));
      }
      return answer;
    } finally {
      if (!keepFollowing) ctrl.removeListener(follow);
    }
  }
}

/// A spoken conversation in one chat. Everything said is sent through the same
/// path as a typed message, so the same privacy and approval rules apply.
class VoiceCall extends ChangeNotifier implements CallSession {
  VoiceCall({
    required this.ctrl,
    required this.thread,
    required this.io,
    this.project,
    this.role = 0,
  }) {
    ctrl.addListener(_follow);
  }

  @override
  final AgentController ctrl;
  final String thread;
  final VoiceIO io;
  final Data? project;
  final int role;

  @override
  CallPhase phase = CallPhase.connecting;
  @override
  String heard = '';
  @override
  String note = '';
  String _saying = '';
  int _speech = 0;
  bool _sending = false;
  bool _closed = false;

  Workspace get _ws => ctrl.workspace;

  @override
  String get voiceLabel => 'Device voice';

  /// The request still being worked on, kept so a dropped call finds it again.
  Data? get job {
    final saved = _ws.data['voiceCall'];
    return saved is Map && saved['thread'] == thread ? saved as Data : null;
  }

  static final _consent = RegExp(
    r"^((yes|yeah|yep|ok|okay|sure|confirm|approved?|go ahead|please|do it|(approve|publish|post|send)( it| that| this| them| both| all)?)( |$))+(now)?$",
  );
  static final _interrupt = RegExp(r'^(wait|stop|hold on|cancel|no|actually|never ?mind)\b[\s,]*');
  static final _hangUp = RegExp(r'^(end (the )?call|hang up|goodbye|bye)$');

  static String _words(String text) =>
      clean(text.toLowerCase().replaceAll(RegExp(r"[^\p{L}\p{N}' ]+", unicode: true), ' '));

  void _set(CallPhase next, [String? message]) {
    if (_closed) return;
    phase = next;
    if (message != null) note = message;
    notifyListeners();
  }

  @override
  Future<void> start() async {
    _set(CallPhase.connecting, '');
    final problem = await io.listen((t) => unawaited(onPhrase(t)), _dropped);
    if (_closed) return io.stopListening();
    if (problem != null) return _set(CallPhase.unavailable, problem);
    final waiting = job;
    if (waiting == null) return _set(CallPhase.listening);
    heard = '${waiting["text"]}';
    if (_running) return _set(CallPhase.thinking, 'Reconnected. Still working on this.');
    // Its reply may already have been heard, so it is shown and not spoken.
    _ws.data.remove('voiceCall');
    _ws.save();
    _set(CallPhase.listening, 'Reconnected. The result is in the chat.');
  }

  void _dropped() {
    if (_closed || phase == CallPhase.muted) return;
    _speech++;
    unawaited(io.hush());
    _set(CallPhase.dropped, 'The microphone stopped. Anything you asked for keeps running.');
  }

  @override
  Future<void> toggleMute() async {
    if (phase == CallPhase.muted) return start();
    _speech++;
    _set(CallPhase.muted, 'Muted. The microphone is off.');
    await io.stopListening();
    await io.hush();
  }

  @override
  Future<void> end() async {
    if (_closed) return;
    _speech++;
    phase = CallPhase.ended;
    notifyListeners();
    _closed = true;
    ctrl.removeListener(_follow);
    await io.stopListening();
    await io.hush();
  }

  Future<void> onPhrase(String text) async {
    final said = _words(text);
    if (_closed || said.isEmpty || phase == CallPhase.muted) return;
    if (phase == CallPhase.speaking && _isEcho(said)) return;
    if (phase == CallPhase.speaking) {
      _speech++;
      await io.hush();
      _set(CallPhase.listening);
    }
    if (_hangUp.hasMatch(said)) return end();
    heard = text.trim();
    final refusal = CallManager.refusal(_ws, text);
    if (refusal != null) {
      return _say(refusal);
    }
    if (_running || _sending) {
      if (!_interrupt.hasMatch(said)) {
        return _set(CallPhase.thinking, 'Still working on your last request. Say "stop" to change it.');
      }
      await ctrl.stopRequest(thread, '${job?["id"]}');
      _ws.data.remove('voiceCall');
      _ws.save();
    }
    if (_interrupt.hasMatch(said) && said.replaceFirst(_interrupt, '').isEmpty) {
      return _set(CallPhase.listening, 'Stopped.');
    }
    await _send(heard);
  }

  @override
  Future<void> stopSpeaking() => onPhrase('stop');

  /// The microphone can pick up the app's own voice.
  bool _isEcho(String said) {
    final own = _words(_saying).split(' ').toSet();
    final words = said.split(' ');
    return words.where(own.contains).length / words.length >= .7;
  }

  Future<void> _send(String text) async {
    final messageId = id();
    _sending = true;
    _ws.data['voiceCall'] = <String, dynamic>{
      'thread': thread,
      'id': messageId,
      'text': text,
      'from': _ws.messages(thread).length,
    };
    _ws.save();
    _set(CallPhase.thinking, '');
    final res = await ctrl.sendMessage(
      rawText: text,
      threadKey: thread,
      project: project,
      roleIdx: role,
      messageId: messageId,
    );
    final user = _ws.findMessageById(thread, messageId);
    if (user != null) {
      user['via'] = 'call';
    }
    _ws.save();
    _sending = false;
    if (job?['id'] != messageId) return;
    if (const {SendOutcome.sentToAi, SendOutcome.handledLocally}.contains(res.outcome)) return _follow();
    _ws.data.remove('voiceCall');
    _ws.save();
    await _say(res.message ?? 'That could not be sent.');
  }

  Data? get _asked => _ws.findMessageById(thread, '${job?["id"]}');
  bool get _running => job != null && (ctrl.isBusy(thread) || _asked?['ask'] == true);

  void _follow() {
    final current = job;
    if (_closed || current == null || _sending) return;
    if (_running) {
      if (_asked?['state'] == 'waiting' && note != _onPc) _set(phase, _onPc);
      return;
    }
    final replies = _ws
        .messages(thread)
        .skip(current['from'] as int)
        .where((m) => m['me'] != true && '${m["body"]}'.trim().isNotEmpty)
        .toList();
    var tagged = false;
    for (final message in replies) {
      if (message['via'] != 'call') {
        message['via'] = 'call';
        tagged = true;
      }
    }
    if (tagged) _ws.save();
    // Cards for saved work can follow the reply itself.
    final reply = replies.where((m) => m['state'] == 'complete').lastOrNull ?? replies.lastOrNull;
    _ws.data.remove('voiceCall');
    _ws.save();
    if (phase != CallPhase.thinking) return;
    if (reply == null || const {'error', 'aborted'}.contains(reply['state'])) {
      unawaited(_say('That did not finish. You can try again from the chat.'));
    } else {
      unawaited(_say(spoken('${reply["body"]}')));
    }
  }

  static const _onPc = 'Your PC will do this when it is on. You can hang up.';

  /// The start of a reply, ending at a sentence. The full text is in the chat.
  static String spoken(String body) {
    final text = clean(stripMarkdown(body).replaceAll(RegExp(r'https?://\S+'), 'a link'));
    if (text.length <= 600) return text;
    final end = text.lastIndexOf(RegExp(r'[.!?] '), 600);
    return '${text.substring(0, end < 200 ? 600 : end + 1)} The rest is in the chat.';
  }

  Future<void> _say(String text) async {
    if (_closed || phase == CallPhase.muted || phase == CallPhase.dropped) return;
    final turn = ++_speech;
    _saying = text;
    _set(CallPhase.speaking, text);
    await io.speak(text);
    if (turn == _speech) _set(CallPhase.listening);
  }

  @override
  void dispose() {
    unawaited(end());
    super.dispose();
  }
}

/// Windows' own offline speech engine, in a small helper that closes with the app.
class WindowsVoice implements VoiceIO {
  Process? _ear, _mouth;

  static Future<Process> _run(String script) => Process.start(
    '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32\\WindowsPowerShell\\v1.0\\powershell.exe',
    ['-NoProfile', '-NonInteractive', '-STA', '-Command', script],
  );

  @override
  Future<String?> listen(void Function(String) onPhrase, void Function() onDropped) async {
    await stopListening();
    final ready = Completer<String?>();
    try {
      final ear = _ear = await _run('''
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new(\$false)
try {
  Add-Type -AssemblyName System.Speech
  \$rec = New-Object System.Speech.Recognition.SpeechRecognitionEngine
  \$rec.LoadGrammar((New-Object System.Speech.Recognition.DictationGrammar))
  \$rec.SetInputToDefaultAudioDevice()
  \$rec.EndSilenceTimeout = [TimeSpan]::FromMilliseconds(900)
  [Console]::Out.WriteLine('READY')
  while (Get-Process -Id $pid -ErrorAction SilentlyContinue) {
    \$res = \$rec.Recognize([TimeSpan]::FromSeconds(5))
    if (\$res -and \$res.Text -and \$res.Confidence -gt 0.35) { [Console]::Out.WriteLine('> ' + \$res.Text) }
  }
} catch { exit 2 }
''');
      ear.stderr.drain<void>();
      ear.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
        if (line == 'READY' && !ready.isCompleted) ready.complete(null);
        if (line.startsWith('> ') && identical(_ear, ear)) onPhrase(line.substring(2));
      });
      unawaited(ear.exitCode.then((_) {
        if (!ready.isCompleted) return ready.complete(_noMic);
        if (identical(_ear, ear)) {
          _ear = null;
          onDropped();
        }
      }));
      final problem = await ready.future.timeout(const Duration(seconds: 12), onTimeout: () => _noMic);
      if (problem != null) await stopListening();
      return problem;
    } catch (_) {
      return _noMic;
    }
  }

  static const _noMic =
      'The microphone is not available. Check Windows Settings → Privacy → Microphone, or keep typing.';

  @override
  Future<void> stopListening() async {
    final ear = _ear;
    _ear = null;
    ear?.kill();
  }

  @override
  Future<void> speak(String text) async {
    await hush();
    try {
      final mouth = _mouth = await _run('''
Add-Type -AssemblyName System.Speech
\$in = New-Object System.IO.StreamReader([Console]::OpenStandardInput(), [System.Text.UTF8Encoding]::new(\$false))
(New-Object System.Speech.Synthesis.SpeechSynthesizer).Speak(\$in.ReadToEnd())
''');
      mouth.stderr.drain<void>();
      mouth.stdout.drain<void>();
      mouth.stdin.add(utf8.encode(text));
      await mouth.stdin.close();
      await mouth.exitCode;
      if (identical(_mouth, mouth)) _mouth = null;
    } catch (_) {}
  }

  @override
  Future<void> hush() async {
    final mouth = _mouth;
    _mouth = null;
    mouth?.kill();
  }
}

class AndroidVoice implements VoiceIO {
  static const _call = MethodChannel('studio.creator/call');

  @override
  Future<String?> listen(void Function(String) onPhrase, void Function() onDropped) async {
    _call.setMethodCallHandler((m) async {
      if (m.method == 'phrase') onPhrase('${m.arguments}');
      if (m.method == 'dropped') onDropped();
    });
    try {
      return await _call.invokeMethod<bool>('listen') == true
          ? null
          : 'The microphone is off for Creator Agent. Allow it in Android settings, or keep typing.';
    } catch (_) {
      return 'Speech recognition is not available on this phone. You can keep typing.';
    }
  }

  Future<void> _quiet(String method, [Object? args]) async {
    try {
      await _call.invokeMethod<void>(method, args);
    } catch (_) {}
  }

  @override
  Future<void> stopListening() => _quiet('stopListening');
  @override
  Future<void> speak(String text) => _quiet('speak', text);
  @override
  Future<void> hush() => _quiet('hush');
}
