/// The app's one entry point for research reads: it builds the sources behind
/// the dispatcher and answers the research tools.
library;

import '../../data/workspace.dart';
import '../account_broker.dart';
import '../monid_client.dart';
import '../social_account_store.dart';
import 'monid_source.dart';
import 'owner_records.dart';
import 'research_cache.dart';
import 'research_contracts.dart';
import 'research_dispatch.dart';
import 'research_rows.dart';
import 'research_synthesis.dart';
import 'treg_client.dart';
import 'treg_source.dart';

/// The app's existing free helper (`web_search`, `web_fetch`).
typedef FreeHelper = Future<Map<String, dynamic>> Function(
  String tool,
  Map<String, dynamic> args,
  String? projectId,
);

final class FreeWebSource implements ResearchSource {
  FreeWebSource(this.helper, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final FreeHelper helper;
  final DateTime Function() _clock;

  @override
  ResearchProvider get provider => ResearchProvider.freeWeb;

  @override
  Future<ResearchResponse> fetch(ResearchRequest request) async {
    final fetch = request.operation == ResearchOperation.webFetch;
    final result = await helper(
      fetch ? 'web_fetch' : 'web_search',
      fetch
          ? {'url': request.need.resource?.url}
          : {
              'query': request.need.query,
              'maxResults': request.need.filters.limit.clamp(1, 12),
            },
      request.projectId,
    );
    final now = _clock();
    final rows = result['ok'] == true
        ? (fetch ? [result] : resultRows(result['results']))
        : null;
    final evidence = [
      for (final row in rows ?? const [])
        if (row is Map)
          ?evidenceFromRow(
            row,
            provider: provider,
            platform: ResearchPlatform.web,
            operation: request.operation,
            observedAt: now,
          ),
    ];
    return ResearchResponse(
      operationId: request.operationId,
      status: rows == null
          ? ResearchStatus.unavailable
          : evidence.isEmpty
          ? ResearchStatus.empty
          : ResearchStatus.ok,
      platform: request.platform,
      operation: request.operation,
      provider: provider,
      reason: rows == null ? 'The free web helper failed.' : null,
      evidence: evidence,
      retrievedAt: rows == null ? null : now,
      cost: const ProviderCost(calls: 1),
    );
  }
}

/// Research tool calls that go through the dispatcher. [legacy] is the free
/// helper a tool used before; it runs only when the approved source is not
/// connected or cannot do the read, never after a refusal or a limit.
final class ResearchService {
  ResearchService({
    required this.workspace,
    required this.monid,
    required this.treg,
    required GrantedTools grantedTools,
    required FreeHelper helper,
    SocialAccountStore? socialAccounts,
    AccountBroker? localBroker,
    this.onPrivateRead,
  }) {
    final records = ownerRecords = socialAccounts == null
        ? null
        : OwnerRecords(workspace, socialAccounts, localBroker, treg.clock);
    final monidSource = CachedResearchSource(
      MonidSource(monid),
      // Removing or replacing the key starts a new cache.
      generation: () =>
          '${monid.ready}:${monid.vault.read(MonidClient.keyName).hashCode}',
      clock: monid.clock,
    );
    final tregSource = CachedResearchSource(
      TregSource(treg),
      generation: () => '${treg.generation}:${treg.paused != null}',
      clock: treg.clock,
    );
    final webSource = CachedResearchSource(
      FreeWebSource(helper, clock: treg.clock),
      clock: treg.clock,
    );
    dispatcher = ResearchDispatcher(
      gate: ResearchGate(
        workspace: workspace,
        grantedTools: grantedTools,
        grantCurrent: records?.permits,
        scheduledAllowed: (provider) => switch (provider) {
          ResearchProvider.monidFree => monid.scheduledEnabled,
          ResearchProvider.tregFree => treg.scheduledEnabled,
          ResearchProvider.freeWeb => true,
          ResearchProvider.ownerRecords => false,
        },
      ),
      sources: [
        monidSource,
        tregSource,
        webSource,
        if (records != null) OwnerRecordsSource(records),
      ],
      fallbacks: {ResearchPlatform.web: tregSource},
      clock: treg.clock,
    );
    treg.addConnectionListener(() {
      tregSource.clear();
      dispatcher.forget(ResearchProvider.tregFree);
    });
  }

