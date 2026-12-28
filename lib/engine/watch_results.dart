import '../data/secret_vault.dart';
import 'monid_client.dart';
import 'research/research_contracts.dart';
import 'research/research_synthesis.dart';
import 'research/research_watch_adapter.dart';

/// What a public lookup actually established. An answered lookup with nothing
/// in it is [empty] and is never confused with one that could not answer.
enum LookupStatus {
  ok,
  empty,
  partial,
  stale,
  denied,
  rateLimited,
  unavailable,
  malformed,
}

/// One public video as a provider reported it. Fields a provider did not
/// return stay null.
class PublicVideo {
  const PublicVideo({
    required this.provider,
    required this.id,
    required this.url,
    required this.retrievedAt,
    this.title,
    this.channel,
    this.channelHandle,
    this.publishedAt,
    this.durationSec,
    this.views,
  });

  final String provider;
  final String id;
  final String url;
  final DateTime retrievedAt;
  final String? title;
  final String? channel;
  final String? channelHandle;
  final DateTime? publishedAt;
  final int? durationSec;
  final int? views;

  Map<String, dynamic> toJson() => {
    'provider': provider,
    'platform': 'youtube',
    'id': id,
    'url': url,
    'retrievedAt': retrievedAt.toIso8601String(),
    'title': ?title,
    'channel': ?channel,
    'publishedAt': ?publishedAt?.toIso8601String(),
    'durationSec': ?durationSec,
    'views': ?views,
  };
}

class VideoLookup {
  const VideoLookup(
    this.status,
    this.provider, {
    this.videos = const [],
    this.researchRows = const [],
    this.unidentifiedCount = 0,
    this.reason,
    this.nextAction,
    this.retryAfter,
    this.retrievedAt,
    this.allowFallback = true,
  });

  final LookupStatus status;
  final String provider;
  final List<PublicVideo> videos;
  final List<Map<String, dynamic>> researchRows;
  final int unidentifiedCount;
  final String? reason;
  final String? nextAction;
  final Duration? retryAfter;
  final DateTime? retrievedAt;
  final bool allowFallback;

  /// The provider answered, so its contents may be counted.
  bool get answered => const {
    LookupStatus.ok,
    LookupStatus.empty,
    LookupStatus.partial,
  }.contains(status);

  static const directProvider = 'YouTube';
  static const monidProvider = 'Monid';

  /// Older results cannot say what is new now.
  static const maxAge = Duration(hours: 12);

  static final _videoId = RegExp(r'^[A-Za-z0-9_-]{11}$');

  /// Reads the native YouTube helper, whose contract is `videos`. A general
  /// page returned under `results` is not evidence about YouTube.
  factory VideoLookup.direct(Object? raw, DateTime now) {
    if (raw is! Map) {
      return const VideoLookup(
        LookupStatus.malformed,
        directProvider,
        reason: 'YouTube returned an unreadable answer.',
      );
    }
    if (raw['ok'] != true) {
      final error = SecretVault.redact('${raw['error'] ?? ''}');
      final low = error.toLowerCase();
      final limited =
          low.contains('429') ||
          low.contains('rate limit') ||
          low.contains('too many requests');
      final denied =
          low.contains('sign in') ||
          low.contains('403') ||
          low.contains('forbidden') ||
          low.contains('private');
      return VideoLookup(
        limited
            ? LookupStatus.rateLimited
            : denied
            ? LookupStatus.denied
            : LookupStatus.unavailable,
        directProvider,
        reason: limited
            ? 'YouTube asked the app to slow down.'
            : denied
            ? 'YouTube did not allow this public lookup.'
            : 'YouTube could not be checked.',
      );
    }
    final list = raw['videos'];
    if (list is! List) {
      return VideoLookup(
        raw['results'] is List
            ? LookupStatus.unavailable
            : LookupStatus.malformed,
        directProvider,
        reason: 'Only general web results came back, not YouTube videos.',
      );
    }
    if (list.isEmpty &&
        (raw['incomplete'] == true ||
            '${raw['source'] ?? ''}'.contains('fallback'))) {
      return const VideoLookup(
        LookupStatus.unavailable,
        directProvider,
        reason: 'YouTube could not be checked.',
      );
    }
    return VideoLookup._rows(
      list,
      directProvider,
      DateTime.tryParse('${raw['fetchedAt'] ?? ''}') ?? now,
      now,
      incomplete: raw['incomplete'] == true,
    );
  }

