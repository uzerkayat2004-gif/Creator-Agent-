/// Turns the few facts research needs from a creator's request into one bounded
/// request per network. The working brief and conversation never pass through.
library;

import 'research_contracts.dart';
import 'research_dispatch.dart';

typedef ResearchPlan = ({
  List<ResearchRequest> requests,

  /// Networks that cannot be searched as asked, with why. Report these; do not
  /// substitute another network.
  Map<String, String> skipped,
});

/// [topic] is a short public topic chosen for the search, not the creator's
/// message. [requestId] and [threadKey] are the private-work identifiers.
ResearchPlan planTopicResearch({
  required String requestId,
  required ResearchCaller caller,
  required String topic,
  required Iterable<String> platforms,
  String? projectId,
  String? itemId,
  bool needsFreshEvidence = false,
  ResearchPurpose purpose = ResearchPurpose.answer,
  ResearchRestrictions restrictions = const ResearchRestrictions(),
  ResearchOrigin origin = ResearchOrigin.manual,
  ResearchCancellation? cancellation,
}) {
  final stop = cancellation ?? ResearchCancellation();
  final requests = <ResearchRequest>[];
  final skipped = <String, String>{};
  final seen = <(ResearchPlatform, ContentFormat)>{};
  for (final name in platforms) {
    final platform = ResearchPlatform.tryParse(name);
    if (platform == null) {
      skipped[name] = 'This network is not supported.';
      continue;
    }
    if (providerFor(platform, ResearchOperation.search) == null) {
      skipped[name] = 'Needs a public profile or company link.';
      continue;
    }
    final format = name.toLowerCase().contains('shorts')
        ? ContentFormat.shortVideo
        : ContentFormat.any;
    if (!seen.add((platform, format))) continue;
    requests.add(
      ResearchRequest(
        operationId: '$requestId:${platform.name}:search:${format.name}',
        purpose: purpose,
        caller: caller,
        need: ResearchNeed(
          platform: platform,
          operation: ResearchOperation.search,
          query: topic.trim(),
          filters: ResearchFilters(format: format),
        ),
        projectId: projectId,
        itemId: itemId,
        maxAge: needsFreshEvidence
            ? ResearchRequest.freshMaxAge
            : ResearchRequest.defaultMaxAge,
        restrictions: restrictions,
        origin: origin,
        cancellation: stop,
      ),
    );
  }
  return (requests: requests, skipped: skipped);
}
