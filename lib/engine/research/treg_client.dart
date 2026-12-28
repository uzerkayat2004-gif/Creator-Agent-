/// The native Treg Free client. Only the reviewed `:free` endpoints below can
/// be called, at one fixed host, and nothing else is ever sent the token.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../data/secret_vault.dart';
import '../../data/workspace.dart';
import 'research_contracts.dart';
import 'research_quota.dart';

final class TregEndpoint {
  const TregEndpoint(
    this.id,
    this.platform,
    this.operation,
    this.field, {
    this.method = 'POST',
    this.social = true,
  });

  final String id;
  final ResearchPlatform platform;
  final ResearchOperation operation;

  /// The one input the endpoint is given.
  final String field;
  final String method;

  /// Counts against the shared social pool.
  final bool social;
}

/// Reviewed against treg.to's free tool page.
const tregEndpoints = <TregEndpoint>[
  TregEndpoint(
    'treg.instagram.search.reels:free',
    ResearchPlatform.instagram,
    ResearchOperation.search,
    'q',
  ),
  TregEndpoint(
    'treg.x.search.posts:free',
    ResearchPlatform.x,
    ResearchOperation.search,
    'q',
  ),
  TregEndpoint(
    'treg.linkedin.user.posts:free',
    ResearchPlatform.linkedin,
    ResearchOperation.memberPosts,
    'linkedin_handle',
  ),
  TregEndpoint(
    'treg.linkedin.company.posts:free',
    ResearchPlatform.linkedin,
    ResearchOperation.companyPosts,
    'linkedin_url',
  ),
  TregEndpoint(
    'treg.facebook.user.posts:free',
    ResearchPlatform.facebook,
    ResearchOperation.memberPosts,
    'url',
  ),
  TregEndpoint(
    'scrapecreators.v1-threads-search:free',
    ResearchPlatform.threads,
    ResearchOperation.search,
    'query',
    method: 'GET',
  ),
  TregEndpoint(
    'treg.web.search:free',
    ResearchPlatform.web,
    ResearchOperation.search,
    'q',
    social: false,
  ),
  TregEndpoint(
    'treg.web.search.news:free',
    ResearchPlatform.web,
    ResearchOperation.search,
    'q',
    social: false,
  ),
  TregEndpoint(
    'treg.web.extract:free',
    ResearchPlatform.web,
    ResearchOperation.webFetch,
    'url',
    social: false,
  ),
  TregEndpoint(
    'treg.google.keywords.trends:free',
    ResearchPlatform.web,
    ResearchOperation.trends,
    'keywords',
    social: false,
  ),
];

final class TregReply {
  const TregReply(this.status, this.body, [this.headers = const {}]);
  final int status;
  final String body;

  /// Lower-case names.
  final Map<String, String> headers;
}

typedef TregTransport = Future<TregReply> Function(
  String method,
  Uri url,
  Map<String, String> headers,
  Object? body, {
  required bool followRedirects,
});

final class TregResult {
  const TregResult(
    this.status, {
    this.output,
    this.nextCursor,
    this.reason,
    this.retryAfter,
    this.sent = false,
    this.charged = false,
  });

  final ResearchStatus status;
  final Object? output;
  final String? nextCursor;
  final String? reason;
  final Duration? retryAfter;

  /// Whether a request left the device.
  final bool sent;

  /// Null when Treg did not say.
  final bool? charged;
}

class TregClient {
  TregClient({
    required this.vault,
    required this.workspace,
    this.transport,
    DateTime Function()? clock,
    this.timeout = const Duration(seconds: 45),
  }) : clock = clock ?? DateTime.now,
       quota = ResearchQuota(workspace, clock: clock);

  static const host = 'treg.to';
  static const keyName = 'treg-free';

  final SecretVault vault;
  final Workspace workspace;
  final TregTransport? transport;
  final DateTime Function() clock;
  final Duration timeout;
  final ResearchQuota quota;
  final _pending = <Completer<void>>{};
  final _listeners = <void Function()>[];

  Map<String, dynamic> get _state =>
      workspace.data.putIfAbsent('treg', () => <String, dynamic>{})
          as Map<String, dynamic>;

  bool get connected => vault.read(keyName)?.trim().isNotEmpty == true;

  /// Why calls are paused although a token is saved.
  String? get paused => _state['paused'] as String?;
  bool get ready => connected && paused == null;
  bool get scheduledEnabled => _state['allowScheduled'] == true;

