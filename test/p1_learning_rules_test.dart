import 'package:creator_agent/data/memory_brief.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/phase1_contracts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

/// How decisions weaken, replace and conflict with each other.
void main() {
  late Workspace ws;
  var at = DateTime(2026, 3, 2, 10);
  const stories = [
    'Our release broke and I lost two days to a build error.',
    'Payments stopped working and we lost Tuesday restoring invoices.',
    'A supplier contract fell through and I had to rebuild the pricing page alone.',
    'The signup emails failed all morning and customers complained loudly.',
    'Our demo crashed in front of the investors on Thursday afternoon.',
  ];
  const fresh = 'The server went down on launch day and I restored a backup by hand. Turn it into content.';
  Data say(String text) {
    at = at.add(const Duration(days: 1));
    ws.readClock = () => at;
    final m = ws.add('home', text, me: true, origin: 'openclaw', state: 'sent')..['at'] = at.toIso8601String();
    ws.learnFromTurn('home', m);
    return m;
  }

  WorkingBrief brief({String? project, String? account}) =>
      resolveBrief(ws, fresh, const CreatorIntent(goal: CreatorGoal.make), projectId: project, accountId: account, now: at);

  setUp(() => ws = Workspace(sqlite3.openInMemory()));
  tearDown(() => ws.dispose());

  test('two stories only suggest; three are reused', () {
    say('${stories[0]} Make a faceless video.');
    expect(brief().suggestions, isEmpty);
    say('${stories[1]} Make a faceless video.');
    expect(brief().valuesOf('presence'), isEmpty);
    expect(brief().suggestions.map((c) => c.value), contains('faceless'));
    say('${stories[2]} Make a faceless video.');
    expect(brief().valuesOf('presence'), ['faceless']);
  });

  test('a contradicting choice weakens the pattern', () {
    for (final s in stories.take(3)) {
      say('$s Make a carousel.');
    }
    expect(brief().valuesOf('format'), ['carousel']);
    say('${stories[3]} Make a thread.');
    expect(brief().valuesOf('format'), isEmpty);
    expect(ws.memoryItems.where((m) => m['inferred'] == true && ws.choicesOf(m).any((p) => p.value == 'carousel')).single['against'], 1);
  });

  test('a one-off request neither counts nor contradicts', () {
    for (final s in stories.take(3)) {
      say('$s Make a carousel.');
    }
    say('${stories[3]} Make a thread just this once.');
    expect(brief().valuesOf('format'), ['carousel']);
  });

  test('setting a draft aside with a reason is a decision', () {
    for (final s in stories.take(3)) {
      say(s);
      final p = ws.saveDrafts(source: s, drafts: {'X': 'A draft.'}, origin: 'creator-manager', key: 'home');
      ws.reviewDraft(p, 'X', keep: false, note: 'No hashtags.');
    }
    expect(brief().valuesOf('hashtags'), ['none']);
    expect(brief().valuesOf('destination'), isEmpty, reason: 'A rejected draft is not a chosen platform');
  });

  test('forgetting a message removes it from the evidence', () {
    final told = [for (final s in stories.take(3)) say('$s Make a carousel.')];
    ws.unlearnMessage('${told.last['id']}');
    expect(brief().valuesOf('format'), isEmpty);
  });

  test('the narrower rule wins, and a real conflict asks one question', () {
    say('Always use carousels for founder setbacks.');
    say('Always use short videos.');
    expect(brief().valuesOf('format'), ['carousel']);
    final p = ws.create('Alpha', 'g', 0)['id'] as String;
    ws.remember(kind: 'preference', text: 'Always use threads', projectId: p, confirmed: true);
    final b = brief(project: p);
    expect(b.question, contains('Which one should I follow'));
    expect(b.valuesOf('format'), isEmpty);
    expect(b.startsWithoutAsking, isFalse);
  });

  test('"from now on" replaces the earlier default and keeps its history', () {
    say('Always use carousels for founder setbacks.');
    say('From now on use threads for founder setbacks.');
    expect(brief().valuesOf('format'), ['thread']);
    expect(ws.memoryItems.where((m) => m['status'] == 'historical' && '${m['text']}'.contains('carousels')), isNotEmpty);
  });
}
