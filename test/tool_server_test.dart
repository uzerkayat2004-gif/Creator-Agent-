import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/engine/role_capabilities.dart';
import 'package:creator_agent/tools/tool_server.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late ToolServer server;
  final ran = <(String, String, Map)>[];
  setUp(() async {
    ran.clear();
    server = ToolServer((session, tool, args) async {
      if (tool == 'ca_get_brief') throw StateError('broken');
      ran.add((session, tool, args));
      return {'ok': tool != 'ca_web_fetch', 'echo': args};
    });
    await server.start();
  });
  tearDown(() => server.stop());

  Future<(int, dynamic)> post(Object body, {String? token, Map<String, String> headers = const {}}) async {
    final client = HttpClient();
    final request = await client.postUrl(server.address!);
    if (token != null) request.headers.set('authorization', 'Bearer $token');
    headers.forEach(request.headers.set);
    request.write(body is String ? body : jsonEncode(body));
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    client.close();
    return (response.statusCode, text.isEmpty ? null : jsonDecode(text));
  }

  Map<String, Object> call(String method, [Map params = const {}]) =>
      {'jsonrpc': '2.0', 'id': 1, 'method': method, 'params': params};

  test('Only a chat with its own current key gets in', () async {
    final old = server.open('chat-a', 'researcher');
    final token = server.open('chat-a', 'researcher');
    expect((await post(call('ping'))).$1, 401);
    expect((await post(call('ping'), token: 'guess')).$1, 401);
    expect((await post(call('ping'), token: old)).$1, 401);
    expect((await post(call('ping'), token: token)).$1, 200);
    expect((await post(call('ping'), token: token, headers: {'origin': 'https://evil.example'})).$1, 403);
    expect((await post(call('ping'), token: token, headers: {'host': 'evil.example'})).$1, 403);
    server.close('chat-a');
    expect((await post(call('ping'), token: token)).$1, 401);
  });

  test('A role sees only its own tools', () async {
    final token = server.open('chat-a', 'researcher');
    final (_, hello) = await post(call('initialize', {'protocolVersion': '2025-06-18'}), token: token);
    expect(hello['result']['protocolVersion'], '2025-06-18');
    expect((await post({'jsonrpc': '2.0', 'method': 'notifications/initialized'}, token: token)).$1, 202);
    final (_, list) = await post(call('tools/list'), token: token);
    final tools = (list['result']['tools'] as List).cast<Map>();
    expect(tools.map((t) => t['name']).toSet(), roleToolAllowlist['researcher']!.toSet());
    expect(tools.first['inputSchema']['type'], 'object');
  });

  test('A call runs as the chat that owns the key, whatever the model claims', () async {
    final token = server.open('chat-a', 'researcher');
    final (_, done) = await post(
      call('tools/call', {'name': 'ca_web_search', 'arguments': {'query': 'rome'}, 'sessionKey': 'home'}),
      token: token,
    );
    expect(ran.single.$1, 'chat-a');
    expect(done['result']['isError'], isFalse);
    final (_, failed) = await post(call('tools/call', {'name': 'ca_web_fetch'}), token: token);
    expect(failed['result']['isError'], isTrue);
    final (_, broken) = await post(call('tools/call', {'name': 'ca_get_brief'}), token: token);
    expect(broken['result']['content'].single['text'], contains('outcomeUnknown'));
  });

  test('Reopening a chat rejects its old tool key and runs once with the new one', () async {
    final old = server.open('chat-a', 'researcher');
    final current = server.open('chat-a', 'researcher');
    final request = call('tools/call', {
      'name': 'ca_web_search',
      'arguments': {'query': 'rome'},
      'sessionKey': 'claimed-by-the-model',
    });

    expect((await post(request, token: old)).$1, 401);
    expect(ran, isEmpty);

    final (status, response) = await post(request, token: current);
    expect(status, 200);
    expect(response['result']['isError'], isFalse);
    expect(ran, hasLength(1));
    expect(ran.single.$1, 'chat-a');
    expect(ran.single.$2, 'ca_web_search');
  });

  test('Broken requests run nothing', () async {
    final token = server.open('chat-a', 'researcher');
    expect((await post('{', token: token)).$1, 400);
    expect((await post([call('ping')], token: token)).$1, 400);
    expect((await post('"${'x' * (2 * 1024 * 1024)}"', token: token)).$1, 413);
    expect((await post(call('tools/call', {'name': 4}), token: token)).$2['error']['code'], -32602);
    expect((await post(call('shell/run'), token: token)).$2['error']['code'], -32601);
    expect(ran, isEmpty);
  });
}
