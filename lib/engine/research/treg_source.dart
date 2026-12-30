import 'dart:convert';

import 'research_contracts.dart';
import 'research_dispatch.dart';
import 'research_rows.dart';
import 'treg_client.dart';

/// Serves Instagram, X, LinkedIn, Facebook and Threads, plus approved web and
/// trend reads, through Treg's free endpoints.
final class TregSource implements ResearchSource {
  TregSource(this.client);

  final TregClient client;

  @override
  ResearchProvider get provider => ResearchProvider.tregFree;

  /// The reviewed endpoint and input for a request. Null when none exists.
  static (TregEndpoint, Object)? endpointFor(ResearchRequest request) {
    final need = request.need;
    final news =
        need.platform == ResearchPlatform.web &&
        need.operation == ResearchOperation.search &&
        need.filters.publishedAfter != null;
    final endpoint = tregEndpoints
        .where(
          (e) =>
              e.platform == need.platform &&
              e.operation == need.operation &&
              (need.platform != ResearchPlatform.web ||
                  need.operation != ResearchOperation.search ||
                  e.id.contains('.news') == news),
        )
        .firstOrNull;
    if (endpoint == null) return null;
    final link = need.resource?.url ?? need.resource?.id;
    final Object? input = switch (need.operation) {
      ResearchOperation.search => need.query,
      ResearchOperation.trends =>
        need.query
            ?.split(',')
            .map((k) => k.trim())
            .where((k) => k.isNotEmpty)
            .take(5)
            .toList(),
      _ => link,
    };
    return input == null ? null : (endpoint, input);
  }

  @override
  Future<ResearchResponse> fetch(ResearchRequest request) async {
    ResearchResponse answer(
      ResearchStatus status, {
      String? reason,
      Duration? retryAfter,
      List<ResearchEvidence> evidence = const [],
      List<Map<String, dynamic>> unidentified = const [],
      DateTime? retrievedAt,
      ProviderCost cost = const ProviderCost(),
    }) => ResearchResponse(
      operationId: request.operationId,
      status: status,
      platform: request.platform,
      operation: request.operation,
      provider: provider,
      reason: reason,
      nextAction: status == ResearchStatus.disconnected
          ? 'Connect Treg Free in Settings.'
          : null,
      retryAfter: retryAfter,
      evidence: evidence,
      unidentified: unidentified,
      retrievedAt: retrievedAt,
      cost: cost,
    );

    final picked = endpointFor(request);
    if (picked == null) {
      return answer(
        ResearchStatus.unsupported,
        reason: 'Treg has no approved free endpoint for this read.',
      );
    }
    final (endpoint, input) = picked;
    final evidence = <ResearchEvidence>[];
    final unidentified = <Map<String, dynamic>>[];
    final seen = <String>{};
    final after = request.need.filters.publishedAfter;
    final limit = request.need.filters.limit;
    var calls = 0;
    bool? charged = false;
    String? cursor;
    String? stopped;
    Duration? retryAfter;
    var status = ResearchStatus.empty;
    final observed = client.clock();
    while (calls < request.budget.maxCalls) {
      final result = await client.call(
        endpoint,
        input,
        cursor: cursor,
        background: request.origin == ResearchOrigin.scheduled,
        cancelled: request.cancellation.whenCancelled,
      );
      if (result.sent) calls++;
      if (result.charged != false) charged = result.charged;
      if (result.status != ResearchStatus.ok) {
        // A later page failing keeps the pages already read.
        if (evidence.isEmpty || result.status == ResearchStatus.cancelled) {
          return answer(
            result.status,
            reason: result.reason,
            retryAfter: result.retryAfter,
            retrievedAt: result.status.answered ? observed : null,
            cost: ProviderCost(calls: calls, charged: charged),
          );
        }
        if (result.status != ResearchStatus.empty) {
          status = ResearchStatus.partial;
          stopped = result.reason;
          retryAfter = result.retryAfter;
        }
        break;
      }
      final output = result.output;
      final rows = request.operation == ResearchOperation.webFetch
          ? resultRows(output) ?? [if (output is Map) output]
          : resultRows(output);
      if (rows == null) {
        return answer(
          ResearchStatus.malformed,
          reason: 'Treg returned an answer in an unexpected shape.',
          cost: ProviderCost(calls: calls, charged: charged),
        );
      }
      status = ResearchStatus.ok;
      for (final row in rows) {
        final read = row is! Map
            ? null
            : request.operation == ResearchOperation.trends
            ? _trend(row, observed)
            : evidenceFromRow(
                row,
                provider: provider,
                platform: request.platform,
                operation: request.operation,
                observedAt: observed,
                resource: request.need.resource,
              );
        if (read == null) {
          unidentified.add(
            row is Map ? Map<String, dynamic>.from(row) : {'value': '$row'},
          );
        } else if (seen.add(read.ref) &&
            (after == null || read.publishedAt?.isBefore(after) != true) &&
            evidence.length < limit) {
          evidence.add(read);
        }
      }
      cursor = result.nextCursor;
      if (cursor == null || evidence.length >= limit) break;
    }
    return answer(
      status,
      reason: stopped,
      retryAfter: retryAfter,
      evidence: evidence,
      unidentified: unidentified,
      retrievedAt: observed,
      cost: ProviderCost(calls: calls, charged: charged),
    );
  }

  ResearchEvidence? _trend(Map row, DateTime observed) {
    final keyword = row['keyword'] ?? row['name'] ?? row['query'];
    if (keyword is! String || keyword.trim().isEmpty) return null;
    final series = jsonEncode(row);
    return ResearchEvidence(
      provider: provider,
      platform: ResearchPlatform.web,
      kind: ContentKind.page,
      observedAt: observed,
      canonicalId: 'trend:${keyword.trim().toLowerCase()}',
      title: 'Search interest: ${keyword.trim()}',
      excerpt: series.length > 4000 ? '${series.substring(0, 4000)}…' : series,
    );
  }
}
