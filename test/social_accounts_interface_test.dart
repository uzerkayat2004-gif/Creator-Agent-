import 'dart:io';

import 'package:creator_agent/engine/account_broker.dart';
import 'package:creator_agent/engine/account_profile_storage.dart';
import 'package:creator_agent/engine/social_accounts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 28, 12, 0);

  SocialAccountConnection makeConnection({
    required String id,
    required String provider,
    required String externalAccountId,
    required String displayLabel,
    String? activeChannelId,
    SocialAccountStatus status = SocialAccountStatus.connected,
    bool verified = true,
    String? expiresAt,
    int revocationGeneration = 0,
  }) => SocialAccountConnection(
    id: id,
    ownerId: 'owner-1',
    deviceId: 'device-1',
    provider: provider,
    externalAccountId: externalAccountId,
    displayLabel: displayLabel,
    destinations: [
      SocialDestination(
        id: activeChannelId ?? 'dest-$id',
        destinationType: DestinationType.channel,
        label: '$displayLabel Channel',
        verified: verified,
        lastVerifiedAt: verified ? now.toIso8601String() : null,
      ),
    ],
    activeChannelId: activeChannelId ?? 'dest-$id',
    status: status,
    allowedOperations: const [
      AccountOperation.read,
      AccountOperation.analytics,
    ],
    verification: verified
        ? VerificationEvidence(
            method: 'owner_browser_signin',
            verifiedAt: now.toIso8601String(),
            summary: 'Verified $displayLabel',
            verified: true,
          )
        : VerificationEvidence.unverified(),
    expiresAt: expiresAt,
    revocationGeneration: revocationGeneration,
  );

  test('same-platform accounts map to distinct, rename-stable profile storage keys', () {
    final personalX = makeConnection(
      id: 'conn-x-personal',
      provider: 'x',
      externalAccountId: 'ext-x-111',
      displayLabel: 'Personal X',
    );
    final companyX = makeConnection(
      id: 'conn-x-company',
      provider: 'x',
      externalAccountId: 'ext-x-222',
      displayLabel: 'Company X',
    );

    expect(
      personalX.profileStorageKey,
      isNot(equals(companyX.profileStorageKey)),
    );
    final renamed = personalX.copyWith(displayLabel: 'Founder Personal X');
    expect(renamed.profileStorageKey, equals(personalX.profileStorageKey));

    final resolver = const AccountProfileStorageResolver(ownerId: 'owner-1');
    final specPersonal = resolver.resolveForRequest(
      fromAgent: false,
      role: 'creator-manager',
      workspaceId: 'proj-founder',
      connection: personalX,
      now: now,
    );
    final specCompany = resolver.resolveForRequest(
      fromAgent: false,
      role: 'creator-manager',
      workspaceId: 'proj-founder',
      connection: companyX,
      now: now,
    );
    expect(specPersonal.kind, BrowserStorageKind.connectionDedicated);
    expect(specCompany.kind, BrowserStorageKind.connectionDedicated);
    expect(specPersonal.storageKey, isNot(equals(specCompany.storageKey)));
    expect(
      specPersonal.relativeStoragePath,
      isNot(equals(specCompany.relativeStoragePath)),
    );
    expect(specPersonal.tabGroupWorkspaceId, 'proj-founder');
    expect(
      specPersonal.toBrowserPayloadFields(),
      containsPair('connectionId', 'conn-x-personal'),
    );
  });

  test('agent-initiated and researcher browser requests stay anonymous even with a connection', () {
    final yt = makeConnection(
      id: 'conn-yt-1',
      provider: 'youtube',
      externalAccountId: 'ext-yt-1',
      displayLabel: 'Main YT',
    );
    final resolver = const AccountProfileStorageResolver(ownerId: 'owner-1');

    final agentSpec = resolver.resolveForRequest(
      fromAgent: true,
      role: 'creator-manager',
      workspaceId: 'proj-1',
      connection: yt,
      now: now,
    );
    expect(agentSpec.kind, BrowserStorageKind.anonymousEphemeral);
    expect(agentSpec.isAnonymous, isTrue);
    expect(agentSpec.persistSession, isFalse);
    expect(agentSpec.connectionId, isNull);
    expect(agentSpec.resolveDirectory('/tmp/fake-data'), isNull);

    final researcherSpec = resolver.resolveForRequest(
      fromAgent: false,
      role: 'researcher',
      workspaceId: 'proj-1',
      connection: yt,
      now: now,
    );
    expect(researcherSpec.isAnonymous, isTrue);
    expect(researcherSpec.connectionId, isNull);
  });

  test('expired, revoked, or unverified connections cannot open a live read profile', () {
    final resolver = const AccountProfileStorageResolver(ownerId: 'owner-1');
    final expired = makeConnection(
      id: 'conn-exp',
      provider: 'linkedin',
      externalAccountId: 'ext-li-1',
      displayLabel: 'Expired LI',
      expiresAt: now.subtract(const Duration(minutes: 1)).toIso8601String(),
    );
    final revoked = makeConnection(
      id: 'conn-rev',
      provider: 'linkedin',
      externalAccountId: 'ext-li-2',
      displayLabel: 'Revoked LI',
      status: SocialAccountStatus.revoked,
    );
    final unverified = makeConnection(
      id: 'conn-unv',
      provider: 'linkedin',
      externalAccountId: 'ext-li-3',
      displayLabel: 'Unverified LI',
      verified: false,
    );

    for (final conn in [expired, revoked, unverified]) {
      expect(
        () => resolver.resolveForRequest(
          fromAgent: false,
          role: 'creator-manager',
          connection: conn,
          now: now,
        ),
        throwsStateError,
      );
    }

    // Explicit owner manual sign-in recovery is allowed on a dedicated profile.
    final recovery = resolver.resolveForOwnerSignIn(
      provider: 'linkedin',
      connectionId: expired.id,
      externalAccountId: expired.externalAccountId,
    );
    expect(recovery.kind, BrowserStorageKind.connectionDedicated);
    expect(recovery.storageKey, expired.profileStorageKey);
  });

  test('credentials are rejected in metadata and production browser paths are blocked', () {
    expect(
      () => VerificationEvidence.fromJson({
        'method': 'browser',
        'cookie': 'session=abc',
      }),
      throwsArgumentError,
    );
    expect(
      () => SocialAccountConnection.fromJson({
        'id': 'c1',
        'ownerId': 'o1',
        'deviceId': 'd1',
        'provider': 'x',
        'externalAccountId': 'e1',
        'displayLabel': 'Bearer supersecretvalue12345',
      }),
      throwsArgumentError,
    );

    expect(
      AccountProfileStorageResolver.isProductionBrowserPath(
        r'C:\Users\Uzair\AppData\Local\Google\Chrome\User Data\Default',
      ),
      isTrue,
    );
    expect(
      AccountProfileStorageResolver.isProductionBrowserPath(
        r'C:\Users\Uzair\AppData\Local\Microsoft\Edge\User Data',
      ),
      isTrue,
    );

    final tmp = Directory.systemTemp.createTempSync('ca-profile-test-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final yt = makeConnection(
      id: 'conn-yt',
      provider: 'youtube',
      externalAccountId: 'ext-yt',
      displayLabel: 'YT',
    );
    final spec = const AccountProfileStorageResolver(ownerId: 'owner-1')
        .resolveForRequest(
          fromAgent: false,
          role: 'creator-manager',
          connection: yt,
          now: now,
        );
    final resolved = spec.resolveDirectory(tmp.path)!;
    expect(resolved.startsWith(tmp.path), isTrue);
    expect(
      () => spec.resolveDirectory(r'/home/user/.config/google-chrome/Default'),
      throwsStateError,
    );
  });

  test('ProfileStorageCoordinator serializes shared account access and invalidates on revocation', () async {
    final yt = makeConnection(
      id: 'conn-yt-shared',
      provider: 'youtube',
      externalAccountId: 'ext-yt-shared',
      displayLabel: 'Shared YT',
    );
    final spec = const AccountProfileStorageResolver(ownerId: 'owner-1')
        .resolveForRequest(
          fromAgent: false,
          role: 'creator-manager',
          connection: yt,
          now: now,
        );
    final coordinator = ProfileStorageCoordinator();

    final leaseA = await coordinator.acquire(spec, workspaceId: 'proj-a');
    expect(leaseA.isValid, isTrue);

    final pendingB = coordinator.acquire(spec, workspaceId: 'proj-b');
    expect(coordinator.isLocked(spec.lockId!), isTrue);

    // Revoking proj-b cancels its queued waiter without touching proj-a's lease.
    final revokedB = coordinator.invalidateConnection(
      yt.id,
      workspaceId: 'proj-b',
      reason: 'Disconnected proj-b',
    );
    expect(revokedB, 1);
    await expectLater(pendingB, throwsStateError);
    expect(leaseA.isValid, isTrue);

    // Channel switch invalidates active lease A.
    coordinator.invalidateConnection(yt.id, reason: 'Channel switched');
    expect(leaseA.isValid, isFalse);
    expect(leaseA.invalidationReason, 'Channel switched');
    leaseA.release();
    expect(coordinator.isLocked(spec.lockId!), isFalse);
  });
}
