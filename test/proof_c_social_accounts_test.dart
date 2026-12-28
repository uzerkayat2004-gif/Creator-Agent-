import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/publishing.dart';
import 'package:creator_agent/data/secret_vault.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/account_broker.dart';
import 'package:creator_agent/engine/account_profile_storage.dart';
import 'package:creator_agent/engine/social_account_store.dart';
import 'package:creator_agent/engine/social_accounts.dart';
import 'package:creator_agent/platform/gateway_client.dart';
import 'package:creator_agent/tools/browser_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory tmp;
  late DateTime now;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ca_proof_c_');
    now = DateTime.utc(2026, 6, 15, 12, 0, 0);
  });

  tearDown(() {
    if (tmp.existsSync()) {
      tmp.deleteSync(recursive: true);
    }
  });

  SocialAccountStore makeStore({
    String? dataDir,
    SecretVault? vault,
    String ownerId = 'owner-uzair',
    String deviceId = 'device-win-1',
  }) {
    return SocialAccountStore(
      dataDir: dataDir ?? tmp.path,
      ownerId: ownerId,
      deviceId: deviceId,
      vault: vault,
      clock: () => now,
    );
  }

  test('Proof C.1: local HTTP sign-in fixture, same-platform isolation, rename stability, and restart persistence', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) {
      final acct = req.uri.queryParameters['account'] ?? '';
      req.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode({
            'verified': true,
            'externalAccountId': acct,
            'verifiedAt': now.toIso8601String(),
          }),
        );
      req.response.close();
    });

    Future<VerificationEvidence> verifyViaFixture(String externalId) async {
      final client = HttpClient();
      try {
        final request = await client.getUrl(
          Uri.http('127.0.0.1:${server.port}', '/verify', {
            'account': externalId,
          }),
        );
        final response = await request.close();
        final body = jsonDecode(
          await utf8.decoder.bind(response).join(),
        ) as Map<String, dynamic>;
        expect(body['verified'], isTrue);
        return VerificationEvidence(
          method: 'local_fixture_session_check',
          verifiedAt: body['verifiedAt'] as String,
          summary: 'Verified $externalId via local loopback fixture',
          verified: true,
        );
      } finally {
        client.close(force: true);
      }
    }

    final store = makeStore();

    // Personal X & Company X
    final personalX = store.addConnection(
      provider: 'x',
      externalAccountId: 'x-uid-1001',
      displayLabel: 'Personal X',
      destinations: [
        SocialDestination(
          id: 'x-uid-1001',
          destinationType: DestinationType.profile,
          label: '@uzair_personal',
          verified: true,
        ),
      ],
      verification: await verifyViaFixture('x-uid-1001'),
    );
    final companyX = store.addConnection(
      provider: 'x',
      externalAccountId: 'x-uid-2002',
      displayLabel: 'Company X',
      destinations: [
        SocialDestination(
          id: 'x-uid-2002',
          destinationType: DestinationType.profile,
          label: '@studio_hq',
          verified: true,
        ),
      ],
      verification: await verifyViaFixture('x-uid-2002'),
    );

    // Two separate YouTube logins + two channels under login 1
    final ytLogin1 = store.addConnection(
      provider: 'youtube',
      externalAccountId: 'google-acct-1',
      displayLabel: 'Main Google',
      destinations: [
        SocialDestination(
          id: 'UC_MAIN',
          destinationType: DestinationType.channel,
          label: 'Main Channel',
          verified: true,
        ),
        SocialDestination(
          id: 'UC_HISTORY',
          destinationType: DestinationType.channel,
          label: 'History Channel',
          verified: true,
        ),
      ],
      activeChannelId: 'UC_HISTORY',
      verification: await verifyViaFixture('google-acct-1'),
    );
    final ytLogin2 = store.addConnection(
      provider: 'youtube',
      externalAccountId: 'google-acct-2',
      displayLabel: 'Client Google',
      destinations: [
        SocialDestination(
          id: 'UC_CLIENT',
          destinationType: DestinationType.channel,
          label: 'Client Channel',
          verified: true,
        ),
      ],
      activeChannelId: 'UC_CLIENT',
      verification: await verifyViaFixture('google-acct-2'),
    );

    // Personal LinkedIn + Company LinkedIn page under one login
    final linkedin = store.addConnection(
      provider: 'linkedin',
      externalAccountId: 'li-member-55',
      displayLabel: 'Uzair LinkedIn',
      destinations: [
        SocialDestination(
          id: 'urn:li:person:55',
          destinationType: DestinationType.profile,
          label: 'Uzair Personal',
          verified: true,
        ),
        SocialDestination(
          id: 'urn:li:organization:900',
          destinationType: DestinationType.companyPage,
          label: 'Launch Company Page',
          verified: true,
        ),
      ],
      activeChannelId: 'urn:li:organization:900',
      verification: await verifyViaFixture('li-member-55'),
    );

    // Distinct isolated storage directories per connection
    final specs = [personalX, companyX, ytLogin1, ytLogin2, linkedin]
        .map(
          (c) => store.resolveBrowserStorage(
            fromAgent: false,
            role: 'owner',
            connectionId: c.id,
          ),
        )
        .toList();

    final dirs = specs.map((s) => s.resolveDirectory(tmp.path)!).toSet();
    expect(dirs.length, 5);
    for (final dir in dirs) {
      expect(dir, startsWith(tmp.path));
      expect(
        AccountProfileStorageResolver.isProductionBrowserPath(dir),
        isFalse,
      );
    }

    // Rename display label does NOT change storage key or path
    final pXDirBefore = specs.first.resolveDirectory(tmp.path);
    final renamed = store.renameConnection(personalX.id, 'Uzair Alt X');
    expect(renamed.profileStorageKey, personalX.profileStorageKey);
    expect(
      store
          .resolveBrowserStorage(
            fromAgent: false,
            role: 'owner',
            connectionId: personalX.id,
          )
          .resolveDirectory(tmp.path),
      pXDirBefore,
    );

    // Link History project to second YouTube channel & Launch project to Company LinkedIn
    store.linkToProject(
      workspaceId: 'ws-history',
      connectionId: ytLogin1.id,
      destinationId: 'UC_HISTORY',
      purpose: 'History channel research',
      setAsDefault: true,
    );
    store.linkToProject(
      workspaceId: 'ws-launch',
      connectionId: linkedin.id,
      destinationId: 'urn:li:organization:900',
      purpose: 'Company launch research',
      setAsDefault: true,
    );

    // Restart persistence: reload fresh store from disk
    final reloaded = makeStore();
    expect(reloaded.connections.length, 5);
    expect(reloaded.connectionById(personalX.id)?.displayLabel, 'Uzair Alt X');

    final historyRes = reloaded.resolveForTask(
      workspaceId: 'ws-history',
      provider: 'youtube',
    );
    expect(historyRes.isResolved, isTrue);
    expect(historyRes.destination?.id, 'UC_HISTORY');

    final launchRes = reloaded.resolveForTask(
      workspaceId: 'ws-launch',
      provider: 'linkedin',
    );
    expect(launchRes.isResolved, isTrue);
    expect(launchRes.destination?.id, 'urn:li:organization:900');

    // Persisted file contains no secret-like fields
    final raw = File('${tmp.path}/social_accounts.json').readAsStringSync();
    expect(raw.toLowerCase(), isNot(contains('cookie')));
    expect(raw.toLowerCase(), isNot(contains('password')));
  });

  test('Proof C.2: shared connection across two projects, multi-account project, ambiguity denial, and task-only override', () {
    final store = makeStore();
    final xPersonal = store.addConnection(
      provider: 'x',
      externalAccountId: 'x-1',
      displayLabel: 'Personal X',
      destinations: [
        SocialDestination(
          id: 'x-1',
          destinationType: DestinationType.profile,
          label: '@personal',
          verified: true,
        ),
      ],
      verification: VerificationEvidence(
        method: 'owner_browser',
        verifiedAt: now.toIso8601String(),
        verified: true,
      ),
    );
    final xCompany = store.addConnection(
      provider: 'x',
      externalAccountId: 'x-2',
      displayLabel: 'Company X',
      destinations: [
        SocialDestination(
          id: 'x-2',
          destinationType: DestinationType.profile,
          label: '@company',
          verified: true,
        ),
      ],
      verification: VerificationEvidence(
        method: 'owner_browser',
        verifiedAt: now.toIso8601String(),
        verified: true,
      ),
    );

    // One connection deliberately shared across two projects
    store.linkToProject(
      workspaceId: 'ws-alpha',
      connectionId: xCompany.id,
      destinationId: 'x-2',
      purpose: 'Alpha launches',
      setAsDefault: true,
    );
    store.linkToProject(
      workspaceId: 'ws-beta',
      connectionId: xCompany.id,
      destinationId: 'x-2',
      purpose: 'Beta launches',
      setAsDefault: true,
    );

    // One project targeting two X accounts without a default -> ambiguous
    store.linkToProject(
      workspaceId: 'ws-multi',
      connectionId: xPersonal.id,
      destinationId: 'x-1',
      purpose: 'Personal commentary',
    );
    store.linkToProject(
      workspaceId: 'ws-multi',
      connectionId: xCompany.id,
      destinationId: 'x-2',
      purpose: 'Company announcements',
    );

    final ambiguous = store.resolveForTask(
      workspaceId: 'ws-multi',
      provider: 'x',
    );
    expect(ambiguous.status, AccountResolutionStatus.ambiguous);
    expect(ambiguous.candidates.length, 2);

    // Setting project default resolves ws-multi
    store.setProjectDefault(
      workspaceId: 'ws-multi',
      provider: 'x',
      connectionId: xPersonal.id,
      destinationId: 'x-1',
    );
    expect(
      store
          .resolveForTask(workspaceId: 'ws-multi', provider: 'x')
          .connection
          ?.id,
      xPersonal.id,
    );

    // Temporary task override applies ONLY to task-99 and leaves project default intact
    store.setTaskOverride(
      taskId: 'task-99',
      workspaceId: 'ws-multi',
      provider: 'x',
      connectionId: xCompany.id,
      destinationId: 'x-2',
    );
    expect(
      store
          .resolveForTask(
            workspaceId: 'ws-multi',
            provider: 'x',
            taskId: 'task-99',
          )
          .connection
          ?.id,
      xCompany.id,
    );
    expect(
      store
          .resolveForTask(
            workspaceId: 'ws-multi',
            provider: 'x',
            taskId: 'task-100',
          )
          .connection
          ?.id,
      xPersonal.id,
    );

    // Revoking ws-alpha leaves ws-beta authorized
    store.disconnectProject(workspaceId: 'ws-alpha', connectionId: xCompany.id);
    expect(
      store.authorizePrivateRead(
        identity: IdentityKind.platformConnection,
        actor: AccountActor.workspaceManager,
        requestDeviceId: 'device-win-1',
        workspaceId: 'ws-alpha',
        provider: 'x',
        operation: AccountOperation.read,
      ),
      isNull,
    );
    expect(
      store.authorizePrivateRead(
        identity: IdentityKind.platformConnection,
        actor: AccountActor.workspaceManager,
        requestDeviceId: 'device-win-1',
        workspaceId: 'ws-beta',
        provider: 'x',
        operation: AccountOperation.read,
      ),
      isNotNull,
    );
  });

  test('Proof C.3: simultaneous reads, mid-request channel switch suppression, and actor/device/expiry/reauth guards', () async {
    final store = makeStore();
    final yt = store.addConnection(
      provider: 'youtube',
      externalAccountId: 'yt-acct-1',
      displayLabel: 'Creator YouTube',
      destinations: [
        SocialDestination(
          id: 'UC_A',
          destinationType: DestinationType.channel,
          label: 'Channel A',
          verified: true,
        ),
        SocialDestination(
          id: 'UC_B',
          destinationType: DestinationType.channel,
          label: 'Channel B',
          verified: true,
        ),
      ],
      activeChannelId: 'UC_A',
      verification: VerificationEvidence(
        method: 'owner_browser',
        verifiedAt: now.toIso8601String(),
        verified: true,
      ),
    );
    final x = store.addConnection(
      provider: 'x',
      externalAccountId: 'x-acct-9',
      displayLabel: 'Creator X',
      destinations: [
        SocialDestination(
          id: 'x-acct-9',
          destinationType: DestinationType.profile,
          label: '@creator',
          verified: true,
        ),
      ],
      verification: VerificationEvidence(
        method: 'owner_browser',
        verifiedAt: now.toIso8601String(),
        verified: true,
      ),
      expiresAt: now.add(const Duration(hours: 2)).toIso8601String(),
    );

    store.linkToProject(
      workspaceId: 'ws-1',
      connectionId: yt.id,
      destinationId: 'UC_A',
      purpose: 'Read Channel A',
      setAsDefault: true,
    );
    store.linkToProject(
      workspaceId: 'ws-1',
      connectionId: x.id,
      destinationId: 'x-acct-9',
      purpose: 'Read X',
      setAsDefault: true,
    );

    // Identity, actor, device, unbound, and mismatched-destination denials
    expect(
      store.authorizePrivateRead(
        identity: IdentityKind.aiSubscription,
        actor: AccountActor.workspaceManager,
        requestDeviceId: 'device-win-1',
        workspaceId: 'ws-1',
        provider: 'x',
        operation: AccountOperation.read,
      ),
      isNull,
    );
    expect(
      store.authorizePrivateRead(
        identity: IdentityKind.browserSession,
        actor: AccountActor.workspaceManager,
        requestDeviceId: 'device-win-1',
        workspaceId: 'ws-1',
        provider: 'x',
        operation: AccountOperation.read,
      ),
      isNull,
    );
    expect(
      store.authorizePrivateRead(
        identity: IdentityKind.platformConnection,
        actor: AccountActor.researcher,
        requestDeviceId: 'device-win-1',
        workspaceId: 'ws-1',
        provider: 'x',
        operation: AccountOperation.read,
      ),
      isNull,
    );
    expect(
      store.authorizePrivateRead(
        identity: IdentityKind.platformConnection,
        actor: AccountActor.workspaceManager,
        requestDeviceId: 'wrong-device',
        workspaceId: 'ws-1',
        provider: 'x',
        operation: AccountOperation.read,
      ),
      isNull,
    );
    expect(
      store.authorizePrivateRead(
        identity: IdentityKind.platformConnection,
        actor: AccountActor.workspaceManager,
        requestDeviceId: 'device-win-1',
        workspaceId: 'ws-unbound',
        provider: 'x',
        operation: AccountOperation.read,
      ),
      isNull,
    );
    expect(
      store.authorizePrivateRead(
        identity: IdentityKind.platformConnection,
        actor: AccountActor.workspaceManager,
        requestDeviceId: 'device-win-1',
        workspaceId: 'ws-1',
        provider: 'youtube',
        operation: AccountOperation.read,
        explicitDestinationId: 'UC_B',
      ),
      isNull,
    );

    // Simultaneous verified reads across YouTube and X
    final ytGrant = store.authorizePrivateRead(
      identity: IdentityKind.platformConnection,
      actor: AccountActor.workspaceManager,
      requestDeviceId: 'device-win-1',
      workspaceId: 'ws-1',
      provider: 'youtube',
      operation: AccountOperation.read,
    )!;
    final xGrant = store.authorizePrivateRead(
      identity: IdentityKind.platformConnection,
      actor: AccountActor.workspaceManager,
      requestDeviceId: 'device-win-1',
      workspaceId: 'ws-1',
      provider: 'x',
      operation: AccountOperation.read,
    )!;

    final gate = Completer<void>();
    var ytCancelled = false;

    final ytFuture = store.executeVerifiedRead<String>(
      grant: ytGrant,
      workId: 'work-yt',
      onCancel: () => ytCancelled = true,
      run: () async {
        await gate.future;
        return 'stale-channel-a-metrics';
      },
    );
    final xFuture = store.executeVerifiedRead<String>(
      grant: xGrant,
      workId: 'work-x',
      run: () async => 'fresh-x-metrics',
    );

    // Mid-request channel switch on YouTube cancels/suppresses stale work
    store.switchActiveChannel(yt.id, 'UC_B');
    expect(ytCancelled, isTrue);
    gate.complete();

    final ytOutcome = await ytFuture;
    final xOutcome = await xFuture;
    expect(ytOutcome.isOk, isFalse);
    expect(ytOutcome.value, isNull);
    expect(xOutcome.isOk, isTrue);
    expect(xOutcome.value, 'fresh-x-metrics');

    // Expiry denial after advancing clock past expiresAt
    now = now.add(const Duration(hours: 3));
    expect(
      store.authorizePrivateRead(
        identity: IdentityKind.platformConnection,
        actor: AccountActor.workspaceManager,
        requestDeviceId: 'device-win-1',
        workspaceId: 'ws-1',
        provider: 'x',
        operation: AccountOperation.read,
      ),
      isNull,
    );

    // Reauth refuses different external account, succeeds for exact same account
    expect(
      () => store.reconnect(
        x.id,
        externalAccountId: 'x-different-999',
        verification: VerificationEvidence(
          method: 'owner_browser',
          verifiedAt: now.toIso8601String(),
          verified: true,
        ),
      ),
      throwsStateError,
    );
    final reauthed = store.reconnect(
      x.id,
      externalAccountId: 'x-acct-9',
      verification: VerificationEvidence(
        method: 'owner_browser',
        verifiedAt: now.toIso8601String(),
        verified: true,
      ),
      expiresAt: now.add(const Duration(hours: 4)).toIso8601String(),
    );
    expect(reauthed.revocationGeneration, greaterThan(x.revocationGeneration));
    expect(store.isGrantCurrent(xGrant), isFalse);

    // Public/agent browsing stays anonymous even when profileStorage is passed
    final browser = BrowserServiceClient(dataDir: tmp.path);
    final spec = store.resolveBrowserStorage(
      fromAgent: false,
      role: 'owner',
      connectionId: x.id,
    );
    final agentReq = browser.browserRequest({
      'action': 'open',
      'fromAgent': true,
      'role': 'researcher',
    }, profileStorage: spec);
    expect(agentReq['anonymous'], isTrue);
    expect(agentReq.containsKey('storageKey'), isFalse);

    final ownerReq = browser.browserRequest({
      'action': 'signed_in',
      'fromAgent': false,
      'role': 'owner',
    }, profileStorage: spec);
    expect(ownerReq['anonymous'], isFalse);
    expect(ownerReq['storageKey'], spec.storageKey);
  });

  test('Proof C.4: legacy migration idempotency, rollback, backup restore, and distinct deletion semantics', () async {
    // Create legacy files to verify they are preserved in place
    final legacyShared = Directory('${tmp.path}/shared-browser')
      ..createSync(recursive: true);
    final legacyMarker = File('${legacyShared.path}/keep.txt')
      ..writeAsStringSync('legacy-history');

    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final ws = Workspace(db);
    final vault = SecretVault('${tmp.path}/vault');
    final pub = PublishingService(
      workspace: ws,
      vault: vault,
      gateway: GatewayClient(vault: vault),
      simulate: true,
    );
    await pub.connect('youtube');

    final store = makeStore(vault: vault);
    final first = store.migrateLegacy(workspace: ws, publishing: pub);
    expect(first.importedCount, 1);
    expect(first.ambiguousConnectionIds.length, 1);
    expect(first.preservedLegacyPaths, isNotEmpty);

    // Imported ambiguous legacy record is unverified and has no active operations
    final imported = store.connections.single;
    expect(imported.status, SocialAccountStatus.unverified);
    expect(imported.allowedOperations, isEmpty);
    expect(legacyMarker.readAsStringSync(), 'legacy-history');

    // Second migration imports zero duplicates
    final second = store.migrateLegacy(workspace: ws, publishing: pub);
    expect(second.alreadyMigrated, isTrue);
    expect(second.importedCount, 0);
    expect(store.connections.length, 1);

    // Rollback restores pre-migration state
    expect(store.rollbackLegacyMigration(), isTrue);
    expect(store.connections, isEmpty);

    // Add verified account, link, export backup, mutate, restore backup
    final acct = store.addConnection(
      provider: 'instagram',
      externalAccountId: 'ig-42',
      displayLabel: 'Studio IG',
      destinations: [
        SocialDestination(
          id: 'ig-42',
          destinationType: DestinationType.creatorAccount,
          label: '@studio_ig',
          verified: true,
        ),
      ],
      verification: VerificationEvidence(
        method: 'owner_browser',
        verifiedAt: now.toIso8601String(),
        verified: true,
      ),
    );
    store.linkToProject(
      workspaceId: 'ws-ig',
      connectionId: acct.id,
      destinationId: 'ig-42',
      purpose: 'Reels research',
      setAsDefault: true,
    );
    final grantBefore = store.authorizePrivateRead(
      identity: IdentityKind.platformConnection,
      actor: AccountActor.workspaceManager,
      requestDeviceId: 'device-win-1',
      workspaceId: 'ws-ig',
      provider: 'instagram',
      operation: AccountOperation.read,
    )!;

    final backupPath = '${tmp.path}/accounts-backup.json';
    store.exportBackup(backupPath);

    // Create synthetic profile files for IG
    final igSpec = store.resolveBrowserStorage(
      fromAgent: false,
      role: 'owner',
      connectionId: acct.id,
    );
    final igProfileDir = Directory(igSpec.resolveDirectory(tmp.path)!)
      ..createSync(recursive: true);
    File('${igProfileDir.path}/session.dat').writeAsStringSync('ig-session');

    // 1. Clear browser profile data removes only IG profile dir
    store.clearBrowserProfileData(acct.id);
    expect(igProfileDir.existsSync(), isFalse);
    expect(legacyMarker.existsSync(), isTrue);

    // 2. Logout marks disconnected
    store.logoutConnection(acct.id);
    expect(
      store.connectionById(acct.id)?.status,
      SocialAccountStatus.disconnected,
    );

    // 3. Revoke everywhere marks revoked and clears vault token if present
    final safeVaultKey = acct.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    vault.write('sa_${safeVaultKey}_acc', 'synthetic-token');
    store.revokeEverywhere(acct.id);
    expect(store.connectionById(acct.id)?.status, SocialAccountStatus.revoked);
    expect(vault.read('sa_${safeVaultKey}_acc'), isNull);

    // 4. Restore backup restores bindings but invalidates pre-restore grants
    store.restoreBackup(backupPath);
    expect(store.bindingsForWorkspace('ws-ig').length, 1);
    expect(store.isGrantCurrent(grantBefore), isFalse);
  });
}
