import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/memory_brief.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/phase1_contracts.dart';
import 'package:creator_agent/engine/turn_policy.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fails the test if a draft ever reaches a search, browser or paid tool.
class _NoTools extends CreatorToolkit {
  _NoTools(String dir) : super(dataDir: dir);
  final calls = <String>[];
  @override
  Future<Map<String, dynamic>> probeCapabilities({bool force = false}) async => {};
  @override
  Future<Map<String, dynamic>> invoke(String command, Map<String, dynamic> args, {String? projectId, Duration timeout = const Duration(seconds: 45)}) async {
    calls.add(command);
    return {'ok': false, 'error': 'No tool may run here.'};
  }
}

/// Checkpoint 3A, S1 to S6. The model is scripted: each test sends the tool
/// call a model would make through the real dispatcher and database file.
void main() {
  late Directory dir;
  late Workspace ws;
  late CreatorBridgeServer bridge;
  const home = {'sessionKey': 'agent:creator-manager:main', 'agentId': 'creator-manager'};

  void open() {
    ws = Workspace.disk(dir.path);
    bridge = CreatorBridgeServer(workspace: ws, toolkit: _NoTools(dir.path), dataDir: dir.path);
  }

  void reopen() {
    ws.save();
    ws.dispose();
    open();
  }

  Future<Data> save(Map<String, dynamic> args) => bridge.dispatch('ca_record_draft', args, home);
  Data post(Data result) => ws.rows('posts').firstWhere((p) => p['id'] == result['postId']);
  void say(String text) => ws.learnFromTurn('home', ws.add('home', text, me: true, origin: 'openclaw', state: 'sent'));
  File file(String name, [String body = 'video bytes']) => File('${dir.path}/$name')..writeAsStringSync(body);

  setUp(() {
    dir = (Directory('build')..createSync()).createTempSync('founder-');
    open();
  });
  tearDown(() {
    ws.dispose();
    dir.deleteSync(recursive: true);
  });

  test('S1 one X draft from Main chat, corrected, reopened and exported', () async {
    const told = 'It took two days to find a build error. Keep the customer private. Make a short tweet.';
    say(told);
    final r = await save({
      'source': told,
      'xText': 'Two days to find one build error. The fix took a minute.',
      'linkedInText': 'A LinkedIn copy nobody asked for.',
    });
    expect(r['ok'], isTrue);
    expect(r['saved'], ['X']);
    expect(r['notRequested'], ['LinkedIn']);
    expect(r['publishing'], 'off_private_draft_only');
    expect(ws.rows('posts').single.containsKey('LinkedIn'), isFalse);
    expect(ws.projects, isEmpty);
    expect(ws.approvals, isEmpty);
    expect(ws.messages('home').last['body'], contains('One private X draft'));

    final other = await save({'source': 'We moved office.', 'drafts': [{'channel': 'LinkedIn', 'text': 'We moved office.'}]});
    expect(other['saved'], ['LinkedIn'], reason: 'The only version written is kept');
    ws.correctStory(post(r), 'It took three days to find a build error. Keep the customer private.');
    expect(ws.draftProblems(post(r), 'X').single, contains('2'));
    expect(ws.draftStatus(post(r), 'X'), contains('check it against your correction'));
    expect(ws.draftStatus(post(other), 'LinkedIn'), isNot(contains('correction')));
    final revised = await bridge.dispatch('ca_revise_draft', {'postId': r['postId'], 'channel': 'X', 'text': 'Three days to find one build error.', 'baseVersion': 1}, home);
    expect(revised['ok'], isTrue);
    reopen();
    final p = post(r);
    expect(p['X'], hasLength(2));
    expect((p['sourceHistory'] as List).single['text'], told);
    final out = ws.exportDrafts(p, '${dir.path}/out');
    expect(File('${out.path}/x.txt').readAsStringSync(), 'Three days to find one build error.');
    final listing = jsonDecode(File('${out.path}/contents.json').readAsStringSync());
    expect(listing['posted'], isFalse);
    expect((bridge.toolkit as _NoTools).calls, isEmpty);
  });

  test('S1 the customer name is caught if a draft carries it', () async {
    const told = 'It took two days to fix the build for Acme Corp. Keep the customer private. Make a short tweet.';
    say(told);
    final r = await save({'source': told, 'xText': 'Acme Corp waited two days for one line.'});
    expect('${r['fixBeforeSharing']}', contains('Acme Corp'));
  });

  test('S2 four versions with their own files, reviews and accounts', () async {
    const told = 'Payments stopped overnight and I restored 14 invoices by hand. Make it for X, LinkedIn and Instagram with a clip.';
    say(told);
    final r = await save({
      'source': told,
      'format': 'short_video',
      'xText': 'Payments stopped. I restored 14 invoices by hand.',
      'linkedInText': 'Payments stopped overnight. Restoring 14 invoices by hand taught me to check backups.',
      'drafts': [
        {'channel': 'Instagram', 'text': '14 invoices, by hand.', 'parts': [{'label': 'Slide 1', 'text': 'Payments stopped'}, {'label': 'Slide 2', 'text': '14 invoices'}]},
        {'channel': 'X · @company', 'text': 'We restored 14 invoices.'},
      ],
    });
    final p = post(r);
    expect(FounderDrafts.draftChannels(p), ['X', 'LinkedIn', 'Instagram', 'X · @company']);
    expect(r['stillMissing'].keys, ['Instagram']);
    final clip = file('clip.mp4');
    ws.attachDraftFile(p, 'X', clip.path, rights: 'yours');
    ws.attachDraftFile(p, 'Instagram', clip.path, rights: 'yours');
    expect(ws.draftFiles(p, 'X · @company'), isEmpty, reason: 'Another account inherits nothing');
    for (final c in ['X', 'LinkedIn', 'Instagram']) {
      ws.reviewDraft(p, c, keep: true);
    }
    await bridge.dispatch('ca_revise_draft', {'postId': p['id'], 'channel': 'X', 'text': 'I restored 14 invoices.', 'baseVersion': 1}, home);
    expect(ws.draftReview(p, 'X'), 'changed');
    expect(ws.draftReview(p, 'LinkedIn'), 'approved');
    expect(ws.draftReview(p, 'Instagram'), 'approved');
    expect([p['LinkedIn'], p['Instagram'], p['X · @company']].every((v) => (v as List).length == 1), isTrue);
    // A new cut of the shared clip affects only the versions that carry it.
    clip.writeAsStringSync('another cut');
    expect(() => ws.exportDrafts(p, '${dir.path}/out', channels: ['Instagram']), throwsStateError);
    ws.attachDraftFile(p, 'Instagram', clip.path, rights: 'yours');
    expect(ws.draftReview(p, 'Instagram'), 'changed');
    expect(ws.draftReview(p, 'LinkedIn'), 'approved');
    final out = ws.exportDrafts(p, '${dir.path}/out', channels: ['Instagram', 'LinkedIn']);
    expect(File('${out.path}/instagram-clip.mp4').readAsStringSync(), 'another cut');
    expect(File('${out.path}/instagram.txt').readAsStringSync(), contains('Slide 2'));
    expect(ws.approvals, isEmpty, reason: 'Keeping a draft is not a release approval');
  });

  test('S3 a second request for one product sees the earlier angles and decisions', () async {
    final a = await save({'source': 'Our invoice tool now restores deleted invoices.', 'angle': 'build lesson', 'xText': 'We built restore for invoices.'});
    ws.reviewDraft(post(a), 'X', keep: false);
    final b = await save({'source': 'Our invoice tool restores deleted invoices in one click.', 'angle': 'use case', 'xText': 'Deleted an invoice? Restore it in one click.'});
    expect((b['earlierAngles'] as List).single, {'postId': a['postId'], 'angle': 'build lesson', 'decision': {'X': 'rejected'}});
    final c = await save({'source': 'Our invoice tool restores deleted invoices.', 'xText': '37 teams restored 900 invoices.'});
    expect('${c['fixBeforeSharing']}', allOf(contains('37'), contains('you did not give')));
  });

  test('S4 a shot list waits for clips, scene by scene, with missing permission shown', () async {
    say('Only give me a shot list for a reaction to this clip.');
    final r = await save({
      'source': 'A reaction to a bridge collapse clip.',
      'format': 'checklist',
      'drafts': [
        {'channel': 'Shot list', 'text': 'Two scenes.', 'parts': [
          {'scene': '1', 'framing': 'Close on face', 'seconds': 4, 'audio': 'Your voice', 'needs': 'Selfie clip'},
          {'scene': '2', 'framing': 'Full screen clip', 'seconds': 8, 'audio': 'Original', 'needs': 'The source clip'},
        ]},
      ],
    });
    expect(r['saved'], ['Shot list']);
    expect(ws.rows('goals'), isEmpty);
    expect(ws.projects, isEmpty);
    final p = post(r);
    ws.attachScene(p, file('one.mp4').path, scene: 1, rights: 'yours');
    reopen();
    final again = post(r);
    expect(ws.nextScene(again)!['scene'], '2');
    expect(ws.attachScene(again, file('two.mp4').path)['rights'], 'not confirmed');
    expect(ws.nextScene(again), isNull);
  });

  test('chat corrects the story, places a clip, keeps a posting wish and reminds once', () async {
    var at = DateTime(2026, 3, 2, 9);
    ws.readClock = () => at;
    say('It took two days to find a build error. Make a tweet.');
    final r = await save({'source': 'It took two days to find a build error.', 'xText': 'Two days for one line.', 'drafts': [
      {'channel': 'Shot list', 'text': 'One scene.', 'parts': [{'scene': '1', 'framing': 'Desk', 'seconds': 5}]},
    ]});
    final id = r['postId'];
    Future<Data> note(String channel, Map<String, dynamic> more) async {
      final args = {'postId': id, 'channel': channel, ...more};
      final out = await bridge.dispatch('ca_revise_draft', args, home);
      if (out['ok'] != true) return out;
      return verifySaved('ca_revise_draft', args, out, posts: ws.rows('posts'), sources: (_) => const [], probe: (_) async => const {});
    }

    final made = await note('X', {'correctedSource': 'It took nine days to find a build error.'});
    expect(made['ok'], isFalse, reason: 'Nobody said nine');
    say('Sorry, it was three days.');
    final fixed = await note('X', {'correctedSource': 'It took three days to find a build error.'});
    expect(fixed['ok'], isTrue, reason: '$fixed');
    expect(fixed['checkAgainstCorrection'], ['X']);

    final clip = file('desk.mp4');
    expect((await note('Shot list', {'clip': clip.path}))['ok'], isFalse, reason: 'Not attached by the creator');
    ws.recordAttachment(name: 'desk.mp4', path: clip.path);
    final placed = await note('Shot list', {'clip': 'desk.mp4', 'scene': 1});
    expect(placed['scene']['rights'], 'not confirmed');
    expect(placed['nextScene'], isNull);

    final wanted = await note('X', {'wantedAccount': 'my company', 'wantedAt': '2026-03-03T10:00:00'});
    expect(wanted['wanted']['status'], 'not_posted');
    expect(wanted['status'], startsWith('Not posted'));
    expect((await note('X', {'remindAt': '2026-03-01T10:00:00'}))['ok'], isFalse);
    expect((await note('X', {'remindAt': '2026-03-03T09:00:00'}))['ok'], isTrue);
    expect(ws.remindDraftsDue(at), isFalse);
    reopen();
    at = DateTime(2026, 3, 3, 9, 1);
    ws.readClock = () => at;
    expect(ws.remindDraftsDue(at), isTrue);
    expect(ws.messages('home').last['body'], contains('It has not been posted'));
    expect(ws.remindDraftsDue(at), isFalse, reason: 'Once');
    expect(ws.rows('publications'), isEmpty);
    expect(ws.approvals, isEmpty);
    expect(post(r)['X'], hasLength(1), reason: 'No words changed');
  });

  test('S5 the day-39 brief reaches private work; posting stays undone', () async {
    ws.readClock = () => DateTime(2026, 3, 2);
    say('Our release broke and I lost two days to a build error. Make a faceless video for X and LinkedIn.');
    ws.readClock = () => DateTime(2026, 3, 6);
    say('Payments stopped working and we lost Tuesday restoring invoices. Make a faceless video for X and LinkedIn.');
    ws.readClock = () => DateTime(2026, 3, 10);
    say('A supplier contract fell through and I had to rebuild the pricing page alone. Make a faceless video for X and LinkedIn.');
    ws.readClock = () => DateTime(2026, 4, 9);
    reopen();
    ws.readClock = () => DateTime(2026, 4, 9);
    const told = 'The launch ate my weekend because the signup emails never arrived. Turn it into content.';
    const intent = CreatorIntent(goal: CreatorGoal.make);
    final brief = resolveBrief(ws, told, intent, now: DateTime(2026, 4, 9));

    // In-test fake for the part that runs jobs: it records what it was given.
    Data? handed;
    Future<Data> fake({required String text, required CreatorIntent intent, required WorkingBrief brief, required String threadKey, required String requestId, String? projectId}) async =>
        handed = {'requestId': requestId, 'format': brief.valuesOf('format'), 'presence': brief.valuesOf('presence'), 'destinations': brief.valuesOf('destination'), 'publish': intent.publishRequested};
    final StartPrivateWork start = fake;
    await start(text: told, intent: intent, brief: brief, threadKey: 'home', requestId: 'm1');
    expect(handed!['format'], ['short_video']);
    expect(handed!['presence'], ['faceless']);
    expect(handed!['destinations'], unorderedEquals(['x', 'linkedin']));

    final p = ws.saveDrafts(source: told, drafts: {'X': 'The launch ate my weekend.', 'LinkedIn': 'Signup emails never arrived.'}, origin: 'creator-manager', key: 'home');
    final clip = file('approved.mp4');
    expect(ws.attachDraftFile(p, 'X', clip.path)['sha256'], hasLength(64));
    expect(() => ws.attachDraftFile(p, 'X', '${dir.path}/never-rendered.mp4'), throwsArgumentError);
    final wish = ws.wantDraftPosted(p, 'X', account: '@company', when: DateTime(2026, 4, 10));
    expect(wish['status'], 'not_posted');
    expect(ws.draftStatus(p, 'X'), startsWith('Not posted · @company is not a checked destination'));
    ws.remindDraft(p, 'LinkedIn', DateTime(2026, 4, 11));
    expect(ws.draftStatus(p, 'LinkedIn'), allOf(contains('reminder 2026-04-11'), endsWith('not posted')));
    ws.exportDrafts(p, '${dir.path}/out', channels: ['LinkedIn']);
    expect(ws.draftStatus(p, 'LinkedIn'), contains('exported'));
    ws.markDraftPostedByCreator(p, 'LinkedIn');
    expect(ws.draftStatus(p, 'LinkedIn'), 'You said you posted this');
    expect(ws.draftStatus(p, 'X'), startsWith('Not posted'));
  });

  test('S6 one theme gives different briefs, and an unknown place still exports', () async {
    final channels = ['YouTube', 'Podcast', 'Carousel', 'Livestream', 'Brand deliverable', 'Museum kiosk'];
    final r = await save({
      'source': 'How Roman bridges survived floods.',
      'format': 'long_video',
      'drafts': [for (final c in channels) {'channel': c, 'text': '$c version', 'parts': [{'label': 'Part 1', 'text': 'Opening for $c'}]}],
    });
    expect(r['saved'], channels);
    expect(ws.projects, isEmpty);
    final useful = (r['usefulParts'] as Map).cast<String, List>();
    expect(useful['YouTube'], contains('Chapters'));
    expect(useful['Podcast'], contains('Show notes'));
    expect(useful['Livestream'], contains('Run of show'));
    expect(useful['Brand deliverable'], contains('Sponsor checklist'));
    expect(useful['Museum kiosk'], isNotEmpty);
    expect(r['stillMissing']['Brand deliverable'], contains('The sponsor agreement'));
    final out = ws.exportDrafts(post(r), '${dir.path}/out');
    expect(out.listSync().whereType<File>().where((f) => f.path.endsWith('.txt')), hasLength(6));
  });

  test('older X and LinkedIn pairs still open, revise and list', () async {
    ws.rows('posts').insert(0, {'id': 'old', 'at': '2026-01-01T00:00:00', 'source': 's', 'origin': 'x', 'editNotes': [], 'X': ['a'], 'LinkedIn': ['b']});
    reopen();
    expect(FounderDrafts.draftChannels(ws.rows('posts').single), ['X', 'LinkedIn']);
    final r = await bridge.dispatch('ca_revise_draft', {'postId': 'old', 'channel': 'X', 'text': 'c', 'baseVersion': 1}, home);
    expect(r['ok'], isTrue);
    final add = await bridge.dispatch('ca_revise_draft', {'postId': 'old', 'channel': 'Newsletter', 'text': 'd', 'baseVersion': 0}, home);
    expect(add['ok'], isTrue);
    final list = await bridge.dispatch('ca_list_recent_drafts', {}, home);
    expect(jsonEncode(list), allOf(contains('"x":"c"'), contains('Newsletter')));
    expect(ws.rows('posts').single['LinkedIn'], ['b']);
  });

  test('a draft needs at least one written version', () {
    expect(() => ws.saveDrafts(source: 's', drafts: {'X': ' '}, origin: 'o', key: 'home'), throwsArgumentError);
  });
}
