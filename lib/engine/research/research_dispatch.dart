import 'dart:async';

import '../../data/workspace.dart';
import '../../data/workspace_contracts.dart';
import 'research_contracts.dart';

/// The one place that says which source serves a network and operation.
const Map<ResearchPlatform, (ResearchProvider, Set<ResearchOperation>)>
researchRoutes = {
  ResearchPlatform.youtube: (
    ResearchProvider.monidFree,
    {
      ResearchOperation.search,
      ResearchOperation.item,
      ResearchOperation.profile,
      ResearchOperation.uploads,
      ResearchOperation.transcript,
      ResearchOperation.comments,
    },
  ),
  ResearchPlatform.tiktok: (
    ResearchProvider.monidFree,
    {
      ResearchOperation.search,
      ResearchOperation.item,
      ResearchOperation.profile,
      ResearchOperation.uploads,
      ResearchOperation.transcript,
      ResearchOperation.comments,
    },
  ),
  ResearchPlatform.reddit: (
    ResearchProvider.monidFree,
    {
      ResearchOperation.search,
      ResearchOperation.item,
      ResearchOperation.profile,
      ResearchOperation.communityPosts,
      ResearchOperation.comments,
    },
  ),
  ResearchPlatform.instagram: (
    ResearchProvider.tregFree,
    {ResearchOperation.search},
  ),
  ResearchPlatform.x: (ResearchProvider.tregFree, {ResearchOperation.search}),
  ResearchPlatform.linkedin: (
    ResearchProvider.tregFree,
    {ResearchOperation.memberPosts, ResearchOperation.companyPosts},
  ),
  ResearchPlatform.facebook: (
    ResearchProvider.tregFree,
    {ResearchOperation.memberPosts},
  ),
  ResearchPlatform.threads: (
    ResearchProvider.tregFree,
    {ResearchOperation.search},
  ),
  ResearchPlatform.web: (
    ResearchProvider.freeWeb,
    {ResearchOperation.search, ResearchOperation.webFetch},
  ),
};

/// Null when no approved source covers the pair.
ResearchProvider? providerFor(
  ResearchPlatform platform,
  ResearchOperation operation,
) {
  if (operation.private) return ResearchProvider.ownerRecords;
  if (platform == ResearchPlatform.web &&
      operation == ResearchOperation.trends) {
    return ResearchProvider.tregFree;
  }
  final route = researchRoutes[platform];
  return route != null && route.$2.contains(operation) ? route.$1 : null;
}

/// A source. It is only reached through [ResearchDispatcher].
abstract interface class ResearchSource {
  ResearchProvider get provider;
  Future<ResearchResponse> fetch(ResearchRequest request);
}

final class ResearchRefusal {
  const ResearchRefusal(this.status, this.reason, [this.nextAction]);
  final ResearchStatus status;
  final String reason;
  final String? nextAction;
}

/// The tools the caller holds right now, from the app's own capability grant.
typedef GrantedTools = Set<String> Function(
  String roleId,
  String? projectId,
  String? itemId,
);

/// Decides whether a request may run, from the records as they are now.
/// Routing advice given to a model is not consulted and grants nothing.
final class ResearchGate {
  ResearchGate({
    required this.workspace,
    required this.grantedTools,
    required this.scheduledAllowed,
    this.grantCurrent,
  });

  final Workspace workspace;
  final GrantedTools grantedTools;

  /// Whether the creator allowed background calls to this source.
  final bool Function(ResearchProvider provider) scheduledAllowed;

  /// Supplied by the identity service. Without it every private read is denied.
  final bool Function(ResearchGrant grant, ResearchRequest request)?
  grantCurrent;

  /// Roles whose general public search covers every public operation.
  static const _researchRoles = {
    'creator-manager',
    'project-manager',
    'researcher',
  };
  static const _generalSearch = {'ca_web_search', 'ca_social_search'};
  static const _privateRoles = {'project-manager', ResearchCaller.ownerRole};

