import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

enum GatewayPhase {
  stopped,
  starting,
  connecting,
  connected,
  reconnecting,
  offline,
  portConflict,
  runtimeMissing,
  authFailed,
}

class GatewayChatEvent {
  const GatewayChatEvent({
    required this.runId,
    required this.sessionKey,
    required this.seq,
    required this.state,
    this.agentId,
    this.deltaText,
    this.replace = false,
    this.messageText,
    this.errorMessage,
    this.errorKind,
    this.stopReason,
  });

  final String runId;
  final String sessionKey;
  final int seq;
  final String state; // delta | final | aborted | error
  final String? agentId;
  final String? deltaText;
  final bool replace;
  final String? messageText;
  final String? errorMessage;
  final String? errorKind;
  final String? stopReason;

  factory GatewayChatEvent.fromJson(Map<String, dynamic> json) {
    return GatewayChatEvent(
      runId: json['runId']?.toString() ?? '',
      sessionKey: json['sessionKey']?.toString() ?? '',
      seq: (json['seq'] is num) ? (json['seq'] as num).toInt() : -1,
      state: json['state']?.toString() ?? '',
      agentId: json['agentId']?.toString(),
      deltaText: json['deltaText'] is String ? json['deltaText'] as String : null,
      replace: json['replace'] == true,
      messageText: extractAssistantText(json['message']),
      errorMessage: json['errorMessage'] is String ? json['errorMessage'] as String : null,
      errorKind: json['errorKind'] is String ? json['errorKind'] as String : null,
      stopReason: json['stopReason'] is String ? json['stopReason'] as String : null,
    );
  }
}

class GatewayAgentEvent {
  const GatewayAgentEvent({
    required this.runId,
    required this.sessionKey,
    required this.stream,
    required this.ts,
    this.data = const {},
  });

  final String runId;
  final String sessionKey;
  final String stream; // tool | item | lifecycle | error
  final int ts;
  final Map<String, dynamic> data;

  factory GatewayAgentEvent.fromJson(Map<String, dynamic> json) =>
      GatewayAgentEvent(
        runId: json['runId']?.toString() ?? '',
        sessionKey: json['sessionKey']?.toString() ?? '',
        stream: json['stream']?.toString() ?? '',
        ts: (json['ts'] is num) ? (json['ts'] as num).toInt() : DateTime.now().millisecondsSinceEpoch,
        data: json['data'] is Map
            ? Map<String, dynamic>.from(json['data'] as Map)
            : const {},
      );
}

class GatewayApprovalEvent {
  const GatewayApprovalEvent({
    required this.event,
    required this.payload,
  });
  final String event;
  final Map<String, dynamic> payload;
}

class GatewayModelEntry {
  const GatewayModelEntry({
    required this.id,
    required this.provider,
    this.label,
  });

  final String id;
  final String provider;
  final String? label;

  String get ref => id.contains('/') ? id : '$provider/$id';
}

class ChatSendAck {
  const ChatSendAck({required this.runId, required this.status});
  final String runId;
  final String status; // started | in_flight | ok
}

class GatewayException implements Exception {
  const GatewayException(this.message, {this.code, this.reason, this.retryable = false});
  final String message;
  final String? code;
  final String? reason;
  final bool retryable;

  @override
  String toString() => message;
}

/// Extract display-safe assistant text from an OpenClaw chat message payload
/// while stripping internal reasoning, leaked tool-call XML, directives, and
/// silent control tokens.
String? extractAssistantText(dynamic message) {
  if (message == null) return null;
  if (message is String) return sanitizeAssistantText(message);
  if (message is! Map) return null;
  final content = message['content'];
  if (content is String) return sanitizeAssistantText(content);
  if (content is List) {
    final parts = <String>[];
    for (final block in content) {
      if (block is Map && block['type'] == 'text' && block['text'] is String) {
        parts.add(block['text'] as String);
      } else if (block is String) {
        parts.add(block);
      }
    }
    if (parts.isEmpty) return null;
    return sanitizeAssistantText(parts.join(''));
  }
  if (message['text'] is String) {
    return sanitizeAssistantText(message['text'] as String);
  }
  return null;
}

