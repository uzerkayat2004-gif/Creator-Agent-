import 'package:creator_agent/ui/live_sky.dart';
import 'package:creator_agent/platform/local_weather.dart';
import 'package:creator_agent/ui/reply_layout.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('replies split into messages and one titled card without losing text', () {
    final short = splitReply('Yes, that works.');
    expect(short.single.card, isFalse);
    final parts = splitReply(
      'Here is the plan.\n\n## Week **one** for clip_name\n\n### Posts\n- One\n- Two\n\n```\na\n\nb\n```\n\nShall I start?',
    );
    expect(parts.map((p) => p.card), [false, true, false]);
    expect(parts[1].title, 'Week **one** for clip_name');
    expect(parts[1].text, contains('a\n\nb'));
    expect(parts.last.text, 'Shall I start?');
  });

  test('sun height and sunset match a real place', () {
    // Surat, 26 Dec 2026: sunset 18:04 IST, which is 12:34 UTC.
    final times = sunTimes(DateTime.utc(2026, 12, 26), 21.17, 72.83)!;
    final set = times.$2.toUtc();
    expect(set.hour * 60 + set.minute, closeTo(12 * 60 + 34, 3));
    expect(sunElevation(set, 21.17, 72.83), closeTo(-.8, .3));
    expect(sunTimes(DateTime.utc(2026, 12, 26), 80, 20), isNull);
  });

  test('day and night follow the chosen city and pinned modes', () {
    final ws = Workspace(sqlite3.openInMemory());
    addTearDown(ws.dispose);
    ws.setPlace(<String, dynamic>{'name': 'Surat', 'country': 'IN', 'lat': 21.17, 'lon': 72.83});
    expect(ws.resolveSkyPhase(DateTime.utc(2026, 12, 26, 5)), 'morning');
    expect(ws.resolveSkyPhase(DateTime.utc(2026, 12, 26, 12, 30)), 'dusk');
    expect(ws.resolveSkyPhase(DateTime.utc(2026, 12, 26, 15)), 'night');
    expect(ws.weatherDue, isTrue);
    ws.skyMode = 'morning';
    expect(ws.resolveSkyPhase(DateTime.utc(2026, 12, 26, 15)), 'morning');
    ws.aimSky();
    expect(liveSky.elevation, greaterThan(10));
    ws.setPlace(null);
    expect(ws.weatherDue, isFalse);
  });

  test('Surfaces turn dark at sunset and light again at sunrise', () {
    final ws = Workspace(sqlite3.openInMemory());
    addTearDown(ws.dispose);
    expect(ws.darkSky(DateTime(2026, 12, 26, 17)), isFalse);
    expect(ws.darkSky(DateTime(2026, 12, 26, 19)), isTrue);
    expect(ws.darkSky(DateTime(2026, 12, 26, 2)), isTrue);
    expect(ws.darkSky(DateTime(2026, 12, 26, 7)), isFalse);
    ws.skyMode = 'dusk';
    expect(ws.darkSky(), isTrue);
    ws.skyMode = 'dawn';
    expect(ws.darkSky(), isFalse);
  });
}
