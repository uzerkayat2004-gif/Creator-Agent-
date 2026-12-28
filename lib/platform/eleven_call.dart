import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../engine/agent_controller.dart';
import '../engine/elevenlabs.dart';
import '../data/workspace.dart';
import 'call_audio.dart';
import 'voice_call.dart';

String callBriefing(Workspace ws, {String? projectId}) {
  final now = DateTime.now();
  final today = day(now);
  String? safe(String? value, {int limit = 96}) {
    final text = value?.trim() ?? '';
    if (text.isEmpty ||
        ws.containsProtectedContent(text) ||
        ws.carriesForgotten(text) ||
        RegExp(
          r'(?:https?://|www\.|[\\/]|[A-Za-z]:|[A-Fa-f0-9]{16,}|\b[A-Za-z0-9_-]{24,}\b)',
          caseSensitive: false,
        ).hasMatch(text)) {
      return null;
    }
    return text.length > limit ? '${text.substring(0, limit - 1)}…' : text;
  }

  final name = safe('${ws.profile['name'] ?? ''}', limit: 40);
  final projects = ws.active
      .where(
        (project) =>
            project['closed'] != true &&
            project['archived'] != true &&
            project['hidden'] != true &&
            project['status'] != 'archived' &&
            (projectId == null || project['id'] == projectId),
      )
      .toList();
  final activeProjectIds = projects.map((project) => project['id']).toSet();
  final tasks =
      ws.tasks.where((task) {
        if (task['done'] == true ||
            task['status'] == 'forgotten' ||
            task['hidden'] == true ||
            task['private'] == true) {
          return false;
        }
        final taskProject = task['project'] ?? task['projectId'];
        if (taskProject != null && !activeProjectIds.contains(taskProject)) {
          return false;
        }
        if (projectId != null && taskProject != projectId) return false;
        final due = task['due']?.toString();
        if (due != null && due.isNotEmpty && due.compareTo(today) > 0) {
          return false;
        }
        return safe('${task['text'] ?? task['title'] ?? ''}') != null;
      }).toList()..sort(
        (a, b) => '${a['due'] ?? '9999-99-99'}'.compareTo(
          '${b['due'] ?? '9999-99-99'}',
        ),
      );

  final lines = <String>[
    if (name != null) 'Creator: ${name.split(RegExp(r'\s+')).first}',
    'Today’s open tasks:',
    if (tasks.isEmpty) '- None due today.',
    for (final task in tasks.take(8))
      '- ${safe('${task['text'] ?? task['title']}')}${task['due'] == null ? '' : ' · due ${safe('${task['due']}', limit: 20) ?? 'today'}'}',
    'Active workspaces:',
    if (projects.isEmpty) '- None in scope.',
  ];
  for (final project in projects.take(6)) {
    final projectName = safe('${project['name'] ?? ''}');
    if (projectName == null) continue;
    final items =
        ws
            .itemsForWorkspace('${project['id']}')
            .where((item) => !item.archived && safe(item.title) != null)
            .toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final item = items.firstOrNull;
    final itemTitle = item == null ? null : safe(item.title);
    final stage = item == null
        ? null
        : safe(item.stage.replaceAll('_', ' '), limit: 32);
    lines.add(
      '- $projectName${itemTitle == null ? '' : ' · $itemTitle${stage == null ? '' : ' ($stage)'}'}',
    );
  }
  final decisions = ws.pendingApprovals
      .where((approval) {
        final approvalProject = approval['projectId'];
        if (approvalProject != null &&
            !activeProjectIds.contains(approvalProject)) {
          return false;
        }
        if (projectId != null && approvalProject != projectId) return false;
        return safe('${approval['action'] ?? ''}', limit: 32) != null &&
            safe('${approval['destination'] ?? ''}', limit: 48) != null;
      })
      .take(5)
      .toList();
  lines.add('Waiting decisions:');
  lines.addAll([
    for (final approval in decisions)
      '- ${safe('${approval['action']}', limit: 32)} · ${safe('${approval['destination']}', limit: 48)}',
  ]);
  if (decisions.isEmpty) lines.add('- None.');
  lines.add(
    ws.dailyEnabled
        ? 'The daily brief comes with the first Main Chat message of the day.'
        : 'Next scheduled brief: none scheduled.',
  );
  final result = lines.join('\n');
  return result.length <= 1500 ? result : '${result.substring(0, 1499)}…';
}

