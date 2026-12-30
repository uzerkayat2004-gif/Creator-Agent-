import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'research_contracts.dart';
import 'research_dispatch.dart';

/// Shares identical public reads in flight and keeps their answers for as long
/// as they are fresh. Private reads are never kept.
final class CachedResearchSource implements ResearchSource {
  CachedResearchSource(
    this.inner, {
    String Function()? generation,
    DateTime Function()? clock,
  }) : _generation = generation ?? (() => ''),
       _clock = clock ?? DateTime.now;

  final ResearchSource inner;

  /// Changes whenever the connection behind [inner] is replaced or removed.
  final String Function() _generation;
  final DateTime Function() _clock;
  final _saved = <String, ResearchResponse>{};
  final _running = <String, Future<ResearchResponse>>{};
  static const _keep = 200;

  @override
  ResearchProvider get provider => inner.provider;

  void clear() {
    _saved.clear();
    _running.clear();
  }

  static Duration ttl(ResearchOperation operation) => switch (operation) {
    ResearchOperation.transcript => const Duration(days: 7),
    ResearchOperation.search ||
    ResearchOperation.trends => const Duration(hours: 6),
    _ => const Duration(hours: 24),
  };

  String _key(ResearchRequest request) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            request.platform.name,
            request.operation.name,
            request.need.query,
            request.need.resource?.toJson(),
            request.need.filters.toJson(),
            request.projectId,
            request.destinationId,
            // Background calls have their own permission and allowance.
            request.origin.name,
            _generation(),
          ]),
        ),
      )
      .toString();

  @override
  Future<ResearchResponse> fetch(ResearchRequest request) async {
    if (request.operation.private) return inner.fetch(request);
    final key = _key(request);
    final kept = _saved[key];
    if (kept != null) {
      final at = kept.retrievedAt;
      final age = at == null ? null : _clock().difference(at);
      if (age != null &&
          age <= ttl(request.operation) &&
          age <= request.maxAge) {
        return _answer(kept, request);
      }
    }
    final running = _running[key];
    if (running != null) {
      final shared = await running;
      // Another caller stopping theirs does not stop this one.
      if (shared.status != ResearchStatus.cancelled ||
          request.cancellation.cancelled) {
        return _answer(shared, request);
      }
    }
    final generation = _generation();
    final pending = inner.fetch(request);
    _running[key] = pending;
    try {
      final response = await pending;
      if (response.status.answered && generation == _generation()) {
        _saved[key] = response.retrievedAt == null
            ? response.copyWith(retrievedAt: _clock())
            : response;
        while (_saved.length > _keep) {
          _saved.remove(_saved.keys.first);
        }
      }
      return response;
    } finally {
      if (identical(_running[key], pending)) _running.remove(key);
    }
  }

  ResearchResponse _answer(ResearchResponse from, ResearchRequest request) =>
      from.copyWith(
        operationId: request.operationId,
        cost: const ProviderCost(),
      );
}
