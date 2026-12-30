import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';

import 'routing_trials_test.dart' show Box, boot;

Future<(Box, Data, String)> _manager({int itemCount = 0}) async {
  final box = await boot();
  final project = box.ws.create('History Shorts', 'Roman history', 0);
  for (var i = 0; i < itemCount; i++) {
    box.ws.startBrief(project, 'Bridge item ${i + 1}');
  }
  if (itemCount > 0) box.ws.focusContent(project['id'] as String, null);
  final thread = '${project['id']}/0';
  await box.ctrl.sendMessage(
    rawText: 'Research Roman bridges.',
    threadKey: thread,
    project: project,
    roleIdx: 0,
    forceAi: true,
  );
  return (box, project, box.ws.sessionKeyFor(thread));
}

void main() {
  test(
    'an itemless assignment creates one private research item idempotently',
    () async {
      final (box, project, session) = await _manager();
      const instruction =
          'Use Monid to find recent YouTube Shorts about Roman bridges';
      final first = box.ctrl.assignments.queue(
        sessionKey: session,
        projectId: project['id'] as String,
        targetRole: 1,
        instruction: instruction,
        purpose: instruction,
        requestId: 'no-item-idempotency',
      );
      expect(first.error, isNull);
      final item = box.ws.contentItem(first.request!.itemId)!;
      expect(item.title, 'Roman bridges Shorts research');
      expect(item.privacy, 'private');
      expect(item.format, kinds[project['kind'] as int]);
      expect(box.ws.itemsForWorkspace(project['id'] as String), hasLength(1));

      final duplicate = box.ctrl.assignments.queue(
        sessionKey: session,
        projectId: project['id'] as String,
        targetRole: 1,
        instruction: instruction,
        purpose: instruction,
        requestId: 'no-item-idempotency',
      );
      expect(duplicate.error, isNull);
      expect(duplicate.request!.id, first.request!.id);
      expect(box.ws.itemsForWorkspace(project['id'] as String), hasLength(1));
    },
  );

  test(
    'one unbound active item is selected, multiple items require a choice',
    () async {
      final (one, oneProject, oneSession) = await _manager(itemCount: 1);
      final onlyItem = one.ws
          .itemsForWorkspace(oneProject['id'] as String)
          .single;
      final single = one.ctrl.assignments.queue(
        sessionKey: oneSession,
        projectId: oneProject['id'] as String,
        targetRole: 1,
        instruction: 'Research Roman bridges',
        requestId: 'one-active-item',
      );
      expect(single.error, isNull);
      expect(single.request!.itemId, onlyItem.id);

      final (many, manyProject, manySession) = await _manager(itemCount: 2);
      final ambiguous = many.ctrl.assignments.queue(
        sessionKey: manySession,
        projectId: manyProject['id'] as String,
        targetRole: 1,
        instruction: 'Research Roman bridges',
        requestId: 'multiple-active-items',
      );
      expect(ambiguous.request, isNull);
      expect(ambiguous.error, contains('Bridge item 1'));
      expect(ambiguous.error, contains('Bridge item 2'));
      expect(
        many.ws.itemsForWorkspace(manyProject['id'] as String),
        hasLength(2),
      );
      expect(many.ws.delegations, isEmpty);
    },
  );
}