class ElevenCall extends ChangeNotifier implements CallSession {
  ElevenCall({
    required this.ctrl,
    required this.thread,
    required this.api,
    required this.audio,
    this.project,
    this.role = 0,
    this.managerRequest,
  });

  @override
  final AgentController ctrl;
  final String thread;
  final Data? project;
  final int role;
  final ElevenLabs api;
  final CallAudio audio;
  final Future<String> Function(String)? managerRequest;
  @override
  CallPhase phase = CallPhase.connecting;
  @override
  String heard = '';
  @override
  String note = '';
  WebSocket? _socket;
  StreamSubscription<dynamic>? _messages;
  bool _closed = false;
  bool _muted = false;
  bool _ready = false;
  Timer? _timeout;

  @override
  String get voiceLabel => 'ElevenLabs voice';

  void _set(CallPhase value, [String? message]) {
    if (_closed) return;
    phase = value;
    if (message != null) note = message;
    notifyListeners();
  }

  void _sendBriefing() {
    if (_closed || _socket == null) return;
    final now = DateTime.now();
    final asOf =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    _socket!.add(
      jsonEncode({
        'type': 'contextual_update',
        'text':
            'CALL BRIEFING (from the app, current as of $asOf):\n${callBriefing(ctrl.workspace, projectId: project?['id']?.toString())}',
      }),
    );
  }

  @override
  Future<void> start() async {
    _closed = false;
    _set(CallPhase.connecting, '');
    try {
      final voice = ctrl.workspace.data['voice'] as Map? ?? const {};
      final voiceId = '${voice['voiceId'] ?? ''}';
      if (voiceId.isEmpty) {
        throw const ElevenLabsException(
          'Choose an ElevenLabs voice in Settings.',
        );
      }
      final agentId = await api.ensureAgent(
        voiceId: voiceId,
        creatorName: '${ctrl.workspace.profile['name'] ?? 'there'}',
      );
      ctrl.workspace.save();
      final socket = _socket = await api.connectConversation(agentId);
      _messages = socket.listen(_receive, onError: _dropped, onDone: _dropped);
      socket.add(
        jsonEncode({
          'type': 'conversation_initiation_client_data',
          'dynamic_variables': {
            'creator_name': ctrl.workspace.profile['name'] ?? 'there',
          },
        }),
      );
      _timeout = Timer(const Duration(seconds: 15), () {
        if (!_ready) _unavailable('ElevenLabs could not be reached.');
      });
    } catch (error) {
      _unavailable(
        error is ElevenLabsException
            ? error.message
            : 'ElevenLabs could not be reached.',
      );
    }
  }

