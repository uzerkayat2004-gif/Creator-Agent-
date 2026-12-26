import 'package:creator_agent/operations.dart';
import 'package:creator_agent/phone_link.dart';
import 'package:creator_agent/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

/// Checks named after the product requirement they prove. Requirements already
/// covered elsewhere are listed in docs/engine/LEDGER.md.
void main() {
  late Workspace ws;
  setUp(() => ws = Workspace(sqlite3.openInMemory()));
  tearDown(() => ws.dispose());

  test('TXT-02 an offline draft uses only the words of the creator', () {
    ws.setChannelPreference('LinkedIn', 'voice', 'warm');
    const story = 'I cut setup from eight steps to three. It took one afternoon.';
    final post = ws.draftFounderPair(story: story);
    expect((post['X'] as List).single, 'I cut setup from eight steps to three.');
    expect((post['LinkedIn'] as List).single, 'I cut setup from eight steps to three.\n\nIt took one afternoon.');
  });

  test('PRJ-01 creating the same project twice keeps one', () {
    final first = ws.create('Rome roads', 'Explain Roman roads', 0);
    expect(ws.create('  rome ROADS ', 'Something else', 0)['id'], first['id']);
    expect(ws.projects, hasLength(1));
    expect(first['goal'], 'Explain Roman roads');
  });

  test('PRJ-02 progress counts confirmed milestones and never guesses', () {
    final p = ws.create('Rome roads', 'Explain', 0);
    expect(Workspace.status(p), 'Planning');
    for (var i = 1; i <= 5; i++) {
      (p['steps'] as List).add({'text': 'Step $i', 'done': i <= 3});
    }
    expect(Workspace.progress(p), 60);
    (p['steps'] as List)[0]['done'] = false;
    expect(Workspace.progress(p), 40);
  });

  test('JOB-01 upcoming clock changes are sent with their exact minute', () {
    final spring = DateTime.utc(2027, 3, 14, 7), autumn = DateTime.utc(2027, 11, 7, 6);
    int newYork(DateTime t) => t.isBefore(spring) || !t.isBefore(autumn) ? -300 : -240;
    expect(PhoneLink.clockChanges(DateTime.utc(2026, 12, 26, 10, 7), offsetAt: newYork), [
      {'at': spring.millisecondsSinceEpoch, 'utcOffsetMinutes': -240},
      {'at': autumn.millisecondsSinceEpoch, 'utcOffsetMinutes': -300},
    ]);
    expect(PhoneLink.clockChanges(DateTime.utc(2026, 12, 26), offsetAt: (_) => 330), isEmpty);
  });

  test('HUB-03 an unclear project name offers every match, and an exact name opens', () {
    ws.create('Rome', 'a', 0);
    ws.create('Rome roads', 'b', 0);
    expect(ws.openProjectMatches('open rom'), hasLength(2));
    expect(ws.matchOpenProject('open rom'), isNull);
    expect(ws.matchOpenProject('open Rome')!['name'], 'Rome');
    expect(ws.openProjectMatches('Tell me about Rome'), isEmpty);
  });

  test('RES-01 one viewer asking twice is not demand, two viewers are', () {
    expect(Operations.importComments(ws, '@amy: Please make a Roman roads tutorial\n@amy: I want that Roman roads tutorial\n@amy: Please make a Roman roads tutorial'), 2);
    expect(ws.clusterAudienceSignals(), isNull);
    Operations.importComments(ws, '@ben: Please make a Roman roads tutorial');
    final found = ws.clusterAudienceSignals()!;
    expect(found['viewers'], 2);
    expect(found['observation'], startsWith('3 comments: 2 named viewers, logged '));
    expect(ws.clusterAudienceSignals()!['id'], found['id']);
    expect(ws.experiments, hasLength(1));
  });

  test('REL-01 changing a draft ends the approval of its old text only', () {
    final post = ws.draftFounderPair(story: 'I cut setup to three steps. It took a day.');
    Data ask(String channel) => ws.createApproval(
        action: 'publish', destination: channel, contentVersion: 'v1', preview: (post[channel] as List).last.toString());
    final x = ask('X')..['status'] = 'approved';
    final linkedIn = ask('LinkedIn')..['status'] = 'approved';
    ws.reviseDraftChannel(post, 'X', 'Setup is three steps now.');
    expect(x['status'], 'superseded');
    expect(linkedIn['status'], 'approved');
  });
}