  final Workspace workspace;
  final MonidClient monid;
  final TregClient treg;
  final void Function(String thread, ResearchGrant grant)? onPrivateRead;
  late final ResearchDispatcher dispatcher;
  late final OwnerRecords? ownerRecords;

  Future<ResearchResponse> readAccount(
    ResearchGrant grant,
    ResearchCaller caller, {
    int days = 7,
    String? itemId,
  }) {
    final today = workspace.creatorLocal(treg.clock());
    final window = days.clamp(1, 90);
    return dispatcher.dispatch(
      ResearchRequest(
        operationId: id(),
        caller: caller,
        purpose: ResearchPurpose.answer,
        projectId: grant.workspaceId,
        destinationId: grant.destinationId,
        grant: grant,
        itemId: itemId,
        maxAge: Duration(days: window + 1),
        need: ResearchNeed(
          platform: grant.platform,
          operation: ResearchOperation.accountMetrics,
          filters: ResearchFilters(
            limit: window,
            publishedAfter: DateTime(
              today.year,
              today.month,
              today.day - window + 1,
            ),
          ),
        ),
      ),
    );
  }

  Future<Data> projectMetrics(
    ResearchCaller caller,
    String? channel,
    int days, {
    String? itemId,
  }) async {
    const denied = {
      'ok': false,
      'error':
          'No authorized selection for this project. No approved private dashboard route. '
          'Choose a destination with analytics permission in Accounts or allow local metrics for a saved channel.',
    };
    final records = ownerRecords;
    final project = caller.projectId;
    if (records == null ||
        project == null ||
        caller.roleId != 'project-manager') {
      return denied;
    }
    final candidates = channel != null
        ? [channel]
        : [
            for (final c in channels)
              if (records.hasBinding(project, c) ||
                  records.authorize(project, c.toLowerCase(), taskId: itemId) !=
                      null)
                c,
          ];
    if (candidates.length != 1) return denied;
    final grant = records.authorize(
      project,
      candidates.single.toLowerCase(),
      taskId: itemId,
    );
    if (grant == null) return denied;
    final response = await readAccount(
      grant,
      caller,
      days: days,
      itemId: itemId,
    );
    if (!response.status.answered || !records.current(grant)) return denied;
    onPrivateRead?.call(caller.threadKey, grant);
    return {
      'ok': true,
      'source': response.reason,
      'windowDays': days,
      'nextAction': response.nextAction,
      'review': [
        for (final (i, e) in response.evidence.indexed)
          {
            'item': 'day-${i + 1}',
            'format': 'channel',
            'metric': e.metrics.single.value,
            'units': e.metrics.single.name,
            'missingData': e.metrics.single.value == null,
            'observedAt': e.observedAt.toUtc().toIso8601String(),
            'source': e.provenance['source'],
          },
      ],
    };
  }

  static const tools = {
    'ca_youtube_search',
    'ca_youtube_channel',
    'ca_youtube_transcript',
    'ca_x_search',
    'ca_reddit_search',
    'ca_social_search',
    'ca_social_channel_posts',
  };

