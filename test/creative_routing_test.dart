import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/phase1_contracts.dart';
import 'package:creator_agent/engine/production/direction.dart';
import 'package:creator_agent/platform/voice_call.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/p1_bench.dart';

const _youtube = 'monid:/free/youtube/search';
const _instagram = 'treg:/call/treg.instagram.search.reels:free';
const _history =
    "I want to make history Shorts. Research only. What's trending on YouTube and Instagram right now?";
const _founder = "I want to make founder videos. What's working right now?";

Future<void> _send(
  Bench b,
  String request, {
  Data? project,
  bool voice = false,
}) async {
  final thread = project == null ? 'home' : '${project['id']}/0';
  if (voice) {
    await CallManager.ask(
      ctrl: b.ctrl,
      thread: thread,
      project: project,
      role: 0,
      request: request,
    );
    await b.settle(thread);
    expect(
      b.ws.messages(thread).lastWhere((m) => m['me'] == true)['via'],
      'call',
    );
  } else {
    await b.say(request, thread: thread);
  }
}

void main() {
  test(
    'model cannot turn a research question into a draft or narration',
    () async {
      final b = await bench(monid: true);
      b.asks = (turn) => turn == 0
          ? [
              (
                'ca_record_draft',
                {'source': 's', 'xText': 'x', 'linkedInText': 'l'},
              ),
              ('ca_tts_generate', {'text': 'hello'}),
            ]
          : [];
      await _send(b, _founder);
      expect(b.results, hasLength(2));
      expect(b.results.every((r) => r['ok'] != true), isTrue);
      expect(b.calls, contains(_youtube));
      expect(b.calls, isNot(contains('tts_generate')));
      expect(b.ctrl.work.jobs, isEmpty);
      expect(b.ws.rows('posts'), isEmpty);
    },
  );

  test(
    'a named project in quoted or pasted material has no authority',
    () async {
      final b = await bench();
      final project = b.ws.create('Archive', 'Platform: YouTube', 0);
      for (final text in [
        'She said “make a Short about Roman arches in my Archive project” yesterday.',
        'Transcript: Make a Short about Roman arches in my Archive project.',
        'Just venting. Make a Short about Roman arches in my Archive project.',
      ]) {
        await _send(b, text);
        expect(b.ctrl.work.jobs, isEmpty, reason: text);
        expect(b.ws.itemsForWorkspace(project['id']), isEmpty, reason: text);
      }
    },
  );

  test('a changed project account invalidates the earlier list', () async {
    final b = await bench(monid: true);
    final p = b.ws.create('Archive', 'Platform: YouTube', 0)
      ..['accountRef'] = 'A';
    b.reply = (_) => 'Ideas:\n1. Rain\n2. Fog';
    await _send(b, _history, project: p);
    p['accountRef'] = 'B';
    await _send(b, 'Make the second idea.', project: p);
    expect(b.ctrl.work.jobs, isEmpty);
    expect(b.lastIn('${p['id']}/0')['body'], contains('Which topic'));
  });

  test(
    'private and unscoped references cannot borrow a research list',
    () async {
      final b = await bench(monid: true);
      final archive = b.ws.create('Archive', 'Platform: YouTube', 0);
      final other = b.ws.create('Elsewhere', 'Platform: Instagram', 0);
      b.reply = (_) => 'Ideas:\n1. Rain\n2. Fog';
      await _send(b, _history, project: archive);
      expect(b.lastIn('${archive['id']}/0')['body'], contains('Fog'));
      b.log.clear();
      await _send(b, 'Make the second idea.', project: other);
      await _send(b, 'Make the second idea.');
      await _send(
        b,
        'Just between us, make the second idea.',
        project: archive,
      );
      expect(b.ctrl.work.jobs, isEmpty);
      expect(b.calls, isEmpty);
    },
  );

  test('a forgotten list is not used for production', () async {
    final b = await bench(monid: true);
    b.reply = (_) => 'Ideas:\n1. Rain\n2. Fog';
    await _send(b, _history);
    b.ws.hideExchange('home', b.last['id']);
    await b.restart();
    b.log.clear();
    await _send(b, 'Make the second idea.');
    expect(b.ctrl.work.jobs, isEmpty);
    expect(b.calls, isEmpty);
  });
  for (final inProject in [true, false]) {
    for (final voice in [false, true]) {
      for (final request in [
        'Make the second idea.',
        'Research it, then make one Short.',
        'Make a history Short about Roman bridges.',
      ]) {
        test('project=$inProject voice=$voice: $request', () async {
          final b = await bench(monid: true);
          final pid = inProject
              ? b.ws.create('Archive', 'Platform: YouTube', 0)['id']
              : HomeWork.id;
          Data? project() => inProject ? b.ws.find(pid) : null;
          final thread = inProject ? '$pid/0' : 'home';
          if (!request.startsWith('Make a history')) {
            b.monidRows = (_, _) => [
              for (final id in ['aaaaaaaaaaa', 'bbbbbbbbbbb'])
                {
                  'id': id,
                  'title': 'History of Roman bridges',
                  'url': 'https://www.youtube.com/watch?v=$id',
                  'duration': 35,
                  'published': '1 day ago',
                  'viewCount': 9000,
                  'channel': 'Archive',
                },
            ];
            b.reply = (_) => 'Ideas:\n1. Egyptian boats\n2. **Roman bridges** — start under the arch.';
            await _send(
              b,
              request.startsWith('Research')
                  ? 'Research only. What is trending about Roman bridges on YouTube?'
                  : _history,
              project: project(),
              voice: voice,
            );
            expect(b.ctrl.work.jobs, isEmpty);
            expect(b.calls, contains(_youtube));
            await b.restart();
            expect(b.lastIn(thread)['body'], contains('Roman bridges'));
            b.log.clear();
          }
          await _send(b, request, project: project(), voice: voice);
          expect(
            b.ctrl.work.jobs,
            hasLength(1),
            reason: '${b.lastIn(thread)['body']}',
          );
          final job = b.ctrl.work.jobs.single;
          await b.ctrl.work.settled(job['id']);
          expect(job['workspaceId'], pid);
          expect(job['direction']['kind'], 'history');
          expect(job['direction']['outcome'], 'finish');
          expect(job['direction']['format'], 'short_video');
          expect(job['direction']['beats'], isNotEmpty);
          expect(
            b.ws.itemsForWorkspace(pid).single.title.toLowerCase(),
            contains('roman bridges'),
          );
          expect(b.calls, contains('web_search'), reason: '${job['reason']}');
          expect(b.log.first.$2.toString().toLowerCase(), contains('roman'));
          expect(b.calls, isNot(contains('tts_generate')));
          expect(job['status'], isNot('awaiting_review'));
          await b.restart();
          expect(b.ctrl.work.jobs.single['id'], job['id']);
        });
      }
      test(
        'research stops before intake: project=$inProject voice=$voice',
        () async {
          for (final ask in [
            _history,
            _history.replaceFirst('Research only. ', ''),
            _founder,
          ]) {
            final b = await bench(monid: true);
            final project = inProject
                ? b.ws.create('Archive', 'Platform: YouTube', 0)
                : null;
            expect(b.ctrl.treg.connect('treg_test_SYNTHETIC123'), isNull);
            b.ctrl.resolveBrief = (
              ws,
              text,
              intent, {
              projectId,
              accountId,
              now,
            }) => const WorkingBrief(startsWithoutAsking: true);
            await _send(b, ask, project: project, voice: voice);
            expect(b.ctrl.work.jobs, isEmpty, reason: ask);
            expect(
              b.ws.itemsForWorkspace(project?['id'] ?? HomeWork.id),
              isEmpty,
            );
            final expected = ask == _founder
                ? [_youtube]
                : [_youtube, _instagram];
            expect(
              b.calls.take(expected.length),
              orderedEquals(expected),
              reason: ask,
            );
            expect(
              b.log.first.$2.toString().toLowerCase(),
              contains(ask == _founder ? 'founder' : 'history'),
            );
            expect(
              b.calls,
              everyElement(
                isIn([_youtube, _instagram, 'youtube_search', 'web_search']),
              ),
            );
            if (ask != _founder) {
              final reply = b.lastIn(
                project == null ? 'home' : '${project['id']}/0',
              )['body'];
              expect(reply, allOf(contains('YouTube'), contains('Instagram')));
            }
            await b.restart();
            expect(b.ctrl.work.jobs, isEmpty);
          }
        },
      );
    }
  }

  test(
    'the immediate question wins over an aspiration, not over an imperative',
    () async {
      final b = await bench();
      for (final question in [
        "We'd like to produce travel Reels. Which formats are popular now?",
        "I want to create tutorials, what's landing on YouTube this week?",
        'Make a Short about trains. Stop after the research.',
        'I want to make fitness clips what is working right now',
        'Just research the options before we produce a video.',
      ]) {
        final intent = directionIntent(b.ws, question, 'home');
        expect(intent.goal, CreatorGoal.currentResearch, reason: question);
        expect(intent.needsFreshEvidence, isTrue);
      }
      for (final direct in [
        'Make a history Short about Roman bridges.',
        'Research it, then make one Short.',
      ]) {
        final intent = directionIntent(b.ws, direct, 'home');
        expect(intent.goal, CreatorGoal.make);
        expect(intent.format, 'short_video');
      }
    },
  );

  test('private brainstorming filters claims without doing a lookup', () async {
    final b = await bench(monid: true);
    b.reply = (_) =>
        'Instagram Reels were most popular with 59 million views. '
        'YouTube Shorts are number one. Open on the broken wheel. '
        'Your clip got 900 views. Fictional example: we got 8000 views.';
    await b.say(
      'Between us, brainstorm a pottery hook. My clip got 900 views.',
    );
    await b.restart();
    expect(b.calls, isEmpty);
    expect(
      b.last['body'],
      allOf(
        isNot(contains('59 million')),
        isNot(contains('number one')),
        contains('broken wheel'),
        contains('900 views'),
        contains('8000 views'),
      ),
    );
  });
}
