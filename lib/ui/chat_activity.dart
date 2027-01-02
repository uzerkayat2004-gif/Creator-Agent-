import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'design.dart';

/// A single, transient line outside the scrollable message list. Only the
/// three dots repaint on a tick. Changes of activity keep the same baseline.
class ChatActivity extends StatefulWidget {
  const ChatActivity(this.label, {super.key});

  final String label;

  @override
  State<ChatActivity> createState() => _ChatActivityState();
}

class _ChatActivityState extends State<ChatActivity>
    with SingleTickerProviderStateMixin {
  late final AnimationController _wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1140),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _wave.stop();
      _wave.value = 0;
    } else if (!_wave.isAnimating) {
      _wave.repeat();
    }
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      liveRegion: true,
      label: widget.label,
      excludeSemantics: true,
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(
            start: 3,
            bottom: 8,
            end: 3,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: glassStrong,
              border: Border.all(color: glassEdge),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(12, 7, 14, 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RepaintBoundary(
                    child: CustomPaint(
                      size: const Size(22, 14),
                      painter: _ActivityDots(_wave, iris, still),
                    ),
                  ),
                  const SizedBox(width: 9),
                  Flexible(
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: ink,
                        fontSize: 13,
                        height: 1.3,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ActivityDots extends CustomPainter {
  _ActivityDots(this.wave, this.color, this.still) : super(repaint: wave);
  final Animation<double> wave;
  final Color color;
  final bool still;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (var i = 0; i < 3; i++) {
      final phase = (wave.value - i * .135) % 1;
      final rise = still || phase > .48
          ? 0.0
          : math.pow(math.sin(math.pi * phase / .48), 2).toDouble();
      paint.color = color.withValues(alpha: still ? .8 : .48 + .52 * rise);
      canvas.drawCircle(
        Offset(3 + i * 8.0, size.height / 2 + (still ? 0 : 1.4 - 3.4 * rise)),
        2.25,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_ActivityDots old) =>
      old.wave != wave || old.color != color || old.still != still;
}
