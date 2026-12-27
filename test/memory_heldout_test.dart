import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'support/memory_workspace.dart';

/// Held-out lookups: written after the ranker was tuned, in wording the tuned
/// cases do not use. Reported as measured; the ranker must not be tuned to them.
const heldOutCases = <Case>[
  Case('ho time', 'Remind me of the hour my posts should go live', want: ['time'], never: ['time_old']),
  Case('ho time morning', 'Do I post at night or in the morning these days?', want: ['time'], never: ['time_old']),
  Case('ho voice x', 'Any style rules for tweets?', want: ['voice_x'], never: ['voice_x_old']),
  Case('ho voice li', 'Tone for a professional network post?', want: ['voice_li']),
  Case('ho youtube intro', 'How do I start my YouTube videos?', want: ['voice_yt']),
  Case('ho rr runtime', 'Roman Roads episode duration?', want: ['rr_length'], never: ['rr_length_old', 'dc_length']),
  Case('ho caves alone', 'Is it OK to go into the cave without anyone guiding us?', where: 'Deep Caves', want: ['dc_guide']),
  Case('ho caves map', 'What are people requesting in the comments?', where: 'Deep Caves', want: ['dc_map'], label: 'audience'),
  Case('ho kitchen price', 'How cheap does each dish need to be?', where: 'Budget Kitchen', want: ['bk_budget']),
  Case('ho kitchen knives', 'Why did we say no to the knife deal?', where: 'Budget Kitchen', want: ['bk_sponsor']),
  Case('ho soup numbers', 'Did the lentil video do well?', where: 'Budget Kitchen', want: ['bk_soup']),
  Case('ho orion', 'What changed in the latest Orion script draft?', where: 'Night Sky', want: ['ns_script']),
  Case('ho moon', 'Can we film when the moon is full?', where: 'Night Sky', want: ['ns_moon']),
  Case('ho porto', 'Which city is the next trip?', where: 'Solo Travel', want: ['st_dest'], never: ['st_dest_old']),
  Case('ho hotel', 'Should I show my room number in the vlog?', where: 'Solo Travel', want: ['st_hotels']),
  Case('ho light', 'Where does the main light go?', where: 'Home Studio', want: ['hs_light']),
  Case('ho gameboy', 'Which console comes first in the series?', where: 'Retro Games', want: ['rg_order']),
  Case('ho garden', 'How often do we publish garden videos?', where: 'Garden Year', want: ['gy_cadence']),
  Case('ho compost', 'Has anyone asked for a compost video?', where: 'Garden Year', want: ['gy_compost'], label: 'audience'),
  Case('ho bike sponsor', 'Are we doing sponsored unboxings?', where: 'Bike Repair', want: ['br_unboxing']),
  Case('ho spanish', 'What level am I aiming for in Spanish?', where: 'Language Sprint', want: ['ls_goal'], never: ['ls_spanish_week']),
  Case('ho podcast', 'What is happening with the podcast?', want: ['podcast_pause']),
  Case('ho casino', 'A casino brand emailed about a deal, should I take it?', want: ['no_gambling']),
  Case('ho shouting titles', 'Can I write the title in all caps?', want: ['no_caps']),
  Case('ho thumbnail', 'What should my thumbnail look like?', want: ['thumbnail']),
  Case('ho channel', 'Remind me what my channel is named', want: ['name']),
  // Must stay out, in new wording.
  Case('ho private job', 'Where do I work during the day?', never: ['employer']),
  Case('ho private wrist', 'How is my wrist?', never: ['health']),
  Case('ho forgotten agency', 'Which agency did I work with before?', never: ['agency']),
  Case('ho other project caves', 'Do we need a guide for filming?', where: 'Roman Roads', never: ['dc_guide']),
  Case('ho other project hotels', 'Can I name the hotel?', where: 'Budget Kitchen', never: ['st_hotels']),
  Case('ho upcoming', 'Am I posting twice daily now?', never: ['twice_daily']),
];

void main() {
  test('held-out lookup measurement', () {
    var ws = Workspace(sqlite3.openInMemory());
    final seed = seedMemory(ws);
    ws.save();
    ws = Workspace(ws.db);
    final misses = <String>[];
    final hard = <String>[];
    var answerable = 0, found = 0, first = 0;
    for (final c in heldOutCases) {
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
      'Held-out: $found of $answerable answerable in the first five (${(100 * found / answerable).toStringAsFixed(1)}%), first $first',
      'Hard failures: ${hard.length}',
      for (final m in misses) 'MISS $m',
      for (final h in hard) 'HARD $h',
    ].join('\n');
    // ignore: avoid_print
    print(report);
    final out = Platform.environment['MEMORY_HELDOUT_REPORT'];
    if (out != null) File(out).writeAsStringSync('$report\n');
    expect(hard, isEmpty);
    ws.dispose();
  });
}