  /// Changes whenever the token is replaced or removed.
  int get generation => _state['generation'] as int? ?? 0;
  DateTime? get lastVerified =>
      DateTime.tryParse('${_state['lastVerified'] ?? ''}');
  String? get lastError => _state['lastError'] as String?;

  void addConnectionListener(void Function() listener) =>
      _listeners.add(listener);

  void setScheduledEnabled(bool value) {
    _state['allowScheduled'] = value;
    workspace.save();
  }

  /// Saves or replaces the token. Returns what is wrong with it, or null.
  String? connect(String token) {
    final value = token.trim();
    if (value.length < 8 ||
        value.length > 512 ||
        value.contains(RegExp(r'\s'))) {
      return 'That does not look like a Treg token.';
    }
    vault.write(keyName, value);
    _changed();
    return null;
  }

  void remove() {
    vault.delete(keyName);
    _state['allowScheduled'] = false;
    _changed();
  }

  void _changed() {
    _state['generation'] = generation + 1;
    _state
      ..remove('paused')
      ..remove('lastVerified')
      ..remove('lastError');
    for (final waiting in _pending.toList()) {
      if (!waiting.isCompleted) waiting.complete();
    }
    for (final listener in _listeners) {
      listener();
    }
    workspace.save();
  }

  /// One small free web search. It counts against the allowance.
  Future<TregResult> test() => call(
    tregEndpoints.firstWhere((e) => e.id == 'treg.web.search:free'),
    'creator',
  );

  Future<TregResult> call(
    TregEndpoint endpoint,
    Object input, {
    String? cursor,
    bool background = false,
    Future<void>? cancelled,
  }) async {
    // Only the reviewed objects themselves are accepted.
    if (!tregEndpoints.any((e) => identical(e, endpoint)) ||
        !endpoint.id.endsWith(':free')) {
      return const TregResult(
        ResearchStatus.denied,
        reason: 'This lookup is not an approved free endpoint.',
      );
    }
    final token = vault.read(keyName)?.trim();
    if (token == null || token.isEmpty) {
      return const TregResult(
        ResearchStatus.disconnected,
        reason: 'Treg Free is not connected.',
      );
    }
    if (paused case final why?) {
      return TregResult(ResearchStatus.denied, reason: why);
    }
    if (background && !scheduledEnabled) {
      return const TregResult(
        ResearchStatus.denied,
        reason: 'Scheduled Treg research is not enabled.',
      );
    }
    final slot = quota.reserve(
      endpoint.id,
      social: endpoint.social,
      background: background,
    );
    if (!slot.granted) {
      final wait = slot.retryAt!.difference(clock());
      return TregResult(
        ResearchStatus.rateLimited,
        reason: slot.reason,
        retryAfter: wait.isNegative ? Duration.zero : wait,
      );
    }
    final started = generation;
    final dropped = Completer<void>();
    _pending.add(dropped);
    try {
      final send = _send(endpoint, token, {
        endpoint.field: input,
        'cursor': ?cursor,
      }).timeout(timeout);
      final reply = await Future.any<TregReply?>([
        send,
        dropped.future.then((_) => null),
        if (cancelled != null) cancelled.then((_) => null),
      ]);
      if (reply == null || started != generation) {
        // The token changed or the research was stopped while it ran.
        send.ignore();
        return const TregResult(
          ResearchStatus.cancelled,
          reason: 'The research was stopped.',
          sent: true,
          charged: null,
        );
      }
      final result = _read(endpoint, reply, token);
      _state['lastError'] = result.status.answered ? null : result.reason;
      if (result.status.answered) {
        _state['lastVerified'] = clock().toIso8601String();
      }
      workspace.save();
      return result;
    } on TimeoutException {
      return const TregResult(
        ResearchStatus.unavailable,
        reason: 'Treg took too long. The call was not repeated.',
        sent: true,
        charged: null,
      );
    } catch (_) {
      // The error is not kept: it can quote the request headers.
      return const TregResult(
        ResearchStatus.unavailable,
        reason: 'Treg could not be reached.',
        sent: true,
        charged: null,
      );
    } finally {
      _pending.remove(dropped);
    }
  }

