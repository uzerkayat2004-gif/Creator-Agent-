import 'dart:convert';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/phase1_contracts.dart';
import 'package:creator_agent/engine/project_brief.dart';
import 'package:creator_agent/engine/read_intent.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/platform/voice_call.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/p1_bench.dart';

class _Heard implements VoiceIO {
  @override
  Future<String?> listen(void Function(String) onPhrase, void Function() onDropped) async => null;
  @override
  Future<void> stopListening() async {}
  @override
  Future<void> speak(String text) async {}
  @override
  Future<void> hush() async {}
}

/// Rows the first delivery left unverified: speech, the form, decisions and
/// preferences in the brief, corrections, and formats other than video.
void main() {
  Future<Data> set(Bench b, List<String> said) async {
    for (final s in said) {
      await b.say(s);
    }
    await b.say('Set up a project for Instagram Reels about pottery for beginners');
    return b.ws.projects.single;
  }

  test('a spoken final message sets up once and starts work once, like a typed one', () async {
    final b = await bench(brief: true)..acceptWork();
    final call = VoiceCall(ctrl: b.ctrl, thread: 'home', io: _Heard());
    await call.start();
    await call.onPhrase('set up a project for instagram reels about pottery for beginners');
    await b.settle();
    final p = b.ws.projects.single;
    expect(kinds[p['kind'] as int], 'Reels / TikTok');
    expect(b.ws.messages('home').where((m) => m['source'] == 'Morning brief'), hasLength(1));
    await call.onPhrase('um');
    await call.end();
    final inside = VoiceCall(ctrl: b.ctrl, thread: '${p['id']}/0', io: _Heard(), project: p);
    await inside.start();
    await inside.onPhrase('make a reel about centring the clay');
    await b.settle('${p['id']}/0');
    await inside.end();
    expect(b.started, hasLength(1));
    expect(b.ws.projects, hasLength(1));
    expect(b.ws.itemsForWorkspace('${p['id']}'), hasLength(1));
  });

  testWidgets('the project form makes one project from its own fields, with nothing from Main Chat', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 900);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final b = (await t.runAsync(bench))!;
    b.ws.add('home', 'We will film at the Hartwell flat, aimed at nurses.', me: true);
    await t.pumpWidget(CreatorApp(b.ws, controller: b.ctrl));
    await t.pump(const Duration(milliseconds: 300));
    for (var twice = 0; twice < 2; twice++) {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyN);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump(const Duration(milliseconds: 500));
      final fields = find.descendant(of: find.byType(Dialog), matching: find.byType(TextField));
      await t.enterText(fields.at(0), 'Clay Club');
      await t.enterText(fields.at(1), 'Instagram Reels about pottery');
      await t.pump();
      await t.ensureVisible(find.text('Create project'));
      await t.tap(find.text('Create project'));
      await t.pump(const Duration(milliseconds: 500));
      expect(t.takeException(), isNull);
    }
    final p = b.ws.projects.single;
    expect(p['name'], 'Clay Club');
    expect(kinds[p['kind'] as int], 'Reels / TikTok');
    expect('${p['goal']}', contains('pottery'));
    expect(jsonEncode(p), isNot(anyOf(contains('Hartwell'), contains('nurses'))));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  test('decisions about the content and the creator\'s preferences are carried', () async {
    final b = await bench();
    b.ctrl.resolveBrief = (ws, text, intent, {projectId, accountId, now}) => const WorkingBrief(choices: [
      CreativeChoice('captions', 'large and burned in', ChoiceSource.learned, recordId: 'm1'),
      CreativeChoice('format', 'only for this request', ChoiceSource.currentRequest),
    ]);
    final p = await set(b, ["I've decided to film the hands and always open on the finished pottery.", "We'll post twice a week."]);
    final brief = ProjectBrief.of(p);
    expect(brief['decisions'], allOf(contains('film the hands'), contains('open on the finished pottery'), contains('post twice a week')));
    expect(brief['preferences'], 'captions: large and burned in');
  });

  test('an unmarked private fact beside a decision stays in Main Chat', () async {
    for (final (said, kept, secret) in [
      ("I've decided to film the hands and Hartwell owes me nine grand.", 'film the hands', ['Hartwell', 'owes', 'grand']),
      ("We'll post twice a week because the bakery nearly went bust in May", 'post twice a week', ['bakery', 'bust']),
      ("We'll film at Hartwell's flat while he is in rehab", '', ['Hartwell', 'flat', 'rehab']),
      ("Let's go with captions, my cofounder got arrested on Sunday", 'captions', ['cofounder', 'arrested']),
      ("I've decided to quit my job in June and post daily", '', ['quit', 'June']),
      ("We'll use voiceover except when Dana is drinking again", '', ['Dana', 'drinking']),
      ('The goal is to get newsletter signups because Hartwell sued us', '', ['Hartwell', 'sued']),
      ('The goal is to get newsletter signups and Hartwell nearly sued us', '', ['Hartwell', 'sued']),
      ("Let's go with glazing mistakes, Dana is in rehab again", '', ['Dana', 'rehab']),
      ('We agreed on a warm tone after Marcus had his breakdown', '', ['Marcus', 'breakdown']),
      ('Aimed at new parents like Olga who just miscarried', '', ['Olga', 'miscarried']),
      ('The first one should be about starter care and Omar was fired', '', ['Omar', 'fired']),
      ("Let's go with crust tests to start, Pavel owes tax", '', ['Pavel', 'owes']),
      ('The goal is to sell forty loaves or we lose the shop', '', ['lose the shop']),
      ('Keep it calm, we were burgled', '', ['burgled']),
      ('Voice should be cheerful even if Ines cries daily', '', ['Ines', 'cries']),
      ('Start with proofing baskets that Lena stole from work', '', ['Lena', 'stole']),
      ('Keep the tone calm since Dana walked out', '', ['Dana', 'walked']),
    ]) {
      final b = await bench();
      final p = await set(b, [said]);
      final all = jsonEncode([p, b.ws.messages('${p['id']}/0'), b.ws.itemsForWorkspace('${p['id']}').map((i) => i.title).toList()]).toLowerCase();
      for (final s in secret) {
        expect(all, isNot(contains(s.toLowerCase())), reason: said);
      }
      expect(ProjectBrief.of(p)['decisions'], kept.isEmpty ? anything : contains(kept), reason: said);
    }
  });

  test('a corrected line leaves "Still open", from chat and from settings', () async {
    final b = await bench();
    await b.say('Set up a project for Instagram Reels about pottery');
    final p = b.ws.projects.single;
    expect(ProjectBrief.of(p)['open'], allOf(contains('who it is for'), contains('how often')));
    await b.say('Change the audience to returning hobby potters', thread: '${p['id']}/0');
    expect(ProjectBrief.of(p)['open'], allOf(isNot(contains('who it is for')), contains('how often')));
    updateProjectBrief(b.ws, p, '${p['goal']}\nCadence: weekly\nSuccess measure: saves\nAccount: @clay');
    expect('${p['goal']}', isNot(contains('Still open')));
    expect(ProjectBrief.of(p)['audience'], 'returning hobby potters');
  });

  test('an approved cut is untouched by a brief correction, and later work is new', () async {
    final b = await bench()..acceptWork();
    final p = await set(b, const []);
    final chat = '${p['id']}/0';
    final item = b.ws.startBrief(p, 'Centring the clay');
    b.ws.rows('artifacts').add({'id': 'cut-1', 'projectId': p['id'], 'itemId': item.id, 'kind': 'video', 'path': 'cut.mp4', 'contentHash': 'abc', 'approved': true});
    b.ws.approvals.add({'id': 'ok-1', 'projectId': p['id'], 'itemId': item.id, 'status': 'approved', 'contentHash': 'abc'});
    String cut() => jsonEncode([b.ws.contentItem(item.id)!.toJson(), b.ws.artifacts, b.ws.approvals]);
    final before = cut();
    await b.say('Change the audience to returning hobby potters', thread: chat);
    expect(cut(), before);
    expect(b.started, isEmpty);
    await b.say('make another one about glazing', thread: chat);
    expect(cut(), before);
    expect(b.started.single.itemId, isNot(item.id));
  });

  test('carousel and audio requests start as what they are', () async {
    for (final (said, format) in [
      ('Turn the glazing notes into a swipe-through for Instagram', 'carousel'),
      ('Can you put together a slide post on kiln safety?', 'carousel'),
      ('Build me a carusel about glaze mistakes', 'carousel'),
      ('Record a voice note style piece on kiln safety', 'audio'),
      ('Make an audio version of the glaze story', 'audio'),
      ('Produce a podcast episode about kilns', 'audio'),
    ]) {
      final b = await bench()..acceptWork();
      final p = b.ws.create('Clay', '', 0);
      expect(readIntent(b.ws, said, threadKey: '${p['id']}/0').format, format, reason: said);
      await b.say(said, thread: '${p['id']}/0');
      expect(b.started, hasLength(1), reason: said);
    }
    final b = await bench();
    expect(readIntent(b.ws, 'Make a video with no voiceover', threadKey: 'home').format, 'short_video');
    expect(readIntent(b.ws, 'Change my Windows audio input', threadKey: 'home').format, isNot('audio'));
  });

  test('a carousel or podcast project says what this app cannot finish', () async {
    for (final (said, format) in [('Set up a project for Instagram carousels about pottery', 'Carousel'), ('Set up a project for a podcast about pottery', 'Audio')]) {
      final b = await bench();
      await b.say(said);
      final brief = ProjectBrief.of(b.ws.projects.single);
      expect(brief['format'], format);
      expect(brief['limits'], contains('outside this app'));
    }
  });
}
