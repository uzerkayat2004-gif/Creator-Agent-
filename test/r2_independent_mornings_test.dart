import 'dart:async';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/p1_bench.dart';
import 'support/r2_independent.dart';

const topics = [
  'basketry',
  'surfing',
  'chess',
  'knitting',
  'beekeeping',
  'climbing',
  'pottery',
  'origami',
  'sailing',
];

String topicOf(Map args) {
  final query = '${args['query']}'.toLowerCase();
  return topics.firstWhere(query.contains, orElse: () => 'unknown');
}

List<Data> reports(Bench b) =>
    b.ws.messages('home').where((m) => m['source'] == 'Morning brief').toList();

Data add(Bench b, String topic, {bool multiple = false}) {
  final p = studio(
    b,
    topic,
    platforms: multiple ? 'YouTube and TikTok' : 'YouTube',
  );
  // Creation sends the fourth and subsequent projects to the backlog.
  // Model an existing workspace with all of these projects active.
  p['backlog'] = false;
  if (multiple) p['goal'] = '${p['goal']}'.replaceFirst('Long video', 'Posts');
  return p;
}

Future<Bench> studios(int count, {bool multiple = false}) async {
  final b = await bench(brief: true, monid: multiple);
  for (final topic in topics.take(count)) {
    add(b, topic, multiple: multiple);
  }
  if (multiple) b.ctrl.monid.setScheduledEnabled(true);
  b.ws.save();
  return b;
}

void sources(Bench b, Set<String> failing) {
  Data result(String topic) => movie(
    'loom${topics.indexOf(topic).toString().padLeft(7, '0')}',
    '$topic workshop',
    b.now.subtract(const Duration(hours: 1)).toUtc().toIso8601String(),
    481,
  );
  b.kit.answers['youtube_search'] = (args) {
    final topic = topicOf(args);
    if (failing.contains(topic)) return {'ok': false, 'error': 'offline'};
    return {
      'ok': true,
      'videos': [result(topic)],
    };
  };
  b.monidRows = (endpoint, args) {
    final topic = topicOf(args);
    if (failing.contains(topic)) return [];
    return [
      if (endpoint.contains('tiktok'))
        tikTok(
          '$topic demonstration',
          b.now.subtract(const Duration(hours: 2)),
          701,
        )
      else
        result(topic),
    ];
  };
}

