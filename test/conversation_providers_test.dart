import 'dart:async';
import 'dart:convert';

import 'package:creator_agent/engine/research/treg_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/p1_bench.dart';

const _ask = 'Which Instagram Reels about pottery are trending this week?';
const _reels = 'treg:/call/treg.instagram.search.reels:free';
const _x = 'treg:/call/treg.x.search.posts:free';

String _project(Bench b) =>
    b.ws.create('Pottery', 'Platform: Instagram\nFormat: Posts\nNiche: pottery', 0)['id'] as String;

TregReply _posts(String id) => TregReply(
  200,
  jsonEncode({
    'output': {
      'reels': [
        {
          'id': id,
          'url': 'https://www.instagram.com/reel/$id/',
          'text': 'Pottery wheel $id',
          'author': 'Clay',
          'published_at': '2026-03-09T11:00:00Z',
          'views': 4000,
        },
      ],
    },
  }),
  const {'x-treg-cost-micro': '0'},
);

Future<Bench> _connected({bool monid = false, bool brief = false}) async {
  final b = await bench(monid: monid, brief: brief);
  expect(b.ctrl.treg.connect('treg_test_SYNTHETIC123'), isNull);
  b.reply = (_) => 'These clips are popular.';
  return b;
}

Future<String> _morning(Bench b) async {
  await b.say('hey');
  for (var i = 0; i < 300 && b.ws.data['briefDelivery']['state'] == 'preparing'; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  return b.ws.messages('home').lastWhere((m) => m['source'] == 'Morning brief')['body'] as String;
}

void _delegate(Bench b, String pid) {
  b.asks = (turn) => turn == 0
      ? [
          (
            'ca_delegate_to_role',
            {
              'projectId': pid,
              'role': 'Researcher',
              'instruction': _ask,
              'purpose': _ask,
              'requestId': 'pottery-research',
              'waitForReply': true,
            },
          ),
        ]
      : [];
}

void main() {
  for (final monid in [false, true]) {
    test('unpriced HTTP 200 still dispatches Reels but cannot confirm free (Monid $monid)', () async {
      final b = await _connected(monid: monid);
      b.tregReply = (_) => const TregReply(200, '{}');
      await b.say(_ask);
      expect(b.calls, [_reels]);
      expect(b.last['body'], contains('denied'));
    });

    test('Main Chat seeks Reels before the web without model tools (Monid $monid)', () async {
      final b = await _connected(monid: monid);
      await b.say(_ask);
      expect(b.calls, [_reels, 'web_search']);
      expect(b.log.first.$2['q'], 'pottery');
      expect(b.last['body'], contains('public web'));
    });
  }

  test('Project Manager asks Instagram directly', () async {
    final b = await _connected();
    final pid = _project(b);
    await b.say(_ask, thread: '$pid/0');
    expect(b.calls, [_reels, 'web_search']);
  });

  test('delegated Researcher checks before returning the assignment', () async {
    final b = await _connected();
    final pid = _project(b);
    _delegate(b, pid);
    await b.say('Ask the Researcher to investigate pottery.', thread: '$pid/0');
    expect(b.results.single['ok'], isTrue, reason: '${b.results}');
    expect(b.calls, [_reels, 'web_search']);
    expect(b.lastIn('$pid/1')['body'], contains('public web'));
  });

  for (final consent in [false, true]) {
    test('daily brief respects Treg scheduled consent ($consent)', () async {
      final b = await _connected(brief: true);
      _project(b);
      b.ctrl.treg.setScheduledEnabled(consent);
      final brief = await _morning(b);
      expect(b.calls, [if (consent) _reels, 'web_search']);
      expect(brief, contains(consent ? 'public web' : 'scheduled'));
    });
  }

  for (final consent in [false, true]) {
    test('daily brief checks Monid consent independently of Treg ($consent)', () async {
      final b = await _connected(monid: true, brief: true);
      b.ws.create('Studio A', 'Platform: YouTube\nFormat: Long video\nNiche: pottery', 0);
      b.ctrl.monid.setScheduledEnabled(consent);
      b.ctrl.treg.setScheduledEnabled(!consent);
      final brief = await _morning(b);
      expect(b.calls, isNotEmpty, reason: brief);
      expect(b.calls.first, consent ? 'monid:/free/youtube/search' : 'youtube_search');
      expect(b.calls.any((call) => call.startsWith('monid:')), consent);
      expect(b.calls.where((call) => call.startsWith('treg:')), isEmpty);
      if (!consent) expect(brief, contains('scheduled'));
    });
  }

  test('a brief cannot send a protected project name through a fallback', () async {
    final b = await bench(monid: true, brief: true);
    b.ws.create('Pottery', 'Platform: YouTube\nFormat: Long video\nNiche: pottery', 0);
    b.ctrl.monid.setScheduledEnabled(true);
    expect(await _morning(b), contains('without project names'));
    expect(b.calls, isEmpty);
  });

  for (final network in ['YouTube', 'Reddit', 'TikTok']) {
    test('Monid only: $network', () async {
      final b = await bench(monid: true);
      await b.say('Which pottery posts are trending on $network this week?');
      expect(b.calls.first, 'monid:/free/${network.toLowerCase()}/search');
      expect(b.calls.where((s) => s.startsWith('treg:')), isEmpty);
    });
  }

  test('Treg only: X uses the approved post search', () async {
    final b = await _connected();
    await b.say('What pottery posts are trending on X this week?');
    expect(b.calls, [_x, 'web_search']);
  });

  test('Monid rate limiting stays visible when an independent helper responds', () async {
    final b = await bench(monid: true)
      ..monidStatus = 429;
    await b.say('What pottery videos are trending on YouTube this week?');
    expect(b.calls.where((c) => c.startsWith('monid:')), ['monid:/free/youtube/search'], reason: '${b.calls}');
    expect(b.calls, contains('youtube_search'));
    expect(b.last['body'], contains('limiting'));
  });

  for (final network in ['YouTube', 'Reddit', 'TikTok']) {
    test('a $network rate limit cannot retry Monid through a tool alias', () async {
      final b = await bench(monid: true)..monidStatus = 429;
      await b.say('Which pottery posts are trending on $network this week?');
      expect(b.calls, ['monid:/free/${network.toLowerCase()}/search']);
      expect(b.last['body'], contains('limiting'));
    });
  }

  test('a delegated Researcher inherits provider exclusions from the manager', () async {
    final b = await _connected();
    final pid = _project(b);
    _delegate(b, pid);
    await b.say('Do not use Treg. Ask the Researcher to investigate pottery.', thread: '$pid/0');
    expect(b.results.single['ok'], isTrue);
    expect(b.calls, ['web_search']);
  });

  for (final (prompt, endpoint) in [
    ('What pottery posts are trending on Threads this week?', 'scrapecreators.v1-threads-search:free'),
    ('Which pottery terms are trending on Google Trends today?', 'treg.google.keywords.trends:free'),
    ('Show latest Facebook posts from https://www.facebook.com/clay/', 'treg.facebook.user.posts:free'),
  ]) {
    test('Treg only: $endpoint', () async {
      final b = await _connected();
      await b.say(prompt);
      expect(b.calls.first, 'treg:/call/$endpoint');
    });
  }

  test('combined model request cannot add a disallowed provider', () async {
    final b = await _connected(monid: true);
    b.asks = (_) => [
      (
        'ca_social_search',
        {
          'network': 'instagram',
          'alsoNetworks': ['youtube'],
          'query': 'pottery',
        },
      ),
    ];
    await b.say('Use only Treg. $_ask');
    expect(b.results.first['ok'], isFalse);
    expect(b.calls, [_reels]);
  });

  test('a paused Monid source does not suppress Instagram', () async {
    final b = await _connected(monid: true);
    b.ctrl.monid.setEnabled(false);
    await b.say('What pottery posts are trending on Instagram and TikTok?');
    expect(b.calls, [_reels, 'web_search']);
    expect(b.last['body'], contains('Monid is paused'));
  });

  test('neither connected labels the public web alternative', () async {
    final b = await bench();
    await b.say(_ask);
    expect(b.calls, ['web_search']);
    expect(b.last['body'], allOf(contains('not connected'), contains('public web')));
  });

  test('keep this private prevents both brief and conversation lookups', () async {
    final b = await _connected(monid: true, brief: true);
    b.ctrl.treg.setScheduledEnabled(true);
    _project(b);
    await b.say('$_ask Keep this private.');
    expect(b.calls, isEmpty);
  });

  test('only Treg forbids the fallback', () async {
    final b = await _connected(monid: true);
    await b.say('Use only Treg. $_ask');
    expect(b.calls, [_reels]);
  });

  test('a provider restriction applies to model tools and automatic steps', () async {
    final b = await _connected(monid: true);
    b.asks = (_) => [
      ('ca_social_search', {'network': 'instagram', 'query': 'pottery'}),
    ];
    await b.say('Do not use Treg. $_ask');
    expect(b.results.first['ok'], isFalse);
    expect(b.calls, ['web_search']);
  });

  for (final status in [403, 429, 451]) {
    test('Treg $status remains visible without rerouting', () async {
      final b = await _connected();
      b.tregReply = (_) => TregReply(status, '{}');
      await b.say(_ask);
      expect(b.calls, [_reels]);
      expect(b.last['body'], contains(status == 429 ? 'limiting' : 'denied'));
    });
  }

  test('a charge pauses Treg and prevents another provider attempt', () async {
    final b = await _connected();
    b.tregReply = (_) => const TregReply(200, '{}', {'x-treg-cost-micro': '1'});
    await b.say(_ask);
    expect(b.ctrl.treg.ready, isFalse);
    expect(b.calls, [_reels]);
    b.log.clear();
    await b.say(_ask);
    expect(b.calls, isEmpty);
    expect(b.last['body'], contains('paused'));
  });

  test('one denied network does not suppress independent coverage', () async {
    final b = await _connected(monid: true);
    b.tregReply = (_) => const TregReply(403, '{}');
    await b.say('Which pottery posts are trending on TikTok and Instagram this week?');
    expect(b.calls.take(2), unorderedEquals(['monid:/free/tiktok/search', _reels]));
    expect(b.last['body'], allOf(contains('Instagram'), contains('denied'), contains('TikTok')));
  });

  test('replacing a token does not reuse the old search', () async {
    final b = await _connected();
    b.tregReply = (_) => _posts('old123');
    await b.say(_ask);
    expect(b.calls, [_reels]);
    expect('${b.sends.last['params']['message']}', contains('old123'));
    b.log.clear();
    b.ctrl.treg.remove();
    b.ctrl.treg.connect('treg_test_REPLACEMENT');
    b.tregReply = (_) => _posts('new123');
    await b.say(_ask);
    expect(b.calls, [_reels]);
    expect('${b.sends.last['params']['message']}', allOf(contains('new123'), isNot(contains('old123'))));
  });

  test('a matching fresh search is reused but an expired one is dispatched again', () async {
    final b = await _connected();
    b.tregReply = (_) => _posts('clay123');
    await b.say(_ask);
    await b.say(_ask);
    expect(b.calls, [_reels]);
    b.now = b.now.add(const Duration(hours: 7));
    await b.say(_ask);
    expect(b.calls, [_reels, _reels]);
  });

  test('valid posts from one network cannot prove a ranking on a denied network', () async {
    final b = await _connected();
    b.tregReply = (url) => url.path.contains('instagram') ? _posts('clay123') : const TregReply(451, '{}');
    b.reply = (_) => 'Pottery wheel is the most popular post on X this week.';
    await b.say('Which pottery posts are trending on X and Instagram this week?');
    expect(b.calls, unorderedEquals([_x, _reels]));
    expect('${b.sends.last['params']['message']}', contains('clay123'));
    expect(b.last['body'], allOf(contains('X:'), contains('denied'), isNot(contains('most popular'))));
  });

  test('a delegated search can ask again from fresh evidence', () async {
    final b = await _connected();
    final pid = _project(b);
    b.tregReply = (_) => _posts('clay123');
    _delegate(b, pid);
    b.reply = (turn) => turn == 2 ? 'Here is a pottery example.' : 'I need to check.';
    await b.say('Ask the Researcher to investigate pottery.', thread: '$pid/0');
    expect(b.calls, [_reels]);
    expect('${b.sends.last['params']['message']}', contains('clay123'));
    expect(b.results.single['ok'], isTrue, reason: '${b.results}');
    expect(b.lastIn('$pid/1')['body'], contains('Here is a pottery example.'));
  });

  test('revocation while a lookup is in flight discards the reply', () async {
    final b = await _connected();
    final started = Completer<void>(), reply = Completer<TregReply>();
    b.tregReply = (_) {
      started.complete();
      return reply.future;
    };
    await b.say(_ask, wait: false);
    await started.future.timeout(const Duration(seconds: 2));
    b.ctrl.treg.remove();
    reply.complete(_posts('revoked123'));
    await b.settle();
    expect(b.calls, [_reels]);
    expect('${b.ws.messages('home')}', isNot(contains('revoked123')));
  });

  test('a revoked Treg brief cannot reuse yesterday’s fresh examples', () async {
    final b = await _connected(brief: true);
    b.ctrl.treg.setScheduledEnabled(true);
    _project(b);
    b.tregReply = (_) => _posts('clay123');
    b.now = DateTime(2026, 3, 10, 23);
    expect(await _morning(b), contains('clay123'));
    b.ctrl.treg.remove();
    b.now = DateTime(2026, 3, 11, 6);
    expect(await _morning(b), isNot(contains('clay123')));
  });

  test('a LinkedIn post read cannot invent a profile from a topic', () async {
    final b = await _connected();
    b.asks = (_) => [
      ('ca_social_channel_posts', {'network': 'linkedin', 'handle': 'https://www.linkedin.com/company/guessed'}),
    ];
    await b.say('Show me LinkedIn posts about pottery.');
    expect(b.calls.where((c) => c.startsWith('treg:')), isEmpty);
    expect(b.last['body'], contains('public profile or company URL'));
  });

  for (final (kind, endpoint) in [('in', 'user'), ('company', 'company')]) {
    test('LinkedIn $kind reads only the supplied URL', () async {
      final b = await _connected();
      await b.say('Show latest LinkedIn posts from https://www.linkedin.com/$kind/clay/');
      expect(b.calls, ['treg:/call/treg.linkedin.$endpoint.posts:free']);
    });
  }

  test('even a successful company read cannot establish a LinkedIn-wide ranking', () async {
    final b = await _connected();
    b.tregReply = (_) => TregReply(
      200,
      _posts('clay123').body.replaceAll('instagram.com/reel', 'linkedin.com/posts'),
      const {'x-treg-cost-micro': '0'},
    );
    b.reply = (_) => 'Pottery wheel is the most popular post on LinkedIn this week.';
    await b.say('Show latest LinkedIn posts from https://www.linkedin.com/company/clay/');
    expect(b.calls, ['treg:/call/treg.linkedin.company.posts:free']);
    expect('${b.sends.last['params']['message']}', contains('clay123'));
    expect(b.last['body'], isNot(contains('most popular')));
  });

  for (final suffix in ['', ' https://linkedin.com/posts/example', ' https://linkedin.com.evil.test/in/clay']) {
    test('LinkedIn needs a profile or company URL: $suffix', () async {
      final b = await _connected();
      b.reply = (_) => 'Pottery is trending across LinkedIn this week.';
      await b.say('Which LinkedIn posts about pottery are trending this week?$suffix');
      expect(b.calls.where((c) => c != 'web_search'), isEmpty);
      expect(b.last['body'], contains('public profile or company URL'));
      expect(b.last['body'], isNot(contains('Pottery is trending')));
    });
  }
}
