import 'package:flutter/rendering.dart' show RenderBox;
import 'package:material_ui/material_ui.dart';

import 'design.dart';

/// Main-chat only. Projects and specialist conversations keep their own
/// viewport and appearance. The list stays mounted as the edge cues change.
class MainChatHistory extends StatefulWidget {
  const MainChatHistory({
    super.key,
    required this.controller,
    required this.child,
    this.backdropKey,
    this.skyPhase,
  });

  final ScrollController controller;
  final Widget child;
  final GlobalKey? backdropKey;
  final String? skyPhase;

  @override
  State<MainChatHistory> createState() => _MainChatHistoryState();
}

class _MainChatHistoryState extends State<MainChatHistory> {
  final _topStripKey = GlobalKey();
  final _bottomStripKey = GlobalKey();
  bool _above = false;
  bool _below = false;
  bool _olderHistory = false;
  ({bool above, bool below, bool olderHistory})? _pending;
  bool _queued = false;

  void _read(ScrollMetrics metrics) {
    final next = (
      above: metrics.extentAfter > 4,
      below: metrics.extentBefore > 4,
      olderHistory: metrics.extentBefore > 72,
    );
    _pending = next;
    if (_queued ||
        next == (above: _above, below: _below, olderHistory: _olderHistory)) {
      return;
    }
    _queued = true;
    // Scroll notifications arrive after layout. Defer the local update and
    // avoid a build on every scroll tick.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (!mounted) return;
      final state = _pending;
      if (state == null ||
          state ==
              (above: _above, below: _below, olderHistory: _olderHistory)) {
        return;
      }
      setState(() {
        _above = state.above;
        _below = state.below;
        _olderHistory = state.olderHistory;
      });
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _latest() {
    if (!widget.controller.hasClients) return;
    final position = widget.controller.position;
    if (MediaQuery.disableAnimationsOf(context)) {
      position.jumpTo(position.minScrollExtent);
    } else {
      position.animateTo(
        position.minScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (notice) {
        if (notice.depth == 0) _read(notice.metrics);
        return false;
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: (notice) {
          if (notice.depth == 0) _read(notice.metrics);
          return false;
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final viewport = constraints.biggest;
            final backdrop = widget.backdropKey;
            final phase = widget.skyPhase;
            final window = MediaQuery.sizeOf(context);
            final edgeHeight = (viewport.height * .2)
                .clamp(0.0, 27.0)
                .toDouble();
            Widget strip(GlobalKey key, bool top) => Positioned(
              top: top ? 0 : null,
              bottom: top ? null : 0,
              left: 0,
              right: 0,
              height: edgeHeight,
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    key: key,
                    painter: _MainChatSkyStrip(
                      phase: phase!,
                      skyKey: backdrop!,
                      stripKey: key,
                      top: top,
                      viewport: viewport,
                      window: window,
                    ),
                  ),
                ),
              ),
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                // Keep the scrolling list in its own layer. Fixed edge strips
                // can be composited over it without alpha-masking the full list.
                RepaintBoundary(child: widget.child),
                if (backdrop != null && phase != null && edgeHeight > 0) ...[
                  if (_above) strip(_topStripKey, true),
                  if (_below) strip(_bottomStripKey, false),
                ],
                Positioned(
                  bottom: 9,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: AnimatedSwitcher(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 140),
                      // Only the active control can take focus or clicks.
                      layoutBuilder: (current, previous) => Stack(
                        alignment: Alignment.center,
                        children: [
                          for (final old in previous)
                            ExcludeFocus(
                              child: ExcludeSemantics(
                                child: IgnorePointer(child: old),
                              ),
                            ),
                          if (current != null) current,
                        ],
                      ),
                      child: _olderHistory
                          ? IconButton.filledTonal(
                              key: const ValueKey('chat-jump-visible'),
                              tooltip: 'Jump to latest message',
                              onPressed: _latest,
                              style: IconButton.styleFrom(
                                backgroundColor: const Color(0xF5F6F8FB),
                                foregroundColor: ink,
                                minimumSize: const Size.square(38),
                                side: const BorderSide(
                                  color: Color(0x25142537),
                                ),
                              ),
                              icon: const Icon(
                                Icons.keyboard_arrow_down_rounded,
                                size: 22,
                              ),
                            )
                          : const SizedBox.shrink(
                              key: ValueKey('chat-jump-hidden'),
                            ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Same atmosphere in the static wallpaper and thin feathered edge strips.
class MainChatSky extends CustomPainter {
  const MainChatSky(this.phase);
  final String phase;

  @override
  void paint(Canvas canvas, Size size) {
    AmbientSky(phase).paint(canvas, size);
    if (phase != 'night') {
      canvas.drawRect(
        Offset.zero & size,
        Paint()..color = const Color(0x18DEE4EA),
      );
    }
  }

  @override
  bool shouldRepaint(MainChatSky previous) => phase != previous.phase;
}

class _MainChatSkyStrip extends CustomPainter {
  const _MainChatSkyStrip({
    required this.phase,
    required this.skyKey,
    required this.stripKey,
    required this.top,
    required this.viewport,
    required this.window,
  });

  final String phase;
  final GlobalKey skyKey;
  final GlobalKey stripKey;
  final bool top;
  final Size viewport;
  final Size window;

  @override
  void paint(Canvas canvas, Size size) {
    final sky = skyKey.currentContext?.findRenderObject();
    final edge = stripKey.currentContext?.findRenderObject();
    if (sky is! RenderBox ||
        edge is! RenderBox ||
        !sky.hasSize ||
        !edge.hasSize)
      return;
    final anchor = sky.globalToLocal(edge.localToGlobal(Offset.zero));
    final bounds = Offset.zero & size;
    // The offscreen operation is just this thin, stationary feather. Unlike
    // a shader mask on the whole viewport, it does not blend the moving list.
    canvas.save();
    canvas.clipRect(bounds);
    canvas.saveLayer(bounds, Paint());
    canvas.save();
    canvas.translate(-anchor.dx, -anchor.dy);
    MainChatSky(phase).paint(canvas, sky.size);
    canvas.restore();
    canvas.drawRect(
      bounds,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = LinearGradient(
          begin: top ? Alignment.topCenter : Alignment.bottomCenter,
          end: top ? Alignment.bottomCenter : Alignment.topCenter,
          colors: const [Colors.white, Color(0xA8FFFFFF), Color(0x00FFFFFF)],
          stops: const [0, .43, 1],
        ).createShader(bounds),
    );
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MainChatSkyStrip old) =>
      phase != old.phase ||
      top != old.top ||
      viewport != old.viewport ||
      window != old.window ||
      skyKey != old.skyKey ||
      stripKey != old.stripKey;
}

/// A compact, frosted Main Chat composer without a costly full-window blur.
class MainChatComposer extends StatelessWidget {
  const MainChatComposer({super.key, required this.focus, required this.child});
  final FocusNode focus;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: focus,
    child: Material(type: MaterialType.transparency, child: child),
    builder: (context, child) => AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: focus.hasFocus
            ? const Color(0xF7FFFFFF)
            : const Color(0xE7F9FBFC),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: focus.hasFocus
              ? const Color(0xFF567387)
              : const Color(0xB4FFFFFF),
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x200F2438),
            blurRadius: 13,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: child,
    ),
  );
}