String sanitizeAssistantText(String raw) {
  var s = raw;
  // Strip internal reasoning tags.
  s = s.replaceAll(
    RegExp(r'<(?:think|thinking|thought|reasoning)\b[^>]*>[\s\S]*?</(?:think|thinking|thought|reasoning)>', caseSensitive: false),
    '',
  );
  // Strip unclosed trailing reasoning block during streaming.
  s = s.replaceAll(
    RegExp(r'<(?:think|thinking|thought|reasoning)\b[^>]*>[\s\S]*$', caseSensitive: false),
    '',
  );
  // Strip plain-text tool call XML payloads.
  s = s.replaceAll(
    RegExp(r'<(?:tool_call|tool_calls|function_call|function_calls|relevant-memories)\b[^>]*>[\s\S]*?</(?:tool_call|tool_calls|function_call|function_calls|relevant-memories)>', caseSensitive: false),
    '',
  );
  s = s.replaceAll(
    RegExp(r'<(?:tool_call|tool_calls|function_call|function_calls)\b[^>]*>[\s\S]*$', caseSensitive: false),
    '',
  );
  // Strip inline OpenClaw directive tags such as [[reply_to_current]].
  s = s.replaceAll(RegExp(r'\[\[[a-zA-Z0-9_:= -]+\]\]'), '');
  final trimmed = s.trim();
  if (trimmed == 'NO_REPLY' || trimmed == 'no_reply' || trimmed == 'HEARTBEAT_OK') {
    return '';
  }
  return s;
}

/// Apply an OpenClaw Protocol v4 `chat` event onto the current buffer.
/// Handles both incremental `deltaText`, non-prefix `replace: true`, and
/// cumulative `message` snapshots without duplicating content.
String applyChatEventBuffer(String current, GatewayChatEvent event) {
  if (event.state == 'delta') {
    if (event.replace && event.deltaText != null) {
      return sanitizeAssistantText(event.deltaText!);
    }
    if (event.deltaText != null && event.deltaText!.isNotEmpty) {
      // If cumulative message snapshot is available and starts with current,
      // prefer the authoritative snapshot to stay idempotent across reconnects.
      final snap = event.messageText;
      if (snap != null && snap.isNotEmpty) {
        return snap;
      }
      return sanitizeAssistantText(current + event.deltaText!);
    }
    return event.messageText ?? current;
  }
  if (event.state == 'final' || event.state == 'aborted') {
    final snap = event.messageText;
    if (snap != null && snap.isNotEmpty) return snap;
    return current;
  }
  return current;
}

class _PendingRequest {
  _PendingRequest(this.completer, this.timer);
  final Completer<Map<String, dynamic>> completer;
  final Timer timer;
}

/// Transport interface so tests can drive the exact protocol state machine
/// without launching a live Gateway socket.
abstract class GatewaySocket {
  Stream<dynamic> get stream;
  void add(String data);
  Future<void> close();
}

class _IoGatewaySocket implements GatewaySocket {
  _IoGatewaySocket(this._ws);
  final WebSocket _ws;

  @override
  Stream<dynamic> get stream => _ws;

  @override
  void add(String data) => _ws.add(data);

  @override
  Future<void> close() => _ws.close();
}

typedef GatewaySocketConnector = Future<GatewaySocket> Function(Uri uri);

/// OpenClaw Gateway Protocol v4 WebSocket client.
///
/// Speaks the documented handshake (`connect.challenge` -> `connect` ->
/// `hello-ok`), enforces request timeouts, handles `startup-sidecars` retries,
/// tracks keepalive ticks, reconnects with bounded backoff, and broadcasts
/// typed `chat` and approval events.
class OpenClawClient extends ChangeNotifier {
  OpenClawClient({
    required this.uri,
    required this.tokenProvider,
    this.clientVersion = '0.14.2',
    this.scopes = const [
      'operator.read',
      'operator.write',
      'operator.approvals',
      'operator.admin',
    ],
    this.connector,
  });

  Uri uri;

  void retarget(Uri next) {
    uri = next;
  }
  final String? Function() tokenProvider;
  final String clientVersion;
  final List<String> scopes;
  final GatewaySocketConnector? connector;

  GatewaySocket? _socket;
  StreamSubscription<dynamic>? _sub;
  final Map<String, _PendingRequest> _pending = {};
  final StreamController<GatewayChatEvent> _chatEvents =
      StreamController<GatewayChatEvent>.broadcast();
  final StreamController<GatewayAgentEvent> _agentEvents =
      StreamController<GatewayAgentEvent>.broadcast();
  final StreamController<GatewayApprovalEvent> _approvalEvents =
      StreamController<GatewayApprovalEvent>.broadcast();
  final StreamController<Map<String, dynamic>> _cronEvents =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<void> _reconnected = StreamController<void>.broadcast();

