import 'dart:io';

import 'package:creator_agent/data/publishing.dart';
import 'package:creator_agent/data/screenshot_numbers.dart';
import 'package:creator_agent/data/secret_vault.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Workspace ws;
  late Directory dir;
  late PublishingService publishing;
  late Data notes;

  setUp(() {
    ws = Workspace(sqlite3.openInMemory());
    ws.profile['private'] = 'Acme';
    dir = Directory.systemTemp.createTempSync('rules-');
    publishing = PublishingService(workspace: ws, vault: SecretVault('${dir.path}/vault'), simulate: true);
    notes = ws.create('Build notes', 'Public notes', 0);
  });
  tearDown(() {
    ws.dispose();
    dir.deleteSync(recursive: true);
  });

  Data rule({List<int> days = const [1, 2, 3, 4, 5, 6, 7], int from = 0, int to = 1439, int perDay = 1}) => ws.addPostingRule(
    channel: 'X',
    projects: ['${notes['id']}'],
    days: days,
    from: from,
    to: to,
    perDay: perDay,
    expires: DateTime.now().add(const Duration(days: 30)),
    exclude: ['pricing'],
  );

  test('REL-02 a weekday X rule for build notes covers nothing else', () {
    final r = rule(days: [1, 2, 3, 4, 5], from: 540, to: 1080);
    final other = ws.create('Client work', 'Private', 0);
    var monday = DateTime.now();
    while (monday.weekday != 1) {
      monday = monday.add(const Duration(days: 1));
    }
    final at = DateTime(monday.year, monday.month, monday.day, 10);
    String? check({String body = 'Cut setup to three steps.', String channel = 'X', String? project, DateTime? time, String kind = 'post'}) =>
        ws.ruleProblem(r, channel: channel, body: body, projectId: project ?? '${notes['id']}', at: time ?? at, kind: kind);

    expect(check(), isNull);
    expect(check(channel: 'LinkedIn'), contains('only for X'));
    expect(check(kind: 'reply'), contains('not replies'));
    expect(check(body: 'Sponsored by a friend'), contains('Sponsored'));
    expect(check(body: 'Built it for Acme'), contains('private'));
    expect(check(body: 'New pricing today'), contains('pricing'));
    expect(check(project: '${other['id']}'), contains('project'));
    expect(check(time: at.add(const Duration(days: 5))), contains('days'));
    expect(check(time: at.add(const Duration(hours: 8))), contains('hours'));
    expect(check(time: at.add(const Duration(days: 70))), contains('ended'));

    ws.data['allPaused'] = true;
    expect(check(), contains('paused'));
    ws.data.remove('allPaused');
    ws.setRulePaused(r, true);
    expect(check(), contains('paused'));
  });

  test('REL-02 a rule stops at its daily limit and is checked again when sending', () async {
    final r = rule();
    Data queue(String body) => publishing.enqueueByRule(
      rule: r, destination: '@me', contentVersion: 'v1', body: body, projectId: '${notes['id']}',
    );
    final job = queue('First note.');
    expect(() => queue('Second note.'), throwsStateError);
    ws.setRulePaused(r, true);
    expect((await publishing.dispatch('${job['id']}'))['error'], contains('paused'));
    expect(job['status'], 'blocked');
  });

  test('REL-02 a post you denied is not covered by a rule', () {
    final r = rule();
    final a = ws.createApproval(action: 'publish', destination: 'X', contentVersion: 'v1', preview: 'No thanks.');
    ws.resolveApproval('${a['id']}', approve: false);
    expect(
      ws.ruleProblem(r, channel: 'X', body: 'No thanks.', projectId: '${notes['id']}', at: DateTime.now()),
      contains('rejected'),
    );
  });

  test('REL-05 a wrong post holds the queue, keeps the link and sends nothing', () async {
    final r = rule(perDay: 3);
    Data queue(String body) => publishing.enqueueByRule(
      rule: r, destination: '@me', contentVersion: 'v1', body: body, projectId: '${notes['id']}',
    );
    final live = queue('Wrong file.');
    expect((await publishing.dispatch('${live['id']}'))['ok'], isTrue);
    final posted = ws.releases.single;
    expect(posted['title'], 'Wrong file.');
    final waiting = queue('Next note.');

    final incident = ws.reportWrongPost(posted, detail: 'Wrong video', url: '${posted['receipt']['url']}');
    expect(ws.reportWrongPost(posted, detail: 'Again'), same(incident));
    expect(incident['held'], ['${waiting['id']}']);
    expect(ws.attention(DateTime.now()).map((a) => a.link), contains('incident:${incident['id']}'));
    expect((await publishing.dispatch('${waiting['id']}'))['ok'], isFalse);
    expect(() => queue('Third note.'), throwsStateError);
    expect(live['status'], 'published');

    ws.closeIncident(incident);
    expect((await publishing.dispatch('${waiting['id']}'))['ok'], isFalse, reason: 'closing does not send held posts');
    ws.releaseHeldPost(waiting);
    expect((await publishing.dispatch('${waiting['id']}'))['ok'], isTrue);
  });

  test('BRF-05 reviews follow the chosen days', () {
    ws.data
      ..['offerDailyBrief'] = true
      ..['weeklyDay'] = 3
      ..['monthlyDay'] = 10
      ..['weeklyBriefShownDate'] = '2026-06-03'
      ..['monthlyBriefShownDate'] = '2026-05-10';
    String briefOn(int d) {
      expect(ws.checkIn(DateTime(2026, 6, d, 10)), isTrue);
      return '${ws.messages('home').last['body']}';
    }

    expect(briefOn(9), isNot(contains('review ·')));
    final both = briefOn(10); // A Wednesday.
    expect(both, contains('Weekly review · 2026-06-03 to 2026-06-09'));
    expect(both, contains('Monthly review · 2026-05'));
    expect(briefOn(11), isNot(contains('review ·')));
  });

  test('PRJ-05 a finished project is suggested once its waiting time is over', () {
    final s = ws.step(notes, 'Ship it')!;
    final now = DateTime.now();
    bool suggested(int days) =>
        ws.attention(now.add(Duration(days: days))).any((a) => a.link == 'finished:${notes['id']}');
    expect(suggested(9), isFalse);
    ws.flip(notes, s);
    expect(suggested(2), isFalse);
    expect(suggested(4), isTrue);
    ws.data['closeAfterDays'] = 0;
    expect(suggested(4), isFalse);
    ws.data['closeAfterDays'] = 3;
    final t = ws.task('Reply to comments', project: '${notes['id']}')!;
    expect(suggested(4), isFalse, reason: 'open work remains');
    t['done'] = true;
    expect(suggested(4), isTrue);
  });

  test('PUB-02 numbers are found without dates, times and percentages', () {
    final found = ScreenshotNumbers.find(
      'Views 12,480\n24 Dec 2026\nWatch time 3:45\n+18%\nImpressions 1.2K\nComments 37\nDuplicate 12,480\nSubscribers 1.5M',
    );
    expect(found.map((f) => f.value), containsAll([12480, 1200, 37, 1500000]));
    expect(found.where((f) => f.value == 12480), hasLength(1));
    expect(found.map((f) => f.value), isNot(contains(2026)));
    expect(found.map((f) => f.value), isNot(contains(18)));
    expect(found.map((f) => f.value), isNot(contains(45)));
    expect(found.firstWhere((f) => f.value == 1200).rounded, isTrue);
  });

  test('PUB-02 saving the same day twice does not double it', () {
    for (var i = 0; i < 2; i++) {
      ws.recordMetric(channel: 'X', on: DateTime(2026, 6, 1), count: 1200, source: 'screenshot', rounded: true);
    }
    expect(ws.rows('metrics'), hasLength(1));
    expect(ws.periodicBrief(monthly: false, asOf: DateTime(2026, 6, 3)), contains('about 1200 impressions'));
  });

  test('PUB-02 Windows reads a real picture', () async {
    final text = await ScreenshotNumbers.readText('${Directory.current.path}/test/fixtures/stats.png');
    expect(ScreenshotNumbers.find(text).map((f) => f.value), containsAll([12480, 340]), reason: text);
  }, skip: !Platform.isWindows);
}
