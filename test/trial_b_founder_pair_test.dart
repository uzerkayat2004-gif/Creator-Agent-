import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/account_broker.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Trial B: one founder event with independent offline X and LinkedIn drafts', () async {
    const input =
        "I reduced onboarding from eight steps to three. Don't mention the client.";
    final root = (Directory('build')..createSync()).createTempSync('trial-b-');
    var ws = Workspace.disk(root.path);
    addTearDown(() {
      ws.dispose();
      root.deleteSync(recursive: true);
    });
    final workspace =
        ws.create('Founder Presence', 'Founder writing', 1)['id'] as String;
    final fact = input.substring(0, input.indexOf('.') + 1);
    final created = ws.createContentItem(
      workspaceId: workspace,
      title: 'Onboarding change',
      ownerFacts: [fact],
    );
    final event = ws.updateContentItem(created.copyWith(stage: 'insights'));
    final x = ws.ensureVariant(event.id, 'x');
    final linkedin = ws.ensureVariant(event.id, 'linkedin');
    final x1 = ws.commitRevision(
      itemId: event.id,
      variantId: x.id,
      content: {'text': 'Eight onboarding steps down to three.'},
    );
    final linked1 = ws.commitRevision(
      itemId: event.id,
      variantId: linkedin.id,
      content: {
        'text': 'An onboarding update:\n\nBefore: eight steps.\nNow: three.',
      },
    );
    final x2 = ws.commitRevision(
      itemId: event.id,
      variantId: x.id,
      baseRevisionId: x1.id,
      content: {'text': 'Onboarding: 8 → 3 steps.'},
    );
    expect(
      x2.content['text'].toString().length,
      lessThan(x1.content['text'].toString().length),
    );
    expect(ws.rows('accounts'), isEmpty);
    ws.dispose();
    ws = Workspace.disk(root.path);
    expect(ws.revisionsForVariant(x.id).map((r) => r.toJson()), [
      x1.toJson(),
      x2.toJson(),
    ]);
    expect(
      ws.revisionsForVariant(linkedin.id).single.toJson(),
      linked1.toJson(),
    );
    expect(ws.contentVariant(x.id)!.currentRevisionId, x2.id);
    expect(ws.contentVariant(linkedin.id)!.currentRevisionId, linked1.id);
    Data export(String variant) => jsonDecode(
      ws.exportContentItem(workspace, event.id, variantId: variant)!,
    ) as Data;
    expect(export(x.id)['revisions'], [x1.toJson(), x2.toJson()]);
    expect(export(linkedin.id)['revisions'], [linked1.toJson()]);
    expect(
      ws.exportContentItem(workspace, event.id, variantId: 'unbound'),
      isNull,
    );
    for (final draft in [x1, x2, linked1]) {
      expect(
        draft.content['text'],
        isNot(contains(RegExp('client|conversion', caseSensitive: false))),
      );
    }
    final reads = <String>[];
    final broker =
        AccountBroker(
          ownerId: 'owner',
          deviceId: 'desktop',
          metrics: (binding, days) {
            reads.add(binding.provider);
            return [];
          },
        )..bind(
          ConnectionBinding(
            id: 'synthetic-x',
            workspaceId: workspace,
            ownerId: 'owner',
            provider: 'x',
            externalAccountId: 'synthetic',
            channelId: 'founder-x',
            purpose: 'Synthetic review',
            active: true,
            permittedOperations: ['analytics'],
          ),
        );
    final bridge = CreatorBridgeServer(
      workspace: ws,
      dataDir: root.path,
      accountBroker: broker,
      assignmentItem: (_) => ws.contentItem(event.id),
    );
    final session = ws.sessionKeyFor('$workspace/0');
    Future<Data> analytics(String channel) => bridge.dispatch(
      'ca_get_metrics',
      {'channel': channel},
      {'agentId': 'project-manager', 'sessionKey': session},
    );
    final linkedinRead = await analytics('LinkedIn');
    expect(linkedinRead['ok'], isFalse);
    expect(linkedinRead['error'], contains('No authorized platform connection'));
    expect(reads, isEmpty);
    final xRead = await analytics('X');
    expect(xRead['ok'], isTrue, reason: '$xRead');
    expect(reads, ['x']);
    expect(ws.rows('accounts'), isEmpty);
    stdout.writeln(
      'Trial B: X v1, X v2, and unchanged LinkedIn recovered and exported separately; LinkedIn analytics denied with only X bound.',
    );
  });
}
