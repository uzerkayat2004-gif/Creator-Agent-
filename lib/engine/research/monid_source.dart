import '../monid_client.dart';
import 'research_contracts.dart';
import 'research_dispatch.dart';
import 'research_rows.dart';

/// Serves YouTube, TikTok and Reddit through the existing Monid client, which
/// keeps its own contracts, price inspection, quotas and key.
final class MonidSource implements ResearchSource {
  MonidSource(this.client, {DateTime Function()? clock})
    : _clock = clock ?? client.clock;

  final MonidClient client;
  final DateTime Function() _clock;

  @override
  ResearchProvider get provider => ResearchProvider.monidFree;

  /// The checked-in endpoint and input for a request. Null when none exists.
  static (String, Map<String, dynamic>)? endpointFor(ResearchRequest request) {
    final platform = request.platform;
    if (platform != ResearchPlatform.youtube &&
        platform != ResearchPlatform.tiktok &&
        platform != ResearchPlatform.reddit) {
      return null;
    }
    final need = request.need;
    final resource = need.resource;
    final target = resource?.url ?? resource?.id;
    final handle = resource?.id.replaceFirst('@', '');
    final limit = need.filters.limit;
    final youtube = platform == ResearchPlatform.youtube;
    final reddit = platform == ResearchPlatform.reddit;
    final (String, Map<String, dynamic>)? picked = switch (need.operation) {
      ResearchOperation.search => (
        'search',
        {'query': need.query, 'limit': limit},
      ),
      ResearchOperation.item when reddit => ('post', {'post': target}),
      ResearchOperation.item => ('video', {'video': target}),
      ResearchOperation.profile when reddit => ('user', {'handle': handle}),
      ResearchOperation.profile when youtube => (
        'channel',
        {'channel': target},
      ),
      ResearchOperation.profile => ('profile', {'handle': handle}),
      ResearchOperation.uploads when youtube => (
        'channel-videos',
        {'channel': target, 'limit': limit},
      ),
      ResearchOperation.uploads when !reddit => (
        'videos',
        {'handle': handle, 'limit': limit},
      ),
      ResearchOperation.transcript when !reddit => (
        'transcript',
        {'video': target},
      ),
      ResearchOperation.comments when reddit => (
        'comments',
        {'post': target, 'limit': limit},
      ),
      ResearchOperation.comments => (
        'comments',
        {'video': target, 'limit': limit},
      ),
      ResearchOperation.communityPosts when reddit => (
        'subreddit-posts',
        {'subreddit': resource?.id, 'limit': limit},
      ),
      _ => null,
    };
    return picked == null
        ? null
        : ('/free/${platform.name}/${picked.$1}', picked.$2);
  }

  @override
  Future<ResearchResponse> fetch(ResearchRequest request) async {
    ResearchResponse answer(
      ResearchStatus status, {
      String? reason,
      String? nextAction,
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
      nextAction: nextAction,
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
        reason: 'Monid has no free lookup for this read.',
      );
    }
    if (!client.ready) {
      return answer(
        ResearchStatus.disconnected,
        reason: client.disabledReason == 'charged'
            ? 'Monid is paused after an unexpected charge.'
            : 'Monid is not connected.',
        nextAction: 'Check Monid in Settings.',
      );
    }
    if (request.cancellation.cancelled) {
      return answer(ResearchStatus.cancelled);
    }
    final scheduled = request.origin == ResearchOrigin.scheduled;
    final result = await client.lookup(
      picked.$1,
      picked.$2,
      requestId: request.operationId,
      background: scheduled,
      allowScheduled: scheduled && client.scheduledEnabled,
      useMonidOnly: true,
      deadline: request.budget.timeout,
      workspaceId: request.projectId,
      itemId: request.itemId,
      revisionId: request.revisionId,
    );
    final cost = ProviderCost(
      calls:
          result.retrievedAt != null ||
              result.outcome == MonidOutcome.blockedPolicy ||
              result.outcome == MonidOutcome.blockedPrice
          ? 0
          : 1,
      charged: result.charged,
    );
    final status = switch (result.outcome) {
      MonidOutcome.ok => ResearchStatus.ok,
      MonidOutcome.empty => ResearchStatus.empty,
      MonidOutcome.invalidKey => ResearchStatus.disconnected,
      MonidOutcome.rateLimited => ResearchStatus.rateLimited,
      MonidOutcome.malformed => ResearchStatus.malformed,
      MonidOutcome.paymentRequired ||
      MonidOutcome.blockedPrice => ResearchStatus.denied,
      // The client reports its own quota as a policy block.
      MonidOutcome.blockedPolicy =>
        result.reason?.contains(RegExp('quota|budget')) == true
            ? ResearchStatus.rateLimited
            : ResearchStatus.denied,
      _ => ResearchStatus.unavailable,
    };
    if (!status.answered) {
      return answer(
        status,
        reason: result.reason,
        nextAction: status == ResearchStatus.disconnected
            ? 'Check Monid in Settings.'
            : null,
        retryAfter: result.retryAfter,
        cost: cost,
      );
    }
    final observed = result.retrievedAt ?? _clock();
    final data = result.data;
    var rows = resultRows(data);
    final body = data is Map ? data['untrustedData'] ?? data : data;
    // A single video, profile or transcript answers with one object.
    if (rows == null && body is Map && body.isNotEmpty) rows = [body];
    if (rows == null && status == ResearchStatus.ok) {
      return answer(
        ResearchStatus.malformed,
        reason: 'Monid returned an unreadable answer.',
        cost: cost,
      );
    }
    final evidence = <ResearchEvidence>[];
    final unidentified = <Map<String, dynamic>>[];
    for (final row in rows ?? const []) {
      final read = row is Map
          ? evidenceFromRow(
              row,
              provider: provider,
              platform: request.platform,
              operation: request.operation,
              observedAt: observed,
              resource: request.need.resource,
            )
          : null;
      if (read != null) {
        evidence.add(read);
      } else {
        unidentified.add(
          row is Map ? Map<String, dynamic>.from(row) : {'value': '$row'},
        );
      }
    }
    return answer(
      status,
      evidence: evidence,
      unidentified: unidentified,
      retrievedAt: observed,
      cost: cost,
    );
  }
}
