import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/secret_vault.dart';
import 'package:creator_agent/engine/elevenlabs.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late SecretVault vault;
  late HttpServer server;
  late Map<String, dynamic> workspaceData;
  var agentMissing = false;
  var voicesStatus = HttpStatus.ok;
  var subscriptionStatus = HttpStatus.ok;
  var voicesErrorBody = '';
  var subscriptionErrorBody = '';
  var toolCreates = 0;
  var toolPatches = 0;
  var agentCreates = 0;
  var patches = 0;
  var listedTools = <Map<String, dynamic>>[];
  var toolPatchStatus = HttpStatus.ok;
  var agentCreateStatus = HttpStatus.ok;
  var agentCreateErrorBody = '{}';
  final agentBodies = <Map<String, dynamic>>[];
  final toolPatchBodies = <Map<String, dynamic>>[];
  final seenHeaders = <String>[];
  final requestPaths = <String>[];

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('elevenlabs-');
    vault = SecretVault('${dir.path}/vault');
    workspaceData = <String, dynamic>{};
    agentMissing = false;
    voicesStatus = HttpStatus.ok;
    subscriptionStatus = HttpStatus.ok;
    voicesErrorBody = jsonEncode({
      'detail': {'status': 'invalid_api_key'},
    });
    subscriptionErrorBody = jsonEncode({
      'detail': {'status': 'invalid_api_key'},
    });
    toolCreates = 0;
    toolPatches = 0;
    agentCreates = 0;
    patches = 0;
    listedTools = [];
    toolPatchStatus = HttpStatus.ok;
    agentCreateStatus = HttpStatus.ok;
    agentCreateErrorBody = '{}';
    agentBodies.clear();
    toolPatchBodies.clear();
    seenHeaders.clear();
    requestPaths.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      seenHeaders.add(request.headers.value('xi-api-key') ?? '');
      requestPaths.add(
        '${request.uri.path}${request.uri.hasQuery ? '?${request.uri.query}' : ''}',
      );
      final body = await utf8.decoder.bind(request).join();
      if (request.uri.path == '/v1/user/subscription') {
        request.response.statusCode = subscriptionStatus;
        request.response.write(
          subscriptionStatus == HttpStatus.ok
              ? jsonEncode({
                  'tier': 'creator',
                  'character_count': 42,
                  'character_limit': 1000,
                })
              : subscriptionErrorBody,
        );
      } else if (request.uri.path == '/v2/voices') {
        request.response.statusCode = voicesStatus;
        request.response.write(
          voicesStatus == HttpStatus.ok
              ? jsonEncode({
                  'voices': [
                    {
                      'voice_id': 'v1',
                      'name': 'Voice One',
                      'labels': {'accent': 'American', 'gender': 'female'},
                    },
                  ],
                })
              : voicesErrorBody,
        );
      } else if (request.uri.path == '/v1/convai/tools' &&
          request.method == 'GET') {
        request.response.write(jsonEncode({'tools': listedTools}));
      } else if (request.uri.path == '/v1/convai/tools' &&
          request.method == 'POST') {
        jsonDecode(body);
        toolCreates++;
        request.response.write(jsonEncode({'tool_id': 'tool-$toolCreates'}));
      } else if (request.uri.path.startsWith('/v1/convai/tools/') &&
          request.method == 'PATCH') {
        toolPatchBodies.add(Map<String, dynamic>.from(jsonDecode(body) as Map));
        toolPatches++;
        request.response.statusCode = toolPatchStatus;
        request.response.write('{}');
      } else if (request.uri.path == '/v1/convai/agents/create') {
        agentBodies.add(
          Map<String, dynamic>.from(jsonDecode(body) as Map),
        );
        agentCreates++;
        request.response.statusCode = agentCreateStatus;
        request.response.write(
          agentCreateStatus == HttpStatus.ok
              ? jsonEncode({'agent_id': 'agent-$agentCreates'})
              : agentCreateErrorBody,
        );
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
      final callConfig =
          agentBodies.first['conversation_config'] as Map<String, dynamic>;
      expect((callConfig['tts'] as Map)['model_id'], 'eleven_flash_v2');
      await service.ensureAgent(voiceId: 'voice-b', creatorName: 'Creator');
      expect(patches, 1);
      agentMissing = true;
      await service.ensureAgent(voiceId: 'voice-b', creatorName: 'Creator');
      expect(agentCreates, 2);
      expect(toolCreates, 1);
      expect((workspaceData['voice'] as Map)['agent'], contains('configHash'));
      expect(jsonEncode(workspaceData), isNot(contains('sk_')));
      await service.removeKey();
      expect(service.configured, isFalse);
      expect((workspaceData['voice'] as Map).containsKey('agent'), isFalse);
    },
  );

  test('a changed call prompt patches an existing agent', () async {
    await configure();
    final oldPrompt = ElevenLabs.prompt.replaceFirst(
      'Call ask_creator_manager immediately whenever the rules above require it. Never ask the creator for permission to check or whether to ask the manager. One short filler such as "One sec." is fine. Then say the manager\'s answer in natural spoken form, without reading out links, file paths, IDs or markdown.',
      'Before calling it, say a short phrase such as "One moment, checking." Then say the manager\'s answer in natural spoken form, without reading out links, file paths, IDs or markdown.',
    );
    final oldHash = sha256
        .convert(
          utf8.encode(
            '$oldPrompt\nvoice-a\neleven_flash_v2\n${jsonEncode(ElevenLabs.toolConfig)}',
          ),
        )
        .toString();
    workspaceData['voice'] = {
      'agent': {
        'agentId': 'existing-agent',
        'toolId': 'existing-tool',
        'configHash': oldHash,
      },
    };

    await api().ensureAgent(voiceId: 'voice-a', creatorName: 'Creator');

    expect(patches, 1);
    expect(
      (workspaceData['voice'] as Map)['agent']['configHash'],
      isNot(oldHash),
    );
  });

  test('listed client tool is patched and reused without another POST', () async {
    await configure();
    listedTools = [
      {
        'tool_id': 'listed-tool',
        'tool_config': {'name': 'ask_creator_manager'},
      },
    ];

    final agentId = await api().ensureAgent(
      voiceId: 'voice-a',
      creatorName: 'Creator',
    );

    expect(agentId, 'agent-1');
    expect(toolCreates, 0);
    expect(toolPatches, 1);
    expect(
      (toolPatchBodies.single['tool_config'] as Map)['name'],
      'ask_creator_manager',
    );
    expect(agentCreates, 1);
    expect(
      ((agentBodies.single['conversation_config'] as Map)['agent'] as Map)['prompt']
          ['tool_ids'],
      ['listed-tool'],
    );
    expect((workspaceData['voice'] as Map)['agent']['toolId'], 'listed-tool');
  });

  test('a listed tool that returns 404 on PATCH falls back to POST', () async {
    await configure();
    listedTools = [
      {
        'tool_id': 'stale-tool',
        'tool_config': {'name': 'ask_creator_manager'},
      },
    ];
    toolPatchStatus = HttpStatus.notFound;

    await api().ensureAgent(voiceId: 'voice-a', creatorName: 'Creator');

    expect(toolPatches, 1);
    expect(toolCreates, 1);
    expect((workspaceData['voice'] as Map)['agent']['toolId'], 'tool-1');
  });

  test('tool ID is persisted before agent creation and reused on retry', () async {
    await configure();
    agentCreateStatus = HttpStatus.internalServerError;

    await expectLater(
      api().ensureAgent(voiceId: 'voice-a', creatorName: 'Creator'),
      throwsA(isA<ElevenLabsException>()),
    );
    expect(toolCreates, 1);
    expect((workspaceData['voice'] as Map)['agent'], {'toolId': 'tool-1'});

    agentCreateStatus = HttpStatus.ok;
    await api().ensureAgent(voiceId: 'voice-a', creatorName: 'Creator');

    expect(toolCreates, 1);
    expect(agentCreates, 2);
    expect((workspaceData['voice'] as Map)['agent']['toolId'], 'tool-1');
  });

  test('call setup validation errors show the API detail message', () async {
    await configure();
    agentCreateStatus = HttpStatus.badRequest;
    agentCreateErrorBody = jsonEncode({
      'detail': {
        'type': 'validation_error',
        'code': 'invalid_parameters',
        'message':
            'Invalid conversation config: English Agents must use turbo or flash v2.',
      },
    });

    await expectLater(
      api().ensureAgent(voiceId: 'voice-a', creatorName: 'Creator'),
      throwsA(
        isA<ElevenLabsException>().having(
          (error) => error.message,
          'message',
          'ElevenLabs rejected the call setup: Invalid conversation config: English Agents must use turbo or flash v2.',
        ),
      ),
    );
    expect(toolCreates, 1);
    expect((workspaceData['voice'] as Map)['agent'], {'toolId': 'tool-1'});
  });

  test('401 errors are mapped without returning response body', () async {
    await configure();
    subscriptionStatus = HttpStatus.unauthorized;
    final response = await api().account();
    expect(response['ok'], isFalse);
    expect(response['error'], 'ElevenLabs rejected the key.');
    expect(jsonEncode(response), isNot(contains('invalid_api_key')));
  });

  test(
    'a key ID is rejected locally without saving or making requests',
    () async {
      final result = await api().validateKey(
        List<String>.filled(64, 'a').join(),
      );
      expect(result, {
        'ok': false,
        'error': "That is the key's ID; paste the key that starts with sk_.",
      });
      expect(vault.read(ElevenLabs.keyName), isNull);
      expect(requestPaths, isEmpty);
    },
  );

  test('missing voices permission rejects the key without saving', () async {
    voicesStatus = HttpStatus.forbidden;
    voicesErrorBody = jsonEncode({
      'detail': {
        'status': 'missing_permissions',
        'message': 'missing permission voices_read',
      },
    });
    final result = await api().validateKey(
      'sk_${List<String>.filled(24, 'A').join()}',
    );
    expect(result['ok'], isFalse);
    expect(
      result['error'],
      'This ElevenLabs key is missing the voices_read permission. In ElevenLabs → API keys, edit the key and allow Text to Speech, Voices, User (read) and ElevenLabs Agents, or turn off key restrictions.',
    );
    expect(vault.read(ElevenLabs.keyName), isNull);
    expect(requestPaths, ['/v2/voices?page_size=100']);
  });

  test('missing User read access is optional after voices validate', () async {
    subscriptionStatus = HttpStatus.forbidden;
    subscriptionErrorBody = jsonEncode({
      'detail': {
        'status': 'missing_permissions',
        'message': 'missing the permission user_read',
      },
    });
    final result = await api().validateKey(
      'sk_${List<String>.filled(24, 'A').join()}',
    );
    expect(result['ok'], isTrue);
    expect(result['account'], isNull);
    expect(
      result['note'],
      'Credits are hidden because the key has no User read access.',
    );
    expect(result['voices'], hasLength(1));
    expect((result['voices'] as List).single['name'], 'Voice One');
    expect(vault.read(ElevenLabs.keyName), isNull);
    expect(requestPaths, ['/v2/voices?page_size=100', '/v1/user/subscription']);
  });

  test('invalid API key is rejected and not saved', () async {
    voicesStatus = HttpStatus.unauthorized;
    final result = await api().validateKey(
      'sk_${List<String>.filled(24, 'A').join()}',
    );
    expect(result['ok'], isFalse);
    expect(result['error'], 'ElevenLabs rejected the key.');
    expect(vault.read(ElevenLabs.keyName), isNull);
  });

  test('valid key is saved only after successful validation', () async {
    const key = 'sk_AAA-BBB_CCCDDDEEEFFF123456';
    final result = await api().validateKey(key);
    expect(result['ok'], isTrue);
    expect(vault.read(ElevenLabs.keyName), isNull);
    await api().saveKey(key);
    expect(vault.read(ElevenLabs.keyName), key);
    expect(seenHeaders, everyElement(key));
  });

  test('redaction recognizes ElevenLabs key shape', () {
    final syntheticKey = 'sk_${List<String>.filled(24, 'B').join()}';
    expect(
      SecretVault.redact('diagnostic $syntheticKey'),
      'diagnostic [REDACTED_KEY]',
    );
  });
}
