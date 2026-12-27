import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../data/secret_vault.dart';
import '../data/workspace.dart';

typedef ElevenLabsTransport =
    Future<(int, String)> Function(
      String method,
      Uri url,
      String key,
      Object? body,
    );

class ElevenLabs {
  ElevenLabs(
    this.vault, {
    String? baseUrl,
    this.workspaceData,
    this.transport,
  })
    : _baseUrl = Uri.parse(baseUrl ?? 'https://api.elevenlabs.io');

  static const keyName = 'elevenlabs-api-key';
  static const _callModelId = 'eleven_flash_v2';
  static const prompt = '''You are the voice of the creator's Creator Agent manager on a live call. You only handle the conversation: listening, short spoken replies, and asking the manager.
At the start of the call, and after the manager does something, you receive a CALL BRIEFING from the app with the creator's current tasks, active projects, open items and waiting decisions. You may answer simple questions directly from the latest briefing, and only with what it says.
For anything not in the briefing, and for anything about project details, drafts, videos, channels, memory, accounts, results, or any request to do, change, research, create or check something, call ask_creator_manager with the creator's request in their own words. Do not answer those from your own knowledge.
Call ask_creator_manager immediately whenever the rules above require it. Never ask the creator for permission to check or whether to ask the manager. One short filler such as "One sec." is fine. Then say the manager's answer in natural spoken form, without reading out links, file paths, IDs or markdown.
If the manager says something is waiting or will finish later, say so plainly. Never claim that something was posted, sent, scheduled, approved or done unless the manager said so.
You cannot approve, publish, post, send, pay or delete anything. If the creator asks you to approve, tell them to open that decision in the app.
Keep replies short: one to three sentences. If you did not understand, ask once.''';

  static const toolConfig = <String, dynamic>{
    'type': 'client',
    'name': 'ask_creator_manager',
    'description': "Ask the creator's own Creator Agent manager. Use for anything about the creator's projects, tasks, schedule, drafts, videos, memory, accounts, results, or any request to do work.",
    'expects_response': true,
    'response_timeout_secs': 120,
    'parameters': {
      'type': 'object',
      'properties': {
        'request': {
          'type': 'string',
          'description': "The creator's request in their own words, with any detail they gave.",
        },
      },
      'required': ['request'],
    },
  };

  final SecretVault vault;
  final Map<String, dynamic>? workspaceData;
  final ElevenLabsTransport? transport;
  final Uri _baseUrl;

  String? get _apiKey {
    final value = vault.read(keyName);
    return value == null || value.isEmpty ? null : value;
  }

  bool get configured => _apiKey != null;

  Future<Data> validateKey(String key) async {
    final value = key.trim();
    final formatError = _formatKeyError(value);
    if (formatError != null) {
      return {'ok': false, 'error': formatError};
    }
    try {
      final availableVoices = await voices(keyOverride: value);
      final subscription = await account(keyOverride: value);
      final subscriptionError = '${subscription['error'] ?? ''}';
      final missingUserPermission = subscriptionError.contains(
        'missing the user_read permission',
      );
      return {
        'ok': true,
        'voices': availableVoices,
        'account': subscription['ok'] == true ? subscription : null,
        if (subscription['ok'] != true)
          'note': missingUserPermission
              ? 'Credits are hidden because the key has no User read access.'
              : subscriptionError,
      };
    } on FormatException catch (e) {
      return {'ok': false, 'error': e.message};
    } on ElevenLabsException catch (e) {
      return {'ok': false, 'error': e.message};
    } catch (e) {
      return {'ok': false, 'error': _displayError(e)};
    }
  }

  Future<void> saveKey(String key) async {
    final value = key.trim();
    final formatError = _formatKeyError(value);
    if (formatError != null) {
      throw FormatException(formatError);
    }
    vault.write(keyName, value);
    await SecretVault.settled;
  }

