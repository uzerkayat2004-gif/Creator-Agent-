enum BrowserActor { owner, agent }

final class BrowserIdentityContext {
  const BrowserIdentityContext({
    required this.actor,
    required this.isAnonymous,
    this.profileKey,
    required this.displayLabel,
    this.connectionId,
    this.accountId,
    this.channelId,
    this.grantGeneration,
  });

  factory BrowserIdentityContext.anonymous({
    BrowserActor actor = BrowserActor.agent,
  }) => BrowserIdentityContext(
    actor: actor,
    isAnonymous: true,
    displayLabel: 'Anonymous',
  );

  final BrowserActor actor;
  final bool isAnonymous;
  final String? profileKey;
  final String displayLabel;
  final String? connectionId;
  final String? accountId;
  final String? channelId;
  final int? grantGeneration;

  Map<String, dynamic> toServicePayload() {
    final anonymous = actor == BrowserActor.agent || isAnonymous;
    return {
      'actor': actor.name,
      'anonymous': anonymous,
      if (!anonymous && profileKey != null) 'profile_key': profileKey,
    };
  }
}

abstract interface class BrowserProfileResolver {
  Future<BrowserIdentityContext> resolve({
    required BrowserActor actor,
    required String projectId,
    required String role,
  });
}

final class DefaultBrowserProfileResolver implements BrowserProfileResolver {
  const DefaultBrowserProfileResolver();

  @override
  Future<BrowserIdentityContext> resolve({
    required BrowserActor actor,
    required String projectId,
    required String role,
  }) async => actor == BrowserActor.agent
      ? BrowserIdentityContext.anonymous()
      : const BrowserIdentityContext(
          actor: BrowserActor.owner,
          isAnonymous: false,
          displayLabel: 'Local browser profile',
        );
}
