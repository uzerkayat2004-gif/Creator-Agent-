/// Reads provider result rows into typed evidence. Only fields a source
/// actually returned are filled in.
library;

import 'research_contracts.dart';

/// The result rows inside a provider answer, whatever wrapper it uses.
List<Object?>? resultRows(Object? value, [int depth = 0]) {
  if (value is List) return value;
  if (value is! Map || depth > 3) return null;
  for (final key in const [
    'untrustedData',
    'output',
    'videos',
    'posts',
    'reels',
    'comments',
    'results',
    'items',
    'pages',
    'series',
    'data',
  ]) {
    final rows = resultRows(value[key], depth + 1);
    if (rows != null) return rows;
  }
  return null;
}

String? _text(Object? value) {
  if (value is num) return '$value';
  return value is String && value.trim().isNotEmpty ? value.trim() : null;
}

(String, Object)? _first(Map row, List<String> keys) {
  for (final key in keys) {
    final value = row[key];
    if (value != null && value != '') return (key, value as Object);
  }
  return null;
}

DateTime? _date(Object? value) {
  if (value is num && value > 1000000000) {
    return DateTime.fromMillisecondsSinceEpoch(
      (value > 100000000000 ? value : value * 1000).toInt(),
      isUtc: true,
    );
  }
  return value is String ? DateTime.tryParse(value) : null;
}

const _linkKeys = [
  'canonicalUrl',
  'url',
  'permalink',
  'link',
  'postUrl',
  'post_url',
  'videoUrl',
  'video_url',
  'linkedinUrl',
];
const _idKeys = [
  'platformId',
  'videoId',
  'video_id',
  'postId',
  'post_id',
  'commentId',
  'shortcode',
  'code',
  'urn',
  'pk',
  'id',
];
const _metricKeys = {
  'views': ['views', 'viewCount', 'view_count', 'playCount', 'play_count'],
  'likes': ['likes', 'likeCount', 'like_count', 'score', 'reactions'],
  'comments': ['commentCount', 'comment_count', 'numComments', 'replyCount'],
  'shares': ['shares', 'shareCount', 'repostCount', 'retweetCount'],
  'followers': ['followers', 'followerCount', 'subscriberCount'],
};

