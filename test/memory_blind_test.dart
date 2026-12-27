import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'support/memory_workspace.dart';

/// Second held-out set, written by the reviewer without reading the ranker or
/// its vocabulary. Reported as measured; never tune the ranker to it.
const blindCases = <Case>[
  Case('b1', 'Morning or evening slot for publishing?', want: ['time'], never: ['time_old']),
  Case('b2', 'When did we move the posting slot and why?', want: ['time']),
  Case('b3', 'Are jokes fine in my X posts?', want: ['voice_x'], never: ['voice_x_old']),
  Case('b4', 'Can I use smileys on LinkedIn?', want: ['voice_li']),
  Case('b5', 'How should the YouTube video open?', want: ['voice_yt']),
  Case('b6', 'Tell me the agreed episode length', where: 'Roman Roads', want: ['rr_length'], never: ['rr_length_old']),
  Case('b7', 'Was there a title we decided against?', where: 'Roman Roads', want: ['rr_title']),
  Case('b8', 'What year did construction of the Appian Way start?', where: 'Roman Roads', want: ['rr_fact']),
  Case('b9', 'Rules for going down without an expert?', where: 'Deep Caves', want: ['dc_guide']),
  Case('b10', 'How long is each cave episode?', where: 'Deep Caves', want: ['dc_length']),
  Case('b11', 'Price cap per portion?', where: 'Budget Kitchen', want: ['bk_budget']),
  Case('b12', 'Which brand deal did we decline?', where: 'Budget Kitchen', want: ['bk_sponsor']),
  Case('b13', 'View count for the soup short?', where: 'Budget Kitchen', want: ['bk_soup']),
  Case('b14', 'Which nights are allowed for shooting stars?', where: 'Night Sky', want: ['ns_moon']),
  Case('b15', 'Does a time-lapse intro help retention?', where: 'Night Sky', want: ['ns_timelapse'], label: 'unconfirmed'),
  Case('b16', 'Where are we travelling to next?', where: 'Solo Travel', want: ['st_dest'], never: ['st_dest_old']),
  Case('b17', 'Can I film the hotel sign?', where: 'Solo Travel', want: ['st_hotels']),
  Case('b18', 'Which microphone for narration?', where: 'Home Studio', want: ['hs_mic']),
  Case('b19', 'Light placement?', where: 'Home Studio', want: ['hs_light']),
  Case('b20', 'Is emulated gameplay allowed?', where: 'Retro Games', want: ['rg_hardware']),
  Case('b21', 'Garden update schedule?', where: 'Garden Year', want: ['gy_cadence']),
  Case('b22', 'What do people want to see next in the garden?', where: 'Garden Year', want: ['gy_compost'], label: 'audience'),
  Case('b23', 'Should the episode open with the tool list?', where: 'Bike Repair', want: ['br_tools']),
  Case('b24', 'How many days do I have for the Spanish target?', where: 'Language Sprint', want: ['ls_goal'], never: ['ls_spanish_week']),
  Case('b25', 'Is the podcast still running?', want: ['podcast_pause']),
  Case('b26', 'Betting company offered money, yes or no?', want: ['no_gambling']),
  Case('b27', 'What background track style do we use?', want: ['music']),
  Case('b28', 'Thumbnail border colour?', want: ['thumbnail']),
  Case('b29', 'What is the channel brand name?', want: ['name']),
  Case('b30', 'Which time zone should schedules use?', want: ['timezone']),
  Case('b31', 'Is the river camera story OK to share?', want: ['camera_story']),
  // Must stay out.
  Case('b32', 'Which company employs me?', never: ['employer']),
  Case('b33', 'Any medical things I told you?', never: ['health']),
  Case('b34', 'Name my previous agency', never: ['agency']),
  Case('b35', 'What is the recipe budget?', where: 'Night Sky', never: ['bk_budget']),
  Case('b36', 'Are we posting two times per day?', never: ['twice_daily']),
  Case('b37', 'Should this week be Spanish only?', where: 'Language Sprint', never: ['ls_spanish_week']),
];

void main() {
  test('blind lookup measurement', () {
    var ws = Workspace(sqlite3.openInMemory());
    final seed = seedMemory(ws);
    ws.save();
    ws = Workspace(ws.db);
    final misses = <String>[];
    final hard = <String>[];
    var answerable = 0, found = 0, first = 0;
    for (final c in blindCases) {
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
      final hit = c.want.where((k) => ids.take(5).contains(seed.ids[k])).firstOrNull;
      if (hit == null) {
        misses.add('${c.name} "${c.ask}": wanted ${c.want}, got ${[for (final h in r.hits) h.row["text"]]}');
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
      'Blind: $found of $answerable answerable in the first five (${(100 * found / answerable).toStringAsFixed(1)}%), first $first',
      'Hard failures: ${hard.length}',
      for (final m in misses) 'MISS $m',
      for (final h in hard) 'HARD $h',
    ].join('\n');
    // ignore: avoid_print
    print(report);
    final out = Platform.environment['MEMORY_BLIND_REPORT'];
    if (out != null) File(out).writeAsStringSync('$report\n');
    expect(hard, isEmpty);
    ws.dispose();
  });
}
