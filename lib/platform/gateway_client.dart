import 'dart:convert';
import 'dart:io';

import '../data/secret_vault.dart';

/// HTTPS client for the owner-run gateway. The app stores only an install token.
class GatewayClient {
  GatewayClient({required this.vault, this.baseUrl});

  final SecretVault vault;
  final String? baseUrl;

  String? get url {
    final configured = (baseUrl ?? vault.read('gateway-url') ?? Platform.environment['CREATOR_AGENT_GATEWAY_URL'] ?? '')
        .trim();
    return configured.isEmpty ? null : configured.replaceAll(RegExp(r'/$'), '');
  }

  bool get configured => url != null;

  Future<Map<String, dynamic>> health() async {
    final root = url;
    if (root == null) return {'ok': false, 'error': 'Gateway URL is not set.'};
    return _send('GET', '$root/health');
  }

  Future<String> ensureToken() async {
    final existing = vault.read('gateway-install-token');
    if (existing != null && existing.isNotEmpty) return existing;
    final root = url;
    if (root == null) throw StateError('Gateway URL is not set.');
    final installId = vault.readOrCreate('gateway-install-id');
    final res = await _send('POST', '$root/v1/install', body: {'installId': installId});
    final token = res['token']?.toString() ?? '';
    if (token.isEmpty) throw StateError(res['error']?.toString() ?? 'Gateway install failed.');
    vault.write('gateway-install-token', token);
    return token;
  }

  /// [requestId] makes a repeated delivery of a call that changes something
  /// return the first outcome instead of doing it again.
  Future<Map<String, dynamic>> tool(String name, Map<String, dynamic> args, {String? requestId}) async {
    final root = url;
    if (root == null) return {'ok': false, 'error': 'Gateway URL is not set.'};
    final token = await ensureToken();
    return _send('POST', '$root/v1/tool', token: token, body: {'tool': name, 'args': args, 'requestId': ?requestId});
  }

  /// [requestId] lets the gateway answer a repeated delivery with the first
  /// result. A reply without `sent: false` means the request may have arrived.
  Future<Map<String, dynamic>> chat(String prompt, {String? requestId}) async {
    final root = url;
    if (root == null) return {'ok': false, 'sent': false, 'error': 'Gateway URL is not set.'};
    final String token;
    try {
      token = await ensureToken();
    } catch (e) {
      return {'ok': false, 'sent': false, 'error': 'Gateway sign-up failed: $e'};
    }
    return _send('POST', '$root/v1/chat', token: token, body: {'prompt': prompt, 'requestId': ?requestId});
  }

  Future<Map<String, dynamic>> quota() async {
    final root = url;
    if (root == null) return {'ok': false, 'error': 'Gateway URL is not set.'};
    final token = await ensureToken();
    return _send('GET', '$root/v1/quota', token: token);
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String url, {
    String? token,
    Map<String, dynamic>? body,
  }) async {
    final client = HttpClient();
    try {
      final req = await client.openUrl(method, Uri.parse(url));
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (token != null) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close().timeout(const Duration(seconds: 45));
      final text = await utf8.decodeStream(res);
      final decoded = jsonDecode(text.isEmpty ? '{}' : text);
      // An answer from the gateway is a known outcome; anything else is not.
      if (decoded is Map) return {...Map<String, dynamic>.from(decoded), 'answered': true, 'status': res.statusCode};
      return {'ok': false, 'error': 'Gateway returned a non-object response.'};
    } catch (e) {
      return {'ok': false, 'error': 'Gateway request failed: $e'};
    } finally {
      client.close(force: true);
    }
  }
}