  /// Existing tools that already let any other role do the same read.
  static Set<String> _legacyTools(ResearchNeed need) => switch ((
    need.platform,
    need.operation,
  )) {
    (ResearchPlatform.youtube, ResearchOperation.search) => const {
      'ca_youtube_search',
    },
    (ResearchPlatform.youtube, ResearchOperation.uploads) => const {
      'ca_youtube_channel',
    },
    (ResearchPlatform.youtube, ResearchOperation.transcript) => const {
      'ca_youtube_transcript',
    },
    (ResearchPlatform.x, ResearchOperation.search) => const {'ca_x_search'},
    (ResearchPlatform.reddit, ResearchOperation.search) => const {
      'ca_reddit_search',
    },
    (ResearchPlatform.web, ResearchOperation.search) => const {'ca_web_search'},
    (ResearchPlatform.web, ResearchOperation.webFetch) => const {
      'ca_web_fetch',
    },
    _ => const {},
  };

  /// Null when the request may be dispatched.
  ResearchRefusal? check(ResearchRequest request) {
    ResearchRefusal deny(String reason, [String? next]) =>
        ResearchRefusal(ResearchStatus.denied, reason, next);
    if (request.cancellation.cancelled) {
      return const ResearchRefusal(
        ResearchStatus.cancelled,
        'The research was stopped.',
      );
    }
    if (request.operationId.trim().isEmpty ||
        request.budget.maxCalls < 1 ||
        request.need.filters.limit < 1 ||
        request.need.filters.limit > (request.operation.private ? 90 : 50)) {
      return deny('The research request is incomplete.');
    }
    if (request.restrictions.blocksNetwork) {
      return deny(
        'You asked for this to stay without web research.',
        'Use saved project records.',
      );
    }
    final scope = _scope(request) ?? _role(request);
    if (scope != null) return scope;

    final provider = providerFor(request.platform, request.operation);
    if (provider == null) {
      return ResearchRefusal(
        ResearchStatus.unsupported,
        'No approved free source covers ${request.operation.name} on ${request.platform.name}.',
        'Share a public link or ask for general web research.',
      );
    }
    final input = _input(request);
    if (input != null) return input;
    if (request.origin == ResearchOrigin.scheduled &&
        (request.projectId == null || !scheduledAllowed(provider))) {
      return deny(
        'Background research is not allowed for this source.',
        'Turn on scheduled research in Settings.',
      );
    }
    if (request.operation.private) return _private(request);
    return null;
  }

  ResearchRefusal? _scope(ResearchRequest request) {
    ResearchRefusal deny(String reason) =>
        ResearchRefusal(ResearchStatus.denied, reason);
    final caller = request.caller;
    final projectId = request.projectId;
    if (caller.roleId != 'creator-manager' &&
        !caller.isOwner &&
        (caller.projectId == null || caller.projectId != projectId)) {
      return deny('This role can only research for its own project.');
    }
    if (projectId == null) {
      return request.itemId == null && request.revisionId == null
          ? null
          : deny('An item needs its project.');
    }
    final project = workspace.find(projectId);
    if (project == null || project['closed'] == true) {
      return deny('The project is closed.');
    }
    if ((caller.roleId == 'researcher' ||
            request.origin == ResearchOrigin.scheduled) &&
        !effectiveProjectRoles(workspace, project).activeRoles.contains(1)) {
      return deny('The Researcher is not enabled for this project.');
    }
    final itemId = request.itemId;
    if (itemId == null) {
      return request.revisionId == null
          ? null
          : deny('A revision needs its item.');
    }
    final ContentItem? item = workspace.contentItem(itemId);
    if (item == null || item.workspaceId != projectId || item.archived) {
      return deny('Choose an active item in this project.');
    }
    if (request.revisionId != null &&
        item.currentRevisionId != request.revisionId) {
      return deny('The item changed. Start the research again.');
    }
    return null;
  }

