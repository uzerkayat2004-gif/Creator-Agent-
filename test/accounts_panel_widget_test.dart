import 'dart:io';

import 'package:creator_agent/engine/social_account_store.dart';
import 'package:creator_agent/engine/social_accounts.dart';
import 'package:creator_agent/ui/accounts_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory tmp;
  late DateTime now;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ca_accounts_ui_');
    now = DateTime.utc(2026, 6, 15, 12, 0, 0);
  });

  tearDown(() {
    if (tmp.existsSync()) {
      tmp.deleteSync(recursive: true);
    }
  });

  testWidgets(
    'SocialAccountsArea and ProjectDestinationSelector render status, confirm destructive impact, and reflect project bindings',
    (tester) async {
      final store = SocialAccountStore(
        dataDir: tmp.path,
        ownerId: 'owner-uzair',
        deviceId: 'device-win-1',
        clock: () => now,
      );
      final yt = store.addConnection(
        provider: 'youtube',
        externalAccountId: 'yt-ui-1',
        displayLabel: 'Creator Studio YT',
        destinations: [
          SocialDestination(
            id: 'UC_1',
            destinationType: DestinationType.channel,
            label: 'Main YT',
            verified: true,
          ),
          SocialDestination(
            id: 'UC_2',
            destinationType: DestinationType.channel,
            label: 'History YT',
            verified: true,
          ),
        ],
        activeChannelId: 'UC_2',
        verification: VerificationEvidence(
          method: 'owner_browser',
          verifiedAt: now.toIso8601String(),
          verified: true,
        ),
      );
      final expiredX = store.addConnection(
        provider: 'x',
        externalAccountId: 'x-ui-expired',
        displayLabel: 'Old Company X',
        status: SocialAccountStatus.expired,
        destinations: [
          SocialDestination(
            id: 'x-ui-expired',
            destinationType: DestinationType.profile,
            label: '@old_co',
          ),
        ],
      );
      store.linkToProject(
        workspaceId: 'ws-ui',
        connectionId: yt.id,
        destinationId: 'UC_2',
        purpose: 'History videos',
        setAsDefault: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  ProjectDestinationSelector(
                    store: store,
                    workspaceId: 'ws-ui',
                    platforms: const ['youtube', 'x'],
                    clock: () => now,
                  ),
                  SocialAccountsArea(
                    store: store,
                    projectNames: const {'ws-ui': 'History Documentary'},
                    currentWorkspaceId: 'ws-ui',
                    clock: () => now,
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.text('Creator Studio YT'), findsWidgets);
      expect(find.text('Old Company X'), findsOneWidget);
      expect(find.text('Expired — reconnect'), findsOneWidget);
      expect(find.textContaining('History YT'), findsWidgets);
      expect(find.textContaining('History Documentary'), findsOneWidget);
      expect(find.text('Not linked (public research only)'), findsOneWidget);

      // Destructive action confirmation explains exact impact before applying
      final revokeBtn = find.text('Revoke everywhere').first;
      await tester.ensureVisible(revokeBtn);
      await tester.tap(revokeBtn);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Immediately revokes grants across all'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(
        store.connectionById(yt.id)?.status,
        SocialAccountStatus.connected,
      );
      expect(
        store.connectionById(expiredX.id)?.status,
        SocialAccountStatus.expired,
      );
    },
  );
}