  factory VideoLookup.monid(MonidResult result, DateTime now) {
    if (result.outcome != MonidOutcome.ok &&
        result.outcome != MonidOutcome.empty) {
      return VideoLookup(
        switch (result.outcome) {
          MonidOutcome.rateLimited => LookupStatus.rateLimited,
          MonidOutcome.invalidKey ||
          MonidOutcome.paymentRequired ||
          MonidOutcome.blockedPrice ||
          MonidOutcome.blockedPolicy => LookupStatus.denied,
          MonidOutcome.malformed => LookupStatus.malformed,
          _ => LookupStatus.unavailable,
        },
        monidProvider,
        reason: result.reason,
        retryAfter: result.retryAfter,
      );
    }
    var value = result.data;
    if (value is Map && value.containsKey('untrustedData')) {
      value = value['untrustedData'];
    }
    if (value is Map) {
      value = value['videos'] ?? value['items'] ?? value['results'];
    }
    if (value is! List) {
      return result.outcome == MonidOutcome.empty
          ? VideoLookup(
              LookupStatus.empty,
              monidProvider,
              retrievedAt: result.retrievedAt ?? now,
            )
          : const VideoLookup(
              LookupStatus.malformed,
              monidProvider,
              reason: 'The public lookup returned an unreadable answer.',
            );
    }
    return VideoLookup._rows(
      value,
      monidProvider,
      result.retrievedAt ?? now,
      now,
    );
  }

  static VideoLookup? research(
    ResearchResponse result, {
    required bool allowFallback,
  }) {
    final name = watchStatusName(result.status);
    if (name == null) return null;
    if (result.platform != ResearchPlatform.youtube) {
      return VideoLookup(
        LookupStatus.values.byName(name),
        result.provider == null
            ? result.platform.name
            : watchProviderName(result.provider!),
        researchRows: result.status.answered
            ? newWatchlistRows(CombinedResearch([result], const {}), const {})
            : const [],
        unidentifiedCount: result.unidentified.length,
        reason: result.reason,
        nextAction: result.nextAction,
        retryAfter: result.retryAfter,
        retrievedAt: result.retrievedAt,
        allowFallback: false,
      );
    }
    var status = LookupStatus.values.byName(name);
    var reason = result.reason;
    final videos = <PublicVideo>[];
    if (result.status.answered) {
      final identified = result.evidence.where(isYouTubeVideo).toList();
      final rows = newWatchlistRows(
        CombinedResearch([result.copyWith(evidence: identified)], const {}),
        const {},
      );
      for (final row in rows) {
        final at = DateTime.parse(row['retrievedAt'] as String);
        if (_video(row, monidProvider, at) case final video?) videos.add(video);
      }
      if (identified.length < result.evidence.length) {
        status = videos.isEmpty ? LookupStatus.malformed : LookupStatus.partial;
        reason ??= 'Some results could not be identified as YouTube videos.';
      }
    }
    return VideoLookup(
      status,
      monidProvider,
      videos: videos,
      reason: reason,
      nextAction: result.nextAction,
      retryAfter: result.retryAfter,
      retrievedAt: result.retrievedAt,
      allowFallback: allowFallback,
    );
  }

  factory VideoLookup._rows(
    List rows,
    String provider,
    DateTime retrieved,
    DateTime now, {
    bool incomplete = false,
  }) {
    final videos = <PublicVideo>[];
    final seen = <String>{};
    var dropped = 0;
    for (final row in rows) {
      final video = row is Map ? _video(row, provider, retrieved) : null;
      if (video == null) {
        dropped++;
      } else if (seen.add(video.id)) {
        videos.add(video);
      }
    }
    if (rows.isNotEmpty && videos.isEmpty) {
      return VideoLookup(
        LookupStatus.malformed,
        provider,
        reason: 'The results did not contain identifiable YouTube videos.',
      );
    }
    final old = now.difference(retrieved) > maxAge;
    return VideoLookup(
      old
          ? LookupStatus.stale
          : videos.isEmpty
          ? LookupStatus.empty
          : dropped > 0 || incomplete
          ? LookupStatus.partial
          : LookupStatus.ok,
      provider,
      videos: videos,
      reason: old
          ? 'The saved results are too old to say what is new.'
          : dropped > 0
          ? '$dropped result${dropped == 1 ? '' : 's'} could not be identified.'
          : null,
      retrievedAt: retrieved,
    );
  }