  ResearchRefusal? _role(ResearchRequest request) {
    final role = request.caller.roleId;
    if (request.operation.private) {
      return _privateRoles.contains(role)
          ? null
          : const ResearchRefusal(
              ResearchStatus.denied,
              'Only the Project Manager can read authorized account data.',
              'Ask the Project Manager for a summary.',
            );
    }
    if (request.caller.isOwner) return null;
    final held = grantedTools(role, request.projectId, request.itemId);
    final allowed =
        _researchRoles.contains(role) && held.any(_generalSearch.contains) ||
        held.any(_legacyTools(request.need).contains);
    return allowed
        ? null
        : const ResearchRefusal(
            ResearchStatus.denied,
            'This role may not do public research at this stage.',
          );
  }

  ResearchRefusal? _input(ResearchRequest request) {
    ResearchRefusal deny(String reason) =>
        ResearchRefusal(ResearchStatus.denied, reason);
    final need = request.need;
    final query = need.query;
    final resource = need.resource;
    final only = request.restrictions.onlyUrls;
    if (only.isNotEmpty &&
        (query != null || !only.contains(resource?.url ?? resource?.id))) {
      return deny('You asked to use only the source you named.');
    }
    if (request.operation.private) {
      return query == null && resource == null
          ? null
          : deny('Account data uses only the selected destination.');
    }
    if (request.grant != null) {
      return deny(
        'A private account grant cannot be used for public research.',
      );
    }
    if (resource != null && resource.platform != need.platform) {
      return deny('That link belongs to another network.');
    }
    final fits = switch (need.operation) {
      ResearchOperation.search ||
      ResearchOperation.trends => query != null && resource == null,
      ResearchOperation.item ||
      ResearchOperation.transcript ||
      ResearchOperation.comments => resource?.kind == ResourceKind.content,
      ResearchOperation.profile ||
      ResearchOperation.uploads => resource?.kind == ResourceKind.account,
      ResearchOperation.communityPosts =>
        resource?.kind == ResourceKind.community,
      ResearchOperation.memberPosts =>
        resource?.kind ==
            (need.platform == ResearchPlatform.linkedin
                ? ResourceKind.member
                : ResourceKind.account),
      ResearchOperation.companyPosts => resource?.kind == ResourceKind.company,
      ResearchOperation.webFetch => resource?.kind == ResourceKind.page,
      ResearchOperation.accountMetrics => true,
    };
    if (!fits) {
      return deny(
        need.operation == ResearchOperation.search
            ? 'A search needs a short public topic.'
            : 'This read needs the matching public link or ID.',
      );
    }
    final sent = query ?? resource?.url ?? resource?.id ?? '';
    if (query != null && query.length > 300 ||
        _discloses(sent, query != null)) {
      return deny(
        'That would send private or removed details to an outside source. Use a short public topic.',
      );
    }
    return null;
  }

  bool _discloses(String sent, bool freeText) {
    if (sent.isEmpty) return false;
    if (workspace.containsProtectedContent(sent) ||
        workspace.carriesForgotten(sent) ||
        RegExp(r'[\w.+-]+@[\w.-]+\.[A-Za-z]{2,}').hasMatch(sent) ||
        freeText && RegExp(r'\+?\d[\d\s().-]{8,}\d').hasMatch(sent) ||
        RegExp(
          r'https?://\S*[?&](?:sig|signature|token|key|expires)=',
          caseSensitive: false,
        ).hasMatch(sent)) {
      return true;
    }
    final lower = sent.toLowerCase();
    return [
      for (final p in workspace.rows('projects'))
        if (p['private'] == true) '${p['name'] ?? ''}',
      for (final item in workspace.rows('contentItems'))
        if (item['private'] == true || item['privacy'] == 'private')
          '${item['title'] ?? ''}',
    ].any((name) {
      final plain = name.trim().toLowerCase();
      return plain.length >= 3 && lower.contains(plain);
    });
  }

