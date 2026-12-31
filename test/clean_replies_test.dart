import 'dart:async';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/project_brief.dart';
import 'package:creator_agent/engine/turn_evidence.dart';
import 'package:creator_agent/ui/chat_presentation.dart';
import 'package:creator_agent/ui/agent_timeline.dart';
import 'package:creator_agent/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'support/p1_bench.dart';

const question =
    'What are the best thing like what are the best content we can produce today?';

void main() {
  test(
    'no inherited YouTube lock or thing produce fallback in Main Chat',
    () async {
      final b = await bench();
      b.ws.add(
        'home',
        'I want to make YouTube Shorts about pottery.',
        me: true,
      );
      b.ws.add('home', 'We can work on that.');
      expect(contentRecommendation(question), isTrue);
      expect(publicTopic(question, question: true), isEmpty);
      b.asks = (_) => [
        ('ca_social_search', {'network': 'reddit', 'query': 'pottery'}),
      ];
      b.reply = (_) => 'Try filming the first turn of the wheel.';
      await b.say(question);
      expect(
        b.results.toString(),
        isNot(contains('creator asked about YouTube')),
      );
      expect(b.log.toString(), isNot(contains('thing produce')));
      expect(b.log.any((v) => v.$1 == 'web_search'), isTrue);
      expect(b.last['body'], contains('wheel'));
      expect(b.last['body'], isNot(contains('YouTube:')));
      expect(b.last['body'], isNot(contains('I could not check this')));
    },
  );

  test(
    'first explicit brief waits for research and sends only one report',
    () async {
      final b = await bench(brief: true);
      b.ws.create('Pottery', 'Platform: YouTube\nNiche: pottery', 0);
      final gate = Completer<void>();
      b.kit.gate = gate;
      await b.say('Show my daily brief.');
      expect(
        b.ws
            .messages('home')
            .where(visibleChatMessage)
            .where((m) => m['me'] != true),
        isEmpty,
      );
      gate.complete();
      for (
        var i = 0;
        i < 300 && b.ws.data['briefDelivery']['state'] == 'preparing';
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(
        b.ws
            .messages('home')
            .where(visibleChatMessage)
            .where((m) => m['me'] != true),
        hasLength(1),
      );
      expect(b.last['body'], contains('Pottery'));
    },
  );

  test('dated examples reach the model as untrusted leads and malformed prose gets one rewrite', () async {
    final b = await bench();
    b.kit.answers['web_search'] = (_) => {
      'ok': true,
      'results': [
        {
          'title': 'Creative storytelling in a minute',
          'url': 'https://example.org/news',
          'date': b.now.subtract(const Duration(days: 1)).toIso8601String(),
        },
      ],
    };
    b.reply = (turn) => turn == 0
        ? '### 3.\n- **Building vs.\nThis video got 99999999 views today.\n'
        : 'Film a minute on how you cut the wait.';
    await b.say(question);
    expect(b.log.first.$2['query'], contains('when:7d'));
    expect(
      b.sends.first.toString(),
      contains('Creative storytelling in a minute'),
    );
    expect(b.sends.length, 2);
    expect(b.last['body'], contains('Film a minute'));
    expect(b.last['body'], isNot(contains('99999999')));
  });

  test('genuine rankings still require evidence', () {
    expect(
      contentRecommendation(
        'What videos have the most views on YouTube today?',
      ),
      isFalse,
    );
    expect(contentRecommendation('What content can I post today?'), isTrue);
  });

  test(
    'broken historical replies offer recovery without changing the saved text',
    () {
      final m = <String, dynamic>{
        'state': 'complete',
        'researchRequest': 'a',
        'withheld': 20,
        'body': '### 2. Next\n- **Building vs.\n\n### 3.',
      };
      expect(needsFreshAnswer(m), isTrue);
      expect(chatAnswer(m), isNot(contains('Building vs.')));
      expect(m['body'], contains('Building vs.'));
      expect(
        visibleChatMessage({'state': 'streaming', 'body': 'draft'}),
        isFalse,
      );
      expect(
        visibleChatMessage({'state': 'sending', 'approvalId': '1'}),
        isTrue,
      );
      expect(
        visibleChatMessage({
          'state': 'streaming',
          'signIns': [{}],
        }),
        isTrue,
      );
      expect(
        chatAnswer({'me': true, 'body': '[link](https://example.com)'}),
        contains('https'),
      );
      expect(
        chatAnswer({
          'researchRequest': 'a',
          'body': 'Try this.\n### Sources\nhttps://example.com',
        }),
        'Try this.',
      );
    },
  );

  test('brief remains invisible until checks settle and sees late production changes', () async {
    final b = await bench(brief: true);
    final p = b.ws.create(
      'A YouTube sorts production.',
      'Produce YouTube Shorts',
      0,
    );
    expect(ProjectBrief.of(p).topicForSearch, isNot(contains('sorts')));
    final gate = Completer<void>();
    b.kit.gate = gate;
    await b.say('hey');
    Data brief() => b.ws
        .messages('home')
        .singleWhere((m) => m['source'] == 'Morning brief');
    expect(visibleChatMessage(brief()), isFalse);
    expect(b.ws.data['dailyReport'], isNull);
    b.ws.tasks.add({'id': 'pending', 'text': 'Record intro', 'done': false});
    gate.complete();
    for (var i = 0; i < 300 && !visibleChatMessage(brief()); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(visibleChatMessage(brief()), isTrue);
    expect(
      brief()['body'],
      allOf(
        contains('Production'),
        contains('Record intro'),
        contains('Planning'),
      ),
    );
    expect(b.ws.messages('home').last, brief());
  });

  testWidgets(
    'completed chat shows answer without tool details, pulse or source cards',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 850);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final ws = Workspace(sqlite3.openInMemory());
      ws.add('home', question, me: true);
      ws.add(
        'home',
        'Try a close-up.',
        source: 'Creator manager',
        state: 'complete',
        actionSummary: 'Searched the web',
        steps: [
          {'tool': 'web_search', 'status': 'error'},
        ],
        sourceCards: [
          {'title': 'secret source title', 'url': 'https://example.com'},
        ],
      );
      ws.add(
        'home',
        'Still checking',
        source: 'Morning brief',
      )['briefPending'] = true;
      await tester.pumpWidget(CreatorApp(ws));
      await tester.pumpAndSettle();
      expect(find.byType(AgentStepTimeline), findsNothing);
      expect(find.byType(WorkingPulseRow), findsNothing);
      for (final t in [
        'Still checking',
        'Searched the web',
        'secret source title',
      ]) {
        expect(find.textContaining(t, findRichText: true), findsNothing);
      }
      expect(
        find.textContaining('Try a close-up.', findRichText: true),
        findsWidgets,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      ws.dispose();
    },
  );
}
