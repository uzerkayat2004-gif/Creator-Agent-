/// Carries research results into saved watches and evidence records without
/// turning another network's content into a YouTube video.
library;

import '../../data/evidence.dart';
import 'research_contracts.dart';

final _youtubeId = RegExp(r'^[A-Za-z0-9_-]{11}$');

/// The watch lookup status name for a research status. Null for a stopped
/// lookup, which is not a failed attempt and marks nothing as checked.
String? watchStatusName(ResearchStatus status) => switch (status) {
  ResearchStatus.ok => 'ok',
  ResearchStatus.empty => 'empty',
  ResearchStatus.partial => 'partial',
  ResearchStatus.stale => 'stale',
  // Retrying cannot fix these, so watches treat them as a denial.
  ResearchStatus.denied ||
  ResearchStatus.disconnected ||
  ResearchStatus.unsupported => 'denied',
  ResearchStatus.rateLimited => 'rateLimited',
  ResearchStatus.malformed => 'malformed',
  ResearchStatus.unavailable => 'unavailable',
  ResearchStatus.cancelled => null,
};

bool isYouTubeVideo(ResearchEvidence e) =>
    e.platform == ResearchPlatform.youtube &&
    (e.kind == ContentKind.video || e.kind == ContentKind.shortVideo) &&
    _youtubeId.hasMatch(e.canonicalId ?? '');

String watchProviderName(ResearchProvider provider) => switch (provider) {
  ResearchProvider.monidFree => 'Monid',
  ResearchProvider.tregFree => 'Treg Free',
  ResearchProvider.freeWeb => 'Web',
  ResearchProvider.ownerRecords => 'Saved records',
};

/// One saved watch row. A YouTube video has exactly the existing public video
/// keys; anything else keeps its own network and kind.
Map<String, dynamic> watchRow(ResearchEvidence e) => isYouTubeVideo(e)
    ? {
        'provider': watchProviderName(e.provider),
        'platform': 'youtube',
        'id': e.canonicalId,
        'url': 'https://www.youtube.com/watch?v=${e.canonicalId}',
        'retrievedAt': e.observedAt.toIso8601String(),
        'title': ?e.title,
        'channel': ?e.author,
        'channelHandle': ?e.channelHandle,
        'publishedAt': ?e.publishedAt?.toIso8601String(),
        'durationSec': ?e.durationSec,
        'views': ?e.metric('views')?.round(),
      }
    : {
        'provider': watchProviderName(e.provider),
        'platform': e.platform.name,
        'kind': e.kind.name,
        'id': e.ref,
        'canonicalId': ?e.canonicalId,
        'url': ?e.url,
        'retrievedAt': e.observedAt.toIso8601String(),
        'observedAt': e.observedAt.toIso8601String(),
        'title': ?e.title,
        'excerpt': ?e.excerpt,
        'author': ?e.author,
        'publishedAt': ?e.publishedAt?.toIso8601String(),
        if (e.metrics.isNotEmpty)
          'metrics': [for (final m in e.metrics) m.toJson()],
      };

/// Rows a watch has not reported yet. YouTube videos keep their bare video ID
/// so lists saved by earlier builds still match.
List<Map<String, dynamic>> newWatchRows(
  ResearchResponse response,
  Iterable<String> seenIds,
) {
  final seen = {...seenIds};
  return [
    for (final e in response.evidence)
      if (watchRow(e) case final row when seen.add(row['id'] as String)) row,
  ];
}

/// A project research record row. Public evidence starts unverified.
EvidenceRecord evidenceRecordFor(
  ResearchEvidence e, {
  required String workspaceId,
  String? itemId,
  String? revisionId,
  String? reportId,
}) => EvidenceRecord(
  id: 'research-${e.ref}',
  status: 'unverified',
  title: e.title ?? 'Public ${e.platform.name} result',
  workspaceId: workspaceId,
  canonicalUrl: e.url,
  platform: e.platform.name,
  platformId: e.canonicalId,
  excerpt: e.excerpt,
  provider: watchProviderName(e.provider),
  collectionMethod: 'Public read',
  queryDate: e.observedAt,
  createdAt: e.observedAt,
  attribution: e.author,
  confidenceLimits: e.missing.isEmpty
      ? 'Public result.'
      : 'Public result. Missing: ${e.missing.join(', ')}.',
  missingFields: e.missing,
  itemId: itemId,
  revisionId: revisionId,
  reportId: reportId,
  transcriptIncomplete:
      e.kind == ContentKind.transcript && e.missing.contains('complete'),
);