  ResearchRefusal? _private(ResearchRequest request) {
    const next = 'Connect or reverify the account in Accounts.';
    final grant = request.grant;
    if (grant == null || request.projectId == null) {
      return const ResearchRefusal(
        ResearchStatus.denied,
        'Private account data needs a verified account for this project.',
        next,
      );
    }
    if (request.caller.projectId != null &&
            request.caller.projectId != request.projectId ||
        grant.workspaceId != request.projectId ||
        grant.platform != request.platform ||
        grant.destinationId.trim().isEmpty ||
        request.destinationId != null &&
            request.destinationId != grant.destinationId) {
      return const ResearchRefusal(
        ResearchStatus.denied,
        'That account is not linked for this project and network.',
        next,
      );
    }
    if (grantCurrent?.call(grant, request) != true) {
      return const ResearchRefusal(
        ResearchStatus.disconnected,
        'The account needs to be verified again.',
        next,
      );
    }
    return null;
  }
}

/// The execution boundary: every read passes the gate before a source is
/// reached, and again before its result is handed back.
final class ResearchDispatcher {
  ResearchDispatcher({
    required this.gate,
    required Iterable<ResearchSource> sources,
    DateTime Function()? clock,
    this.fallbacks = const {},
  }) : _sources = {for (final s in sources) s.provider: s},
       _clock = clock ?? DateTime.now;

  final ResearchGate gate;
  final Map<ResearchProvider, ResearchSource> _sources;
  final DateTime Function() _clock;

  /// A second approved source for a network, tried only when the first one
  /// could not be reached. A refusal is never retried elsewhere.
  final Map<ResearchPlatform, ResearchSource> fallbacks;
  final _running = <String, (String, Future<ResearchResponse>)>{};
  final _done = <String, (String, ResearchResponse)>{};
  static const _keep = 200;

  /// Drops finished answers from a source whose connection changed.
  void forget(ResearchProvider provider) =>
      _done.removeWhere((_, done) => done.$2.provider == provider);

  Future<ResearchResponse> dispatch(ResearchRequest request) async {
    final refusal = gate.check(request);
    if (refusal != null) return _refused(request, refusal);
    final provider = providerFor(request.platform, request.operation)!;
    final source = _sources[provider];
    if (source == null) {
      return _refused(
        request,
        const ResearchRefusal(
          ResearchStatus.disconnected,
          'The source for this network is not connected.',
          'Connect it in Settings.',
        ),
      );
    }
    final id = request.operationId;
    final print = request.fingerprint;
    final running = _running[id];
    final done = _done[id];
    if ((running?.$1 ?? done?.$1 ?? print) != print) {
      return _refused(
        request,
        const ResearchRefusal(
          ResearchStatus.denied,
          'That operation ID already belongs to a different question.',
        ),
      );
    }
    if (!request.operation.private && done != null && !_old(done.$2, request)) {
      return done.$2;
    }
    var pending = request.operation.private ? null : running?.$2;
    if (pending == null) {
      pending = _substituting(source, request);
      _running[id] = (print, pending);
      final started = pending;
      unawaited(
        started.whenComplete(() {
          if (identical(_running[id]?.$2, started)) _running.remove(id);
        }),
      );
    }
    final response = await Future.any([
      pending,
      request.cancellation.whenCancelled.then(
        (_) => _refused(
          request,
          const ResearchRefusal(
            ResearchStatus.cancelled,
            'The research was stopped.',
          ),
        ),
      ),
    ]);
    // Permission, project or account may have changed while it ran.
    final late = gate.check(request);
    if (late != null) return _refused(request, late, cost: response.cost);
    if (response.status.answered) {
      // Remember the scope of a private operation ID, never its observations.
      _done[id] = (
        print,
        request.operation.private
            ? response.copyWith(evidence: const [], unidentified: const [])
            : response,
      );
      while (_done.length > _keep) {
        _done.remove(_done.keys.first);
      }
    }
    return response;
  }

  bool _old(ResearchResponse response, ResearchRequest request) {
    final at = response.retrievedAt;
    return at != null && _clock().difference(at) > request.maxAge;
  }

