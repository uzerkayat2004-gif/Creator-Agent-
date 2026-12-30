import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('W10: X and LinkedIn have independent drafts and scoped evidence/export', () {
    const canary = 'CONFIDENTIAL_ORCHID_290';
    final root = (Directory('build')..createSync()).createTempSync('w10-');
    var ws = Workspace.disk(root.path);
    addTearDown(() {
      ws.dispose();
      root.deleteSync(recursive: true);
    });
    final founderId =
        ws.create('Founder Presence', 'Share lessons', 1)['id'] as String;
    final otherId = ws.create('Private client', 'Separate', 1)['id'] as String;
    final pair = ws.createContentItem(
      workspaceId: founderId,
      title: 'founder_pair',
      ownerFacts: ['Onboarding went from eight steps to three'],
    );
    ws.updateContentItem(
      pair.copyWith(
        evidence: [
          {'fact': 'Steps: 8 to 3'},
          {'fact': 'Unshared context', 'privacy': 'private'},
        ],
      ),
    );
    final unshared = ws.createContentItem(
      workspaceId: otherId,
      title: 'Client note',
    );
    ws.updateContentItem(
      unshared.copyWith(
        evidence: [
          {'fact': canary},
        ],
      ),
    );
    final sibling = ws.createContentItem(
      workspaceId: founderId,
      title: 'Other private note',
    );
    ws.updateContentItem(
      sibling.copyWith(
        evidence: [
          {'fact': canary},
        ],
      ),
    );

    final x = ws.ensureVariant(pair.id, 'x');
    final linkedin = ws.ensureVariant(pair.id, 'linkedin');
    final x1 = ws.commitRevision(
      itemId: pair.id,
      variantId: x.id,
      content: {'text': 'I reduced onboarding from eight steps to three.'},
    );
    final linked1 = ws.commitRevision(
      itemId: pair.id,
      variantId: linkedin.id,
      content: {
        'text':
            'Today’s onboarding decision: choose three steps instead of eight.',
      },
    );
    final x2 = ws.commitRevision(
      itemId: pair.id,
      variantId: x.id,
      baseRevisionId: x1.id,
      content: {'text': 'Onboarding: 8 steps → 3.'},
    );

    void check() {
      expect(ws.rows('accounts'), isEmpty);
      expect(ws.revisionsForVariant(x.id).map((r) => r.id), [x1.id, x2.id]);
      expect(ws.contentVariant(x.id)!.currentRevisionId, x2.id);
      expect(
        ws.revisionsForVariant(linkedin.id).single.toJson(),
        linked1.toJson(),
      );
      expect(ws.contentVariant(linkedin.id)!.currentRevisionId, linked1.id);
      expect(
        ws.recallContentEvidence(otherId, unshared.id).single['fact'],
        canary,
      );
      expect(ws.recallContentEvidence(founderId, pair.id), [
        {'fact': 'Steps: 8 to 3'},
      ]);
      expect(ws.recallContentEvidence(founderId, unshared.id), isEmpty);
      expect(ws.exportContentItem(founderId, unshared.id), isNull);
      final export = ws.exportContentItem(founderId, pair.id)!;
      expect(export, isNot(contains(canary)));
      expect(export, isNot(contains('Unshared context')));
      final decoded = jsonDecode(export) as Data;
      expect((decoded['revisions'] as List).map((r) => r['id']), [
        x1.id,
        linked1.id,
        x2.id,
      ]);
    }

    check();
    ws.dispose();
    ws = Workspace.disk(root.path);
    check();
  });
}