/// Null when [row] carries nothing that identifies it on [platform].
ResearchEvidence? evidenceFromRow(
  Map row, {
  required ResearchProvider provider,
  required ResearchPlatform platform,
  required ResearchOperation operation,
  required DateTime observedAt,
  ResearchResource? resource,
}) {
  final link = _first(row, _linkKeys);
  var url = link == null ? null : _text(link.$2);
  if (url != null &&
      url.startsWith('/') &&
      platform == ResearchPlatform.reddit) {
    url = 'https://www.reddit.com$url';
  }
  final parsedUrl = url == null ? null : Uri.tryParse(url);
  if (parsedUrl != null &&
      parsedUrl.host.isNotEmpty &&
      !platform.ownsHost(parsedUrl.host)) {
    return null;
  }
  // One post reached through two link spellings keeps one identity.
  final parsed = url == null || platform == ResearchPlatform.web
      ? null
      : ResearchResource.parse(
          platform,
          url.replaceFirst('http://', 'https://'),
        );
  final idField = _first(row, _idKeys);
  var id = parsed?.kind == ResourceKind.content
      ? parsed!.id
      : idField == null
      ? null
      : _text(idField.$2);
  final excerptField = _first(row, const [
    'text',
    'description',
    'summary',
    'snippet',
    'caption',
    'body',
    'content',
    'selftext',
    'transcript',
  ]);
  var excerpt = excerptField == null ? null : _text(excerptField.$2);
  final transcript = operation == ResearchOperation.transcript;
  if (transcript) id ??= resource?.id;
  if (platform == ResearchPlatform.web) id = null;
  if (id == null && url == null && !(transcript && excerpt != null)) {
    return null;
  }
  final limit = transcript ? 12000 : 500;
  if (excerpt != null && excerpt.length > limit) {
    excerpt = '${excerpt.substring(0, limit)}…';
  }
  final authorField = _first(row, const [
    'channel',
    'author',
    'authorName',
    'ownerName',
    'company',
    'subreddit',
    'user',
  ]);
  final author = authorField?.$2;
  final date = _first(row, const [
    'publishedAt',
    'published_at',
    'postedAt',
    'posted_at',
    'createdAt',
    'created_at',
    'created_utc',
    'takenAt',
    'taken_at',
    'uploadDate',
    'date',
  ]);
  final published = date == null ? null : _date(date.$2);
  final duration = _first(row, const [
    'durationSec',
    'durationSeconds',
    'duration_seconds',
    'duration',
  ]);
  final durationSec = duration?.$2 is num
      ? (duration!.$2 as num).round()
      : null;
  final title = _text(row['title']) ?? _text(row['name']);

  // Only the network saying so confirms a format. Length never does.
  var kind = switch (operation) {
    ResearchOperation.comments => ContentKind.comment,
    ResearchOperation.profile => ContentKind.account,
    ResearchOperation.transcript => ContentKind.transcript,
    ResearchOperation.webFetch || ResearchOperation.search
        when platform == ResearchPlatform.web =>
      ContentKind.page,
    _ => switch (platform) {
      ResearchPlatform.youtube => ContentKind.video,
      ResearchPlatform.tiktok => ContentKind.shortVideo,
      ResearchPlatform.instagram => ContentKind.shortVideo,
      _ => ContentKind.post,
    },
  };
  var confidence = FormatConfidence.unknown;
  if (kind == ContentKind.shortVideo) confidence = FormatConfidence.confirmed;
  if (platform == ResearchPlatform.youtube && kind == ContentKind.video) {
    final path = parsedUrl?.pathSegments ?? const <String>[];
    if (path.firstOrNull == 'shorts' || row['isShort'] == true) {
      kind = ContentKind.shortVideo;
      confidence = FormatConfidence.confirmed;
    } else if (row['isShort'] == false) {
      confidence = FormatConfidence.confirmed;
    } else if ('${title ?? ''} ${excerpt ?? ''}'.toLowerCase().contains(
          '#shorts',
        ) ||
        durationSec != null && durationSec <= 60) {
      confidence = FormatConfidence.inferred;
    }
  }

  final metrics = <EvidenceMetric>[];
  final provenance = <String, String>{
    if (provider != ResearchProvider.ownerRecords) 'access': 'public',
  };
  for (final entry in _metricKeys.entries) {
    final found = _first(row, entry.value);
    if (found != null && found.$2 is num) {
      metrics.add(EvidenceMetric(entry.key, found.$2 as num));
      provenance[entry.key] = found.$1;
    }
  }
  if (link != null) provenance['url'] = link.$1;
  if (published != null) provenance['publishedAt'] = date!.$1;
  if (excerpt != null) provenance['excerpt'] = excerptField!.$1;

  return ResearchEvidence(
    provider: provider,
    platform: platform,
    kind: kind,
    observedAt: observedAt,
    canonicalId: id,
    url: platform == ResearchPlatform.youtube && id != null && url == null
        ? 'https://www.youtube.com/watch?v=$id'
        : parsed?.url ?? url,
    title: title,
    author: author is Map
        ? _text(author['name'] ?? author['username'] ?? author['handle'])
        : _text(author),
    channelId: author is Map ? _text(author['id']) : _text(row['channelId']),
    channelHandle: author is Map ? _text(author['handle']) : null,
    publishedAt: published,
    durationSec: durationSec,
    formatConfidence: confidence,
    metrics: metrics,
    excerpt: excerpt,
    provenance: provenance,
    missing: [
      if (url == null) 'url',
      if (title == null && excerpt == null) 'text',
      if (published == null) 'publishedAt',
      if (author == null) 'author',
      if (!metrics.any((m) => m.name == 'views')) 'views',
      if (transcript && row['complete'] != true) 'complete',
    ],
  );
}