  Future<ResearchResponse> _substituting(
    ResearchSource source,
    ResearchRequest request,
  ) async {
    final first = await _fetch(source, request);
    final other = fallbacks[request.platform];
    if (request.operation.private ||
        first.status != ResearchStatus.unavailable ||
        other == null ||
        request.origin == ResearchOrigin.scheduled &&
            !gate.scheduledAllowed(other.provider)) {
      return first;
    }
    final second = await _fetch(other, request);
    if (!second.status.answered) return first;
    return second.copyWith(
      reason:
          '${first.provider?.name} was unavailable, so this came from ${other.provider.name}.',
    );
  }

  Future<ResearchResponse> _fetch(
    ResearchSource source,
    ResearchRequest request,
  ) async {
    ResearchResponse failed(ResearchStatus status, String reason) =>
        ResearchResponse(
          operationId: request.operationId,
          status: status,
          platform: request.platform,
          operation: request.operation,
          provider: source.provider,
          reason: reason,
          // A call may have left the device before it failed.
          cost: const ProviderCost(calls: 1, charged: null),
        );
    final ResearchResponse raw;
    try {
      raw = await source.fetch(request).timeout(request.budget.timeout);
    } on TimeoutException {
      return failed(ResearchStatus.unavailable, 'The source took too long.');
    } catch (_) {
      return failed(
        ResearchStatus.unavailable,
        'The source could not be checked.',
      );
    }
    return _verified(source, request, raw);
  }

  /// Holds a source to the question asked: its own provider, the named network
  /// and honest empty, malformed and stale states.
  ResearchResponse _verified(
    ResearchSource source,
    ResearchRequest request,
    ResearchResponse raw,
  ) {
    if (raw.platform != request.platform ||
        raw.operation != request.operation ||
        raw.provider != source.provider ||
        raw.operationId != request.operationId) {
      return ResearchResponse(
        operationId: request.operationId,
        status: ResearchStatus.malformed,
        platform: request.platform,
        operation: request.operation,
        provider: source.provider,
        reason: 'The source answered a different question.',
        cost: raw.cost,
      );
    }
    final kept = <ResearchEvidence>[];
    final unidentified = [...raw.unidentified];
    final seen = <String>{};
    var foreign = 0;
    for (final row in raw.evidence) {
      final host = Uri.tryParse(row.url ?? '')?.host ?? '';
      if (row.platform != request.platform ||
          row.provider != source.provider ||
          host.isNotEmpty && !request.platform.ownsHost(host)) {
        foreign++;
        unidentified.add(row.toJson());
      } else if (seen.add(row.ref)) {
        kept.add(row);
      }
    }
    var status = raw.status;
    var reason = raw.reason;
    if (status.answered) {
      if (kept.isEmpty && unidentified.isNotEmpty) {
        status = ResearchStatus.malformed;
        reason =
            'The results could not be identified as ${request.platform.name}.';
      } else if (_old(raw, request)) {
        status = ResearchStatus.stale;
        reason = 'The saved results are too old to say what is new.';
      } else if (unidentified.isNotEmpty) {
        status = ResearchStatus.partial;
        final count = unidentified.length;
        reason ??=
            '$count result${count == 1 ? '' : 's'} could not be identified.';
      } else if (kept.isEmpty && status == ResearchStatus.ok) {
        status = ResearchStatus.empty;
      }
    } else if (foreign > 0) {
      reason ??= 'Some results belonged to another network.';
    }
    return raw.copyWith(
      status: status,
      evidence: kept,
      unidentified: unidentified,
      reason: reason,
    );
  }

  ResearchResponse _refused(
    ResearchRequest request,
    ResearchRefusal refusal, {
    ProviderCost cost = const ProviderCost(),
  }) => ResearchResponse(
    operationId: request.operationId,
    status: refusal.status,
    platform: request.platform,
    operation: request.operation,
    provider: providerFor(request.platform, request.operation),
    reason: refusal.reason,
    nextAction: refusal.nextAction,
    cost: cost,
  );
}
