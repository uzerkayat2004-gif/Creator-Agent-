import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

const _rad = math.pi / 180;

/// Declination in radians and equation of time in minutes for a UTC instant.
(double, double) _sun(DateTime utc) {
  final start = DateTime.utc(utc.year);
  final g = 2 * math.pi / 365 * (utc.difference(start).inMinutes / 1440);
  final eq = 229.18 *
      (.000075 + .001868 * math.cos(g) - .032077 * math.sin(g) -
          .014615 * math.cos(2 * g) - .040849 * math.sin(2 * g));
  final dec = .006918 - .399912 * math.cos(g) + .070257 * math.sin(g) -
      .006758 * math.cos(2 * g) + .000907 * math.sin(2 * g) -
      .002697 * math.cos(3 * g) + .00148 * math.sin(3 * g);
  return (dec, eq);
}

/// Height of the sun above the horizon in degrees at a real place.
double sunElevation(DateTime at, double lat, double lon) {
  final utc = at.toUtc();
  final (dec, eq) = _sun(utc);
  final minutes = utc.hour * 60 + utc.minute + utc.second / 60 + eq + 4 * lon;
  final hour = (minutes / 4 - 180) * _rad;
  final up = math.sin(lat * _rad) * math.sin(dec) +
      math.cos(lat * _rad) * math.cos(dec) * math.cos(hour);
  return math.asin(up.clamp(-1.0, 1.0)) / _rad;
}

/// Today's sunrise and sunset in local time, or null near the poles.
(DateTime, DateTime)? sunTimes(DateTime day, double lat, double lon) {
  final noon = DateTime(day.year, day.month, day.day, 12).toUtc();
  final (dec, eq) = _sun(noon);
  final c = math.cos(90.833 * _rad) / (math.cos(lat * _rad) * math.cos(dec)) -
      math.tan(lat * _rad) * math.tan(dec);
  if (c.abs() > 1) return null;
  final half = math.acos(c) / _rad * 4;
  final transit = 720 - 4 * lon - eq;
  // Solar noon nearest to the caller's local noon keeps their calendar day.
  var base = DateTime.utc(noon.year, noon.month, noon.day);
  final away = base.add(Duration(minutes: transit.round())).difference(noon).inMinutes;
  base = base.add(Duration(days: -(away / 1440).round()));
  DateTime at(double minutes) =>
      base.add(Duration(seconds: (minutes * 60).round())).toLocal();
  return (at(transit - half), at(transit + half));
}

/// Sun height for a clock time when no place is set.
double clockElevation(DateTime at) {
  const points = [
    (0.0, -45.0), (4.5, -14.0), (5.5, -5.0), (6.5, 3.0), (9.0, 26.0),
    (12.5, 48.0), (16.0, 24.0), (17.5, 7.0), (18.5, 0.0), (19.5, -7.0),
    (21.0, -18.0), (24.0, -45.0),
  ];
  final h = at.hour + at.minute / 60;
  for (var i = 1; i < points.length; i++) {
    final (h0, e0) = points[i - 1];
    final (h1, e1) = points[i];
    if (h <= h1) return e0 + (e1 - e0) * (h - h0) / (h1 - h0);
  }
  return -45;
}

/// One look of the sky: gradient, cloud light and shadow, and the sun's glow.
class _Tone {
  const _Tone(this.at, this.top, this.mid, this.low, this.lit, this.shade, this.glow, this.sun);
  final double at;
  final int top, mid, low, lit, shade, glow;
  final double sun;
}

/// Falling sun: deep blue over violet over a red horizon.
const _evening = [
  _Tone(-18, 0xFF0C1630, 0xFF1A2A4E, 0xFF34406A, 0xFF4A5C8C, 0xFF0C1530, 0xFF4C5288, .16),
  _Tone(-9, 0xFF1A2C4E, 0xFF3A4470, 0xFF6E5672, 0xFF6C6A94, 0xFF1C2A4A, 0xFFB06A78, .34),
  _Tone(-3, 0xFF33587C, 0xFF666A9C, 0xFFA8636C, 0xFF8E86AC, 0xFF3C5078, 0xFFD27A70, .50),
  _Tone(0, 0xFF44678F, 0xFF8583AC, 0xFFD48C80, 0xFFC9A3AC, 0xFF5A6A94, 0xFFF0A07C, .62),
  _Tone(8, 0xFF5A80AE, 0xFFA8AEC6, 0xFFF0CFA8, 0xFFF6DEC4, 0xFF8490AC, 0xFFFFD49C, .66),
  _Tone(24, 0xFF5B86B8, 0xFF92B2D4, 0xFFF3EBDA, 0xFFFBF6EA, 0xFF8799B0, 0xFFFFEFCC, .44),
  _Tone(60, 0xFF4A7CB8, 0xFF86AEDA, 0xFFE6EFF4, 0xFFFFFFFF, 0xFF86A0BE, 0xFFFFFFFF, .34),
];

