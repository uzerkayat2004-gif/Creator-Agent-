import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/secret_vault.dart';
import 'package:creator_agent/engine/elevenlabs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late SecretVault vault;
  late HttpServer server;
  late Map<String, dynamic> workspaceData;
  var agentMissing = false;
  var status = 200;
  var toolCreates = 0;
  var agentCreates = 0;
  var patches = 0;
  final seenHeaders = <String>[];

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('elevenlabs-');
    vault = SecretVault('${dir.path}/vault');
    workspaceData = <String, dynamic>{};
    agentMissing = false;
    status = 200;
    toolCreates = 0;
    agentCreates = 0;
    patches = 0;
    seenHeaders.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      seenHeaders.add(request.headers.value('xi-api-key') ?? '');
      final body = await utf8.decoder.bind(request).join();
      if (request.uri.path == '/v1/user/subscription') {
        request.response.statusCode = status;
        request.response.write(
          status == 200
              ? jsonEncode({
                  'tier': 'creator',
                  'character_count': 42,
                  'character_limit': 1000,
                })
              : jsonEncode({
                  'detail': {'status': 'invalid_api_key'},
                }),
        );
      } else if (request.uri.path == '/v2/voices') {
        request.response.write(
          jsonEncode({
            'voices': [
              {
                'voice_id': 'v1',
                'name': 'Voice One',
                'labels': {'accent': 'American', 'gender': 'female'},
              },
            ],
          }),
        );
      } else if (request.uri.path == '/v1/convai/tools') {
        jsonDecode(body);
        toolCreates++;
        request.response.write(jsonEncode({'tool_id': 'tool-$toolCreates'}));
      } else if (request.uri.path == '/v1/convai/agents/create') {
        jsonDecode(body);
        agentCreates++;
        request.response.write(jsonEncode({'agent_id': 'agent-$agentCreates'}));
      } else if (request.method == 'GET' &&
          request.uri.path.startsWith('/v1/convai/agents/')) {
        if (agentMissing) {
          request.response.statusCode = HttpStatus.notFound;
          request.response.write('{}');
        } else {
          request.response.write('{}');
        }
      } else if (request.method == 'PATCH') {
        jsonDecode(body);
        patches++;
        request.response.write('{}');
      } else {
        request.response.statusCode = HttpStatus.notFound;
        request.response.write('{}');
      }
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await SecretVault.settled;
    vault.delete(ElevenLabs.keyName);
    dir.deleteSync(recursive: true);
  });

  ElevenLabs api() => ElevenLabs(
    vault,
    baseUrl: 'http://${server.address.address}:${server.port}',
    workspaceData: workspaceData,
  );

  Future<void> configure() async {
    final syntheticKey = 'sk_${List<String>.filled(24, 'A').join()}';
    await api().saveKey(syntheticKey);
  }

  test(
    'account and voices use the vaulted key and return canonical fields',
    () async {
      await configure();
      final service = api();
      expect(service.configured, isTrue);
      expect(await service.account(), {
        'ok': true,
        'tier': 'creator',
        'used': 42,
        'limit': 1000,
        'resetsAt': null,
      });
      expect(await service.voices(), [
        {
          'id': 'v1',
          'name': 'Voice One',
          'accent': 'American',
          'gender': 'female',
        },
      ]);
      expect(seenHeaders, everyElement(startsWith('sk_')));
    },
  );

  test(
    'agent and tool are reused, configuration changes patch, and 404 recreates',
    () async {
      await configure();
      final service = api();
      final first = await service.ensureAgent(
        voiceId: 'voice-a',
        creatorName: 'Creator',
      );
      expect(
        await service.ensureAgent(voiceId: 'voice-a', creatorName: 'Creator'),
        first,
      );
      expect(toolCreates, 1);
      expect(agentCreates, 1);
      await service.ensureAgent(voiceId: 'voice-b', creatorName: 'Creator');
      expect(patches, 1);
      agentMissing = true;
      await service.ensureAgent(voiceId: 'voice-b', creatorName: 'Creator');
      expect(agentCreates, 2);
      expect((workspaceData['voice'] as Map)['agent'], contains('configHash'));
      expect(jsonEncode(workspaceData), isNot(contains('sk_')));
      await service.removeKey();
      expect(service.configured, isFalse);
      expect((workspaceData['voice'] as Map).containsKey('agent'), isFalse);
    },
  );

  test('401 errors are mapped without returning response body', () async {
    await configure();
    status = HttpStatus.unauthorized;
    final response = await api().account();
    expect(response['ok'], isFalse);
    expect(response['error'], 'ElevenLabs rejected the key.');
    expect(jsonEncode(response), isNot(contains('invalid_api_key')));
  });

  test('redaction recognizes ElevenLabs key shape', () {
    final syntheticKey = 'sk_${List<String>.filled(24, 'B').join()}';
    expect(
      SecretVault.redact('diagnostic $syntheticKey'),
      'diagnostic [REDACTED_KEY]',
    );
  });
}
