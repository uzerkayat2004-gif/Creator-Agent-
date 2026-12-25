part of 'design.dart';

/// Soft, defocused light with a fine, fixed grain. A single cached texture
/// prevents the background from sparkling when chat is streaming.
class AmbientSky extends CustomPainter {
  const AmbientSky(this.phase);
  final String phase;

  static ui.Image? _grain;
  static ui.Image _texture() {
    final recording = ui.PictureRecorder();
    final c = Canvas(recording);
    final rng = math.Random(410);
    final paint = Paint()..isAntiAlias = false;
    for (int shade = 0; shade < 16; shade++) {
      paint.color = Color.fromARGB(255, 17 * shade, 17 * shade, 17 * shade);
      final points = <Offset>[];
      for (var y = 0; y < 96; y++) {
        for (var x = 0; x < 96; x++) {
          if (rng.nextInt(16) == 0) points.add(Offset(x + .5, y + .5));
        }
      }
      c.drawPoints(ui.PointMode.points, points, paint..strokeWidth = 1);
    }
    final pic = recording.endRecording();
    final result = pic.toImageSync(96, 96);
    pic.dispose();
    return result;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final (high, middle, low, sky, haze, warm) = switch (phase) {
      'night' => (
        0xFF344353,
        0xFF586A7C,
        0xFF8C8791,
        0xFF576E8F,
        0xFFA2ADC3,
        0xFFE3B7A5,
      ),
      'dusk' => (
        0xFF66778B,
        0xFF899AB4,
        0xFFBFA7A8,
        0xFF7F93B9,
        0xFFEECEE0,
        0xFFFFCE9C,
      ),
      'dawn' => (
        0xFF8A9EAF,
        0xFFC6C3CA,
        0xFFF0D3BE,
        0xFF99B7DA,
        0xFFFFE4DF,
        0xFFFFD1B4,
      ),
      'afternoon' => (
        0xFF7795AD,
        0xFFACC0D2,
        0xFFC6C4C2,
        0xFF92B7DF,
        0xFFF6F7F5,
        0xFFFFE0C9,
      ),
      _ => (
        0xFF7C95A9,
        0xFFB4C6D5,
        0xFFD4D1CF,
        0xFF9ABDE4,
        0xFFFFFFFF,
        0xFFFFE4CA,
      ),
    };
    final rect = Offset.zero & size;
    canvas.save();
    canvas.clipRect(rect);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(high), Color(middle), Color(low)],
          stops: const [0, .58, 1],
        ).createShader(rect),
    );
    void light(
      double x,
      double y,
      double w,
      double h,
      int color,
      double alpha, {
      double tilt = 0,
    }) {
      canvas.save();
      canvas.translate(size.width * x, size.height * y);
      canvas.rotate(tilt);
      canvas.scale(size.width * w, size.height * h);
      const area = Rect.fromLTRB(-1, -1, 1, 1);
      canvas.drawRect(
        area,
        Paint()
          ..shader = RadialGradient(
            colors: [
              Color(color).withValues(alpha: alpha),
              Color(color).withValues(alpha: alpha * .78),
              Color(color).withValues(alpha: 0),
            ],
            stops: const [0, .35, 1],
          ).createShader(area),
      );
      canvas.restore();
    }

    light(.51, .24, .5, .86, sky, .95, tilt: .22);
    light(.07, .37, .42, .68, 0xFF636F75, .33);
    light(.7, .59, .24, .5, sky, .66, tilt: .33);
    light(.37, .69, .52, .26, haze, .45, tilt: -.41);
    light(.88, .73, .29, .56, haze, .49, tilt: -.58);
    light(.85, .99, .35, .25, warm, .86, tilt: .1);
    light(.48, 1.04, .34, .20, 0xFFA59A9D, .48);
    light(.02, .9, .37, .26, haze, .52, tilt: .24);
    if (phase == 'night') {
      canvas.drawRect(rect, Paint()..color = const Color(0x9A0F1925));
    }
    canvas.drawRect(
      rect,
      Paint()
        ..color = const Color(0x06FFFFFF)
        ..shader = ui.ImageShader(
          _grain ??= _texture(),
          TileMode.repeated,
          TileMode.repeated,
          Matrix4.identity().storage,
          filterQuality: FilterQuality.none,
        ),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(AmbientSky old) => old.phase != phase;
}

class _AgentMark extends CustomPainter {
  const _AgentMark(this.index);
  final int index;
  @override
  void paint(Canvas c, Size size) {
    c.save();
    c.scale(size.width / 48, size.height / 48);
    final fill = Paint()..color = Color(accents[index]);
    final path = Path();
    switch (index) {
      case 0:
        c.drawOval(const Rect.fromLTWH(1, 1, 46, 46), fill);
        break;
      case 1:
        path.moveTo(21, 4);
        path.quadraticBezierTo(24, -1, 27, 4);
        path.cubicTo(35, 15, 44, 21, 43, 30);
        path.cubicTo(41, 54, 7, 51, 5, 30);
        path.cubicTo(4, 21, 14, 14, 21, 4);
        path.close();
        break;
      case 2:
        for (final pos in const [
          Offset(16, 18),
          Offset(30, 16),
          Offset(35, 30),
          Offset(18, 32),
          Offset(12, 28),
        ]) {
          c.drawCircle(pos, 12.5, fill);
        }
        break;
      case 3:
        c.translate(24, 24);
        c.rotate(-.09);
        c.translate(-24, -24);
        c.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(3, 5, 42, 38),
            const Radius.circular(12),
          ),
          fill,
        );
        break;
      case 4:
        path.moveTo(19, 6);
        path.quadraticBezierTo(25, -3, 30, 7);
        path.lineTo(46, 34);
        path.quadraticBezierTo(51, 44, 38, 44);
        path.lineTo(9, 44);
        path.quadraticBezierTo(-2, 44, 3, 34);
        path.close();
        break;
      case 5:
        c.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(0, 8, 48, 33),
            const Radius.circular(17),
          ),
          fill,
        );
        break;
      default:
        path.moveTo(6, 10);
        path.cubicTo(12, 0, 40, -2, 43, 14);
        path.cubicTo(50, 42, 38, 46, 21, 46);
        path.cubicTo(0, 46, -3, 29, 6, 10);
        path.close();
    }
    c.drawPath(path, fill);
    c.translate(index == 2 ? 27 : 29, index == 4 ? 24 : 18);
    c.rotate(index.isEven ? -.32 : .22);
    final eyes = Paint()
      ..color = Colors.white
      ..strokeWidth = 3.8
      ..strokeCap = StrokeCap.round;
    for (final x in [-4.1, 4.1]) {
      c.drawLine(Offset(x, -2.9), Offset(x, 3.2), eyes);
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_AgentMark old) => old.index != index;
}