  static String? _formatKeyError(String value) {
    if (RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(value)) {
      return "That is the key's ID; paste the key that starts with sk_.";
    }
    if (!RegExp(r'^sk_[A-Za-z0-9_-]{20,}$').hasMatch(value)) {
      return 'Paste the ElevenLabs API key that starts with sk_.';
    }
    return null;
  }

  static String _displayError(Object error) {
    if (error is FormatException) {
      return error.message;
    }
    if (error is ElevenLabsException) {
      return error.message;
    }
    if (error is SocketException ||
        error is HttpException ||
        error is TimeoutException ||
        error is HandshakeException) {
      return 'ElevenLabs could not be reached.';
    }
    return error.toString();
  }

  Future<void> removeKey() async {
    vault.delete(keyName);
    await SecretVault.settled;
    _voiceData?.remove('agent');
  }

  Map<String, dynamic>? get _voiceData {
    final data = workspaceData;
    if (data == null) return null;
    final current = data['voice'];
    if (current is Map) {
      final copied = Map<String, dynamic>.from(current);
      data['voice'] = copied;
      return copied;
    }
    final created = <String, dynamic>{};
    data['voice'] = created;
    return created;
  }

  Future<Data> account({String? keyOverride}) async {
    try {
      final response = await _request(
        'GET',
        '/v1/user/subscription',
        keyOverride: keyOverride,
      );
      if (response.status != HttpStatus.ok) {
        return {
          'ok': false,
          'error': _mappedError(response.status, response.body),
        };
      }
      final json = _decode(response.body);
      return {
        'ok': true,
        'tier': json['tier'],
        'used': json['character_count'],
        'limit': json['character_limit'],
        'resetsAt': json['next_character_count_reset_unix'],
      };
    } catch (e) {
      return {'ok': false, 'error': _displayError(e)};
    }
  }

  Future<List<Data>> voices({String? keyOverride}) async {
    final response = await _request(
      'GET',
      '/v2/voices?page_size=100',
      keyOverride: keyOverride,
    );
    if (response.status != HttpStatus.ok) {
      throw ElevenLabsException(_mappedError(response.status, response.body));
    }
    final items = _decode(response.body)['voices'];
    if (items is! List) return const [];
    return [
      for (final item in items.whereType<Map>())
        {
          'id': item['voice_id'],
          'name': item['name'],
          'accent': item['labels'] is Map ? item['labels']['accent'] : null,
          'gender': item['labels'] is Map ? item['labels']['gender'] : null,
        },
    ];
  }

  Future<String> ensureAgent({
    required String voiceId,
    required String creatorName,
  }) async {
    final voice = _voiceData;
    if (voice == null) {
      throw StateError('Workspace data is required for live voice.');
    }
    final hash = sha256
        .convert(
          utf8.encode(
            '$prompt\n$voiceId\n$_callModelId\n${jsonEncode(toolConfig)}',
          ),
        )
        .toString();
    final existing = voice['agent'];
    var toolId = existing is Map ? existing['toolId']?.toString() : null;
    var agentId = existing is Map ? existing['agentId']?.toString() : null;
    final oldHash = existing is Map ? existing['configHash']?.toString() : null;

    if (toolId != null &&
        toolId.isNotEmpty &&
        agentId != null &&
        agentId.isNotEmpty) {
      final found = await _request('GET', '/v1/convai/agents/$agentId');
      if (found.status == HttpStatus.notFound) {
        return _createAgent(voice, voiceId, creatorName, hash);
      }
      if (found.status < 200 || found.status >= 300) {
        throw ElevenLabsException(_mappedError(found.status, found.body));
      }
      if (oldHash == hash) return agentId;
      final body = _agentBody(voiceId, creatorName, toolId);
      final updated = await _request(
        'PATCH',
        '/v1/convai/agents/$agentId',
        body: body,
      );
      if (updated.status == HttpStatus.notFound) {
        return _createAgent(voice, voiceId, creatorName, hash);
      }
      if (updated.status < 200 || updated.status >= 300) {
        throw ElevenLabsException(_mappedError(updated.status, updated.body));
      }
      voice['agent'] = {
        'agentId': agentId,
        'toolId': toolId,
        'configHash': hash,
      };
      return agentId;
    }
    return _createAgent(voice, voiceId, creatorName, hash);
  }

