import 'package:creator_agent/live_sky.dart';
import 'package:creator_agent/local_weather.dart';
import 'package:creator_agent/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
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
}
