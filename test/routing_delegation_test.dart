import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/turn_policy.dart';
import 'package:flutter_test/flutter_test.dart';

import 'routing_trials_test.dart' show Box, boot;

/// Handing work to a specialist, through the real send path and bridge. The
/// stand-in model asks for tools; the app decides.
void main() {
  late Box b;
  late Data p;
  const researcher = 1;
  String thread(int role) => '${p['id']}/$role';
  String session(int role) => b.ws.sessionKeyFor(thread(role));
  Map<String, dynamic> job(String instruction, {String role = 'Researcher'}) => {
    'projectId': p['id'],
    'itemId': b.ws.itemForThread('${p['id']}/0')?.id,
    'role': role,
    'instruction': instruction,
  };
  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 60));
  Future<void> ask(String text) async {
    expect((await b.ctrl.sendMessage(rawText: text, threadKey: 'home', forceAi: true)).outcome, SendOutcome.sentToAi);
  }

  void finish(String sessionKey, String text) => b.link.push({
    'type': 'event',
    'event': 'chat',
    'payload': {
      'runId': 'trial',
      'sessionKey': sessionKey,
      'seq': 1,
      'state': 'final',
      'message': {'role': 'assistant', 'content': [{'type': 'text', 'text': text}]},
    },
  });
  List<Map<String, dynamic>> sentTo(int role) => b.toModel.where((f) => f['params']['sessionKey'] == session(role)).toList();
  const source = {
    'title': 'Report',
    'url': 'https://example.com/report',
    'summary': 'A public report about the project topic.',
    'supportedClaim': 'The report supports claim c.',
    'provider': 'web',
    'confidence': 'medium',
    'limits': 'This proposal has not been independently verified.',
  };
  Future<Map<String, dynamic>> propose() => b.ctrl.runProviderTool(
    session(researcher),
    'ca_propose_sources',
    {'sources': [source]},
  );

  setUp(() async {
    b = await boot();
    p = b.ws.create('Alpha launch', 'Video', 0)
        ..remove('policy') // Historical specialist roster before migration.
        ..['team'] = [0, 1, 2, 3, 4, 5, 6];
    b.ws.data['migrationState'] = {'status': 'legacy'};
    b.ws.startBrief(p, 'Legacy routing fixture');
  });

  test('the specialist can do its own work when no limit was stated', () async {
    await ask('Get the researcher to log the report for Alpha launch');
    final handed = b.model('ca_delegate_to_role', job('Log the report as a source'));
    await settle();
    expect(sentTo(researcher), hasLength(1));
    expect((await propose())['ok'], isTrue);
    finish(session(researcher), 'Logged.');
    final res = await handed;
    expect(res['ok'], isTrue, reason: '$res');
    expect(b.ws.itemForThread(thread(0))!.sourceRefs, hasLength(1));
    expect(b.ws.itemForThread(thread(0))!.sourceRefs.single['status'], 'unverified');
  });

  test('a limit stated to the manager holds for the specialist it hands work to', () async {
    const draft = {'source': 'Launch story', 'xText': 'x one', 'linkedInText': 'l one'};
    const social = 3;
    // Control: with no limit the specialist may save a draft.
    await ask('Get the social manager to prepare Alpha launch');
    var handed = b.model('ca_delegate_to_role', job('Prepare the launch post', role: 'Social manager'));
    await settle();
    expect((await b.ctrl.runProviderTool(session(social), 'ca_record_draft', draft))['ok'], isTrue);
    finish(session(social), 'Saved.');
    await handed;
    finish(b.session, 'Done.');
    await settle();
    expect(b.ws.rows('posts'), hasLength(1));

    await ask('Research only for now. Get the social manager to look into Alpha launch');
    handed = b.model('ca_delegate_to_role', job('Prepare the launch post', role: 'Social manager'));
    await settle();
    // The instruction itself carries no limit; the specialist still has it.
    expect(TurnLimits.parse('Prepare the launch post').researchOnly, isFalse);
    expect(sentTo(social).last['params']['message'], contains('Research only'));
    final tried = await b.ctrl.runProviderTool(session(social), 'ca_record_draft', {...draft, 'source': 'Second story'});
    expect(tried['refused'], isTrue, reason: '$tried');
    expect(b.ws.rows('posts'), hasLength(1));
    final read = await b.ctrl.runProviderTool(session(social), 'ca_list_recent_drafts', {});
    expect(read['ok'], isTrue, reason: 'reading is still allowed: $read');
    finish(session(social), 'I saved the draft.');
    final res = await handed;
    final steps = (res['evidence'] as Map)['steps'] as List;
    expect(steps.where((s) => s['tool'] == 'ca_record_draft').map((s) => s['status']), ['not run']);
    expect(res['status'], 'complete');
    expect(res['confirmation'], 'unconfirmed');
  });

  test('stopping the manager stops the specialist it handed work to', () async {
    await ask('Get the researcher to log the report for Alpha launch');
    final handed = b.model('ca_delegate_to_role', job('Log the report as a source'));
    await settle();
    expect(b.ctrl.isBusy(thread(researcher)), isTrue);
    await b.ctrl.cancelRun('home');
    final res = await handed;
    expect(res['ok'], isFalse);
    expect(b.ctrl.isBusy(thread(researcher)), isFalse);
    expect(b.link.sent.where((f) => f['method'] == 'chat.abort' && f['params']['sessionKey'] == session(researcher)), hasLength(1));
    final late = await b.ctrl.runProviderTool(session(researcher), 'ca_add_source', source);
    expect(late['ok'], isFalse, reason: 'a stopped specialist cannot keep working');
    expect(b.ws.projectSources(p), isEmpty);
    expect(b.ws.messages(thread(researcher)).last['state'], 'aborted');
  });

  test('the evidence lists what the app recorded, not what the specialist says', () async {
    await ask('Get the researcher to log two reports for Alpha launch');
    final handed = b.model('ca_delegate_to_role', job('Log the report as a source'));
    await settle();
    expect((await propose())['ok'], isTrue);
    finish(session(researcher), 'I logged the report, rendered the video to ${b.dir.path}/made-up.mp4 and published it.');
    final res = await handed;
    final evidence = res['evidence'] as Map;
    expect(evidence['steps'], [{'tool': 'ca_propose_sources', 'status': 'done'}]);
    expect(evidence['files'], isEmpty);
    expect(evidence['note'], contains('Only the steps and files listed here were checked by the app'));
    expect(res['reply'], contains('published it'));
    expect(evidence['unproven'], containsAll(['a video, voice-over or image was made', 'something was published or sent']));
    expect(File('${b.dir.path}/made-up.mp4').existsSync(), isFalse);
  });

  test('a specialist that only talks gives empty evidence', () async {
    await ask('Get the researcher to log the report for Alpha launch');
    final handed = b.model('ca_delegate_to_role', job('Log the report as a source'));
    await settle();
    finish(session(researcher), 'I have added the source with its link.');
    final res = await handed;
    final evidence = res['evidence'] as Map;
    expect(evidence['steps'], isEmpty);
    expect(evidence['unproven'], ['a source was saved']);
    expect(res['status'], 'complete');
    expect(res['confirmation'], 'unconfirmed');
    expect(b.ws.projectSources(p), isEmpty);
  });

  test('a specialist already working is not handed a second job by another manager', () async {
    await ask('Get the researcher to log the report for Alpha launch');
    final first = b.model('ca_delegate_to_role', job('Log the report as a source'));
    await settle();
    expect((await b.ctrl.sendMessage(rawText: 'Get the researcher going', threadKey: thread(0), project: p, forceAi: true)).outcome, SendOutcome.sentToAi);
    final second = await b.ctrl.runProviderTool(session(0), 'ca_delegate_to_role', job('Also check the other report'));
    expect(second['ok'], isFalse);
    expect(second['error'], contains('loop or duplicate'));
    expect(sentTo(researcher), hasLength(1));
    expect(b.ws.delegations, hasLength(1));
    finish(session(researcher), 'Nothing to add.');
    await first;
  });

  test('the same job asked again in one reply returns the first result and runs once', () async {
    await ask('Get the researcher to log the report for Alpha launch');
    final first = b.model('ca_delegate_to_role', job('Log the report as a source'));
    await settle();
    expect((await propose())['ok'], isTrue);
    finish(session(researcher), 'Logged.');
    final one = await first;
    final two = await b.model('ca_delegate_to_role', job('Log  the report as a source'));
    expect(two['alreadyDone'], isTrue, reason: '$two');
    expect(two['delegationId'], one['delegationId']);
    expect(sentTo(researcher), hasLength(1));
    expect(b.ws.itemForThread(thread(0))!.sourceRefs, hasLength(1));
    expect(b.ws.delegations, hasLength(1));
  });

  test('a specialist cannot hand work on, and a manager cannot hand work to itself', () async {
    await ask('Get the project manager to plan Alpha launch');
    final handed = b.model('ca_delegate_to_role', job('Plan the week', role: 'Project manager'));
    await settle();
    final self = await b.ctrl.runProviderTool(session(0), 'ca_delegate_to_role', job('Plan the week again', role: 'Project manager'));
    expect(self['ok'], isFalse, reason: '$self');
    final onward = b.ctrl.runProviderTool(session(0), 'ca_delegate_to_role', job('Find one report'));
    await settle();
    expect(sentTo(researcher), hasLength(1), reason: 'a project manager may hand on once');
    final further = await b.ctrl.runProviderTool(session(researcher), 'ca_delegate_to_role', job('Design a cover', role: 'Designer'));
    expect(further['ok'], isFalse);
    final back = await b.ctrl.runProviderTool(session(researcher), 'ca_delegate_to_role', job('Plan it', role: 'Project manager'));
    expect(back['ok'], isFalse);
    expect(sentTo(6), isEmpty);
    expect(sentTo(0), hasLength(1));
    finish(session(researcher), 'Found none.');
    await onward;
    finish(session(0), 'Planned.');
    await handed;
    expect(b.ws.delegations, hasLength(2));
  });

  test('no more than four jobs are handed on in one reply', () async {
    await ask('Get the whole team going on Alpha launch');
    final roles = ['Researcher', 'Analyst', 'Social manager', 'Producer', 'Editor'];
    final results = <Map<String, dynamic>>[];
    for (var i = 0; i < roles.length; i++) {
      final handed = b.model('ca_delegate_to_role', job('Do your part', role: roles[i]));
      await settle();
      if (b.ctrl.isBusy(thread(i + 1))) finish(session(i + 1), 'Did it.');
      results.add(await handed);
    }
    expect(results.take(4).map((r) => r['delegationId'] != null), everyElement(isTrue));
    expect(results.last['ok'], isFalse);
    expect(sentTo(5), isEmpty);
    expect(b.ws.delegations, hasLength(TurnBudget.maxDelegations));
  });
}