  Future<String> _createAgent(
    Map<String, dynamic> voice,
    String voiceId,
    String creatorName,
    String hash,
  ) async {
    var toolId = voice['agent'] is Map
        ? (voice['agent'] as Map)['toolId']?.toString()
        : null;
    if (toolId == null || toolId.isEmpty) {
      toolId = await _listedToolId();
    }
    if (toolId == null || toolId.isEmpty) {
      final toolResponse = await _request(
        'POST',
        '/v1/convai/tools',
        body: {'tool_config': toolConfig},
      );
      if (toolResponse.status < 200 || toolResponse.status >= 300) {
        throw ElevenLabsException(
          _mappedError(toolResponse.status, toolResponse.body),
        );
      }
      final toolJson = _decode(toolResponse.body);
      toolId = (toolJson['tool_id'] ?? toolJson['id'])?.toString();
    }
    if (toolId == null || toolId.isEmpty) {
      throw const ElevenLabsException(
        'ElevenLabs did not return a client tool ID.',
      );
    }
    voice['agent'] = {'toolId': toolId};
    final agentResponse = await _request(
      'POST',
      '/v1/convai/agents/create',
      body: _agentBody(voiceId, creatorName, toolId),
    );
    if (agentResponse.status < 200 || agentResponse.status >= 300) {
      throw ElevenLabsException(
        _mappedError(agentResponse.status, agentResponse.body),
      );
    }
    final agentJson = _decode(agentResponse.body);
    final agentId = (agentJson['agent_id'] ?? agentJson['id'])?.toString();
    if (agentId == null || agentId.isEmpty) {
      throw const ElevenLabsException('ElevenLabs did not return an agent ID.');
    }
    voice['agent'] = {'agentId': agentId, 'toolId': toolId, 'configHash': hash};
    return agentId;
  }

  Future<String?> _listedToolId() async {
    final response = await _request('GET', '/v1/convai/tools');
    if (response.status < 200 || response.status >= 300) {
      throw ElevenLabsException(_mappedError(response.status, response.body));
    }
    final tools = _decode(response.body)['tools'];
    if (tools is! List) return null;
    for (final tool in tools.whereType<Map>()) {
      final config = tool['tool_config'];
      if (config is! Map || config['name'] != 'ask_creator_manager') continue;
      final id = (tool['tool_id'] ?? tool['id'])?.toString();
      if (id == null || id.isEmpty) continue;
      final updated = await _request(
        'PATCH',
        '/v1/convai/tools/$id',
        body: {'tool_config': toolConfig},
      );
      if (updated.status == HttpStatus.notFound) return null;
      if (updated.status < 200 || updated.status >= 300) {
        throw ElevenLabsException(_mappedError(updated.status, updated.body));
      }
      return id;
    }
    return null;
  }

  Map<String, dynamic> _agentBody(
    String voiceId,
    String creatorName,
    String toolId,
  ) => {
    'name': 'Creator Agent live call',
    'tags': ['creator-agent'],
    'conversation_config': {
      'agent': {
        'first_message': 'Hi {{creator_name}}, what do you need?',
        'language': 'en',
        'prompt': {
          'prompt': prompt,
          'tool_ids': [toolId],
        },
      },
      'tts': {
        'voice_id': voiceId,
        'model_id': _callModelId,
        'agent_output_audio_format': 'pcm_16000',
      },
      'asr': {'user_input_audio_format': 'pcm_16000'},
    },
  };

  Future<WebSocket> connectConversation(String agentId) async {
    final key = _apiKey;
    if (key == null) {
      throw const ElevenLabsException('ElevenLabs key is not set up.');
    }
    final uri = _baseUrl.replace(
      scheme: _baseUrl.scheme == 'http' ? 'ws' : 'wss',
      path: '/v1/convai/conversation',
      queryParameters: {'agent_id': agentId},
    );
    return WebSocket.connect(uri.toString(), headers: {'xi-api-key': key});
  }

