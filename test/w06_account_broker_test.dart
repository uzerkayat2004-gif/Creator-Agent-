import 'dart:convert';

import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/account_broker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 4, 1);
  late AccountBroker broker;
  late List<String> calls;

  ConnectionBinding binding(String workspace, {String channel = 'channel-a', DateTime? expiry}) =>
      ConnectionBinding(
        id: 'login-a',
        ownerId: 'owner-a',
        provider: 'youtube',
        externalAccountId: 'verified-a',
        channelId: channel,
        workspaceId: workspace,
        purpose: 'Approved performance review',
        permittedOperations: ['read', 'analytics'],
        active: true,
        expiresAt: expiry?.toIso8601String(),
      );

  AccountGrant? grant(String workspace, {
    IdentityKind identity = IdentityKind.platformConnection,
    AccountActor actor = AccountActor.workspaceManager,
    AccountOperation operation = AccountOperation.analytics,
    String device = 'desktop',
  }) => broker.authorize(
    identity: identity, actor: actor, operation: operation,
    requestDeviceId: device, workspaceId: workspace,
  );

  setUp(() {
    calls = [];
    broker = AccountBroker(
      ownerId: 'owner-a', deviceId: 'desktop', clock: () => now,
      metrics: (binding, _) {
        calls.add(binding.id);
        return [
          for (final value in [12, null])
            ResearchMetric(
              itemId: 'private-item', format: MetricFormat.shortVideo,
              unit: MetricUnit.views, publishedAt: now.subtract(const Duration(days: 3)),
              observedAt: now, value: value,
            ),
        ];
      },
    )
      ..bind(binding('a'))
      ..bind(binding('b'));
  });

  test('one connection serves two explicit bindings and no other identity, actor or device', () {
    for (final workspace in ['a', 'b']) {
      expect(broker.projectMetricsForResearch(grant(workspace)!), hasLength(2));
    }
    expect(calls, ['login-a', 'login-a']);
    for (final workspace in ['c', 'unrelated']) {
      expect(grant(workspace), isNull);
    }
    for (final actor in AccountActor.values.where((a) => a != AccountActor.workspaceManager)) {
      expect(grant('a', actor: actor), isNull);
    }
    for (final identity in [IdentityKind.aiSubscription, IdentityKind.browserSession]) {
      expect(grant('a', identity: identity), isNull);
    }
    expect(grant('a', device: 'unbound-phone'), isNull);
    for (final operation in AccountOperation.values.skip(2)) {
      expect(grant('a', operation: operation), isNull);
    }
  });

  test('disconnect, sign-out, expiry and same-account reauthentication revoke old grants', () {
    final a = grant('a')!, b = grant('b')!;
    broker.disconnectWorkspace('login-a', 'a');
    expect(broker.isCurrent(a), isFalse);
    expect(broker.isCurrent(b), isTrue);
    broker.signOutConnection('login-a');
    expect(broker.projectMetricsForResearch(b), isNull);
    expect(grant('b'), isNull);
    broker.reauthenticate('login-a');
    final fresh = grant('b')!;
    expect(broker.isCurrent(b), isFalse);
    expect(broker.isCurrent(fresh), isTrue);
    expect(grant('a'), isNull);
    broker.expireConnection('login-a');
    expect(grant('b'), isNull);
    broker.reauthenticate('login-a');
    expect(grant('b'), isNotNull);
    expect(broker.isCurrent(fresh), isFalse);
  });

  test('channel switching never resurrects a grant or silently picks another account', () {
    final first = grant('a')!;
    broker.bind(binding('a', channel: 'channel-b').copyWith(
      id: 'different-login', externalAccountId: 'different-account',
    ));
    broker.switchChannel('a', 'channel-b');
    expect(grant('a'), isNull);
    broker.bind(binding('a', channel: 'channel-b'));
    expect(grant('a'), isNotNull);
    expect(broker.isCurrent(first), isFalse);
    broker.switchChannel('a', 'channel-a');
    expect(broker.isCurrent(first), isFalse);
    broker.bind(binding('a', expiry: now.subtract(const Duration(seconds: 1))));
    expect(grant('a'), isNull);
    expect(grant('b'), isNotNull);
  });

  test('projection only contains approved aggregate fields and pseudonyms', () {
    final rows = broker.projectMetricsForResearch(grant('a')!)!;
    expect(rows.first, {
      'item': 'item-1', 'format': 'shortVideo', 'ageDays': 3, 'metric': 12,
      'units': 'views', 'observedAt': now.toIso8601String(), 'missingData': false,
    });
    expect(rows.last, containsPair('metric', null));
    expect(rows.last, containsPair('missingData', true));
    final encoded = jsonEncode([rows, binding('a').toJson(), calls]);
    for (final field in ['private-item', 'viewerId', 'sponsor', 'secret', 'privateMessage', 'token']) {
      expect(encoded, isNot(contains(field)));
    }
    expect(broker.projectMetricsForResearch(grant('a', operation: AccountOperation.read)!), isNull);
  });
}