  static PublicVideo? _video(Map row, String provider, DateTime at) {
    String? text(Object? value) =>
        value is String && value.trim().isNotEmpty ? value.trim() : null;
    int? number(Object? value) => value is num ? value.round() : null;
    String? idIn(Object? value) {
      final uri = Uri.tryParse(text(value) ?? '');
      if (uri == null) return null;
      final host = uri.host.toLowerCase();
      if (host == 'youtu.be') return uri.pathSegments.firstOrNull;
      if (host != 'youtube.com' && !host.endsWith('.youtube.com')) return null;
      final parts = uri.pathSegments;
      return uri.queryParameters['v'] ??
          (parts.length > 1 && const {'shorts', 'live'}.contains(parts.first)
              ? parts[1]
              : null);
    }

    final link = row['canonicalUrl'] ?? row['url'];
    // A link elsewhere means the row is not a YouTube result at all.
    final host = Uri.tryParse(text(link) ?? '')?.host.toLowerCase() ?? '';
    if (host.isNotEmpty &&
        host != 'youtu.be' &&
        host != 'youtube.com' &&
        !host.endsWith('.youtube.com')) {
      return null;
    }
    final id = [
      row['platformId'],
      row['videoId'],
      row['id'],
      idIn(link),
    ].map(text).whereType<String>().where(_videoId.hasMatch).firstOrNull;
    if (id == null) return null;
    final channel = row['channel'];
    final date = text(
      row['publishedAt'] ??
          row['published_at'] ??
          row['postedAt'] ??
          row['uploadDate'],
    );
    return PublicVideo(
      provider: provider,
      id: id,
      url: 'https://www.youtube.com/watch?v=$id',
      retrievedAt: at,
      title: text(row['title']),
      channel: channel is Map ? text(channel['name']) : text(channel),
      channelHandle: channel is Map
          ? text(channel['handle'])
          : text(row['channelHandle']),
      publishedAt: date == null ? null : DateTime.tryParse(date),
      durationSec: number(row['durationSec'] ?? row['durationSeconds']),
      views: number(row['viewCount'] ?? row['views']),
    );
  }
}

/// A creator the owner asked to watch: a handle, a channel address or a name.
class WatchedChannel {
  const WatchedChannel._(this.name, this.address);

  factory WatchedChannel.parse(String raw) {
    final text = raw.trim();
    if (RegExp(r'^@[\w.\-]{2,60}$').hasMatch(text)) {
      return WatchedChannel._(text, text);
    }
    if (RegExp(r'^UC[\w-]{22}$').hasMatch(text)) {
      return WatchedChannel._(text, 'https://www.youtube.com/channel/$text');
    }
    final uri = Uri.tryParse(text.startsWith('http') ? text : 'https://$text');
    final host = uri?.host.toLowerCase().replaceFirst('www.', '');
    final parts = uri?.pathSegments.where((p) => p.isNotEmpty).toList() ?? [];
    if (host == 'youtube.com' && parts.isNotEmpty) {
      if (parts.first.startsWith('@')) {
        return WatchedChannel._(parts.first, parts.first);
      }
      if (parts.length > 1 && parts.first == 'channel') {
        return WatchedChannel._(
          parts[1],
          'https://www.youtube.com/channel/${parts[1]}',
        );
      }
    }
    return WatchedChannel._(text, null);
  }

  final String name;

  /// Set when the exact channel is known, so its own uploads can be read.
  final String? address;

  static String _plain(String text) =>
      text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

  /// A name search also returns other people's videos about the creator.
  bool matches(PublicVideo video) {
    if (address != null) return true;
    final wanted = _plain(name);
    return wanted.isNotEmpty &&
        [
          video.channel,
          video.channelHandle,
        ].whereType<String>().any((value) => _plain(value) == wanted);
  }
}