/// Rising sun: soft pink and gold, clearing to pale blue.
const _morning = [
  _Tone(-18, 0xFF0C1630, 0xFF1A2A4E, 0xFF34406A, 0xFF4A5C8C, 0xFF0C1530, 0xFF4C5288, .16),
  _Tone(-9, 0xFF14203A, 0xFF2B3A5E, 0xFF5D5878, 0xFF56587E, 0xFF17223A, 0xFFB57C8E, .32),
  _Tone(-4, 0xFF2B3E63, 0xFF66698F, 0xFFC38F94, 0xFFB08FA4, 0xFF38456A, 0xFFF0A184, .62),
  _Tone(0, 0xFF48638F, 0xFF9995B2, 0xFFF1BFA0, 0xFFF2CBBE, 0xFF68739C, 0xFFFFC996, .70),
  _Tone(8, 0xFF5F82B0, 0xFFA5B4CB, 0xFFF4DEC2, 0xFFF8E8D8, 0xFF8291AD, 0xFFFFE0B2, .62),
  _Tone(24, 0xFF6488B5, 0xFF9CB7D5, 0xFFF6F1E4, 0xFFFBF8F0, 0xFF8B9BB0, 0xFFFFF4DC, .42),
  _Tone(60, 0xFF5A85BC, 0xFF94B6DC, 0xFFEFF3F2, 0xFFFFFFFF, 0xFF8FA4BC, 0xFFFFFFFF, .34),
];

/// A slow, softly focused simulation of the sky, drawn at low resolution and
/// scaled up. Clouds, haze and light come from the time, place and weather.
class LiveSky extends ChangeNotifier {
  double elevation = 30;
  bool rising = true;
  double clouds = .45;
  double haze = .2;
  double wind = .25;
  int seed = 7;

  double _drift = 0;
  ui.Image? _image;

  /// The view the sky is moving away from, and how far along that is.
  ui.Image? _last;
  double _mix = 1;
  static const _beat = 1.4;
  Size _size = Size.zero;
  double _aspect = 0;
  bool _stale = true;

  void set({
    required double elevation,
    required bool rising,
    double clouds = .45,
    double haze = .2,
    double wind = .25,
    int seed = 7,
  }) {
    if ((elevation - this.elevation).abs() < .05 &&
        rising == this.rising && clouds == this.clouds &&
        haze == this.haze && wind == this.wind && seed == this.seed) {
      return;
    }
    this
      ..elevation = elevation
      ..rising = rising
      ..clouds = clouds
      ..haze = haze
      ..wind = wind
      ..seed = seed;
    _stale = true;
    notifyListeners();
  }

  /// Moves the clouds on by [seconds]. A new view is worked out once per beat
  /// and blended in between, which looks smooth and costs little.
  void advance(double seconds) {
    _mix += seconds / _beat;
    if (_mix >= 1 && _image != null && !_stale) {
      _last?.dispose();
      _last = _image;
      _image = null;
      _drift += _beat * (.026 + .05 * wind);
      _mix = 0;
    }
    notifyListeners();
  }

  ui.Image imageFor(Size size) {
    final aspect = (size.width / math.max(1, size.height)).clamp(.4, 2.6);
    final old = _image;
    if (old != null && !_stale && (aspect - _aspect).abs() < .08) return old;
    _aspect = aspect.toDouble();
    _size = aspect > 1 ? Size(120, (120 / aspect).roundToDouble()) : Size((120 * aspect).roundToDouble(), 120);
    _stale = false;
    final next = _render(_size.width.toInt(), _size.height.toInt());
    if (old != null) {
      // The place, time or window shape changed, so there is nothing to blend.
      old.dispose();
      _last?.dispose();
      _last = null;
      _mix = 1;
    }
    return _image = next;
  }

