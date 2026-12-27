import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../engine/role_capabilities.dart';
import 'tool_catalog.g.dart';

typedef ToolRunner = Future<Map<String, dynamic>> Function(
  String sessionKey,
  String tool,
  Map<String, dynamic> args,
);

/// Offers the app's tools to a provider's own program over MCP.
///
/// The program does its own thinking and asks for tools here. Each chat gets a
/// secret address key, and that key alone decides who is asking, so a model
/// cannot claim another role or chat. It answers this PC only.
class ToolServer {
  ToolServer(this._run);

  static const protocolVersions = ['2025-11-25', '2025-06-18', '2025-03-26'];
  static const _maxBody = 2 * 1024 * 1024;

  final ToolRunner _run;
  final _chats = <String, ({String sessionKey, String agentId})>{};
  HttpServer? _server;

  Uri? get address => _server == null ? null : Uri.parse('http://127.0.0.1:${_server!.port}/mcp');

  Future<void> start() async {
    if (_server != null) return;
    final server = _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => unawaited(_handle(request)));
  }

  Future<void> stop() async {
    _chats.clear();
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }

  /// A key for one chat. Opening the chat again replaces its earlier key.
  String open(String sessionKey, String agentId) {
    close(sessionKey);
    final random = Random.secure();
    final token = base64Url.encode(List.generate(32, (_) => random.nextInt(256))).replaceAll('=', '');
    _chats[token] = (sessionKey: sessionKey, agentId: agentId);
    return token;
  }

  /// Ends every chat's key except those replying right now.
  void revokeAll({Set<String> except = const {}}) =>
      _chats.removeWhere((_, chat) => !except.contains(chat.sessionKey));

  void close(String sessionKey) => _chats.removeWhere((_, chat) => chat.sessionKey == sessionKey);

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    Future<void> reply(int status, [Object? body]) async {
      response.statusCode = status;
      if (body != null) {
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode(body));
      }
      await response.close();
    }

    try {
      // Web pages send Origin or another host name; provider programs do not.
      final host = request.headers.host;
      if (request.headers.value('origin') != null || (host != '127.0.0.1' && host != 'localhost')) {
        return await reply(HttpStatus.forbidden);
      }
      if (request.uri.path != '/mcp') return await reply(HttpStatus.notFound);
      final auth = request.headers.value(HttpHeaders.authorizationHeader) ?? '';
      final token = auth.startsWith('Bearer ') ? auth.substring(7) : '';
      final chat = _chats[token];
      if (chat == null) return await reply(HttpStatus.unauthorized);
      if (request.method != 'POST') return await reply(HttpStatus.methodNotAllowed);

      final bytes = BytesBuilder(copy: false);
      await for (final part in request) {
        bytes.add(part);
        if (bytes.length > _maxBody) return await reply(HttpStatus.requestEntityTooLarge);
      }
      final Object? message;
      try {
        message = jsonDecode(utf8.decode(bytes.takeBytes()));
      } on FormatException {
        return await reply(HttpStatus.badRequest, _error(null, -32700, 'Invalid JSON.'));
      }
      if (message is! Map || message['jsonrpc'] != '2.0' || message['method'] is! String) {
        return await reply(HttpStatus.badRequest, _error(null, -32600, 'Invalid request.'));
      }
      // The key may have been ended while the request was being read.
      if (!_chats.containsKey(token)) return await reply(HttpStatus.unauthorized);
      if (!message.containsKey('id')) return await reply(HttpStatus.accepted);
      await reply(HttpStatus.ok, await _answer(chat, message));
    } catch (_) {
      try {
        await reply(HttpStatus.internalServerError);
      } catch (_) {
        // The program closed the connection first.
      }
    }
  }

  static Map<String, Object?> _error(Object? id, int code, String message) => {
    'jsonrpc': '2.0',
    'id': id,
    'error': {'code': code, 'message': message},
  };

  Future<Map<String, Object?>> _answer(({String sessionKey, String agentId}) chat, Map message) async {
    final id = message['id'];
    final params = message['params'] is Map ? message['params'] as Map : const {};
    Map<String, Object?> ok(Object result) => {'jsonrpc': '2.0', 'id': id, 'result': result};
    switch (message['method']) {
      case 'initialize':
        final asked = params['protocolVersion'];
        return ok({
          'protocolVersion': protocolVersions.contains(asked) ? asked : protocolVersions.first,
          'capabilities': {'tools': <String, Object>{}},
          'serverInfo': {'name': 'creator-agent', 'version': toolContractVersion},
        });
      case 'ping':
        return ok(<String, Object>{});
      case 'tools/list':
        return ok({
          'tools': [
            for (final t in toolCatalog.values)
              if (canRoleUseTool(chat.agentId, t.id))
                {
                  'name': t.id,
                  'title': t.label,
                  'description': t.description,
                  'inputSchema': t.input,
                  'annotations': {'readOnlyHint': !t.changes},
                },
          ],
        });
      case 'tools/call':
        final name = params['name'], args = params['arguments'] ?? const <String, dynamic>{};
        if (name is! String || args is! Map) return _error(id, -32602, 'Invalid tool call.');
        Map<String, dynamic> result;
        try {
          result = await _run(chat.sessionKey, name, Map<String, dynamic>.from(args));
        } catch (_) {
          result = {
            'ok': false,
            'outcomeUnknown': true,
            'error': 'Tool interrupted. Check its state before retrying.',
          };
        }
        return ok({
          'content': [
            {'type': 'text', 'text': jsonEncode(result)},
          ],
          'isError': result['ok'] != true,
        });
      default:
        return _error(id, -32601, 'Unknown method.');
    }
  }
}
