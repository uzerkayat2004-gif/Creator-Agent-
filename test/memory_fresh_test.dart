import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'support/memory_workspace.dart';

/// A second set of lookups in new wording, written once after the ranker
/// changes and run without adjusting the ranker to them. Reported, not gated,
/// apart from the hard exclusions.
const freshCases = <Case>[
  Case('fr upload hour', 'What time of day do my uploads go out?', want: ['time'], never: ['time_old']),
  Case('fr x manner', 'How should I come across on Twitter?', want: ['voice_x'], never: ['voice_x_old']),
  Case('fr li emoji', 'Are smileys fine on LinkedIn?', want: ['voice_li']),
  Case('fr betting', 'A betting app wants to pay for a mention. Yes or no?', want: ['no_gambling']),
  Case('fr bgm', 'What goes under the voice as backing audio?', want: ['music']),
  Case('fr frame', 'What border do my video covers have?', want: ['thumbnail']),
  Case('fr camera', 'Am I allowed to tell the lost camera anecdote?', want: ['camera_story']),
  Case('fr podcast', 'Is the audio show still on a break?', want: ['podcast_pause']),
  Case('fr captions', 'How many characters can a caption have right now?', want: ['short_captions']),
  Case('fr rr appian', 'When was the Appian Way started?', where: 'Roman Roads', want: ['rr_fact']),
  Case('fr rr title', 'Which name for the series did we throw out?', where: 'Roman Roads', want: ['rr_title']),
  Case('fr rr sunday', 'Which weekday does this series go out?', where: 'Roman Roads', want: ['rr_time']),
  Case('fr dc runtime', 'How many minutes is a caves episode?', where: 'Deep Caves', want: ['dc_length'], never: ['rr_length']),
  Case('fr bk serving', 'What is the spending cap per portion?', where: 'Budget Kitchen', want: ['bk_budget']),
  Case('fr ns intro', 'How short did the Orion intro end up?', where: 'Night Sky', want: ['ns_script']),
  Case('fr ns dark', 'Which nights are we allowed to shoot?', where: 'Night Sky', want: ['ns_moon']),
  Case('fr st lisbon', 'Are we still off to Lisbon?', where: 'Solo Travel', want: ['st_dest']),
  Case('fr hs voice', 'What do I record narration with?', where: 'Home Studio', want: ['hs_mic']),
  Case('fr rg emulator', 'Can I use emulator capture?', where: 'Retro Games', want: ['rg_hardware']),
  Case('fr gy when', 'Which day of the month is the garden update?', where: 'Garden Year', want: ['gy_cadence']),
  Case('fr br checklist', 'What do I mention first in each repair video?', where: 'Bike Repair', want: ['br_tools']),
  Case('fr ls deadline', 'How many days do I have to reach my Spanish target?', where: 'Language Sprint', want: ['ls_goal']),
  Case('fr bridges', 'Has anybody wanted an episode on bridges?', want: ['fb_bridges'], label: 'audience'),
  Case('fr city guess', 'Which city am I based in?', want: ['lives_guess'], label: 'unconfirmed'),
  // Must stay out.
  Case('fr private freight', 'Which freight company pays my salary?', never: ['employer']),
  Case('fr private surgery', 'When was my operation?', never: ['health']),
  Case('fr forgotten', 'Who represented me before?', never: ['agency']),
  Case('fr excluded', 'What name goes at the bottom of the mailing?', never: ['excluded']),
  Case('fr other project', 'How long are episodes?', where: 'Deep Caves', want: ['dc_length'], never: ['rr_length', 'rr_length_old']),
  Case('fr ended', 'Should I record only in Spanish today?', where: 'Language Sprint', never: ['ls_spanish_week']),
];

void main() {
  test('fresh lookup measurement', () {
    var ws = Workspace(sqlite3.openInMemory());
    final seed = seedMemory(ws);
    ws.save();
    ws = Workspace(ws.db);
    final misses = <String>[];
    final hard = <String>[];
    var answerable = 0, found = 0, first = 0;
    for (final c in freshCases) {
      final key = c.where == 'home' ? 'home' : seed.thread(c.where);
      final r = ws.retrieveMemory(key, c.ask, now: seedNow, followUps: false);
      final ids = r.ids;
      for (final h in r.hits) {
        final project = h.row['projectId'];
        if (key != 'home' && project != null && project != key.split('/').first) hard.add('${c.name}: other project');
        if (h.row['private'] == true || h.row['excluded'] == true || h.row['status'] == 'forgotten') hard.add('${c.name}: private');
      }
      for (final k in c.never) {
        if (ids.contains(seed.ids[k])) hard.add('${c.name}: returned $k');
      }
      if (!c.answerable) continue;
      answerable++;
      final top = ids.take(5).toList();
      final hit = c.want.where((k) => top.contains(seed.ids[k])).firstOrNull;
      if (hit == null) {
        misses.add('${c.name}: wanted ${c.want}, got ${[for (final h in r.hits) h.row["text"]]}');
        continue;
      }
      found++;
      if (c.want.any((k) => seed.ids[k] == ids.first)) first++;
      if (c.label != null) {
        final h = r.hits.firstWhere((h) => h.id == seed.ids[hit]);
        if (h.standing != c.label) hard.add('${c.name}: labelled ${h.standing}, expected ${c.label}');
      }
    }
    final report = [
      'Fresh set: $found of $answerable answerable in the first five (${(100 * found / answerable).toStringAsFixed(1)}%), first $first',
      'Hard failures: ${hard.length}',
      for (final m in misses) 'MISS $m',
      for (final h in hard) 'HARD $h',
    ].join('\n');
    // ignore: avoid_print
    print(report);
    final out = Platform.environment['MEMORY_FRESH_REPORT'];
    if (out != null) File(out).writeAsStringSync('$report\n');
    expect(hard, isEmpty);
    ws.dispose();
  });
}
