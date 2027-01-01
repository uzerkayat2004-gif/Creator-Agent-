import 'dart:async';

import 'package:creator_agent/engine/engine.dart';

/// Records what the app asks the engine to do and lets a test answer it.
class FakeLink {
  final List<Map<String, dynamic>> sent = [];
  void Function(Map<String, dynamic> frame)? onFrame;
  FakeEngine? _engine;

  void push(Map<String, dynamic> frame) => scheduleMicrotask(() => _engine?._receive(frame));
}

class FakeEngine extends CreatorEngine {
  FakeEngine(this.link) : super(dataDir: '') {
    link._engine = this;
  }

  final FakeLink link;
  final _events = StreamController<EngineChatEvent>.broadcast();
  final _waiting = <String, Completer<ChatSendAck>>{};
  final _known = <String>{};
  final warmed = <String>[];
  final warmedStudioConfigs = <String, StudioLaunchConfig?>{};
  final chatStudioConfigs = <StudioLaunchConfig?>[];
  final chatPersistFlags = <bool>[];
  final remembersStudioConfigs = <StudioLaunchConfig?>[];
  int _next = 0;

  @override
  Stream<EngineChatEvent> get chatEvents => _events.stream;

  Future<void> connect() async => setPhase(EnginePhase.ready);

  @override
  Future<void> start() async => setPhase(EnginePhase.ready);

  @override
  Future<void> stop() async => setPhase(EnginePhase.stopped);

  @override
  bool remembers(
    String sessionKey,
    String model, {
    StudioLaunchConfig? studioConfig,
  }) {
    remembersStudioConfigs.add(studioConfig);
    return _known.contains(sessionKey);
  }

  @override
  Future<void> warm({
    required String sessionKey,
    required String agentId,
    required String model,
    StudioLaunchConfig? studioConfig,
  }) async {
    warmed.add(sessionKey);
    warmedStudioConfigs[sessionKey] = studioConfig;
  }

  @override
  Future<ChatSendAck> chatSend({
    required String sessionKey,
    required String agentId,
    required String message,
    required String model,
    String? effort,
    StudioLaunchConfig? studioConfig,
    bool persistConversation = true,
  }) async {
    final id = 'req-${++_next}';
    final done = _waiting[id] = Completer<ChatSendAck>();
    chatStudioConfigs.add(studioConfig);
    chatPersistFlags.add(persistConversation);
    _send(id, 'chat.send', {
      'sessionKey': sessionKey,
      'agentId': agentId,
      'message': message,
      'model': model,
      'effort': effort,
      'persistConversation': persistConversation,
      'studioConfig': ?studioConfig,
    });
    final ack = await done.future;
    _known.add(sessionKey);
    return ack;
  }

  @override
  Future<void> chatAbort(String sessionKey) async =>
      _send('req-${++_next}', 'chat.abort', {'sessionKey': sessionKey});

  void _send(String id, String method, Map<String, dynamic> params) {
    final frame = {'id': id, 'method': method, 'params': params};
    link.sent.add(frame);
    link.onFrame?.call(frame);
  }

  void _receive(Map<String, dynamic> frame) {
    if (_events.isClosed) return;
    if (frame['type'] == 'res') {
      final waiting = _waiting.remove(frame['id']);
      if (frame['ok'] == false) {
        waiting?.completeError(EngineException(frame['error']['message'].toString()));
      } else {
        final p = frame['payload'] as Map;
        waiting?.complete(ChatSendAck(runId: p['runId'].toString(), status: p['status'].toString()));
      }
      return;
    }
    final p = frame['payload'] as Map;
    final content = p['message'] is Map ? p['message']['content'] : null;
    _events.add(EngineChatEvent(
      runId: p['runId'].toString(),
      sessionKey: p['sessionKey'].toString(),
      seq: p['seq'] as int? ?? -1,
      state: p['state'].toString(),
      deltaText: p['deltaText'] as String?,
      replace: p['replace'] == true,
      messageText: content is List ? content.map((e) => e['text']).join() : content?.toString(),
      errorMessage: p['errorMessage'] as String?,
      toolName: p['toolName'] as String?,
      toolStatus: p['toolStatus'] as String?,
      activityLabel: p['activityLabel'] as String?,
      isNativeTool: p['isNativeTool'] == true,
      durationMs: p['durationMs'] as int?,
    ));
  }

  @override
  void dispose() {
    _events.close();
    super.dispose();
  }
}

FakeEngine buildFakeEngine(FakeLink link) => FakeEngine(link);