Future<void> finished(Bench b) async {
  bool pending() =>
      (b.ws.data['briefDelivery'] as Map?)?['state'] == 'preparing';
  for (var i = 0; i < 600 && pending(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(pending(), isFalse, reason: 'Brief did not finish');
}

typedef Visit = (String, String);

Future<Set<Visit>> morning(
  Bench b,
  int day, {
  bool restart = false,
  bool multiple = false,
  Set<String> failing = const {},
  int hour = 10,
}) async {
  if (restart) await b.restart(monid: multiple);
  b.now = DateTime(2026, 3, 10 + day, hour);
  sources(b, failing);
  b.log.clear();
  final before = reports(b).length;
  await b.say('Good morning');
  await finished(b);
  expect(reports(b), hasLength(before + 1));
  final id = reports(b).last['id'];
  final calls = List.of(b.log);
  await b.say('Thanks for that');
  await finished(b);
  expect(reports(b), hasLength(before + 1));
  expect(reports(b).last['id'], id);
  expect(b.log, calls, reason: 'A second message must not repeat the research');
  // The existing brief checks two targets with up to two lookups each.
  expect(calls.length, lessThanOrEqualTo(4), reason: 'day $day: $calls');
  final visits = <Visit>{};
  for (final (tool, args) in calls) {
    final topic = topicOf(args);
    if (tool == 'youtube_search' || tool.contains('/youtube/')) {
      visits.add((topic, 'youtube'));
    }
    if (tool.contains('/tiktok/')) visits.add((topic, 'tiktok'));
  }
  expect(visits.length, lessThanOrEqualTo(2), reason: 'day $day: $calls');
  return visits;
}

void main() {
  for (final (id, count) in [(1, 3), (2, 5), (3, 7)]) {
    test(
      'M$id $count active projects survive restart between mornings',
      () async {
        final b = await studios(count);
        final history = <Set<Visit>>[];
        for (var day = 0; day < count; day++) {
          history.add(await morning(b, day, restart: day > 0));
        }
        expect(history.expand((s) => s).toSet(), {
          for (final topic in topics.take(count)) (topic, 'youtube'),
        }, reason: '$history');
        expect(reports(b), hasLength(count));
      },
    );
  }

  for (final (id, count) in [(4, 1), (5, 3), (6, 5), (7, 7)]) {
    test(
      'M$id rotate both platforms across restarts (projects: $count)',
      () async {
        final b = await studios(count, multiple: true);
        final seen = <Visit>{};
        for (var day = 0; day < 2 * count; day++) {
          seen.addAll(await morning(b, day, restart: day > 0, multiple: true));
        }
        expect(seen, {
          for (final topic in topics.take(count))
            for (final platform in ['youtube', 'tiktok']) (topic, platform),
        });
      },
    );
  }

  test('M8 never-checked projects precede repeat successes', () async {
    final b = await studios(7);
    final seen = <Visit>{};
    for (var day = 0; day < 7 && seen.length < 7; day++) {
      final today = await morning(b, day, restart: day > 0);
      if (7 - seen.length >= today.length) {
        expect(
          today.intersection(seen),
          isEmpty,
          reason: '$today before checking the rest of ${topics.take(7)}',
        );
      }
      seen.addAll(today);
    }
    expect(seen, hasLength(7));
  });

  test(
    'M9 a permanent outage does not starve the other six projects',
    () async {
      final b = await studios(7);
      const broken = 'pottery';
      final seen = <Visit>{};
      for (var day = 0; day < 9; day++) {
        seen.addAll(await morning(b, day, restart: day > 0, failing: {broken}));
      }
      expect(seen, contains((broken, 'youtube')));
      expect(
        seen,
        containsAll([for (final topic in topics.take(6)) (topic, 'youtube')]),
      );
      final delivered = reports(b).map((r) => r['body']).join();
      expect(delivered, isNot(contains('$broken workshop')));
      for (final topic in topics.take(6)) {
        expect(delivered, contains('$topic workshop'));
      }
    },
  );

  test('M10 disclose checks deferred for budget even when every source works', () async {
    final b = await studios(5);
    final today = await morning(b, 0);
    expect(today, isNotEmpty);
    final body = '${reports(b).single['body']}';
    expect(
      body,
      matches(
        RegExp(
          r'defer|pending|wait|queue|not (?:yet |all |re)?check|not (?:yet )?refresh|'
          r'later|next (?:time|brief|morning|day)|tomorrow|remain|budget|limit|'
          r'skipped|still to (?:check|review)|no recent|left (?:out|to check)|'
          r'not (?:yet )?due|stale|held over|unchecked|not updated|unrefreshed|'
          r'couldn.t (?:check|refresh)|could not (?:check|refresh)',
          caseSensitive: false,
        ),
      ),
      reason: 'Only $today checked',
    );
  });

  test('M11 a failed refresh cannot re-date yesterday’s evidence', () async {
    final b = await studios(1);
    await morning(b, 0);
    expect(reports(b).last['body'], contains('basketry workshop'));
    final visits = await morning(b, 1, restart: true, failing: {'basketry'});
    expect(visits, contains(('basketry', 'youtube')));
    final body = '${reports(b).last['body']}';
    expect(body, matches(gap));
    expect(
      body,
      matches(
        RegExp(
          r'2026-03-10|10 Mar|Mar(?:ch)? 10|yesterday|stale|last (?:check|success)|not refreshed',
          caseSensitive: false,
        ),
      ),
    );
    expect(
      body,
      isNot(matches(RegExp(r'checked 2026-03-11[^\n]+basketry workshop'))),
    );
    await morning(b, 2, restart: true);
    expect(reports(b).last['body'], contains('basketry workshop'));
  });

  test('M12 archive, add, rename and change niche between mornings', () async {
    final b = await studios(5);
    await morning(b, 0);
    Data project(String topic) =>
        b.ws.active.singleWhere((p) => p['name'] == '$topic studio');
    b.ws.archiveProject(project('beekeeping'), closed: true);
    add(b, 'sailing');
    project('surfing')['name'] = 'Ocean Club';
    final changed = project('knitting');
    changed['goal'] = '${changed['goal']}'.replaceAll('knitting', 'origami');
    b.ws.save();
    final seen = <String>{};
    for (var day = 1; day <= 6; day++) {
      final today = await morning(b, day, restart: true);
      seen.addAll(today.map((v) => v.$1));
      expect('${b.log}', isNot(matches(RegExp('beekeeping|knitting'))));
    }
    expect(seen, {'basketry', 'surfing', 'chess', 'origami', 'sailing'});
  });

  test(
    'M13 changed topic invalidates a recent success across midnight',
    () async {
      final b = await studios(1);
      await morning(b, 0, hour: 21);
      final p = b.ws.active.single;
      p['goal'] = '${p['goal']}'.replaceAll('basketry', 'origami');
      b.ws.save();
      final next = await morning(b, 1, hour: 8, restart: true);
      expect(next, contains(('origami', 'youtube')));
      expect(
        reports(b).last['body'],
        allOf(
          contains('origami workshop'),
          isNot(contains('basketry workshop')),
        ),
      );
    },
  );

  test(
    'M14 disabled, archived and backlog projects never consume a slot',
    () async {
      final b = await studios(4);
      b.ws.setResearcherEnabled(b.ws.active.first, false);
      b.ws.archiveProject(b.ws.active[1], closed: true);
      b.ws.active[1]['backlog'] = true;
      b.ws.save();
      for (var day = 0; day < 3; day++) {
        final visits = await morning(b, day, restart: true);
        expect(visits, {('basketry', 'youtube')});
        expect('${b.log}', isNot(matches(RegExp('knitting|chess|surfing'))));
      }
    },
  );

  test(
    'M15 quiet unattended checks, pause, resume and same-day restart',
    () async {
      final b = await studios(3);
      b.now = DateTime(2026, 3, 10, 23, 30);
      await b.ctrl.runChecks(b.now);
      expect(reports(b), isEmpty);
      expect(b.log, isEmpty);
      await b.ctrl.pauseAll();
      await b.say('Hi');
      expect(reports(b), isEmpty);
      expect(b.log, isEmpty);
      b.ctrl.resumeAll(b.now);
      b.now = DateTime(2026, 3, 11, 8, 30);
      await b.ctrl.runChecks(b.now);
      expect(reports(b), isEmpty);
      expect(b.log, isEmpty);
      expect(await morning(b, 1), isNotEmpty);
      final id = reports(b).single['id'];
      await b.restart();
      b.log.clear();
      await b.say('Hello again');
      await finished(b);
      expect(reports(b).single['id'], id);
      expect(b.log, isEmpty);
    },
  );

  test(
    'M16 all research disabled across restarts still allows local briefs',
    () async {
      final b = await studios(3);
      for (final project in b.ws.active) {
        b.ws.setResearcherEnabled(project, false);
      }
      for (var day = 0; day < 3; day++) {
        await morning(b, day, restart: true);
        expect(b.log, isEmpty);
      }
      expect(reports(b), hasLength(3));
    },
  );

  test(
    'M17 disabling research while another check waits prevents new requests',
    () async {
      final b = await studios(3);
      sources(b, {});
      final gate = Completer<void>();
      b.kit.gate = gate;
      await b.say('Hello');
      final started = List.of(b.log);
      for (final p in b.ws.active) {
        b.ws.setResearcherEnabled(p, false);
      }
      gate.complete();
      await finished(b);
      expect(started, isNotEmpty);
      expect(
        b.log,
        started,
        reason: 'No additional project may be queried after opt-out',
      );
      expect(reports(b), hasLength(1));
    },
  );

  test('M18 older successes take priority even after all projects have been visited', () async {
    final b = await studios(5);
    final last = <Visit, int>{};
    for (var day = 0; day < 10; day++) {
      final visits = await morning(b, day, restart: day > 0);
      expect(visits, isNotEmpty);
      if (last.length == 5) {
        final deferred = last.keys.toSet().difference(visits);
        for (final checked in visits) {
          for (final other in deferred) {
            expect(
              last[checked],
              lessThanOrEqualTo(last[other]!),
              reason: 'day $day: $checked before $other, last successes $last',
            );
          }
        }
      }
      for (final visit in visits) {
        expect(reports(b).last['body'], contains('${visit.$1} workshop'));
        last[visit] = day;
      }
    }
    expect(last, hasLength(5));
  });

  test('M19 a first message in quiet hours can request a brief but prohibit lookups', () async {
    final b = await studios(3);
    b.now = DateTime(2026, 3, 12, 0, 30);
    await b.ctrl.runChecks(b.now);
    expect(reports(b), isEmpty);
    await b.say('Hi, do not search the web today.');
    await finished(b);
    await b.say('Good morning again');
    expect(reports(b), hasLength(1));
    expect(b.log, isEmpty);
  });
}
