part of 'design.dart';

/// Flat canvas behind the shell. [phase] is kept for callers that track the
/// local time of day.
class AmbientSky extends CustomPainter {
  const AmbientSky(this.phase);
  final String phase;

  @override
  void paint(Canvas canvas, Size size) =>
      canvas.drawRect(Offset.zero & size, Paint()..color = studioBg);

  @override
  bool shouldRepaint(AmbientSky old) => false;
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
