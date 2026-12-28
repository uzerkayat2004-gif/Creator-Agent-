import 'package:creator_agent/engine/account_broker.dart';
import 'package:creator_agent/engine/research/research_contracts.dart';
import 'package:creator_agent/engine/research/research_rows.dart';
import 'package:creator_agent/engine/social_accounts.dart';
import 'package:creator_agent/ui/accounts_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/p1_bench.dart';
import 'support/r2_independent.dart';

const ops = [AccountOperation.read, AccountOperation.analytics];

void account(Bench b, String id) {
  b.ctrl.socialAccounts.addConnection(
    id: id,
    provider: 'youtube',
    externalAccountId: 'external-$id',
    displayLabel: 'Studio $id',
    destinations: [
      for (final name in ['main', 'alt'])
        SocialDestination(
          id: '$id-$name',
          destinationType: DestinationType.channel,
          label: name,
          verified: true,
        ),
    ],
    activeChannelId: '$id-main',
    allowedOperations: ops,
  );
}

void link(Bench b, String project, String id, {String channel = 'main'}) {
  b.ctrl.socialAccounts.linkToProject(
    workspaceId: project,
    connectionId: id,
    destinationId: '$id-$channel',
    purpose: 'Analytics',
    setAsDefault: true,
    permittedOperations: ops,
  );
}

ResearchCaller manager(String project) => ResearchCaller(
  roleId: 'project-manager',
  threadKey: '$project/0',
  projectId: project,
);