  static final _latticeRandom = math.Random(1911);
  static final _starRandom = math.Random(77);
  static final _lattice = Float32List.fromList([
    for (final r in Iterable.generate(4096, (_) => _latticeRandom)) r.nextDouble(),
  ]);

  static double _noise(double x, double y) {
    final xi = x.floor(), yi = y.floor();
    final fx = x - xi, fy = y - yi;
    final u = fx * fx * (3 - 2 * fx), v = fy * fy * (3 - 2 * fy);
    final x0 = xi & 63, x1 = (xi + 1) & 63, y0 = (yi & 63) << 6, y1 = ((yi + 1) & 63) << 6;
    final a = _lattice[y0 | x0], b = _lattice[y0 | x1];
    final c = _lattice[y1 | x0], d = _lattice[y1 | x1];
    return a + (b - a) * u + (c - a + (a - b - c + d) * u) * v;
  }

  static double _step(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  ui.Image _render(int w, int h) {
    var i = 1;
    final tones = rising ? _morning : _evening;
    while (i < tones.length - 1 && elevation > tones[i].at) {
      i++;
    }
    final a = tones[i - 1], b = tones[i];
    final k = ((elevation - a.at) / (b.at - a.at)).clamp(0.0, 1.0);
    // Overcast skies lose saturation before they lose light.
    final grey = _step(.7, 1, clouds) * .55 + haze * .12;
    List<double> channel(int x, int y) {
      final c = [
        for (final s in const [16, 8, 0]) ((x >> s) & 255) + (((y >> s) & 255) - ((x >> s) & 255)) * k,
      ];
      final l = c[0] * .3 + c[1] * .59 + c[2] * .11;
      return [for (final v in c) v + (l - v) * grey];
    }

    final top = channel(a.top, b.top), mid = channel(a.mid, b.mid), low = channel(a.low, b.low);
    final lit = channel(a.lit, b.lit), shade = channel(a.shade, b.shade), glow = channel(a.glow, b.glow);
    final sun = (a.sun + (b.sun - a.sun) * k) * (1 - .55 * _step(.6, 1, clouds));
    final sx = rising ? .82 : .2;
    final sy = 1.02 - (elevation.clamp(-6, 60)) / 74;
    final off = (seed % 97) * 1.73;
    final cover = clouds.clamp(0.0, 1.0);

    final verts = Float32List(w * h * 2);
    final colors = Int32List(w * h);
    var o = 0;
    for (var y = 0; y < h; y++) {
      final v = (y + .5) / h;
      for (var x = 0; x < w; x++, o++) {
        final u = (x + .5) / w;
        final px = u * _aspect * 1.35 + off, py = v * 1.5 + off * .37;
        final wx = _noise(px * 1.1 + _drift * .6, py * 1.2) - .5;
        final wy = _noise(px * 1.05 + 31.7, py * 1.15 - _drift * .4) - .5;
        final qx = px + wx * 1.05 + _drift, qy = py * 1.2 + wy * .95;
        final n = _noise(qx * 1.25, qy * 1.25) * .58 +
            _noise(qx * 2.6 + 11, qy * 2.5) * .28 +
            _noise(qx * 5.3 + 5, qy * 4.9) * .14;
        final m = _noise(qx * 1.5 + 47, qy * 1.8 + 3) * .7 + _noise(qx * 3.4, qy * 3.2 + 19) * .3;

        final gv = (v + (n - .5) * .34 + wx * .12).clamp(0.0, 1.0);
        final low01 = _step(.42, 1.02, gv), mid01 = _step(0, .62, gv);
        final body = _step(.66 - cover * .34, 1.02 - cover * .3, n + v * .13);
        final light = _step(.22, .78, m + (v - .5) * .18);
        final dark = _step(.5, .86, m) * (.2 + .22 * cover) * _step(-.1, .7, 1 - (u - .5).abs());
        final dx = (u - sx) * _aspect * .8, dy = (v - sy) * 1.15;
        final sunny = sun * math.exp(-(dx * dx + dy * dy) * 2.6);

        var argb = 0xFF;
        for (var c = 0; c < 3; c++) {
          var val = top[c] + (mid[c] - top[c]) * mid01;
          val += (low[c] - val) * low01;
          final cloud = shade[c] + (lit[c] - shade[c]) * light;
          val += (cloud - val) * body * .78;
          val += (shade[c] - val) * dark * (1 - body * .5);
          val += (glow[c] - val) * sunny;
          argb = (argb << 8) | val.round().clamp(0, 255);
        }
        colors[o] = argb;
        verts[o * 2] = x + .5;
        verts[o * 2 + 1] = y + .5;
      }
    }
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    final idx = Uint16List((w - 1) * (h - 1) * 6);
    var q = 0;
    for (var y = 0; y < h - 1; y++) {
      for (var x = 0; x < w - 1; x++) {
        final p = y * w + x;
        idx[q++] = p;
        idx[q++] = p + 1;
        idx[q++] = p + w;
        idx[q++] = p + 1;
        idx[q++] = p + w + 1;
        idx[q++] = p + w;
      }
    }
    // Stretch the half-pixel border so the mesh reaches every edge.
    c.scale(w / (w - 1), h / (h - 1));
    c.translate(-.5, -.5);
    c.drawVertices(
      ui.Vertices.raw(ui.VertexMode.triangles, verts, colors: colors, indices: idx),
      BlendMode.dst,
      Paint(),
    );
    final pic = rec.endRecording();
    final out = pic.toImageSync(w, h);
    pic.dispose();
    // Smooth the enlargement once here, so each frame only needs a cheap scale.
    const zoom = 5;
    final big = ui.PictureRecorder();
    Canvas(big).drawImageRect(
      out,
      Offset.zero & Size(w.toDouble(), h.toDouble()),
      Offset.zero & Size(w * zoom.toDouble(), h * zoom.toDouble()),
      Paint()..filterQuality = FilterQuality.high,
    );
    final bigPic = big.endRecording();
    final smooth = bigPic.toImageSync(w * zoom, h * zoom);
    bigPic.dispose();
    out.dispose();
    return smooth;
  }

  static ui.Image? _grain;
  static bool _grainAsked = false;

  /// Decoded off the first frame. Drawing it pixel by pixel held the window blank.
  void _loadGrain() {
    if (_grainAsked) return;
    _grainAsked = true;
    final r = math.Random(410);
    final pixels = Uint8List(128 * 128 * 4);
    for (var i = 0; i < pixels.length; i += 4) {
      final v = r.nextInt(256);
      // Premultiplied, so white grain carries its own strength in every channel.
      final a = (v < 128 ? 128 - v : v - 128) ~/ 16;
      pixels[i] = pixels[i + 1] = pixels[i + 2] = v < 128 ? 0 : a;
      pixels[i + 3] = a;
    }
    ui.decodeImageFromPixels(pixels, 128, 128, ui.PixelFormat.rgba8888, (image) {
      _grain = image;
      notifyListeners();
    });
  }

  static final _stars = [
    for (final r in Iterable.generate(90, (_) => _starRandom))
      (r.nextDouble(), math.pow(r.nextDouble(), 1.6).toDouble() * .72, .35 + r.nextDouble() * .65),
  ];

  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final img = imageFor(size);
    final rect = Offset.zero & size;
    void draw(ui.Image image, double alpha) => canvas.drawImageRect(
      image,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
      rect,
      Paint()
        ..filterQuality = FilterQuality.low
        ..color = Color.fromRGBO(0, 0, 0, alpha),
    );
    final last = _last;
    if (last != null && _mix < 1) draw(last, 1);
    draw(img, last == null ? 1 : _mix.clamp(0.0, 1.0));
    final dark = _step(-7, -15, elevation) * (1 - .85 * _step(.35, .9, clouds));
    if (dark > .02) {
      for (final (x, y, s) in _stars) {
        canvas.drawCircle(
          Offset(x * size.width, y * size.height),
          .45 + s * .65,
          Paint()..color = Colors.white.withValues(alpha: dark * s * .62 * (1 - y)),
        );
      }
    }
    // A fine fixed grain hides banding in the long gradients.
    _loadGrain();
    final grain = _grain;
    if (grain == null) return;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.ImageShader(
          grain,
          TileMode.repeated,
          TileMode.repeated,
          Matrix4.identity().storage,
          filterQuality: FilterQuality.none,
        ),
    );
  }
}

final liveSky = LiveSky();

class LiveSkyPainter extends CustomPainter {
  LiveSkyPainter() : super(repaint: liveSky);

  @override
  void paint(Canvas canvas, Size size) => liveSky.paint(canvas, size);

  @override
  bool shouldRepaint(LiveSkyPainter old) => false;
}
