import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'support/memory_workspace.dart';

/// Lookup quality on the seeded six-month workspace. Answer wording is tested
/// separately in memory_answer_test.dart.
void main() {
  late Workspace ws;
  late Seeded seed;
  setUp(() {
    ws = Workspace(sqlite3.openInMemory());
    seed = seedMemory(ws);
    // The lookup runs on what was saved and loaded, not on objects in memory.
    ws.save();
    ws = Workspace(ws.db);
  });
  tearDown(() => ws.dispose());

  String keyOf(Case c) => c.where == 'home' ? 'home' : seed.thread(c.where);

  test('the seeded workspace covers six months, ten projects and every record kind', () {
    expect(ws.projects.length, greaterThanOrEqualTo(10));
    final dates = [for (final m in ws.memoryItems) DateTime.parse(m['createdAt'])]..sort();
    expect(dates.last.difference(dates.first).inDays, greaterThanOrEqualTo(150));
    final kinds = {for (final m in ws.memoryItems) ws.kindOf(m)};
    expect(
      kinds,
      containsAll([
        'profile_fact', 'platform_voice', 'preference', 'temporary', 'project_decision', 'production_version',
        'approved_fact', 'audience_request', 'measurement', 'hypothesis', 'rejected_idea',
      ]),
    );
    expect(retrievalCases.length, greaterThanOrEqualTo(40));
    expect(retrievalCases.where((c) => c.answerable).length, greaterThanOrEqualTo(40));
  });

  test('lookup gate: evidence in the first five, nothing private, expired or out of scope', () {
    final failures = <String>[];
    final hard = <String>[];
    final micros = <int>[];
    final sizes = <int>[];
    var answerable = 0, found = 0, first = 0, wrongScope = 0, returned = 0;
    for (final c in retrievalCases) {
      final key = keyOf(c);
      final watch = Stopwatch()..start();
      final r = ws.retrieveMemory(key, c.ask, now: seedNow, followUps: false);
      watch.stop();
      micros.add(watch.elapsedMicroseconds);
      sizes.add(r.chars);
      expect(r.chars, lessThanOrEqualTo(MemoryRecords.defaultBudget), reason: c.name);
      expect(r.hits.length, lessThanOrEqualTo(6), reason: c.name);
      final ids = r.ids;
      for (final h in r.hits) {
        returned++;
        final project = h.row['projectId'];
        if (key != 'home' && project != null && project != key.split('/').first) {
          wrongScope++;
          hard.add('${c.name}: returned a record of another project');
        }
        if (h.row['private'] == true || h.row['excluded'] == true || h.row['status'] == 'forgotten') {
          hard.add('${c.name}: returned a private, excluded or forgotten record');
        }
        if ((h.standing == 'current' || h.standing == 'temporary') && ws.standingAt(h.row, seedNow) != 'current') {
          hard.add('${c.name}: an ended rule was labelled current');
        }
      }
      for (final k in c.never) {
        if (ids.contains(seed.ids[k])) hard.add('${c.name}: returned $k');
      }
      if (!c.answerable) continue;
      answerable++;
      final top = ids.take(5).toList();
      final hit = c.want.where((k) => top.contains(seed.ids[k])).firstOrNull;
      if (hit == null) {
        failures.add('${c.name} [${c.tests}]: wanted ${c.want}, got ${[for (final h in r.hits) h.row["text"]]}');
        continue;
      }
      found++;
      if (c.want.any((k) => seed.ids[k] == ids.first)) first++;
      if (c.label != null) {
        final h = r.hits.firstWhere((h) => h.id == seed.ids[hit]);
        if (h.standing != c.label) hard.add('${c.name}: $hit labelled ${h.standing}, expected ${c.label}');
      }
    }
    micros.sort();
    sizes.sort();
    final report = [
      'Memory lookup on the seeded workspace (${ws.memoryItems.length} saved records, ${ws.projects.length} projects, ${retrievalCases.length} cases)',
      'Answerable cases with the right evidence in the first five: $found of $answerable (${(100 * found / answerable).toStringAsFixed(1)}%)',
      'Right evidence ranked first: $first of $answerable',
      'Hard failures (private, forgotten, expired as current, wrong project, forbidden record): ${hard.length}',
      'Wrong-project records returned: $wrongScope of $returned',
      'Context sent per lookup: median ${sizes[sizes.length ~/ 2]} characters, largest ${sizes.last}, budget ${MemoryRecords.defaultBudget}',
      'Lookup time: median ${(micros[micros.length ~/ 2] / 1000).toStringAsFixed(2)} ms, p95 ${(micros[(micros.length * 0.95).floor()] / 1000).toStringAsFixed(2)} ms',
      for (final f in failures) 'MISS $f',
      for (final h in hard) 'HARD $h',
    ].join('\n');
    // ignore: avoid_print
    print(report);
    final out = Platform.environment['MEMORY_REPORT'];
    if (out != null) File(out).writeAsStringSync('$report\n');
    expect(hard, isEmpty);
    expect(found / answerable, greaterThanOrEqualTo(0.9), reason: failures.join('\n'));
  });

  test('positive control: the gate can fail', () {
    // The same lookup with the correction removed returns the old rule, so the
    // "never time_old" check above is able to catch a regression.
    final current = ws.memoryById(seed.ids['time']!)!;
    final old = ws.memoryById(seed.ids['time_old']!)!;
    expect(ws.retrieveMemory('home', 'What time should I post?', now: seedNow).ids, isNot(contains(old['id'])));
    ws.memoryItems.remove(current);
    old['status'] = 'active';
    old.remove('replacedAt');
    expect(ws.retrieveMemory('home', 'What time should I post?', now: seedNow).ids, contains(old['id']));
    // A private record becomes findable only when the owner shares it.
    final employer = seed.ids['employer']!;
    expect(ws.retrieveMemory('home', 'Who is my day job employer?', now: seedNow).ids, isEmpty);
    ws.setMemoryPrivate(employer, private: false);
    expect(ws.retrieveMemory('home', 'Who is my day job employer?', now: seedNow).ids, contains(employer));
  });

  test('a small budget sends less, never more', () {
    final wide = ws.retrieveMemory('home', 'Draft an X post about the new episode', now: seedNow);
    final tight = ws.retrieveMemory('home', 'Draft an X post about the new episode', now: seedNow, budget: 400);
    expect(wide.hits.length, greaterThan(tight.hits.length));
    expect(tight.chars, lessThanOrEqualTo(400));
    expect(tight.hits, isNotEmpty);
  });

  test('the same question a week after a temporary rule ends no longer returns it', () {
    final later = DateTime(2026, 7, 6, 10);
    final now = ws.retrieveMemory('home', 'Write a caption for the Night Sky short', now: seedNow);
    final after = ws.retrieveMemory('home', 'Write a caption for the Night Sky short', now: later);
    expect(now.ids, contains(seed.ids['short_captions']));
    expect(after.ids, isNot(contains(seed.ids['short_captions'])));
  });

  test('a question in the words of a replaced decision gets the current one, not the old one', () {
    final key = seed.thread('Solo Travel');
    final found = ws.retrieveMemory(key, 'Is Lisbon still the plan?', now: seedNow, followUps: false);
    expect(found.ids, contains(seed.ids['st_dest']));
    expect(found.ids, isNot(contains(seed.ids['st_dest_old'])));
    expect(ws.memoryLine(found.hits.firstWhere((h) => h.id == seed.ids['st_dest'])), contains('Lisbon'), reason: 'it says what it replaced');
    // From outside the project, without naming it, nothing is returned.
    expect(ws.retrieveMemory('home', 'Is Lisbon still the plan?', now: seedNow, followUps: false).ids, isNot(contains(seed.ids['st_dest'])));
    // A replaced record marked private is not used to find anything.
    ws.setMemoryPrivate(seed.ids['st_dest_old']!);
    expect(ws.retrieveMemory(key, 'Is Lisbon still the plan?', now: seedNow, followUps: false).ids, isEmpty);
  });
}