  Future<_ApiResponse> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    String? keyOverride,
  }) async {
    final key = keyOverride ?? _apiKey;
    if (key == null) {
      throw const ElevenLabsException('ElevenLabs key is not set up.');
    }
    final transport = this.transport;
    if (transport != null) {
      final response = await transport(
        method,
        _baseUrl.resolve(path),
        key,
        body,
      ).timeout(const Duration(seconds: 30));
      return _ApiResponse(response.$1, response.$2);
    }
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 15);
    try {
      return await (() async {
        final request = await client.openUrl(method, _baseUrl.resolve(path));
        request.headers.set('xi-api-key', key);
        if (body != null) {
          request.headers.contentType = ContentType.json;
          request.write(jsonEncode(body));
        }
        final response = await request.close();
        return _ApiResponse(
          response.statusCode,
          await utf8.decoder.bind(response).join(),
        );
      })().timeout(const Duration(seconds: 30));
    } finally {
      client.close(force: true);
    }
  }

  static Data _decode(String body) {
    final decoded = jsonDecode(body);
    return decoded is Map
        ? Map<String, dynamic>.from(decoded)
        : <String, dynamic>{};
  }

  static String _mappedError(int status, String body) {
    final normalized = body.toLowerCase();
    if ((status == HttpStatus.unauthorized ||
            status == HttpStatus.forbidden) &&
        (normalized.contains('missing_permissions') ||
            normalized.contains('missing the permission') ||
            normalized.contains('missing permission'))) {
      final permission = _missingPermissionName(body) ?? 'required';
      return 'This ElevenLabs key is missing the $permission permission. In ElevenLabs → API keys, edit the key and allow Text to Speech, Voices, User (read) and ElevenLabs Agents, or turn off key restrictions.';
    }
    if (status == HttpStatus.badRequest ||
        status == HttpStatus.unprocessableEntity) {
      final decoded = _decodeSafely(body);
      final detail = decoded['detail'];
      final error = detail is Map ? detail : decoded;
      final type = '${error['type'] ?? ''}'.toLowerCase();
      final code = '${error['code'] ?? decoded['code'] ?? ''}'.toLowerCase();
      if (type == 'validation_error' || code == 'invalid_parameters') {
        final message = '${error['message'] ?? decoded['message'] ?? ''}';
        return "ElevenLabs rejected the call setup: ${message.isEmpty ? 'Invalid conversation configuration.' : message}";
      }
    }
    if (normalized.contains('api_key_id_used_as_api_key')) {
      return "That is the key's ID; paste the key that starts with sk_.";
    }
    if (status == HttpStatus.unauthorized ||
        normalized.contains('invalid_api_key')) {
      return 'ElevenLabs rejected the key.';
    }
    if (status == HttpStatus.tooManyRequests) {
      return 'ElevenLabs is busy; try again shortly.';
    }
    if (RegExp(r'\b(?:quota|credits?)\b').hasMatch(normalized)) {
      return 'ElevenLabs credits are used up.';
    }
    return 'ElevenLabs returned an unexpected response.';
  }

  static Data _decodeSafely(String body) {
    try {
      return _decode(body);
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  static String? _missingPermissionName(String body) {
    final match = RegExp(
      r'permission[s]?\s+([a-z_]+)',
      caseSensitive: false,
    ).firstMatch(body);
    if (match != null) {
      return match.group(1)?.toLowerCase();
    }
    return RegExp(
      r'(?:missing_permissions|requested_permissions)[^a-z]+([a-z_]+)',
      caseSensitive: false,
    ).firstMatch(body)?.group(1)?.toLowerCase();
  }
}

class ElevenLabsException implements Exception {
  const ElevenLabsException(this.message);
  final String message;

  @override
  String toString() => message;
}

class _ApiResponse {
  const _ApiResponse(this.status, this.body);
  final int status;
  final String body;
}
