import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/read_intent.dart';
import 'package:creator_agent/engine/turn_evidence.dart';
import 'package:flutter_test/flutter_test.dart';

import 'p1_bench.dart';

Data studio(
  Bench b,
  String topic, {
  String platforms = 'YouTube',
}) => b.ws.create(
  '$topic studio',
  'Platform: $platforms\nFormat: Long video\nNiche: $topic\nGoal: Grow subscriptions',
  kinds.indexOf('Long video'),
);

Data movie(String id, String title, Object when, int views) => {
  'id': id,
  'url': 'https://www.youtube.com/watch?v=$id',
  'title': title,
  'channel': 'Workshop',
  'publishedAt': when,
  'duration': 842,
  'viewCount': views,
};

Data redditPost(String title, DateTime when, int score) => {
  'id': '1a2b3cd',
  'url': 'https://www.reddit.com/r/crafts/comments/1a2b3cd/',
  'title': title,
  'created_utc': when.millisecondsSinceEpoch ~/ 1000,
  'score': score,
};

Data tikTok(String title, DateTime when, int plays) => {
  'id': '7590823704189912365',
  'url': 'https://www.tiktok.com/@crafts/video/7590823704189912365',
  'title': title,
  'postedAt': when.toUtc().toIso8601String(),
  'duration': 39,
  'playCount': plays,
};

EvidenceLedger ledger(Bench b, String question) => EvidenceLedger(
  planEvidence(
    question,
    readIntent(b.ws, question, threadKey: 'home'),
    'creator-manager',
    monidReady: true,
  ),
  clock: () => b.now,
);

String answer(Bench b, [String thread = 'home']) {
  final message = b.lastIn(thread);
  expect(message['state'], 'complete', reason: '$message');
  expect(message['body'], isNotEmpty);
  return message['body'] as String;
}

// Accept many ways of communicating uncertainty. A warning alone is never
// sufficient: each caller also checks the actual facts or coverage.
final gap = RegExp(
  r"\b(no|not|none|only|without|missing|offline|un\w+|limited|insufficient|partial|"
  r"cannot|can['’]?t|couldn['’]?t|didn['’]?t|failed|lack\w*|nothing|"
  r"incomplete|gap\w*|need\w*|blocked|denied|empty|expired|"
  r"outdated|stale|too old|outside|deferred|skipped)\b",
  caseSensitive: false,
);
