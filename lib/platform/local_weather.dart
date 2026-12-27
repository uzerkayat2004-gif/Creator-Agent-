import 'dart:convert';
import 'dart:io';

import '../ui/live_sky.dart';
import '../data/workspace.dart';

/// Weather for a city the creator picks. Only the city's coordinates are sent.
extension LocalWeather on Workspace {
  Data? get place => data['skyPlace'] is Map ? data['skyPlace'] as Data : null;
  Data? get weather => data['skyWeather'] is Map ? data['skyWeather'] as Data : null;

  double? get _lat => (place?['lat'] as num?)?.toDouble();
  double? get _lon => (place?['lon'] as num?)?.toDouble();

  (DateTime, DateTime)? sunToday([DateTime? at]) =>
      _lat == null ? null : sunTimes(at ?? DateTime.now(), _lat!, _lon!);

  /// Height of the sun now, or of the pinned sky, and whether it is rising.
  (double, bool) sunNow([DateTime? at]) {
    final time = at ?? DateTime.now();
    return switch (skyMode) {
      'dawn' => (2.0, true),
      'day' || 'morning' => (15.0, true),
      'afternoon' => (46.0, false),
      'dusk' => (-3.0, false),
      'night' => (-30.0, false),
      _ => _lat == null
          ? (clockElevation(time), time.hour < 12)
          : (
              sunElevation(time, _lat!, _lon!),
              sunElevation(time.add(const Duration(minutes: 5)), _lat!, _lon!) >
                  sunElevation(time, _lat!, _lon!),
            ),
    };
  }

  /// Dark surfaces start at sunset and end shortly before sunrise.
  bool darkSky([DateTime? at]) {
    final (elevation, rising) = sunNow(at);
    return elevation < (rising ? -3 : -.8);
  }

  /// Points the shared sky at this moment, place and weather.
  void aimSky([DateTime? at]) {
    final time = at ?? DateTime.now();
    final w = weather;
    final fresh = w != null &&
        time.difference(DateTime.tryParse(w['at'].toString()) ?? DateTime(2000)).inHours.abs() < 4;
    final (elevation, rising) = sunNow(time);
    double read(String key, double fallback) =>
        fresh && w[key] is num ? (w[key] as num).toDouble() : fallback;
    final code = read('code', 1).toInt();
    liveSky.set(
      elevation: elevation,
      rising: rising,
      clouds: read('cloud', 42) / 100,
      haze: code == 45 || code == 48 ? .9 : (read('humidity', 45) / 100 * .5),
      wind: (read('wind', 9) / 40).clamp(.1, 1),
      seed: time.year * 366 + time.month * 31 + time.day,
    );
  }

  bool get weatherDue {
    if (place == null) return false;
    final at = DateTime.tryParse(weather?['at']?.toString() ?? '');
    return at == null || DateTime.now().difference(at).inMinutes >= 30;
  }

  Future<void> refreshWeather() async {
    if (_lat == null) return;
    final asked = place;
    final res = await _get(Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': _lat!.toStringAsFixed(2),
      'longitude': _lon!.toStringAsFixed(2),
      'current':
          'temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,cloud_cover,wind_speed_10m',
    }));
    final c = res?['current'];
    // The city may have changed while this request was running.
    if (c is! Map || !identical(asked, place)) return;
    data['skyWeather'] = <String, dynamic>{
      'temp': c['temperature_2m'],
      'feels': c['apparent_temperature'],
      'humidity': c['relative_humidity_2m'],
      'code': c['weather_code'],
      'cloud': c['cloud_cover'],
      'wind': c['wind_speed_10m'],
      'at': now(),
    };
    save();
  }

  void setPlace(Data? value) {
    if (value == null) {
      data.remove('skyPlace');
    } else {
      data['skyPlace'] = value;
    }
    data.remove('skyWeather');
    save();
  }

  static Future<List<Data>?> searchCities(String name) async {
    final res = await _get(Uri.https('geocoding-api.open-meteo.com', '/v1/search', {
      'name': name.trim(),
      'count': '6',
    }));
    if (res == null) return null;
    return [
      for (final r in (res['results'] as List? ?? const []).whereType<Map>())
        <String, dynamic>{
          'name': r['name'].toString(),
          'region': [r['admin1'], r['country']].whereType<String>().toSet().join(', '),
          'country': r['country_code']?.toString() ?? '',
          'lat': r['latitude'],
          'lon': r['longitude'],
        },
    ];
  }

  static Future<Map?> _get(Uri uri) async {
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final res = await (await http.getUrl(uri)).close().timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return null;
      final body = await utf8.decodeStream(res).timeout(const Duration(seconds: 12));
      final out = jsonDecode(body);
      return out is Map ? out : null;
    } catch (_) {
      return null;
    } finally {
      http.close(force: true);
    }
  }
}

String weatherName(Object? code) => switch (code) {
  0 => 'Clear',
  1 => 'Fair',
  2 => 'Clouds',
  3 => 'Overcast',
  45 || 48 => 'Fog',
  51 || 53 || 55 || 56 || 57 => 'Drizzle',
  61 || 63 || 65 || 66 || 67 || 80 || 81 || 82 => 'Rain',
  71 || 73 || 75 || 77 || 85 || 86 => 'Snow',
  95 || 96 || 99 => 'Storm',
  _ => 'Now',
};