  Stream<GatewayChatEvent> get chatEvents => _chatEvents.stream;
  Stream<GatewayAgentEvent> get agentEvents => _agentEvents.stream;
  Stream<GatewayApprovalEvent> get approvalEvents => _approvalEvents.stream;
  Stream<Map<String, dynamic>> get cronEvents => _cronEvents.stream;
  Stream<void> get onConnected => _reconnected.stream;

  GatewayPhase phase = GatewayPhase.stopped;
  String? lastError;
  String? serverVersion;
  int? negotiatedProtocol;
  List<String> availableMethods = const [];
  List<String> grantedScopes = const [];
  int tickIntervalMs = 30000;
  DateTime? lastConnectedAt;
  DateTime? lastMessageAt;

  Timer? _tickWatchdog;
  Timer? _reconnectTimer;
  Completer<void>? _connectCompleter;
  int _reqCounter = 0;
  int _backoffMs = 1000;
  bool _disposed = false;
  bool _wantConnected = false;
  /// The engine can block its event loop for ~30s while warming providers.
  static const handshakeLimit = Duration(seconds: 45);

  bool _handshakeSent = false;

  bool get isConnected => phase == GatewayPhase.connected && _socket != null;

  void setExternalPhase(GatewayPhase next, [String? error]) {
    if (_disposed) return;
    phase = next;
    lastError = error;
    notifyListeners();
  }

