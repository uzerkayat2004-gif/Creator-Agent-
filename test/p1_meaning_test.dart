import 'dart:io';

import 'package:creator_agent/data/memory_brief.dart';
import 'package:creator_agent/data/memory_chat.dart';
import 'package:creator_agent/data/memory_meaning.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/phase1_contracts.dart';
import 'package:creator_agent/engine/turn_policy.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoTools extends CreatorToolkit {
  _NoTools(String dir) : super(dataDir: dir);
  final calls = <String>[];
  @override
  Future<Map<String, dynamic>> invoke(String action, Map<String, dynamic> args, {String? projectId, Duration? timeout, bool Function()? stop}) async {
    calls.add(action);
    return {'ok': false};
  }
}

/// The model's reading of a message, series, corrected messages, restored
/// backups, setup answers and results. The model is scripted: a test sends
/// the tool call it would make through the real dispatcher and database file.
void main() {
  late Directory dir;
  late Workspace ws;
  late CreatorBridgeServer bridge;
  const home = {'sessionKey': 'agent:creator-manager:main', 'agentId': 'creator-manager'};
  var at = DateTime(2026, 3, 1, 10);

  void open([String? path]) {
    ws = Workspace.disk(path ?? dir.path)..readClock = () => at;
    bridge = CreatorBridgeServer(workspace: ws, toolkit: _NoTools(dir.path), dataDir: dir.path);
  }

  void close() {
    ws.save();
    ws.dispose();
  }

  Data say(String text, {String key = 'home'}) {
    at = at.add(const Duration(days: 1));
    final m = ws.add(key, text, me: true, origin: 'openclaw', state: 'sent')..['at'] = at.toIso8601String();
    ws.learnFromTurn(key, m);
    return m;
  }

  Future<Data> read(String kind, [List<Map<String, dynamic>> choices = const [], Map<String, dynamic> more = const {}]) =>
      bridge.dispatch('ca_memory_save', {'reading': {'kind': kind, if (choices.isNotEmpty) 'choices': choices, ...more}}, home);
  Map<String, dynamic> pick(String d, Object v, String words, [Map<String, dynamic> more = const {}]) => {'dimension': d, 'value': '$v', 'words': words, ...more};

  WorkingBrief brief(String text, {String? project, String? account}) =>
      resolveBrief(ws, text, const CreatorIntent(goal: CreatorGoal.make), projectId: project, accountId: account, now: at);

  void learnThree({String tail = ''}) {
    say('Our release broke and I lost two days to a build error$tail. Make a faceless video for X and LinkedIn.');
    say('Payments stopped working and we lost Tuesday restoring invoices$tail. Make a faceless video for X and LinkedIn.');
    say('A supplier contract fell through and I had to rebuild the pricing page alone$tail. Make a faceless video for X and LinkedIn.');
  }

  setUp(() {
    at = DateTime(2026, 3, 1, 10);
    dir = (Directory('build')..createSync()).createTempSync('meaning-');
    open();
  });
  tearDown(() {
    close();
    dir.deleteSync(recursive: true);
  });

  group('The model reads the story', () {
    // Not used while building the local patterns, which miss every one.
    const heldOut = [
      'The courier misplaced our samples on the way to the fair. Turn this into content.',
      'Half the chairs were empty at the workshop I had prepared all month. Turn this into content.',
      'The printer sent four hundred labels in the wrong shade of green. Turn this into content.',
      'El mensajero perdió nuestras muestras antes de la feria y tuvimos que improvisar. Convierte esto en contenido.',
    ];

    for (final text in heldOut) {
      test('held out: ${text.substring(0, 34)}', () async {
        learnThree();
        final m = say(text);
        expect(storyClassOf(text), isNot('founder_setback'), reason: 'The local patterns do not settle it');
        expect(brief(text).valuesOf('presence'), isEmpty);
        final told = briefContext(ws, 'home', text);
        expect(told, contains('faceless'), reason: 'The model is told the usual ways by kind');
        expect(told, isNot(contains('invoices')), reason: 'Old stories are not sent');

        final r = await read('founder_setback');
        expect(r['ok'], isTrue);
        expect(r['reading']['used'], isTrue);
        expect('${r['theirUsualWay']}', contains('faceless'));
        expect(brief(text).valuesOf('presence'), ['faceless']);
        expect(ws.storyOfMessage('${m['id']}')!['class'], 'founder_setback');
        expect(ws.memoryItems.where((m) => m['inferred'] != true), isEmpty, reason: 'No rule was made');
        close();
        open();
        expect(brief(text).valuesOf('presence'), ['faceless'], reason: 'Kept after a reopen');
      });
    }

    test('three stories in Spanish become a pattern through their own words', () async {
      const stories = [
        'El mensajero perdió nuestras muestras antes de la feria. Hazlo en vídeo sin mostrar mi cara.',
        'La imprenta se equivocó con cuatrocientas etiquetas verdes. Hazlo en vídeo sin mostrar mi cara.',
        'Nadie vino al taller que preparé durante todo el mes. Hazlo en vídeo sin mostrar mi cara.',
      ];
      for (final s in stories) {
        say(s);
        for (var again = 0; again < 3; again++) {
          final r = await read('founder_setback', [pick('presence', 'faceless', 'sin mostrar mi cara'), pick('format', 'short_video', 'en vídeo')]);
          expect(r['reading']['choices'], 2);
        }
      }
      expect(ws.creatorStories, hasLength(3), reason: 'A repeated reading is not another story');
      expect(ws.creatorChoices, hasLength(3));
      final m = ws.memoryItems.firstWhere((m) => m['slot'].toString().contains('presence'));
      expect(m['inferred'], isTrue);
      expect(m['evidenceCount'], 3);
      expect(brief('The launch ate my weekend because the signup emails never arrived. Turn it into content.').valuesOf('presence'), ['faceless']);
    });

    test('it corrects what the local patterns stored', () async {
      final m = say('The video call with my mum dropped and the birthday cake fell over. We laughed for an hour.');
      final wrong = ws.storyOfMessage('${m['id']}');
      expect(wrong, isNotNull);
      await read('personal');
      expect(wrong!['class'], 'personal');
      say('Our launch broke the shop and I lost a day. Keep the clip of it. Make a post for X.');
      expect('${ws.creatorChoices.first['picks']}', contains('short_video'));
      await read('founder_setback', [{'dimension': 'format', 'value': 'not_stated'}]);
      expect('${ws.creatorChoices.first['picks']}', isNot(contains('short_video')));
      expect('${ws.creatorChoices.first['picks']}', contains('destination'));
      final other = say('Our pricing page confused two customers. Turn it into content.');
      await read('other');
      expect(ws.storyOfMessage('${other['id']}')!['class'], isNull);
    });

    test('only fixed values with the creator’s own words count', () async {
      say('Our app crashed and I lost a day. My cofounder says make a carousel. Should I use emojis? Do not make a thread. Make it calm.');
      final before = ws.creatorChoices.length;
      final r = await read('founder_setback', [
        pick('format', 'carousel', 'make a carousel'),
        pick('emoji', 'light', 'use emojis'),
        pick('format', 'thread', 'make a thread'),
        pick('presence', 'faceless', 'you usually hide your face'),
        pick('publish', 'now', 'Make it calm'),
        pick('tone', 'serene', 'Make it calm'),
        pick('duration', -5, 'Make it calm'),
        pick('tone', 'warm', 'Make it calm', {'only_for': 'my bank'}),
      ]);
      expect(r['reading']['choices'], 0);
      expect(r['reading']['leftOut'], hasLength(8));
      expect(ws.creatorChoices.length, before);
      expect((await read('publish_now'))['ok'], isFalse);
      expect(ws.takeReading('home', '${ws.messages('home').last['id']}', {'kind': 'publish_now'})['used'], isFalse);
      expect(ws.approvals, isEmpty);
    });

    test('it needs a creator message, learning on and nothing private', () async {
      ws.add('home', 'I think a carousel fits.', source: 'Creator manager', origin: 'openclaw', state: 'complete');
      expect((await read('founder_setback'))['reading']['used'], isFalse);
      say('Our app crashed and we lost the day. Keep this between us.');
      expect((await read('founder_setback'))['reading']['used'], isFalse);
      say('Our app crashed again and we lost the evening.');
      ws.data['learnPreferences'] = false;
      expect((await read('founder_setback'))['reading']['used'], isFalse);
      expect((await bridge.dispatch('ca_memory_save', {'category': 'fact'}, home))['ok'], isFalse);
    });

    test('a one-off stays one', () async {
      say('La imprenta se equivocó con cuatrocientas etiquetas. Solo por hoy, sin emojis.');
      await read('founder_setback', [pick('emoji', 'none', 'sin emojis')], {'once': true});
      expect(ws.creatorChoices.single['oneOff'], isTrue);
    });

    test('it never permits starting', () async {
      learnThree();
      say('Whenever I share a founder setback, prepare my private package.');
      expect(brief('Our server crashed and I lost the evening to it.').startsWithoutAsking, isTrue);
      const text = 'The courier misplaced our samples on the way to the fair.';
      say(text);
      await read('founder_setback');
      expect(brief(text).valuesOf('presence'), ['faceless'], reason: 'The style follows');
      expect(brief(text).startsWithoutAsking, isFalse, reason: 'The start does not');
    });

    test('a draft saved in English for a Spanish story is still one story', () async {
      const text = 'El mensajero perdió nuestras muestras antes de la feria. Hazlo para LinkedIn.';
      say(text);
      final args = {
        'source': 'The courier lost our samples before the fair.',
        'linkedInText': 'The courier lost our samples before the fair.',
        'reading': {'kind': 'founder_setback'},
      };
      final r = await bridge.dispatch('ca_record_draft', args, home);
      expect(r['ok'], isTrue);
      expect(r['reading']['used'], isTrue);
      expect(ws.creatorStories, hasLength(1));
      expect(ws.rows('posts').single['storyId'], ws.creatorStories.single['id']);
    });
  });

  group('Series', () {
    test('names are found, look-alikes are not', () {
      expect(seriesNamed('For my Roman Bridges series, use a calm voice', const []), 'Roman Bridges');
      expect(seriesNamed('Start a series called Shop Floor', const []), 'Shop Floor');
      expect(seriesNamed('The next Roman Bridges episode', const ['Roman Bridges']), 'Roman Bridges');
      expect(seriesNamed('We closed our series A round', const []), isNull);
      expect(seriesNamed('We watched the World Series', const []), isNull);
      expect(seriesNamed('Make the whole series shorter', const []), isNull);
    });

    test('a rule and a learned pattern stay in their series', () async {
      say('Always use plain captions in my videos.');
      say('For my Shop Floor series, always use animated captions.');
      const inside = 'Our importer crashed and I lost the evening. Make a video for the Shop Floor series.';
      const outside = 'Our importer crashed and I lost the evening. Make a video.';
      const another = 'Our importer crashed and I lost the evening. Make a video for the Night Shift series.';
      expect(brief(inside).valuesOf('captions'), ['animated']);
      expect(brief(outside).valuesOf('captions'), ['plain']);
      expect(brief(another).valuesOf('captions'), ['plain']);

      learnThree(tail: ' in my Shop Floor series');
      expect(ws.creatorChoices.where((c) => c['series'] == 'shop floor'), hasLength(3));
      expect(brief(inside).valuesOf('presence'), ['faceless']);
      expect(brief(outside).valuesOf('presence'), isEmpty, reason: 'Not learned for everything');
      expect(brief(another).valuesOf('presence'), isEmpty);
      close();
      open();
      expect(brief(inside).valuesOf('presence'), ['faceless']);
      expect(brief(outside).valuesOf('presence'), isEmpty);
    });

    test('a rule can be limited to a series by chat, with projects apart', () {
      final a = ws.create('Alpha', 'Product stories', 0), b = ws.create('Beta', 'Other stories', 0);
      final rule = ws.remember(kind: 'preference', text: 'Always use plain captions', projectId: '${a['id']}', at: at);
      ws.structureRule(rule, at: at);
      final reply = answerMemoryControl(ws, '${a['id']}/0', 'Limit the plain captions rule to the Shop Floor series', at);
      expect(reply, contains('Shop Floor series'));
      const text = 'Our importer crashed and I lost the evening. Make a video for the Shop Floor series.';
      expect(brief(text, project: '${a['id']}').valuesOf('captions'), ['plain']);
      expect(brief(text, project: '${b['id']}').valuesOf('captions'), isEmpty);
      expect(brief('Our importer crashed and I lost the evening. Make a video.', project: '${a['id']}').valuesOf('captions'), isEmpty);
    });
  });

  group('An older backup comes back', () {
    /// Puts [db] in place of the current database, as a restore does.
    void restore(File db, {String? list}) {
      ws.save();
      ws.dispose();
      for (final n in ['creator.sqlite-wal', 'creator.sqlite-shm']) {
        final f = File('${dir.path}/$n');
        if (f.existsSync()) f.deleteSync();
      }
      db.copySync('${dir.path}/creator.sqlite');
      final file = File('${dir.path}/forgotten.json');
      if (list != null) file.writeAsStringSync(list);
      open();
    }

    File backup() {
      ws.save();
      final to = '${dir.path}/older.sqlite';
      ws.db.execute('VACUUM INTO ?', [to]);
      return File(to);
    }

    const fresh = 'The launch ate my weekend because the signup emails never arrived. Turn it into content.';

    test('a forgotten pattern, confirmed or not, stays gone', () {
      learnThree();
      final face = ws.memoryItems.firstWhere((m) => '${m['slot']}'.contains('presence'));
      ws.confirmMemory('${face['id']}');
      final old = backup();
      ws.forgetMemory('${face['id']}');
      ws.forgetMemory('${ws.memoryItems.firstWhere((m) => '${m['slot']}'.contains('format'))['id']}');
      restore(old);
      expect(brief(fresh).valuesOf('presence'), isEmpty);
      expect(brief(fresh).valuesOf('format'), isEmpty);
      expect(brief(fresh).valuesOf('destination'), isNotEmpty, reason: 'The rest came back');
      ws.rebuildLearned(at: at);
      close();
      open();
      expect(brief(fresh).valuesOf('presence'), isEmpty);
    });

    test('a forgotten rule and the message behind it stay gone', () {
      final m = say('Always use plain captions in my videos.');
      final old = backup();
      ws.forgetMemory('${ws.memoryItems.first['id']}');
      restore(old);
      expect(brief('Our importer crashed and I lost the evening. Make a video.').valuesOf('captions'), isEmpty);
      expect(ws.messages('home').firstWhere((x) => x['id'] == m['id'])['noRecall'], isTrue);
      expect(ws.memoryItems.where((m) => m['status'] == 'active'), isEmpty);
    });

    test('without a readable list the creator is told', () {
      learnThree();
      final old = backup();
      restore(old, list: '[{"missing":true}]');
      expect('${ws.messages('home').last['body']}', contains('may be back'));
      final said = ws.messages('home').length;
      close();
      open();
      expect(ws.messages('home'), hasLength(said), reason: 'Told once');
      restore(old, list: '[{"n":');
      expect('${ws.messages('home').last['body']}', contains('could not be read'));
    });
  });

  group('A stored message is corrected in place', () {
    test('the wrongly heard choice is replaced, not added', () {
      learnThree();
      final m = say('Our importer crashed and I lost the evening. Make a carousel for X.');
      final story = ws.storyOfMessage('${m['id']}')!;
      final stories = ws.creatorStories.length, choices = ws.creatorChoices.length;
      expect(ws.correctMessage('home', '${m['id']}', 'Our importer crashed and I lost the evening. Make a faceless video for X.'), isTrue);
      expect(ws.creatorStories, hasLength(stories));
      expect(ws.creatorChoices, hasLength(choices));
      expect(ws.storyOfMessage('${m['id']}')!['id'], story['id']);
      final picks = '${ws.creatorChoices.firstWhere((c) => c['messageId'] == m['id'])['picks']}';
      expect(picks, contains('faceless'));
      expect(picks, isNot(contains('carousel')));
      expect(ws.memoryItems.firstWhere((m) => '${m['slot']}'.contains('presence'))['evidenceCount'], 4);
      expect(ws.creatorChoices.firstWhere((c) => c['messageId'] == m['id'])['at'], m['at'], reason: 'Dated when it was said');
    });

    test('a rule that was misheard goes and the one it replaced returns', () {
      say('Always use plain captions in my videos.');
      final m = say('Always use animated captions in my videos.');
      const text = 'Our importer crashed and I lost the evening. Make a video.';
      expect(brief(text).valuesOf('captions'), ['animated']);
      ws.correctMessage('home', '${m['id']}', 'He always uses animated captions in his videos.');
      expect(brief(text).valuesOf('captions'), ['plain']);
      expect(ws.memoryItems.where((m) => '${m['text']}'.contains('animated')), isEmpty);
      close();
      open();
      expect(brief(text).valuesOf('captions'), ['plain']);
    });

    test('a story heard twice becomes one, and learning off learns nothing new', () {
      learnThree();
      final first = '${ws.messages('home').first['body']}';
      final m = say('Our cat slept all afternoon beside the warm printer. Make a carousel.');
      final n = ws.creatorStories.length;
      ws.correctMessage('home', '${m['id']}', first);
      expect(ws.creatorStories, hasLength(n - 1));
      expect(ws.memoryItems.firstWhere((m) => '${m['slot']}'.contains('presence'))['evidenceCount'], 3);
      ws.data['learnPreferences'] = false;
      final before = ws.creatorChoices.length;
      ws.correctMessage('home', '${m['id']}', 'Our importer crashed and I lost the evening. Make a carousel.');
      expect(ws.creatorChoices.length, lessThanOrEqualTo(before));
      expect(ws.creatorChoices.where((c) => c['messageId'] == m['id']), isEmpty);
      expect(ws.correctMessage('home', '${m['id']}', ''), isFalse);
    });
  });

  group('Short requests change only their target', () {
    late Data p;
    late Map<String, dynamic> untouched;
    Future<Data> revise(String channel, Map<String, dynamic> more) async {
      final args = {'postId': p['id'], 'channel': channel, 'baseVersion': (p[channel] as List).length, ...more};
      final out = await bridge.dispatch('ca_revise_draft', args, home);
      return out['ok'] == true ? verifySaved('ca_revise_draft', args, out, posts: ws.rows('posts'), sources: (_) => const [], probe: (_) async => const {}) : out;
    }

    Map<String, dynamic> rest() => {
      for (final c in ['LinkedIn', 'Instagram']) c: '${p[c]}|${ws.draftReview(p, c)}|${ws.draftStatus(p, c)}|${ws.draftFiles(p, c)}',
      'source': p['source'],
    };

    setUp(() async {
      say('We cut setup from 8 steps to 3. Make it for X, LinkedIn and Instagram.');
      final r = await bridge.dispatch('ca_record_draft', {
        'source': 'We cut setup from 8 steps to 3.',
        'xText': 'Setup took 8 steps. Now 3. Try it today!',
        'linkedInText': 'We removed five steps from setup.',
        'drafts': [{'channel': 'Instagram', 'text': '8 steps to 3.'}],
      }, home);
      p = ws.rows('posts').firstWhere((x) => x['id'] == r['postId']);
      for (final c in ['X', 'LinkedIn', 'Instagram']) {
        ws.reviewDraft(p, c, keep: true);
      }
      untouched = rest();
    });

    test('"less promotional" and "no call to action"', () async {
      say('Make the X one less promotional.');
      expect((await revise('X', {'text': 'Setup took 8 steps. Now 3. Try it.'}))['ok'], isTrue);
      say('No call to action on the X post.');
      expect((await revise('X', {'text': 'Setup took 8 steps. Now 3.'}))['version'], 3);
      expect(rest(), untouched);
      expect(ws.draftReview(p, 'X'), 'changed');
      final picks = '${[for (final c in ws.creatorChoices) c['picks']]}';
      expect(picks, contains('less_promotional'));
      expect(picks, contains('call_to_action'));
      expect(ws.memoryItems.where((m) => m['status'] == 'active'), isEmpty, reason: 'One story sets no lasting preference');
    });

    test('"revert"', () async {
      await revise('X', {'text': 'Three steps.'});
      say('Revert the X one.');
      final back = await revise('X', {'restoreVersion': 1});
      expect(back['ok'], isTrue, reason: '$back');
      expect((p['X'] as List).last, 'Setup took 8 steps. Now 3. Try it today!');
      expect(p['X'], hasLength(3), reason: 'The version in between is kept');
      expect((await revise('X', {'restoreVersion': 9}))['ok'], isFalse);
      expect(rest(), untouched);
      close();
      open();
      p = ws.rows('posts').firstWhere((x) => x['id'] == p['id']);
      expect(p['X'], hasLength(3));
    });

    test('"use the other account"', () async {
      final rule = ws.remember(kind: 'preference', text: 'Always use the company voice on X', account: '@company', at: at);
      ws.structureRule(rule, at: at);
      ws.remember(kind: 'preference', text: 'Always use no emojis on X', account: '@founder', at: at);
      expect((await revise('X', {'account': '@rival'}))['ok'], isFalse, reason: 'Nobody named that account');
      say('Use the other account for X.');
      final r = await revise('X', {'account': '@company'});
      expect(r['ok'], isTrue, reason: '$r');
      expect('${r['thisAccountsStyle']}', contains('company'));
      expect('${r['thisAccountsStyle']}', isNot(contains('emoji')), reason: 'Voices are not mixed');
      expect(ws.draftStatus(p, 'X'), contains('@company'));
      expect(ws.draftReview(p, 'X'), 'changed', reason: 'The review was for the first account');
      expect(p['X'], hasLength(1), reason: 'No words changed');
      expect(rest(), untouched);
      expect(ws.approvals, isEmpty);
    });

    test('"skip this week"', () async {
      await revise('X', {'remindAt': at.add(const Duration(days: 1)).toIso8601String()});
      ws.remindDraft(p, 'LinkedIn', at.add(const Duration(days: 1)));
      final linked = ws.draftStatus(p, 'LinkedIn');
      say('Skip this week for X.');
      final until = at.add(const Duration(days: 6));
      expect((await revise('X', {'skipUntil': until.toIso8601String()}))['status'], startsWith('Skipped until'));
      expect(ws.draftStatus(p, 'LinkedIn'), linked);
      at = at.add(const Duration(days: 2));
      expect(ws.remindDraftsDue(at), isTrue);
      expect(ws.messages('home').where((m) => '${m['body']}'.contains('about your X draft')), isEmpty);
      at = until.add(const Duration(days: 1));
      expect(ws.draftStatus(p, 'X'), startsWith('Kept'), reason: 'It is back the week after');
      expect(p['X'], hasLength(1));
    });
  });

  group('Setup answers and results', () {
    const text = 'We cut setup from 8 steps to 3. Make a post for X and LinkedIn.';

    test('setup answers become rules, and a newer rule from chat wins', () {
      ws.applyInterviewProfile({'xVoice': 'Short posts, no hashtags', 'linkedinTone': 'Warm, first person', 'private': 'Acme', 'audience': 'Founders'});
      Object? on(String d, String place) => brief(text).choices.where((c) => c.dimension == d && c.destination == place).firstOrNull?.value;
      expect(on('hashtags', 'x'), 'none');
      expect(on('hashtags', 'linkedin'), isNull);
      expect(on('perspective', 'linkedin'), 'first_person');
      expect(brief(text).choices.firstWhere((c) => c.dimension == 'hashtags').source, ChoiceSource.explicitRule);
      final n = ws.memoryItems.length;
      say('From now on use some hashtags on X.');
      ws.applyInterviewProfile(Map.of(ws.profile));
      expect(ws.memoryItems.length, n + 1, reason: 'The same answer is not read twice');
      ws.applyInterviewProfile({'linkedinTone': 'Direct'});
      expect(on('perspective', 'linkedin'), isNull);
      expect(on('tone', 'linkedin'), 'direct');
      ws.applyInterviewProfile({'linkedinTone': ''});
      expect(on('tone', 'linkedin'), isNull);
    });

    test('answers given before this version are read once, unless refused', () {
      ws.profile
        ..['xVoice'] = 'No hashtags'
        ..['provenance'] = {'xVoice': 'creator-confirmed'};
      ws.data['learnFromEarlier'] = false;
      ws.learnFromHistory();
      expect(ws.memoryItems, isEmpty);
      ws.data['learnFromEarlier'] = true;
      ws.learnFromHistory();
      ws.learnFromHistory(force: true);
      expect(ws.memoryItems, hasLength(1));
    });

    test('a strong or weak result is shown but changes no choice', () {
      learnThree();
      const fresh = 'The launch ate my weekend because the signup emails never arrived. Turn it into content.';
      final before = [for (final c in brief(fresh).choices) '${c.dimension}=${c.value}|${c.source}'];
      at = DateTime(2026, 5, 1);
      void posted(String title, String format, int count, {bool imported = false}) {
        final r = ws.trackRelease(title: title, channel: 'YouTube', account: '@me', format: format, published: DateTime(2026, 4, 1), asOf: at);
        ws.observeRelease(r, observed: DateTime(2026, 4, 2), count: count, asOf: at, imported: imported);
      }

      posted('Imported short', 'Short video', 90000, imported: true);
      final format = ws.memoryItems.firstWhere((m) => '${m['slot']}'.contains('format'));
      expect(ws.resultNote(format), isNull, reason: 'An import is not a checked reading');
      posted('Faceless short', 'Short video', 3);
      posted('Carousel hit', 'Carousel', 50000);
      ws.rebuildLearned(at: at);
      expect([for (final c in brief(fresh).choices) '${c.dimension}=${c.value}|${c.source}'], before);
      expect(ws.resultNote(format), contains('3 views'));
      expect('${ws.explainMemory('${format['id']}', at: at)['summary']}', contains('Your preference stays'));
      expect(format['evidenceCount'], 3);
    });
  });
}