void main() {
  testWidgets(
    'real project selector: choose synthetic accounts, attach a saved day, import and switch without mixing',
    (tester) async {
      final b = await bench();
      final project = studio(b, 'Pottery')['id'] as String;
      account(b, 'a');
      account(b, 'b');
      b.ws.recordMetric(
        channel: 'YouTube',
        on: b.now,
        count: 328,
        source: 'manual_entry',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProjectDestinationSelector(
              store: b.ctrl.socialAccounts,
              workspaceId: project,
              research: b.ctrl.bridge!.research,
              platforms: const ['youtube'],
              clock: () => b.now,
            ),
          ),
        ),
      );
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      Future<void> choose(String id) async {
        await tap(find.byKey(ValueKey('select-dest-$project-youtube')));
        await tap(find.text('Studio $id · main').last);
        expect(find.text('Studio $id · main'), findsOneWidget);
      }

      Future<void> stats() => tap(find.text('Saved stats'));
      await choose('a');
      await stats();
      expect(
        find.textContaining('No approved private dashboard'),
        findsOneWidget,
      );
      await tap(find.text('Attach 2026-03-10 · 328 views'));
      await stats();
      expect(find.textContaining('328 · manual entry'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('owner-stats-csv')),
        'date,count\n2026-03-09,0\n2026-03-08,',
      );
      await tap(find.text('Import daily counts'));
      await choose('b');
      await stats();
      expect(find.text('No saved observations.'), findsOneWidget);
      expect(find.textContaining('owner import'), findsNothing);
      await tap(find.text('Close'));
      await choose('a');
      await stats();
      expect(find.textContaining('0 · owner import'), findsOneWidget);
      expect(find.textContaining('unknown · owner import'), findsOneWidget);
      expect(find.textContaining('328 · manual entry'), findsOneWidget);
      await tap(find.text('Close'));
      expect(b.log, isEmpty);
    },
  );

  test('manager chat calls production ca_get_metrics, not a public transport; other projects and roles denied', () async {
    final b = await bench();
    final project = studio(b, 'Pottery')['id'] as String;
    final other = studio(b, 'Cycling')['id'] as String;
    account(b, 'a');
    link(b, project, 'a');
    link(b, other, 'a');
    final s = b.ctrl.bridge!.research!;
    final records = s.ownerRecords!;
    final grant = records.authorize(project, 'youtube')!;
    expect(
      records.importDaily(
        grant,
        '2026-03-10,473\n2026-03-09,\n2026-03-08,0\n2026-01-01,999',
      ),
      4,
    );
    for (final csv in [
      '2026-03-10,-2',
      '2026-03-10,4\n2026-03-10,5',
      '2026-02-31,45',
      '2026-03-11,67',
      '2026-03-01,2,other',
    ]) {
      expect(() => records.importDaily(grant, csv), throwsFormatException);
    }
    for (final caller in [
      manager(other),
      ResearchCaller(
        roleId: 'researcher',
        threadKey: '$project/1',
        projectId: project,
      ),
    ]) {
      expect(
        (await s.readAccount(grant, caller)).status,
        ResearchStatus.denied,
      );
    }
    expect(
      (await s.readAccount(
        records.authorize(other, 'youtube')!,
        manager(other),
      )).evidence,
      isEmpty,
    );
    b.asks = (n) => n == 0
        ? [
            ('ca_get_metrics', {'channel': 'YouTube', 'days': 7}),
          ]
        : [];
    b.reply = (_) => 'Saved records show 473 views on the latest day.';
    await b.say(
      'How are our YouTube videos performing over the last 7 days?',
      thread: '$project/0',
    );
    final result = b.results.single;
    expect(result['ok'], true, reason: '$result');
    expect(result['source'], contains('not live'));
    final rows = (result['review'] as List).cast<Map>();
    expect(rows.map((r) => r['metric']), [473, null, 0]);
    expect(rows.map((r) => r['missingData']), [false, true, false]);
    expect('$result', isNot(matches(RegExp('999|external-a|a-main'))));
    expect(answer(b, '$project/0'), contains('473 views'));
    expect(answer(b, '$project/0'), contains('Saved records only'));
    expect(b.log, isEmpty);
  });

  test(
    'an unassigned device total cannot substantiate a scoped manager answer',
    () async {
      final b = await bench();
      final p = studio(b, 'Pottery')['id'] as String;
      account(b, 'a');
      link(b, p, 'a');
      b.ws.recordMetric(
        channel: 'YouTube',
        on: b.now,
        count: 833,
        source: 'manual',
      );
      b.asks = (_) => [
        ('ca_get_metrics', {'channel': 'YouTube', 'days': 7}),
      ];
      b.reply = (_) => 'You recorded 833 views.';
      await b.say(
        'How are our YouTube videos performing over the last 7 days?',
        thread: '$p/0',
      );
      expect(b.results.single['review'], isEmpty);
      expect(answer(b, '$p/0'), isNot(contains('833')));
    },
  );

  test(
    'Main Chat does not describe a saved total as a live dashboard read',
    () async {
      final b = await bench();
      b.ws.recordMetric(
        channel: 'YouTube',
        on: b.now,
        count: 803,
        source: 'manual',
      );
      b.asks = (_) => [
        ('ca_get_metrics', {'days': 7}),
      ];
      b.reply = (_) => 'I checked the live dashboard and saw 803 views.';
      await b.say('How are our videos doing?');
      expect(b.last['body'], contains('No approved live dashboard access'));
      expect(b.last['body'], isNot(contains('I checked')));
      expect(b.log, isEmpty);
    },
  );

  for (final switchAccount in [false, true]) {
    test(
      'final manager answer refuses ${switchAccount ? "a late account change" : "a model claim of dashboard access"}',
      () async {
        final b = await bench();
        final p = studio(b, 'Pottery')['id'] as String;
        account(b, 'a');
        link(b, p, 'a');
        final records = b.ctrl.bridge!.research!.ownerRecords!;
        records.importDaily(records.authorize(p, 'youtube')!, '2026-03-10,973');
        b.asks = (_) => [
          ('ca_get_metrics', {'channel': 'YouTube', 'days': 7}),
        ];
        b.reply = (_) {
          if (switchAccount) {
            b.ctrl.socialAccounts.logoutConnection('a');
            return 'Your latest total was 973 views.';
          }
          return 'I checked the live dashboard and saw 973 views.';
        };
        await b.say(
          'How are our YouTube videos performing over the last 7 days?',
          thread: '$p/0',
        );
        expect(b.results.single['ok'], true);
        final reply = answer(b, '$p/0');
        expect(reply, isNot(contains('973')));
        expect(
          reply,
          contains(
            switchAccount
                ? 'Account access changed'
                : 'No approved live dashboard access',
          ),
        );
      },
    );
  }

  test('production local permission: no login, CSV channel totals, scoped import, revoke and prohibit fallback', () async {
    final b = await bench();
    final p = studio(b, 'Pottery')['id'] as String;
    final s = b.ctrl.bridge!.research!;
    final records = s.ownerRecords!;
    b.ws.importMetricsCsv('2026-03-10,YouTube,41\n2026-03-10,X,77');
    expect(records.authorize(p, 'youtube'), isNull);
    await b.say('Allow local metrics for YouTube', thread: '$p/0');
    final grant = records.authorize(p, 'youtube')!;
    records.importDaily(grant, '2026-03-09,55');
    final read = await s.readAccount(grant, manager(p));
    expect(read.status, ResearchStatus.ok, reason: read.reason);
    expect(read.evidence.map((e) => e.metric('views')), [41, 55]);
    expect(read.evidence.map((e) => e.provenance['source']), [
      'csv_import',
      'owner_import',
    ]);
    expect(
      read.evidence.every((e) => e.provenance['access'] == 'saved_only'),
      true,
    );
    records.importDaily(grant, '2026-03-10,139');
    await b.say('Review local metrics', thread: '$p/0');
    expect(
      '${b.lastIn('$p/0')}',
      contains('Latest imported daily count was 139 views'),
    );
    await b.say('Revoke local metrics', thread: '$p/0');
    expect(records.current(grant), false);
    await b.say('Allow local metrics for YouTube', thread: '$p/0');
    account(b, 'a');
    link(b, p, 'a');
    b.ctrl.socialAccounts.expireConnection('a');
    expect(records.authorize(p, 'youtube'), isNull);
    expect(b.log, isEmpty);
  });

  test('private read repeated with same operation id reads changed records; restart rejects old capabilities', () async {
    final b = await bench();
    final p = studio(b, 'Pottery')['id'] as String;
    account(b, 'a');
    link(b, p, 'a');
    final s = b.ctrl.bridge!.research!;
    final records = s.ownerRecords!;
    final grant = records.authorize(p, 'youtube')!;
    b.ws.recordMetric(
      channel: 'YouTube',
      on: b.now,
      count: 42,
      source: 'manual',
    );
    records.attachDay(grant, records.savedDays(grant).single);
    final request = ResearchRequest(
      operationId: 'repeat',
      caller: manager(p),
      purpose: ResearchPurpose.answer,
      projectId: p,
      grant: grant,
      destinationId: grant.destinationId,
      maxAge: const Duration(days: 3),
      need: ResearchNeed(
        platform: ResearchPlatform.youtube,
        operation: ResearchOperation.accountMetrics,
      ),
    );
    expect(
      (await s.dispatcher.dispatch(request)).evidence.single.metric('views'),
      42,
    );
    b.ws.recordMetric(
      channel: 'YouTube',
      on: b.now,
      count: 83,
      source: 'manual',
    );
    expect((await s.dispatcher.dispatch(request)).evidence, isEmpty);
    records.importDaily(grant, '2026-03-10,647');
    await b.restart();
    final restarted = b.ctrl.bridge!.research!;
    expect(restarted.ownerRecords!.current(grant), false);
    final fresh = restarted.ownerRecords!.authorize(p, 'youtube')!;
    expect(
      (await restarted.readAccount(
        fresh,
        manager(p),
      )).evidence.single.metric('views'),
      647,
    );
    expect(b.log, isEmpty);
  });

  test(
    'a public metric cannot become a fresh authenticated observation',
    () async {
      final b = await bench();
      final row = evidenceFromRow(
        {
          'videoId': 'abcdefghijk',
          'views': 111,
          'access': 'authenticated_fresh',
        },
        provider: ResearchProvider.monidFree,
        platform: ResearchPlatform.youtube,
        operation: ResearchOperation.search,
        observedAt: b.now,
      )!;
      expect(row.provenance['access'], 'public');
      final p = studio(b, 'Pottery')['id'] as String;
      account(b, 'a');
      link(b, p, 'a');
      b.ws.recordMetric(
        channel: 'YouTube',
        on: b.now,
        count: 111,
        source: 'public',
      );
      final s = b.ctrl.bridge!.research!;
      final records = s.ownerRecords!;
      final grant = records.authorize(p, 'youtube')!;
      expect(records.savedDays(grant), isEmpty);
      expect((await s.readAccount(grant, manager(p))).evidence, isEmpty);
    },
  );

  test('one login, two verified channels: distinct records, never a default fallback for a mismatch', () async {
    final b = await bench();
    final p = studio(b, 'Pottery')['id'] as String;
    account(b, 'a');
    link(b, p, 'a');
    final s = b.ctrl.bridge!.research!;
    final records = s.ownerRecords!;
    records.importDaily(records.authorize(p, 'youtube')!, '2026-03-10,643');
    link(b, p, 'a', channel: 'alt');
    expect(records.authorize(p, 'youtube'), isNull);
    b.ctrl.socialAccounts.switchActiveChannel('a', 'a-alt');
    final alt = records.authorize(p, 'youtube')!;
    expect((await s.readAccount(alt, manager(p))).evidence, isEmpty);
    records.importDaily(alt, '2026-03-10,12');
    expect(
      (await s.readAccount(alt, manager(p))).evidence.single.metric('views'),
      12,
    );
  });

  for (final change in [
    'switch account',
    'switch channel',
    'expire',
    'logout',
    'revoke',
    'remove and relink',
    'disconnect and relink',
    'reconnect',
    'browser takeover',
    'close project',
  ]) {
    test('pending production read suppressed: $change', () async {
      final b = await bench();
      final p = studio(b, 'Pottery')['id'] as String;
      final store = b.ctrl.socialAccounts;
      account(b, 'b');
      link(b, p, 'b');
      account(b, 'a');
      link(b, p, 'a');
      final s = b.ctrl.bridge!.research!;
      final records = s.ownerRecords!;
      final grant = records.authorize(p, 'youtube')!;
      records.importDaily(grant, '2026-03-10,1256');
      expect(
        (await s.readAccount(
          grant,
          manager(p),
        )).evidence.single.metric('views'),
        1256,
      );
      final pending = s.readAccount(grant, manager(p));
      switch (change) {
        case 'switch account':
          for (final id in ['b', 'a']) {
            store.setProjectDefault(
              workspaceId: p,
              provider: 'youtube',
              connectionId: id,
              destinationId: '$id-main',
            );
          }
        case 'switch channel':
          store.switchActiveChannel('a', 'a-alt');
          store.switchActiveChannel('a', 'a-main');
        case 'expire':
          store.expireConnection('a');
        case 'logout':
          store.logoutConnection('a');
        case 'revoke':
          store.revokeEverywhere('a');
        case 'remove and relink':
          store.removeProjectRecords(p, connectionId: 'a');
          link(b, p, 'a');
        case 'disconnect and relink':
          store.disconnectProject(workspaceId: p, connectionId: 'a');
          link(b, p, 'a');
        case 'reconnect':
          store.reconnect(
            'a',
            externalAccountId: 'external-a',
            verification: store.connectionById('a')!.verification,
          );
        case 'browser takeover':
          await b.browser.takeover({'url': 'about:blank'});
        case 'close project':
          b.ws.find(p)!['closed'] = true;
      }
      final result = await pending;
      expect(result.status.answered, false, reason: change);
      expect(result.evidence, isEmpty);
      expect(result.unidentified, isEmpty);
      expect(
        () => records.importDaily(grant, '2026-03-10,28'),
        throwsStateError,
      );
      if (change.endsWith('relink') || change == 'reconnect') {
        final fresh = records.authorize(p, 'youtube')!;
        expect((await s.readAccount(fresh, manager(p))).evidence, isEmpty);
      }
      expect(
        b.calls,
        change == 'browser takeover' ? ['browser:takeover'] : isEmpty,
      );
    });
  }
}
