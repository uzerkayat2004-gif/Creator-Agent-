import 'dart:async';

import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/turn_policy.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:flutter_test/flutter_test.dart';

import 'routing_trials_test.dart' show Box, boot;

/// A toolkit whose searches take as long as the test says, by the test's
/// clock, or never finish. Nothing leaves the machine.
class _Slow extends CreatorToolkit {
  _Slow() : super(dataDir: '');
  DateTime now = DateTime(2026, 1, 1, 9);
  Duration each = Duration.zero;
  Completer<Map<String, dynamic>>? hang;
  final calls = <String>[];

  @override
  Future<Map<String, dynamic>> invoke(String command, Map<String, dynamic> args, {String? projectId, Duration timeout = const Duration(seconds: 45)}) async {
    calls.add(command);
    if (hang != null) return hang!.future;
    now = now.add(each);
    return {'ok': true, 'results': ['${args['query']}']};
  }
}

void main() {
  late Box b;
  late _Slow kit;
  Future<void> tick() => Future<void>.delayed(const Duration(milliseconds: 450));
  Future<Map<String, dynamic>> search(String q) => b.model('ca_web_search', {'query': q});

  setUp(() async {
    kit = _Slow();
    b = await boot(toolkit: kit, clock: () => kit.now);
    expect((await b.ctrl.sendMessage(rawText: 'Search for what people say about the launch', threadKey: 'home', forceAi: true)).outcome, SendOutcome.sentToAi);
  });

  test('steps inside the limits run and their time is added up', () async {
    kit.each = const Duration(minutes: 3);
    expect((await search('one'))['ok'], isTrue);
    expect((await search('two'))['ok'], isTrue);
    expect(kit.calls, hasLength(2));
  });

  test('one step is left after ten minutes, and tools end for the reply', () async {
    kit.hang = Completer();
    final step = search('slow');
    var done = false;
    unawaited(step.then((_) => done = true));
    await tick();
    expect(kit.calls, ['web_search']);
    kit.now = kit.now.add(TurnBudget.maxCallTime - const Duration(seconds: 1));
    await tick();
    expect(done, isFalse, reason: 'one second short of the limit it is still waited for');
    kit.now = kit.now.add(const Duration(seconds: 1));
    await tick();
    expect(done, isTrue);
    final res = await step;
    expect(res['tookTooLong'], isTrue);
    expect(res['stop'], isTrue);
    kit.hang = null;
    final next = await search('another');
    expect(next['ok'], isFalse);
    expect(kit.calls, hasLength(1), reason: 'nothing more runs after a step was left');
    expect(b.ws.messages('home').last['steps'].first['status'], 'error');
  });

  test('waiting for a specialist ends after its own limit', () async {
    final p = b.ws.create('Alpha launch', 'Video', 0)
        ..remove('policy') // Historical specialist roster before migration.
        ..['team'] = [0, 1];
    b.ws.data['migrationState'] = {'status': 'legacy'};
    final item = b.ws.createContentItem(
      workspaceId: p['id'].toString(),
      title: 'Legacy routing fixture',
    );
    b.ws.focusContent(p['id'].toString(), item.id);
    final handed = b.model('ca_delegate_to_role', {
      'projectId': p['id'],
      'itemId': item.id,
      'role': 'Researcher',
      'instruction': 'Find one report',
      'waitForReply': true,
    });
    await tick();
    // The specialist never answers. Its own wait ends first.
    kit.now = kit.now.add(AgentController.maxDelegationWait);
    final res = await handed;
    expect(res['ok'], isFalse);
    expect(res['status'], 'failed');
  });

  test('the total for a reply is twenty minutes, however many steps are asked for', () async {
    kit.each = const Duration(minutes: 7);
    for (final q in ['one', 'two', 'three']) {
      expect((await search(q))['ok'], isTrue, reason: q);
    }
    // 21 minutes used. A model that keeps asking gets nothing more.
    final fourth = await search('four');
    expect(fourth['ok'], isFalse);
    expect(fourth['error'], contains('time allowed for tools'));
    expect((await search('five'))['ok'], isFalse);
    expect(kit.calls, hasLength(3));
  });

  test('a step gets only what is left of the total', () async {
    kit.each = const Duration(minutes: 9);
    expect((await search('one'))['ok'], isTrue);
    expect((await search('two'))['ok'], isTrue);
    // 18 minutes used: the next step has two minutes, not ten.
    kit.hang = Completer();
    final step = search('three');
    await tick();
    kit.now = kit.now.add(const Duration(minutes: 2));
    final res = await step.timeout(const Duration(seconds: 3));
    expect(res['tookTooLong'], isTrue);
  });

  test('a new reply starts with a fresh allowance', () async {
    kit.each = const Duration(minutes: 7);
    for (final q in ['one', 'two', 'three']) {
      await search(q);
    }
    expect((await search('four'))['ok'], isFalse);
    b.link.push({
      'type': 'event',
      'event': 'chat',
      'payload': {
        'runId': 'trial',
        'sessionKey': b.session,
        'seq': 1,
        'state': 'final',
        'message': {'role': 'assistant', 'content': [{'type': 'text', 'text': 'Here is what I found.'}]},
      },
    });
    await tick();
    expect((await b.ctrl.sendMessage(rawText: 'Search for what people say about the sequel', threadKey: 'home', forceAi: true)).outcome, SendOutcome.sentToAi);
    expect((await search('five'))['ok'], isTrue);
  });

  test('the budget alone: time is counted by the clock it is given', () async {
    var now = DateTime(2026);
    final budget = TurnBudget(clock: () => now);
    final quick = await budget.timed(() async {
      now = now.add(const Duration(minutes: 4));
      return {'ok': true};
    }, onLate: () => {'ok': false});
    expect(quick['ok'], isTrue);
    expect(budget.spent, const Duration(minutes: 4));
    final never = Completer<Map<String, dynamic>>();
    final late = budget.timed(() => never.future, onLate: () => {'ok': false, 'late': true}, poll: const Duration(milliseconds: 5));
    now = now.add(TurnBudget.maxCallTime);
    expect((await late)['late'], isTrue);
    expect(budget.spent, const Duration(minutes: 14));
    expect(budget.refuse('ca_web_search', const {}), isNull);
    now = now.add(const Duration(minutes: 6));
    await budget.timed(() async => {'ok': true}, onLate: () => {'ok': false});
    expect(budget.spent, const Duration(minutes: 14), reason: 'a step that took no time adds none');
    final last = budget.timed(() => never.future, onLate: () => {'ok': false, 'late': true}, poll: const Duration(milliseconds: 5));
    now = now.add(const Duration(minutes: 6));
    expect((await last)['late'], isTrue);
    expect(budget.refuse('ca_web_search', const {})?.stop, isTrue);
  });
}
