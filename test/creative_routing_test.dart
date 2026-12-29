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
    expect(b.lastIn(thread)['via'], 'call');
  } else {
    await b.say(request, thread: thread);
  }
}

void main() {
  for (final inProject in [true, false]) {
    for (final voice in [false, true]) {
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
