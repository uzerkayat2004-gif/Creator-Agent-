import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/account_broker.dart';
import 'package:creator_agent/engine/agent_controller.dart';

import '../fake_engine.dart';
import 'p1_bench.dart';
import 'r2_independent.dart';

class Accounts {
  Accounts(this.b) {
    owner = studio(b, 'pottery')['id'] as String;
    other = studio(b, 'cycling')['id'] as String;
    broker = AccountBroker(
      ownerId: 'tester',
      deviceId: 'desk',
      clock: () => b.now,
      metrics: (binding, days) {
        reads.add((binding.id, days));
        if (binding.id != 'chosen') return [sample(599137)];
        duringRead?.call();
        return rows;
      },
    );
  }

  final Bench b;
  late final String owner;
  late final String other;
  late final AccountBroker broker;
  final reads = <(String, int)>[];
  final rows = <ResearchMetric>[];
  void Function()? duringRead;
  String get thread => '$owner/0';

  ResearchMetric sample(
    num? value, {
    String item = 'hidden-original-id',
    int age = 2,
    MetricUnit unit = MetricUnit.views,
    int observedDaysAgo = 1,
  }) => ResearchMetric(
    itemId: item,
    format: MetricFormat.longVideo,
    unit: unit,
    publishedAt: b.now.subtract(Duration(days: age)),
    observedAt: b.now.subtract(Duration(days: observedDaysAgo)),
    value: value,
  );

  void bind(String id, String project, {String provider = 'youtube'}) {
    broker.bind(
      ConnectionBinding(
        id: id,
        workspaceId: project,
        ownerId: 'tester',
        provider: provider,
        externalAccountId: 'external-$id',
        channelId: 'channel-$id',
        purpose: 'Synthetic project analytics',
        active: true,
        permittedOperations: ['analytics'],
        expiresAt: b.now
            .add(const Duration(hours: 1))
            .toUtc()
            .toIso8601String(),
      ),
    );
  }
}

Future<Accounts> accounts() async {
  final b = await bench();
  final a = Accounts(b);
  a.bind('chosen', a.owner);
  a.bind('backup', a.owner);
  a.bind('elsewhere', a.other);

  // Keep the bench's scripted chat frames. Inject the real account broker
  // through the controller constructor, leaving all transport offline.
  b.ctrl.dispose();
  b.ctrl = AgentController(
    workspace: b.ws,
    dataDir: b.dir.path,
    engine: FakeEngine(b.link),
    accountBroker: a.broker,
    toolkit: b.kit,
    browser: b.browser,
    clock: () => b.now,
    autoStart: false,
  )..timeNow = () => b.now;
  await b.ctrl.engine.start();
  return a;
}