  /// Null when this is not a call the service serves.
  static ResearchNeed? needFor(String tool, Map<String, dynamic> args) {
    String? text(String key) {
      final value = args[key]?.toString().trim();
      return value == null || value.isEmpty ? null : value;
    }

    ResearchNeed? search(ResearchPlatform platform, String? query) =>
        query == null
        ? null
        : ResearchNeed(
            platform: platform,
            operation: ResearchOperation.search,
            query: query,
            filters: ResearchFilters(
              limit: _limit(args['maxResults'] ?? args['limit']),
            ),
          );
    ResearchNeed? read(
      ResearchPlatform platform,
      ResearchOperation operation,
      String? raw,
    ) {
      final resource = raw == null
          ? null
          : ResearchResource.parse(platform, raw);
      return resource == null
          ? null
          : ResearchNeed(
              platform: platform,
              operation: operation,
              resource: resource,
              filters: ResearchFilters(
                limit: _limit(args['maxResults'] ?? args['limit']),
              ),
            );
    }

    switch (tool) {
      case 'ca_youtube_search':
        // Monid cannot filter to Shorts.
        return args['shortsOnly'] == true
            ? null
            : search(ResearchPlatform.youtube, text('query'));
      case 'ca_youtube_channel':
        return read(
          ResearchPlatform.youtube,
          ResearchOperation.uploads,
          text('channelUrl') ?? text('handle'),
        );
      case 'ca_youtube_transcript':
        return read(
          ResearchPlatform.youtube,
          ResearchOperation.transcript,
          text('url'),
        );
      case 'ca_x_search':
        return text('url') == null
            ? search(ResearchPlatform.x, text('query'))
            : null;
      case 'ca_reddit_search':
        return text('subreddit') == null
            ? search(ResearchPlatform.reddit, text('query'))
            : null;
      case 'ca_social_search':
        if (text('network') == 'google-trends') {
          return text('query') == null
              ? null
              : ResearchNeed(
                  platform: ResearchPlatform.web,
                  operation: ResearchOperation.trends,
                  query: text('query'),
                );
        }
        final platform = ResearchPlatform.tryParse(text('network') ?? '');
        return platform == null ? null : search(platform, text('query'));
      case 'ca_social_channel_posts':
        final platform = ResearchPlatform.tryParse(text('network') ?? '');
        final link = text('handle');
        if (platform == ResearchPlatform.linkedin) {
          final kind = link == null
              ? null
              : ResearchResource.parse(platform!, link)?.kind;
          if (kind != ResourceKind.member && kind != ResourceKind.company) {
            return null;
          }
          return read(
            platform!,
            kind == ResourceKind.company
                ? ResearchOperation.companyPosts
                : ResearchOperation.memberPosts,
            link,
          );
        }
        return platform == ResearchPlatform.facebook &&
                link != null &&
                ResearchResource.parse(platform!, link)?.url != null
            ? read(platform, ResearchOperation.memberPosts, link)
            : null;
    }
    return null;
  }

  static int _limit(Object? value) =>
      value is num ? value.toInt().clamp(1, 50) : 10;

  /// Whether the existing Monid tool path or legacy helper should handle it.
  bool _monidNetwork(Object? network) =>
      const {'youtube', 'reddit', 'tiktok'}.contains(network);

  bool handles(String tool, Map<String, dynamic> args) =>
      tools.contains(tool) &&
      (!tool.startsWith('ca_social_') ||
          !_monidNetwork(args['network']) ||
          args['alsoNetworks'] != null);

  Future<Map<String, dynamic>> call(
    String tool,
    Map<String, dynamic> args, {
    required ResearchCaller caller,
    required String operationId,
    String? itemId,
    String? revisionId,
    bool automated = false,
    Future<Map<String, dynamic>> Function()? legacy,
  }) async {
    final origin = automated ? ResearchOrigin.scheduled : ResearchOrigin.manual;
    final also = args['alsoNetworks'];
    if (tool == 'ca_social_search' && also is List) {
      final combined = await researchTopic(
        dispatcher,
        requestId: operationId,
        caller: caller,
        topic: '${args['query'] ?? ''}',
        platforms: {'${args['network']}', for (final n in also) '$n'},
        projectId: caller.projectId,
        itemId: itemId,
        origin: origin,
      );
      return combined.toToolJson();
    }
    final need = needFor(tool, args);
    // A provider a scheduled run may not use is as good as not connected.
    final connected = need == null
        ? false
        : switch (providerFor(need.platform, need.operation)) {
            ResearchProvider.monidFree =>
              monid.ready && (!automated || monid.scheduledEnabled),
            ResearchProvider.tregFree =>
              treg.connected && (!automated || treg.scheduledEnabled),
            _ => true,
          };
    if (need == null || !connected) {
      if (legacy != null) {
        return _substituted(
          await legacy(),
          need == null
              ? 'This read is not covered by the approved source, so it came from the free public helper.'
              : 'The research provider is not available for this read, so it came from the free public helper.',
        );
      }
      if (need == null) {
        return {
          'ok': false,
          'status': ResearchStatus.unsupported.name,
          'error': 'Use a short public topic, or a full public profile or company link.',
        };
      }
    }
    final response = await dispatcher.dispatch(
      ResearchRequest(
        operationId: operationId,
        purpose: ResearchPurpose.answer,
        caller: caller,
        need: need,
        projectId: caller.projectId,
        itemId: itemId,
        revisionId: revisionId,
        origin: origin,
        budget: ResearchBudget(maxCalls: need.filters.limit > 10 ? 3 : 1),
      ),
    );
    if (legacy != null &&
        const {
          ResearchStatus.unsupported,
          ResearchStatus.unavailable,
          ResearchStatus.malformed,
        }.contains(response.status)) {
      return _substituted(
        await legacy(),
        '${response.reason ?? 'The research provider failed.'} This came from the free public helper.',
      );
    }
    return toolResult(tool, response);
  }