  Future<void> connect({Duration timeout = const Duration(seconds: 25)}) async {
    if (_disposed) return;
    _wantConnected = true;
    _reconnectTimer?.cancel();
    if (isConnected) return;
    if (_connectCompleter != null) return _connectCompleter!.future;

    final completer = _connectCompleter = Completer<void>();
    final deadline = DateTime.now().add(timeout);
    try {
      while (!_disposed && _wantConnected) {
        try {
          await _attemptConnect();
          if (!completer.isCompleted) completer.complete();
          return;
        } on GatewayException catch (e) {
          if (e.reason == 'startup-sidecars' && DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 600));
            continue;
          }
          if (e.code == 'AUTH_FAILED') {
            _setPhase(GatewayPhase.authFailed, e.message);
          } else {
            _setPhase(GatewayPhase.offline, e.message);
          }
          if (!completer.isCompleted) completer.completeError(e);
          if (_wantConnected && e.code != 'AUTH_FAILED') _scheduleReconnect();
          return;
        } catch (e) {
          final msg = _friendlyError(e);
          _setPhase(GatewayPhase.offline, msg);
          if (!completer.isCompleted) {
            completer.completeError(GatewayException(msg));
          }
          if (_wantConnected) _scheduleReconnect();
          return;
        }
      }
      if (!completer.isCompleted) {
        completer.completeError(const GatewayException('Connection cancelled.'));
      }
    } finally {
      if (_connectCompleter == completer) _connectCompleter = null;
    }
  }

  Future<void> _attemptConnect() async {
    final token = tokenProvider()?.trim();
    if (token == null || token.isEmpty) {
      throw const GatewayException(
        'Gateway authentication token is missing.',
        code: 'AUTH_FAILED',
      );
    }
    _closeSocketOnly();
    _handshakeSent = false;
    _setPhase(
      phase == GatewayPhase.stopped ? GatewayPhase.connecting : GatewayPhase.reconnecting,
      null,
    );
    final socket = connector != null
        ? await connector!(uri)
        : _IoGatewaySocket(
            await WebSocket.connect(uri.toString())
                .timeout(const Duration(seconds: 10)),
          );
    _socket = socket;
    final helloCompleter = Completer<Map<String, dynamic>>();
    final challengeTimer = Timer(handshakeLimit, () {
      if (!helloCompleter.isCompleted) {
        helloCompleter.completeError(
          const GatewayException('Gateway handshake timed out.'),
        );
      }
    });

    _sub = socket.stream.listen(
      (raw) => _onFrame(raw, token, helloCompleter),
      onError: (Object err) {
        if (!helloCompleter.isCompleted) {
          helloCompleter.completeError(GatewayException(_friendlyError(err)));
        }
        _handleDisconnect(_friendlyError(err));
      },
      onDone: () {
        if (!helloCompleter.isCompleted) {
          helloCompleter.completeError(
            const GatewayException('Gateway closed connection during handshake.'),
          );
        }
        _handleDisconnect('Connection to OpenClaw Gateway was lost.');
      },
      cancelOnError: false,
    );

    try {
      final hello = await helloCompleter.future;
      challengeTimer.cancel();
      negotiatedProtocol = (hello['protocol'] is num)
          ? (hello['protocol'] as num).toInt()
          : 4;
      final server = hello['server'];
      if (server is Map) serverVersion = server['version']?.toString();
      final features = hello['features'];
      if (features is Map && features['methods'] is List) {
        availableMethods = (features['methods'] as List)
            .map((e) => e.toString())
            .toList();
      }
      final auth = hello['auth'];
      if (auth is Map && auth['scopes'] is List) {
        grantedScopes = (auth['scopes'] as List).map((e) => e.toString()).toList();
      }
      final policy = hello['policy'];
      if (policy is Map && policy['tickIntervalMs'] is num) {
        tickIntervalMs = (policy['tickIntervalMs'] as num).toInt().clamp(5000, 120000);
      }
      _backoffMs = 1000;
      lastConnectedAt = DateTime.now();
      lastMessageAt = lastConnectedAt;
      _resetTickWatchdog();
      _setPhase(GatewayPhase.connected, null);
      _reconnected.add(null);
    } catch (_) {
      challengeTimer.cancel();
      _closeSocketOnly();
      rethrow;
    }
  }

  void _onFrame(
    dynamic raw,
    String token,
    Completer<Map<String, dynamic>> helloCompleter,
  ) {
    lastMessageAt = DateTime.now();
    _resetTickWatchdog();
    if (raw is! String) return;
    Map<String, dynamic> frame;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      frame = Map<String, dynamic>.from(decoded);
    } on FormatException {
      return;
    }

    final type = frame['type'];
    if (type == 'event') {
      final eventName = frame['event']?.toString() ?? '';
      final payload = frame['payload'] is Map
          ? Map<String, dynamic>.from(frame['payload'] as Map)
          : <String, dynamic>{};

      if (eventName == 'connect.challenge' && !_handshakeSent) {
        _handshakeSent = true;
        final id = 'connect-${++_reqCounter}';
        final connectFrame = {
          'type': 'req',
          'id': id,
          'method': 'connect',
          'params': {
            'minProtocol': 4,
            'maxProtocol': 4,
            'client': {
              'id': 'gateway-client',
              'displayName': 'Creator Agent',
              'version': clientVersion,
              'platform': Platform.operatingSystem,
              'mode': 'backend',
            },
            'role': 'operator',
            'scopes': scopes,
            'caps': ['tool-events'],
            'auth': {'token': token},
            'userAgent': 'creator-agent/$clientVersion',
          },
        };
        final timer = Timer(handshakeLimit, () {
          final p = _pending.remove(id);
          if (p != null && !p.completer.isCompleted) {
            p.completer.completeError(
              const GatewayException('Connect handshake timed out.'),
            );
          }
        });
        final connectCompleter = Completer<Map<String, dynamic>>();
        _pending[id] = _PendingRequest(connectCompleter, timer);
        connectCompleter.future.then(
          (payload) {
            if (!helloCompleter.isCompleted) helloCompleter.complete(payload);
          },
          onError: (Object err) {
            if (!helloCompleter.isCompleted) helloCompleter.completeError(err);
          },
        );
        _socket?.add(jsonEncode(connectFrame));
        return;
      }

      if (eventName == 'chat') {
        _chatEvents.add(GatewayChatEvent.fromJson(payload));
      } else if (eventName == 'agent' || eventName == 'session.tool') {
        _agentEvents.add(GatewayAgentEvent.fromJson(payload));
      } else if (eventName == 'exec.approval.requested' ||
          eventName == 'exec.approval.resolved' ||
          eventName == 'plugin.approval.requested' ||
          eventName == 'plugin.approval.resolved') {
        _approvalEvents.add(GatewayApprovalEvent(event: eventName, payload: payload));
      } else if (eventName == 'cron') {
        _cronEvents.add(payload);
      } else if (eventName == 'shutdown') {
        _handleDisconnect('OpenClaw Gateway is shutting down.');
      }
      return;
    }

    if (type == 'res') {
      final id = frame['id']?.toString() ?? '';
      final pending = _pending.remove(id);
      if (pending == null) return;
      pending.timer.cancel();
      if (frame['ok'] == true) {
        final payload = frame['payload'] is Map
            ? Map<String, dynamic>.from(frame['payload'] as Map)
            : <String, dynamic>{};
        if (!pending.completer.isCompleted) pending.completer.complete(payload);
      } else {
        final err = frame['error'];
        final message = (err is Map && err['message'] is String)
            ? err['message'] as String
            : 'Gateway request failed.';
        final code = (err is Map) ? err['code']?.toString() : null;
        final details = (err is Map && err['details'] is Map)
            ? Map<String, dynamic>.from(err['details'] as Map)
            : const <String, dynamic>{};
        final reason = details['reason']?.toString();
        final authError = code == 'UNAUTHORIZED' ||
            details['code'] == 'AUTH_TOKEN_MISMATCH' ||
            message.toLowerCase().contains('auth');
        if (!pending.completer.isCompleted) {
          pending.completer.completeError(
            GatewayException(
              message,
              code: authError ? 'AUTH_FAILED' : code,
              reason: reason,
              retryable: reason == 'startup-sidecars',
            ),
          );
        }
      }
    }
  }

  void _resetTickWatchdog() {
    _tickWatchdog?.cancel();
    if (!isConnected) return;
    _tickWatchdog = Timer(Duration(milliseconds: tickIntervalMs * 2 + 5000), () {
      _handleDisconnect('Gateway keepalive timed out.');
    });
  }

  void _handleDisconnect(String reason) {
    if (_disposed) return;
    final hadSocket = _socket != null;
    _closeSocketOnly();
    _failPending(GatewayException(reason));
    if (hadSocket && _wantConnected && phase != GatewayPhase.authFailed) {
      _setPhase(GatewayPhase.reconnecting, reason);
      _scheduleReconnect();
    } else if (!hadSocket && phase == GatewayPhase.connected) {
      _setPhase(GatewayPhase.offline, reason);
    }
  }

  void _scheduleReconnect() {
    _reconnectTimer?.cancel();
    if (_disposed || !_wantConnected) return;
    final delay = Duration(milliseconds: _backoffMs);
    _backoffMs = min(_backoffMs * 2, 30000);
    _reconnectTimer = Timer(delay, () {
      if (!_disposed && _wantConnected && !isConnected) {
        unawaited(connect().catchError((_) {}));
      }
    });
  }

  void _closeSocketOnly() {
    _tickWatchdog?.cancel();
    _tickWatchdog = null;
    final sub = _sub;
    _sub = null;
    if (sub != null) unawaited(sub.cancel());
    final socket = _socket;
    _socket = null;
    if (socket != null) unawaited(socket.close().catchError((_) {}));
  }

  void _failPending(GatewayException err) {
    final entries = _pending.values.toList();
    _pending.clear();
    for (final p in entries) {
      p.timer.cancel();
      if (!p.completer.isCompleted) p.completer.completeError(err);
    }
  }

  void _setPhase(GatewayPhase next, String? error) {
    if (_disposed) return;
    if (phase == next && lastError == error) return;
    phase = next;
    lastError = error;
    notifyListeners();
  }

  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (!isConnected) {
      throw const GatewayException(
        'OpenClaw Gateway is offline. Reconnect in Models or retry when ready.',
        code: 'OFFLINE',
      );
    }
    final id = 'r-${++_reqCounter}';
    final completer = Completer<Map<String, dynamic>>();
    final timer = Timer(timeout, () {
      final p = _pending.remove(id);
      if (p != null && !p.completer.isCompleted) {
        p.completer.completeError(
          GatewayException('Request $method timed out.', code: 'TIMEOUT'),
        );
      }
    });
    _pending[id] = _PendingRequest(completer, timer);
    try {
      _socket!.add(jsonEncode({
        'type': 'req',
        'id': id,
        'method': method,
        'params': params,
      }));
    } catch (e) {
      _pending.remove(id);
      timer.cancel();
      throw GatewayException(_friendlyError(e));
    }
    return completer.future;
  }

  Future<Map<String, dynamic>> health() => call('health', {});

  /// Providers with a saved sign-in, as reported by the running Gateway.
  Future<List<String>> signedInProviders({bool refresh = false}) async {
    final res = await call('models.authStatus', {'refresh': refresh});
    final list = res['providers'];
    if (list is! List) throw StateError('Gateway returned no auth status.');
    return [
      for (final p in list.whereType<Map>())
        if (p['profiles'] is List && (p['profiles'] as List).isNotEmpty)
          p['provider'].toString(),
    ];
  }

  Future<List<GatewayModelEntry>> modelsList({String view = 'configured'}) async {
    final res = await call('models.list', {'view': view});
    final list = res['models'];
    if (list is! List) return const [];
    final out = <GatewayModelEntry>[];
    for (final item in list) {
      if (item is Map) {
        final id = (item['id'] ?? item['model'] ?? '').toString().trim();
        final provider = (item['provider'] ?? '').toString().trim();
        if (id.isNotEmpty) {
          out.add(GatewayModelEntry(
            id: id,
            provider: provider.isEmpty && id.contains('/')
                ? id.split('/').first
                : provider,
            label: item['name']?.toString() ?? item['label']?.toString(),
          ));
        }
      }
    }
    return out;
  }

  Future<ChatSendAck> chatSend({
    required String sessionKey,
    required String message,
    required String idempotencyKey,
    String? agentId,
    String? thinking,
  }) async {
    final res = await call('chat.send', {
      'sessionKey': sessionKey,
      if (agentId != null && agentId.isNotEmpty) 'agentId': agentId,
      'message': message,
      if (thinking != null && thinking.isNotEmpty) 'thinking': thinking,
      'deliver': false,
      'idempotencyKey': idempotencyKey,
    });
    return ChatSendAck(
      runId: res['runId']?.toString() ?? idempotencyKey,
      status: res['status']?.toString() ?? 'started',
    );
  }

  Future<List<Map<String, dynamic>>> chatHistory({
    required String sessionKey,
    String? agentId,
    int limit = 60,
    int maxChars = 12000,
  }) async {
    final res = await call('chat.history', {
      'sessionKey': sessionKey,
      if (agentId != null && agentId.isNotEmpty) 'agentId': agentId,
      'limit': limit,
      'maxChars': maxChars,
    });
    final msgs = res['messages'];
    if (msgs is! List) return const [];
    return msgs
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<bool> chatAbort({
    required String sessionKey,
    String? agentId,
    String? runId,
  }) async {
    final res = await call('chat.abort', {
      'sessionKey': sessionKey,
      if (agentId != null && agentId.isNotEmpty) 'agentId': agentId,
      if (runId != null && runId.isNotEmpty) 'runId': runId,
    });
    return res['aborted'] == true || res['ok'] == true;
  }

  Future<void> sessionsPatch({
    required String sessionKey,
    String? model,
    String? label,
  }) async {
    await call('sessions.patch', {
      'key': sessionKey,
      if (model != null) 'model': model.isEmpty ? null : model,
      if (label != null && label.isNotEmpty) 'label': label,
    });
  }

  Future<List<Map<String, dynamic>>> cronList() async {
    final res = await call('cron.list', {});
    final jobs = res['jobs'];
    if (jobs is! List) return const [];
    return jobs.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> cronAdd(Map<String, dynamic> job) =>
      call('cron.add', job);

  Future<Map<String, dynamic>> cronUpdate(String id, Map<String, dynamic> patch) =>
      call('cron.update', {'id': id, 'patch': patch});

  Future<void> cronRemove(String id) async {
    await call('cron.remove', {'id': id});
  }

  Future<Map<String, dynamic>> usageStatus() => call('usage.status', {});

  Future<void> disconnect() async {
    _wantConnected = false;
    _reconnectTimer?.cancel();
    _closeSocketOnly();
    _failPending(const GatewayException('Disconnected.'));
    _setPhase(GatewayPhase.stopped, null);
  }

  String _friendlyError(Object err) {
    final s = err.toString();
    if (s.contains('Connection refused') || s.contains('1225')) {
      return 'OpenClaw Gateway is not running on ${uri.host}:${uri.port}.';
    }
    return s.length > 220 ? '${s.substring(0, 220)}…' : s;
  }

  Map<String, dynamic> sanitizedDiagnostics() => {
    'phase': phase.name,
    'endpoint': '${uri.scheme}://${uri.host}:${uri.port}',
    'protocol': negotiatedProtocol,
    'serverVersion': serverVersion,
    'scopes': grantedScopes,
    'lastConnectedAt': lastConnectedAt?.toIso8601String(),
    'lastMessageAt': lastMessageAt?.toIso8601String(),
    'lastError': lastError,
    'pendingRequests': _pending.length,
    'methodCount': availableMethods.length,
  };

  @override
  void dispose() {
    _disposed = true;
    _wantConnected = false;
    _reconnectTimer?.cancel();
    _closeSocketOnly();
    _failPending(const GatewayException('Client disposed.'));
    unawaited(_chatEvents.close());
    unawaited(_agentEvents.close());
    unawaited(_approvalEvents.close());
    unawaited(_cronEvents.close());
    unawaited(_reconnected.close());
    super.dispose();
  }
}