  Future<TregReply> _send(
    TregEndpoint endpoint,
    String token,
    Map<String, dynamic> input,
  ) async {
    final get = endpoint.method == 'GET';
    final url = Uri.https(
      host,
      '/call/${endpoint.id}',
      get ? input.map((k, v) => MapEntry(k, '$v')) : null,
    );
    final headers = {
      HttpHeaders.acceptHeader: 'application/json',
      'X-Treg-Token': token,
      // Refuses any route that would cost something.
      'X-Treg-Route-Max-Cost': '0',
      if (!get) HttpHeaders.contentTypeHeader: 'application/json',
    };
    final body = get ? null : input;
    if (transport != null) {
      return transport!(
        endpoint.method,
        url,
        headers,
        body,
        followRedirects: false,
      );
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.openUrl(endpoint.method, url);
      request.followRedirects = false;
      headers.forEach(request.headers.set);
      if (body != null) request.add(utf8.encode(jsonEncode(body)));
      final response = await request.close();
      final replyHeaders = <String, String>{};
      response.headers.forEach((name, values) {
        replyHeaders[name.toLowerCase()] = values.join(',');
      });
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > 2000000) throw const FormatException('Too large.');
      }
      return TregReply(
        response.statusCode,
        utf8.decode(bytes, allowMalformed: true),
        replyHeaders,
      );
    } finally {
      client.close(force: true);
    }
  }

  TregResult _read(TregEndpoint endpoint, TregReply reply, String token) {
    final headers = reply.headers;
    Object? body;
    try {
      body = jsonDecode(reply.body);
    } on FormatException {
      body = null;
    }
    final meta = body is Map && body['_treg'] is Map
        ? body['_treg'] as Map
        : const {};
    final header = num.tryParse(headers['x-treg-cost-micro'] ?? '');
    final routed = meta['charged_micro'];
    final charged =
        header != null && header > 0 ||
        routed is num && routed > 0 ||
        headers['x-treg-served-via'] == 'own-key-fallback';
    TregResult result(
      ResearchStatus status, {
      String? reason,
      Duration? retryAfter,
      Object? output,
      String? nextCursor,
      bool? cost = false,
    }) => TregResult(
      status,
      reason: reason?.replaceAll(token, '[redacted]'),
      retryAfter: retryAfter,
      output: output,
      nextCursor: nextCursor,
      sent: true,
      charged: cost,
    );
    if (charged) {
      _state['paused'] = 'Treg reported a charge, so it is paused. Replace or remove the token.';
      return result(ResearchStatus.denied, reason: paused, cost: true);
    }
    final status = reply.status;
    final seconds = int.tryParse(headers['retry-after'] ?? '');
    final wait = seconds == null || seconds < 0
        ? null
        : Duration(seconds: seconds);
    if (wait != null && (status == 429 || status == 503)) {
      quota.block(endpoint.id, clock().add(wait));
    }
    if (status >= 300 && status < 400) {
      return result(
        ResearchStatus.denied,
        reason: 'Treg tried to redirect, which is not permitted.',
      );
    }
    if (headers['x-treg-result-state'] == 'empty') {
      return result(ResearchStatus.empty);
    }
    final refusal = switch (status) {
      401 || 403 => (
        ResearchStatus.disconnected,
        'Treg did not accept the token. Replace it in Settings.',
      ),
      402 => (
        ResearchStatus.denied,
        'Treg asked for payment, so nothing was paid and nothing was read.',
      ),
      429 => (
        ResearchStatus.rateLimited,
        'Treg’s free limit is reached for now.',
      ),
      451 => (ResearchStatus.denied, 'The source has opted out of this.'),
      200 => null,
      202 => (
        ResearchStatus.unavailable,
        'Treg is still working on it. The call was not repeated.',
      ),
      _ => (ResearchStatus.unavailable, 'Treg could not complete this read.'),
    };
    if (refusal != null) {
      return result(
        refusal.$1,
        reason: refusal.$2,
        retryAfter: wait,
        cost: status == 202 ? null : false,
      );
    }
    // An answer that does not state its cost is not used.
    if (header == null && routed is! num) {
      return result(
        ResearchStatus.denied,
        reason: 'Treg did not confirm this call was free.',
        cost: null,
      );
    }
    if (body is! Map) {
      return result(
        ResearchStatus.malformed,
        reason: 'Treg returned an unreadable answer.',
      );
    }
    final output = body.containsKey('output') ? body['output'] : body;
    if (output == null) {
      return result(
        ResearchStatus.malformed,
        reason: 'Treg returned an empty payload.',
      );
    }
    final cursor = output is Map ? output['next_cursor'] : null;
    return result(
      ResearchStatus.ok,
      output: output,
      nextCursor: cursor is String && cursor.isNotEmpty ? cursor : null,
    );
  }
}