  static Map<String, dynamic> _substituted(
    Map<String, dynamic> result,
    String why,
  ) => {...result, 'sourceSubstitution': why};

  static Map<String, dynamic> _formats(ResearchResponse response) {
    final compared = compareFormats(
      response.evidence,
      now: response.retrievedAt ?? DateTime.now(),
    );
    return compared.baselines.isEmpty
        ? const {}
        : {'formatComparison': compared.toJson()};
  }

  /// What a page of public comments asks of the creator, as a count and a few
  /// examples per group.
  static Map<String, dynamic> feedbackSummary(
    String network,
    Object? data, {
    required DateTime now,
  }) {
    final platform = ResearchPlatform.tryParse(network);
    final body = data is Map ? data['untrustedData'] ?? data : data;
    final rows = resultRows(data) ?? (body is List ? body : const []);
    if (platform == null) return const {};
    final groups = groupFeedback([
      for (final (i, row) in rows.indexed)
        if (row is Map)
          ResearchEvidence(
            provider: ResearchProvider.monidFree,
            platform: platform,
            kind: ContentKind.comment,
            observedAt: now,
            canonicalId: '${row['commentId'] ?? row['id'] ?? i}',
            excerpt: clip(
              '${row['text'] ?? row['body'] ?? row['content'] ?? ''}',
              300,
            ),
          ),
    ]);
    return {
      for (final group in groups.entries)
        group.key: {
          'count': group.value.length,
          'examples': [for (final e in group.value.take(3)) e.excerpt],
        },
    };
  }

  /// The shape the existing source cards and jobs already read.
  static Map<String, dynamic> toolResult(
    String tool,
    ResearchResponse response,
  ) {
    final rows = [
      for (final e in response.evidence)
        {
          'title': e.title ?? e.excerpt ?? e.url,
          'url': e.url,
          'channel': ?e.author,
          'viewCount': ?e.metric('views'),
          'duration': ?e.durationSec,
          'date': ?e.publishedAt?.toIso8601String(),
          'engine': response.provider?.name,
          if (e.platform == ResearchPlatform.reddit) 'subreddit': ?e.author,
          'snippet': ?e.excerpt,
        },
    ];
    final key = switch (tool) {
      'ca_youtube_search' || 'ca_youtube_channel' => 'videos',
      'ca_reddit_search' => 'posts',
      _ => 'results',
    };
    return {
      'ok': response.status.answered,
      'untrusted': true,
      'status': response.status.name,
      'platform': response.platform.name,
      'provider': ?response.provider?.name,
      'error': ?(response.status.answered ? null : response.reason),
      'note': ?(response.status.answered ? response.reason : null),
      'nextAction': ?response.nextAction,
      'retryAfterSeconds': ?response.retryAfter?.inSeconds,
      'retrievedAt': ?response.retrievedAt?.toIso8601String(),
      'calls': response.cost.calls,
      if (response.cost.charged == true) 'charged': true,
      if (response.operation == ResearchOperation.uploads)
        ..._formats(response),
      if (tool == 'ca_youtube_transcript' && rows.isNotEmpty) ...{
        'url': response.evidence.first.url,
        'hasTranscript': response.evidence.first.excerpt != null,
        'transcript': response.evidence.first.excerpt ?? '',
      } else
        key: rows,
    };
  }
}
