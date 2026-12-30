import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:creator_agent/data/secret_vault.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/elevenlabs.dart';
import 'package:creator_agent/engine/engine.dart';
import 'package:creator_agent/platform/call_audio.dart';
import 'package:creator_agent/platform/eleven_call.dart';
import 'package:creator_agent/platform/voice_call.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingAudio implements CallAudio {
  void Function(Uint8List)? capture;
  final played = <Uint8List>[];
  final playbackRates = <int>[];
  var flushes = 0;

  @override
  Future<String?> startCapture(void Function(Uint8List) onChunk) async {
    capture = onChunk;
    return null;
  }

  @override
  Future<void> stopCapture() async => capture = null;

  @override
  void play(Uint8List pcm) => played.add(pcm);

  @override
  void flush() => flushes++;

  @override
  Future<void> close() async => capture = null;

  @override
  void setPlaybackRate(int sampleRate) => playbackRates.add(sampleRate);
}

void main() {
  late Directory dir;
  late Workspace ws;
  late AgentController ctrl;
  late SecretVault vault;
  late ElevenLabs api;
  late HttpServer server;
  late _RecordingAudio audio;
  late ElevenCall call;
  WebSocket? peer;
  final clientMessages = <Map<String, dynamic>>[];
  final toolResults = <Map<String, dynamic>>[];
  final requestPaths = <String>[];
  final heardValues = <String>[];
  final noteValues = <String>[];
  var contextCount = 0;
  var managerCalls = 0;
  var metadataSent = false;
  var contextBeforeMetadata = false;
  var failAgentCreation = false;

  Future<void> until(bool Function() ready, String reason) async {
    for (var i = 0; i < 200 && !ready(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(ready(), isTrue, reason: reason);
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('eleven-call-');
    ws = Workspace.disk(dir.path);
    ws.profile['name'] = 'Ari';
    ws.data['voice'] = {'voiceId': 'voice-test'};
    ws.createApproval(
      action: 'publish',
      destination: 'YouTube',
      contentVersion: 'v1',
      preview: 'Synthetic pending approval',
    );
    ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      engine: CreatorEngine(dataDir: dir.path),
      autoStart: false,
    );
    vault = SecretVault('${dir.path}/test-vault');
    audio = _RecordingAudio();
    contextCount = 0;
    managerCalls = 0;
    metadataSent = false;
    contextBeforeMetadata = false;
    failAgentCreation = false;
    clientMessages.clear();
    toolResults.clear();
    requestPaths.clear();
    heardValues.clear();
    noteValues.clear();
    peer = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requestPaths.add('${request.method} ${request.uri.path}');
      if (request.uri.path == '/v1/convai/conversation') {
        final socket = await WebSocketTransformer.upgrade(request);
        peer = socket;
        socket.listen((raw) {
          if (raw is! String) return;
          final value = jsonDecode(raw);
          if (value is! Map) return;
          final message = Map<String, dynamic>.from(value);
          clientMessages.add(message);
          if (message['type'] == 'pong') {
            return;
          }
          if (message['type'] == 'contextual_update') {
            if (!metadataSent) contextBeforeMetadata = true;
            contextCount++;
            if (contextCount == 1) {
              socket.add(
                jsonEncode({
                  'type': 'audio',
                  'audio_event': {
                    'audio_base_64': base64Encode([1, 2, 3]),
                  },
                }),
              );
              socket.add(
                jsonEncode({
                  'type': 'interruption',
                  'interruption_event': {'event_id': 'interrupt-1'},
                }),
              );
              socket.add(
                jsonEncode({
                  'type': 'user_transcript',
                  'user_transcription_event': {
                    'user_transcript': 'I said hello',
                  },
                }),
              );
              socket.add(
                jsonEncode({
                  'type': 'agent_response',
                  'agent_response_event': {
                    'agent_response': 'Agent says hello',
                  },
                }),
              );
              socket.add(
                jsonEncode({
                  'type': 'client_tool_call',
                  'client_tool_call': {
                    'tool_name': 'ask_creator_manager',
                    'tool_call_id': 'call-1',
                    'parameters': {'request': 'What is on my task list?'},
                  },
                }),
              );
            } else if (contextCount == 2) {
              socket.add(
                jsonEncode({
                  'type': 'client_tool_call',
                  'client_tool_call': {
                    'tool_name': 'ask_creator_manager',
                    'tool_call_id': 'call-2',
                    'parameters': {'request': 'Approve both'},
                  },
                }),
              );
            } else if (contextCount == 3) {
              unawaited(socket.close());
            }
          } else if (message['type'] == 'client_tool_result') {
            toolResults.add(message);
          } else if (message['user_audio_chunk'] != null) {
            clientMessages.add({'type': 'test-user-audio'});
          }
        });
        socket.add(
          jsonEncode({
            'type': 'conversation_initiation_metadata',
            'conversation_initiation_metadata_event': {
              'user_input_audio_format': 'pcm_16000',
              'agent_output_audio_format': 'pcm_16000',
            },
          }),
        );
        metadataSent = true;
        socket.add(
          jsonEncode({
            'type': 'ping',
            'ping_event': {'event_id': 'ping-1', 'ping_ms': 10},
          }),
        );
        return;
      }
      await utf8.decoder.bind(request).join();
      if (request.uri.path == '/v1/convai/tools') {
        request.response.write(jsonEncode({'tool_id': 'tool-test'}));
      } else if (request.uri.path == '/v1/convai/agents/create') {
        if (failAgentCreation) {
          request.response.statusCode = HttpStatus.forbidden;
          request.response.write(
            jsonEncode({
              'detail': {
                'status': 'missing_permissions',
                'message': 'missing the permission convai_write',
              },
            }),
          );
        } else {
          request.response.write(jsonEncode({'agent_id': 'agent-test'}));
        }
      } else {
        request.response.statusCode = HttpStatus.notFound;
        request.response.write('{}');
      }
      await request.response.close();
    });
    final key = 'sk_${List<String>.filled(24, 'A').join()}';
    await ElevenLabs(
      vault,
      baseUrl: 'http://${server.address.address}:${server.port}',
      workspaceData: ws.data,
    ).saveKey(key);
    api = ElevenLabs(
      vault,
      baseUrl: 'http://${server.address.address}:${server.port}',
      workspaceData: ws.data,
    );
    call = ElevenCall(
      ctrl: ctrl,
      thread: 'home',
      api: api,
      audio: audio,
      managerRequest: (request) async {
        managerCalls++;
        return 'Manager found two tasks.';
      },
    );
    call.addListener(() {
      heardValues.add(call.heard);
      noteValues.add(call.note);
    });
  });

  tearDown(() async {
    await call.end();
    await peer?.close();
    await server.close(force: true);
    await ctrl.engine.stop();
    ctrl.dispose();
    ws.dispose();
    await SecretVault.settled;
    vault.delete(ElevenLabs.keyName);
    dir.deleteSync(recursive: true);
  });

  test('injected REST and WebSocket endpoints connect locally', () async {
    final agentId = await api.ensureAgent(
      voiceId: 'voice-test',
      creatorName: 'Ari',
    );
    final socket = await api.connectConversation(agentId);
    await socket.close();
  });

  test('ending a call after a permission failure sets the phase to ended', () async {
    failAgentCreation = true;
    await call.start();
    expect(call.phase, CallPhase.unavailable);
    expect(call.note, contains('convai_write'));

    await call.end();

    expect(call.phase, CallPhase.ended);
  });

  test('call sends fresh briefings and enforces approval and audio protocol', () async {
    await call.start();
    await until(
      () => contextCount >= 1 && audio.capture != null,
      'metadata briefing/capture: ${call.phase}, ${call.note}, contexts=$contextCount, requests=$requestPaths',
    );
    audio.capture!(Uint8List.fromList([4, 5, 6]));
    await until(
      () => toolResults.length >= 2 && contextCount >= 3,
      'tool results/context updates: results=${toolResults.length}, contexts=$contextCount',
    );
    await until(
      () => call.phase == CallPhase.dropped,
      'unexpected close: ${call.phase}, ${call.note}',
    );

    final contexts = clientMessages
        .where((message) => message['type'] == 'contextual_update')
        .toList();
    expect(contexts, hasLength(3));
    expect(contexts.first['text'], contains('CALL BRIEFING'));
    expect(contextBeforeMetadata, isFalse);
    expect(
      clientMessages.any(
        (message) =>
            message['type'] == 'pong' && message['event_id'] == 'ping-1',
      ),
      isTrue,
    );
    expect(
      clientMessages.any((message) => message['type'] == 'test-user-audio'),
      isTrue,
    );
    expect(audio.played, hasLength(1));
    expect(audio.played.single, orderedEquals([1, 2, 3]));
    expect(audio.flushes, greaterThanOrEqualTo(1));
    expect(audio.playbackRates, contains(16000));
    expect(heardValues, contains('I said hello'));
    expect(noteValues, contains('Agent says hello'));
    expect(toolResults[0]['result'], 'Manager found two tasks.');
    expect(toolResults[1]['result'], CallManager.approvalRefusal);
    expect(toolResults.every((result) => result['is_error'] == false), isTrue);
    expect(managerCalls, 1);
    expect(ws.pendingApprovals, hasLength(1));
    expect(ws.pendingApprovals.single['status'], 'pending');
    for (final result in toolResults) {
      final toolResultIndex = clientMessages.indexOf(result);
      final freshBriefIndex = clientMessages.indexWhere(
        (message) =>
            message['type'] == 'contextual_update' &&
            clientMessages.indexOf(message) > toolResultIndex,
      );
      expect(toolResultIndex, greaterThanOrEqualTo(0));
      expect(freshBriefIndex, greaterThan(toolResultIndex));
    }
    expect(
      call.note,
      'The call dropped. Anything you asked for keeps running.',
    );
  });
}
