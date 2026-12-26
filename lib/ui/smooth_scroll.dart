import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Eases mouse-wheel notches. Flutter otherwise jumps the full distance in one
/// frame, which reads as stutter. Touchpads send small steps and stay direct.
class SmoothScrollController extends ScrollController {
  SmoothScrollController({super.initialScrollOffset});

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _SmoothScrollPosition(
    physics: physics,
    context: context,
    initialPixels: initialScrollOffset,
    oldPosition: oldPosition,
  );
}

class _SmoothScrollPosition extends ScrollPositionWithSingleContext {
  _SmoothScrollPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.oldPosition,
  });

  static const _notch = 30.0;
  double? _target;
  ScrollActivity? _wheel;

  @override
  void pointerScroll(double delta) {
    final running = _wheel != null && identical(activity, _wheel);
    final still = MediaQuery.maybeDisableAnimationsOf(context.storageContext) ?? false;
    if (still || (!running && delta.abs() < _notch)) return super.pointerScroll(delta);

    final from = running ? _target! : pixels;
    // Turning the wheel back should respond at once, not finish the old glide.
    final base = (from - pixels) * delta < 0 ? pixels : from;
    final to = math.min(math.max(base + delta, minScrollExtent), maxScrollExtent);
    if (to == pixels) return;
    _target = to;
    animateTo(to, duration: const Duration(milliseconds: 190), curve: Curves.easeOutCubic);
    _wheel = activity;
  }
}

/// Owns a [SmoothScrollController] for a list that needs no other control.
class SmoothScroll extends StatefulWidget {
  const SmoothScroll({super.key, required this.builder});

  final Widget Function(ScrollController controller) builder;

  @override
  State<SmoothScroll> createState() => _SmoothScrollState();
}

class _SmoothScrollState extends State<SmoothScroll> {
  final _controller = SmoothScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_controller);
}
