import 'dart:convert';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/claim_check.dart';
import 'package:creator_agent/engine/claim_figures.dart';
import 'package:creator_agent/engine/evidence_rows.dart';
import 'package:creator_agent/engine/metrics_read.dart';
import 'package:creator_agent/engine/read_intent.dart';
import 'package:creator_agent/engine/turn_policy.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/p1_bench.dart';

DateTime same(DateTime t) => t;

void main() {
  Data video(String id, String title, {String? ago = '2 hours ago', int? views = 900, int? seconds = 700}) => {
    'id': id,
    'title': title,
    'url': 'https://www.youtube.com/watch?v=$id',
    'postedAt': ?ago,
    'views': ?views,
    'durationSeconds': ?seconds,
    'channel': {'id': 'c1', 'name': 'Clay Lab'},
  };

  group('missing details', () {
    // The leader has no date or length until its own page is read.
    Future<Bench> ask(Data? details) async {
      final b = await bench(monid: true);
      b.monidRows = (endpoint, _) => endpoint.endsWith('/video')
          ? {'video': ?details}
          : [video('aaaaaaaaaaa', 'Pottery glazing'), video('bbbbbbbbbbb', 'Pottery kiln tour', ago: null, seconds: null, views: 80000)];
      b.reply = (_) => 'Pottery kiln tour is the most viewed with 80,000 views.\n\nPottery glazing has 900 views.';
      await b.say('Which long YouTube videos about pottery are working this week?');
      expect(b.calls, contains('monid:/free/youtube/video'), reason: '${b.calls}');
      return b;
    }

    test('are looked up once, and a confirmed leader is ranked', () async {
      final b = await ask(video('bbbbbbbbbbb', 'Pottery kiln tour', views: 80000));
      expect(b.last['body'], contains('80,000'));
      expect(b.last['body'], isNot(contains('left out')));
    });
    test('that show an old video keep it out', () async {
      final b = await ask(video('bbbbbbbbbbb', 'Pottery kiln tour', ago: '3 years ago', views: 80000));
      expect(b.last['body'], isNot(contains('80,000')));
      expect(b.last['body'], contains('900 views'));
    });
    test('that never arrive keep it out and say so', () async {
      final b = await ask(null);
      expect(b.last['body'], isNot(contains('80,000')));
      expect(b.last['body'], contains('could not be confirmed'));
    });
  });

  test('a general page returned by a platform search is not that platform', () async {
    final b = await bench();
    b.kit.answers['youtube_search'] = (_) => {'ok': true, 'incomplete': true, 'source': 'wikipedia_fallback', 'videos': [], 'results': [{'title': 'Pottery', 'url': 'https://en.wikipedia.org/wiki/Pottery', 'snippet': 'pottery'}]};
    b.reply = (_) => 'Pottery Wheel Secrets won with 2 million views.';
    await b.say('Which pottery videos are the most watched on YouTube this week?');
    expect(b.last['body'], isNot(contains('2 million')));
    expect(b.last['body'], startsWith('I could not check'));
  });

  test('typed rows with a metrics list are read like any other', () {
    final row = {'platform': 'instagram', 'canonicalId': 'DA1', 'url': 'https://www.instagram.com/reel/DA1/', 'metrics': [{'name': 'views', 'value': null}, {'name': 'likes', 'value': 0}]};
    expect(rowMetric(row), (kind: 'likes', value: 0));
    expect(networkOfUrl(rowUrl(row)), 'instagram');
    expect(networkOfUrl('https://notyoutube.com/watch'), '');
  });

  group('results in either shape', () {
    final now = DateTime.utc(2026, 3, 10, 9);
    Data row(Object? metric, {String units = 'views', String at = '2026-03-09T08:00:00Z'}) => {'item': 'item-1', 'metric': metric, 'units': units, 'observedAt': at, 'missingData': metric == null};

    test('zero is a result; absent, broken and old values are not', () {
      final read = MetricsRead.parse({'ok': true, 'review': [row(0), row(null), row('12'), row(5, at: '2026-01-01T00:00:00Z'), 'junk']}, now: now);
      expect(read.figures, [0]);
      expect(read.gaps.join('; '), allOf(contains('missing and not zero'), contains('older figure'), contains('could not be read')));
    });
    test('channel totals are found where the app puts them', () async {
      final b = await bench();
      for (var i = 1; i <= 7; i++) {
        b.ws.recordMetric(channel: 'YouTube', on: DateTime.now().subtract(Duration(days: i)), count: 57, source: 'manual');
      }
      final result = {'ok': true, 'review': b.ws.channelReview()};
      expect(MetricsRead.parse(result, now: DateTime.now()).figures, contains(399));
      expect(offlineAnswer('ca_get_metrics', result), allOf(contains('YouTube: 399 views'), contains('LinkedIn: no saved numbers')));
      expect(offlineAnswer('ca_get_metrics', {'ok': true, 'review': [row(150)]}), isNot(contains('150')), reason: 'too old by today’s clock');
    });
  });

  group('grounded answers are left as written', () {
    final rules = ClaimRules(
      checked: true, platforms: const ['youtube'], confirmed: const {'youtube'},
      facts: const [
        ClaimFact(names: ['Pottery wheel basics', 'Clay Lab'], url: 'https://youtu.be/a', group: 'youtube', measures: {'views': [90231]}),
        ClaimFact(names: ['Glaze mistakes', 'Kiln House'], url: 'https://youtu.be/b', group: 'youtube', measures: {'views': [12400]}),
      ],
      names: const ['Pottery wheel basics Clay Lab', 'Glaze mistakes Kiln House'],
    );
    for (final text in [
      'Two videos stand out this week:\n\n- **[Pottery wheel basics](https://youtu.be/a)** by Clay Lab, about 90K views\n- **[Glaze mistakes](https://youtu.be/b)** by Kiln House, 12.4K views\n\nBoth open with the finished piece.',
      '| Video | Views |\n| --- | --- |\n| Pottery wheel basics | 90,231 |\n| Glaze mistakes | 12,400 |',
      'The most viewed is Pottery wheel basics.\n\nI would try a 30-second opening and post 3 times a week in 2026.',
      'Should I look at Shorts next?',
    ]) {
      test(clip(text, 40), () => expect(checkClaims(text, rules).body, text));
    }
    test('and an invented row leaves the table, not the rest', () {
      final out = checkClaims('| Video | Views |\n| --- | --- |\n| Pottery wheel basics | 90,231 |\n| Clay Wars | 7,000,000 |', rules);
      expect(out.body, contains('90,231'));
      expect(out.body, isNot(contains('Clay Wars')));
      expect(out.withheld, hasLength(1));
    });
  });

  test('ordinary talk with numbers and names is not touched', () {
    const rules = ClaimRules(checked: false, known: 'We passed 1,200 subscribers');
    for (final text in [
      'You passed 1,200 subscribers, so a thank-you video would fit.',
      'The Pont du Gard is 49 metres high and was built around 50 AD.',
      'Try a hook of 8 words. If a video gets 1,000 views, look at the first 3 seconds.',
      'Ali Abdaal and Marques Brownlee both open with a question.',
    ]) {
      expect(checkClaims(text, rules).body, text);
    }
    expect(checkClaims('Good idea. Reels about clay got 40 million views this week.', rules).body, 'Good idea.');
  });

  test('questions about current public results, and the ones that are not', () {
    for (final q in [
      "Rank this week's biggest pottery channels", 'who is crushing it on tiktok with pottery right now', 'YouTube vs TikTok for pottery this month: which gets more views?',
      'Can you show me the most liked LinkedIn posts about hiring?', 'I am curious which Reels formats are popular at the moment',
    ]) {
      expect(asksPublicResults(q), isTrue, reason: q);
    }
    for (final q in [
      'How do I make a viral video?', 'Which of my two drafts is best?', 'What makes a Short popular?', 'Write a caption for today\'s video', 'Is YouTube or TikTok better for a beginner?',
      'Give me ideas for popular Reels', 'Would a Reel about kilns be popular?', 'What should I post today?', 'Our best video got 900 views this week', 'Now tell me which hook is best',
    ]) {
      expect(asksPublicResults(q), isFalse, reason: q);
    }
  });

  group('periods', () {
    final now = DateTime(2026, 3, 11, 9);
    InPeriod at(String words, Object date) => AskedPeriod.read(words)!.holds(rowSpan({'date': date}, now, same), now);
    test('calendar and rolling weeks differ', () {
      expect(at('this week', '2026-03-08'), InPeriod.no);
      expect(at('last week', '2026-03-08'), InPeriod.yes);
      expect(at('the last seven days', '2026-03-08'), InPeriod.yes);
      expect(at('this week compared to last week', '2026-03-03'), InPeriod.yes);
      expect(at('this month', '2026-02-28'), InPeriod.no);
      expect(at('last month', '2026-02-28'), InPeriod.yes);
    });
    test('a vague date is not taken for an exact one', () {
      expect(at('last month', '1 month ago'), InPeriod.unknown);
      expect(at('the last seven days', '1 week ago'), InPeriod.no);
      expect(at('this week', 'sometime'), InPeriod.unknown);
      expect(at('this week', '2 days ago'), InPeriod.yes);
    });
  });

  group('morning turns', () {
    Data project(Bench b, String topic, String platforms) {
      final p = b.ws.create(topic, 'Platform: $platforms\nFormat: Long video\nNiche: $topic', kinds.indexOf('Long video'));
      p['backlog'] = false;
      return p;
    }

    Future<void> morning(Bench b) async {
      await b.say('hey');
      for (var i = 0; i < 400 && (b.ws.data['briefDelivery'] as Map?)?['state'] == 'preparing'; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      b.now = b.now.add(const Duration(days: 1));
    }

    test('evidence saved by 0.17.0 is kept and counts as a turn', () async {
      final b = await bench(brief: true);
      final old = project(b, 'pottery', 'YouTube'), fresh = project(b, 'chess', 'YouTube'), third = project(b, 'kites', 'YouTube');
      b.ws.data['briefEvidence'] = jsonDecode(jsonEncode({
        old['id']: {'at': DateTime(2026, 3, 9, 8).toUtc().toIso8601String(), 'key': contentHash('pottery|youtube'), 'rows': [{'title': 'Pottery', 'url': 'https://youtu.be/a'}]},
        'gone': {'at': 'x', 'rows': []},
      }));
      await morning(b);
      final asked = jsonEncode([for (final c in b.log) c.$2]);
      expect(asked, allOf(contains('chess'), contains('kites'), isNot(contains('pottery'))));
      expect(b.last['body'] == null, isFalse);
      expect((b.ws.data['briefEvidence'] as Map).keys, unorderedEquals([old['id'], fresh['id'], third['id']]));
      final body = '${b.ws.messages('home').firstWhere((m) => m['source'] == 'Morning brief')['body']}';
      expect(body, contains('pottery on YouTube (last checked 2026-03-09)'));
    });
  });
}