  void _receive(dynamic raw) {
    if (_closed || raw is! String) return;
    final event = jsonDecode(raw);
    if (event is! Map) return;
    switch (event['type']) {
      case 'ping':
        final ping = event['ping_event'];
        if (ping is Map) {
          _socket?.add(
            jsonEncode({'type': 'pong', 'event_id': ping['event_id']}),
          );
        }
      case 'conversation_initiation_metadata':
        final metadata = event['conversation_initiation_metadata_event'];
        if (metadata is! Map) return;
        final input = '${metadata['user_input_audio_format'] ?? ''}';
        final output = '${metadata['agent_output_audio_format'] ?? ''}';
        if (input != 'pcm_16000') {
          _unavailable('ElevenLabs requires 16 kHz input audio.');
          return;
        }
        final rate = RegExp(r'^pcm_(\d+)$').firstMatch(output);
        if (rate == null) {
          _unavailable('ElevenLabs returned an unsupported audio format.');
          return;
        }
        audio.setPlaybackRate(int.parse(rate.group(1)!));
        _sendBriefing();
        _timeout?.cancel();
        audio.startCapture(_sendAudio).then((problem) {
          if (problem != null) return _unavailable(problem);
          _ready = true;
          _set(CallPhase.listening);
        });
      case 'audio':
        final audioEvent = event['audio_event'];
        if (audioEvent is! Map) return;
        final encoded = audioEvent['audio_base_64'];
        if (encoded is String) {
          audio.play(base64Decode(encoded));
          _set(CallPhase.speaking);
        }
      case 'interruption':
        if (event['interruption_event'] is Map) {
          audio.flush();
          _set(CallPhase.listening);
        }
      case 'user_transcript':
        final transcript = event['user_transcription_event'];
        if (transcript is! Map) return;
        heard = '${transcript['user_transcript'] ?? ''}';
        _set(CallPhase.listening);
      case 'agent_response':
        final response = event['agent_response_event'];
        if (response is! Map) return;
        note = '${response['agent_response'] ?? ''}';
        notifyListeners();
      case 'client_tool_call':
        final call = event['client_tool_call'];
        if (call is Map) unawaited(_clientTool(call));
    }
  }

  void _sendAudio(Uint8List chunk) {
    if (_muted || _closed) return;
    _socket?.add(jsonEncode({'user_audio_chunk': base64Encode(chunk)}));
  }

  Future<void> _clientTool(Map call) async {
    final toolName = '${call['tool_name'] ?? call['name'] ?? ''}';
    final toolCallId = '${call['tool_call_id'] ?? call['id'] ?? ''}';
    if (toolName != 'ask_creator_manager') {
      _socket?.add(
        jsonEncode({
          'type': 'client_tool_result',
          'tool_call_id': toolCallId,
          'result': 'Unknown tool',
          'is_error': true,
        }),
      );
      _sendBriefing();
      return;
    }
    final args = call['parameters'] is Map
        ? call['parameters'] as Map
        : const {};
    _set(CallPhase.thinking);
    final result = await CallManager.ask(
      ctrl: ctrl,
      thread: thread,
      project: project,
      role: role,
      request: '${args['request'] ?? ''}',
      managerRequest: managerRequest,
    );
    if (!_closed) {
      _socket?.add(
        jsonEncode({
          'type': 'client_tool_result',
          'tool_call_id': toolCallId,
          'result': result,
          'is_error': false,
        }),
      );
      _sendBriefing();
      _set(CallPhase.listening);
    }
  }

  void _dropped([Object? error]) {
    if (_closed) return;
    _closed = true;
    unawaited(audio.close());
    phase = CallPhase.dropped;
    note = 'The call dropped. Anything you asked for keeps running.';
    notifyListeners();
  }

  void _unavailable(String message) {
    if (_closed) return;
    _closed = true;
    _timeout?.cancel();
    unawaited(audio.close());
    phase = CallPhase.unavailable;
    note = message;
    notifyListeners();
  }

  Future<void> _finishCleanup(Future<void> Function() cleanup) async {
    try {
      await cleanup().timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  @override
  Future<void> toggleMute() async {
    _muted = !_muted;
    if (_muted) {
      await audio.stopCapture();
      audio.flush();
      _set(CallPhase.muted, 'Muted. The microphone is off.');
    } else {
      final problem = await audio.startCapture(_sendAudio);
      if (problem != null) return _unavailable(problem);
      _set(CallPhase.listening);
    }
  }

  @override
  Future<void> stopSpeaking() async {
    audio.flush();
    _set(CallPhase.listening);
  }

  @override
  Future<void> end() async {
    if (_closed) {
      phase = CallPhase.ended;
      notifyListeners();
      return;
    }
    _closed = true;
    _timeout?.cancel();
    final messages = _messages;
    final socket = _socket;
    await Future.wait([
      if (messages != null) _finishCleanup(messages.cancel),
      _finishCleanup(audio.close),
      if (socket != null) _finishCleanup(socket.close),
    ]);
    phase = CallPhase.ended;
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(end());
    super.dispose();
  }
}
