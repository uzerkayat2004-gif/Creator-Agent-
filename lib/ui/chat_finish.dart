import 'package:material_ui/material_ui.dart';

import 'design.dart';

/// Fades scrolling content into whatever is behind it, sky included.
class EdgeFade extends StatelessWidget {
  const EdgeFade({
    super.key,
    required this.child,
    this.top = 0,
    this.bottom = 0,
    this.topInset = 0,
  });

  final Widget child;
  final double top;
  final double bottom;

  /// Fully hidden band above the fade, for content passing under a header.
  final double topInset;

  @override
  Widget build(BuildContext context) => ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback: (rect) {
      final h = rect.height <= 0 ? 1.0 : rect.height;
      final a = (topInset / h).clamp(0.0, 1.0);
      final b = ((topInset + top) / h).clamp(a, 1.0);
      final c = (1 - bottom / h).clamp(b, 1.0);
      return LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          top > 0 ? const Color(0x00FFFFFF) : Colors.white,
          top > 0 ? const Color(0x00FFFFFF) : Colors.white,
          Colors.white,
          Colors.white,
          bottom > 0 ? const Color(0x00FFFFFF) : Colors.white,
        ],
        stops: [0, a, b, c, 1],
      ).createShader(rect);
    },
    child: child,
  );
}

/// Glass over the sky. Blurring what is behind it on every frame made scrolling
/// late on integrated graphics, and the sky is soft already, so it is only tinted.
class Frosted extends StatelessWidget {
  const Frosted({super.key, required this.child, required this.radius, this.color});

  final Widget child;
  final double radius;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final base = color ?? glass;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: base.withValues(alpha: base.a + (1 - base.a) * .4),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: glassEdge),
      ),
      child: ClipRRect(borderRadius: BorderRadius.circular(radius), child: child),
    );
  }
}

/// Main-chat history: soft edges and a button back to the newest message.
class MainChatHistory extends StatefulWidget {
  const MainChatHistory({
    super.key,
    required this.controller,
    required this.child,
    this.topInset = 0,
  });

  final ScrollController controller;
  final Widget child;
  final double topInset;

  @override
  State<MainChatHistory> createState() => _MainChatHistoryState();
}

class _MainChatHistoryState extends State<MainChatHistory> {
  bool _below = false;
  bool _olderHistory = false;
  ({bool below, bool olderHistory})? _pending;
  bool _queued = false;

  void _read(ScrollMetrics metrics) {
    final next = (
      below: metrics.extentBefore > 4,
      olderHistory: metrics.extentBefore > 72,
    );
    _pending = next;
    if (_queued || next == (below: _below, olderHistory: _olderHistory)) return;
    _queued = true;
    // Scroll notifications arrive after layout. Defer the local update and
    // avoid a build on every scroll tick.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (!mounted) return;
      final state = _pending;
      if (state == null || state == (below: _below, olderHistory: _olderHistory)) {
        return;
      }
      setState(() {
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
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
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
        child: Stack(
          fit: StackFit.expand,
          children: [
            EdgeFade(
              top: 26,
              topInset: widget.topInset * .72,
              bottom: _below ? 34 : 0,
              child: RepaintBoundary(child: widget.child),
            ),
            Positioned(
              bottom: 12,
              left: 0,
              right: 0,
              child: Center(
                child: AnimatedSwitcher(
                  duration: still ? Duration.zero : const Duration(milliseconds: 180),
                  transitionBuilder: (child, a) =>
                      FadeTransition(opacity: a, child: ScaleTransition(scale: a, child: child)),
                  // Only the active control can take focus or clicks.
                  layoutBuilder: (current, previous) => Stack(
                    alignment: Alignment.center,
                    children: [
                      for (final old in previous)
                        ExcludeFocus(
                          child: ExcludeSemantics(child: IgnorePointer(child: old)),
                        ),
                      ?current,
                    ],
                  ),
                  child: _olderHistory
                      ? IconButton.filledTonal(
                          key: const ValueKey('chat-jump-visible'),
                          tooltip: 'Jump to latest message',
                          onPressed: _latest,
                          style: IconButton.styleFrom(
                            backgroundColor: glassStrong,
                            foregroundColor: ink,
                            minimumSize: const Size.square(42),
                          ),
                          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 24),
                        )
                      : const SizedBox.shrink(key: ValueKey('chat-jump-hidden')),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The message box: a frosted pill that grows with its text.
class MainChatComposer extends StatelessWidget {
  const MainChatComposer({super.key, required this.focus, required this.child});
  final FocusNode focus;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: focus,
    child: Material(type: MaterialType.transparency, child: child),
    builder: (context, child) => Frosted(
      radius: 30,
      color: focus.hasFocus ? tone(0xC4F6F7F9, 0xB02A3040) : tone(0x99EEF0F3, 0x942A3040),
      child: Padding(padding: const EdgeInsets.fromLTRB(20, 7, 8, 7), child: child),
    ),
  );
}

/// A line between days, like a messenger.
class DayLine extends StatelessWidget {
  const DayLine(this.text, {super.key, this.first = false});
  final String text;

  /// The oldest day needs no line above it.
  final bool first;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 22, 0, 12),
    child: Column(
      children: [
        if (!first) ...[
          Container(height: 1, color: ink.withValues(alpha: .07)),
          const SizedBox(height: 12),
        ],
        Text(text, style: caption.copyWith(fontSize: 13, color: ink.withValues(alpha: .5))),
      ],
    ),
  );
}

/// One message with its time and copy button beside it, shown on hover.
class MessageRow extends StatefulWidget {
  const MessageRow({
    super.key,
    required this.me,
    required this.child,
    required this.time,
    required this.width,
    this.onCopy,
    this.onReview,
    this.onCorrect,
    this.reviewTip = '',
    this.showTime = false,
    this.enter = false,
  });

  final bool me;
  final Widget child;
  final String time;

  /// Share of the column a message may fill.
  final double width;
  final VoidCallback? onCopy;

  /// Asks another model to check this reply.
  final VoidCallback? onReview;
  /// Puts the creator's own words right.
  final VoidCallback? onCorrect;
  final String reviewTip;

  /// Puts the time under the message, for touch screens.
  final bool showTime;

  /// Plays the arrival motion once.
  final bool enter;

  @override
  State<MessageRow> createState() => _MessageRowState();
}

class _MessageRowState extends State<MessageRow> with SingleTickerProviderStateMixin {
  bool _hover = false;
  AnimationController? _arrival;

  @override
  void initState() {
    super.initState();
    if (widget.enter) {
      _arrival = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 340),
      )..forward();
    }
  }

  @override
  void dispose() {
    _arrival?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = caption.copyWith(fontSize: 12, color: ink.withValues(alpha: .58));
    final copy = widget.onCopy == null
        ? null
        : IconButton(
            tooltip: 'Copy reply',
            onPressed: widget.onCopy,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 28, height: 26),
            style: IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              minimumSize: Size.zero,
              foregroundColor: ink.withValues(alpha: .58),
            ),
            icon: const Icon(Icons.copy_rounded, size: 14),
          );
    final review = widget.onReview == null
        ? null
        : IconButton(
            tooltip: widget.reviewTip,
            onPressed: widget.onReview,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 28, height: 26),
            style: IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              minimumSize: Size.zero,
              foregroundColor: ink.withValues(alpha: .58),
            ),
            icon: const Icon(Icons.rule_rounded, size: 15),
          );
    final correct = widget.onCorrect == null
        ? null
        : IconButton(
            tooltip: 'Correct this message',
            onPressed: widget.onCorrect,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 28, height: 26),
            style: IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              minimumSize: Size.zero,
              foregroundColor: ink.withValues(alpha: .58),
            ),
            icon: const Icon(Icons.edit_outlined, size: 14),
          );
    final side = widget.showTime
        ? null
        : AnimatedOpacity(
            opacity: _hover ? 1 : 0,
            duration: const Duration(milliseconds: 130),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: widget.me ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: [
                Text(widget.time, maxLines: 1, style: style),
                if (copy != null || review != null || correct != null) Row(mainAxisSize: MainAxisSize.min, children: [?copy, ?review, ?correct]),
              ],
            ),
          );
    Widget row = LayoutBuilder(
      builder: (context, box) => Row(
        mainAxisAlignment: widget.me ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: [
          if (widget.me && side != null) ...[
            Expanded(child: Align(alignment: Alignment.centerRight, child: side)),
            const SizedBox(width: 10),
          ],
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: box.maxWidth * widget.width),
            child: widget.child,
          ),
          if (!widget.me && side != null) ...[
            const SizedBox(width: 10),
            Expanded(child: Align(alignment: Alignment.centerLeft, child: side)),
          ],
        ],
      ),
    );
    if (widget.showTime) {
      row = Column(
        crossAxisAlignment: widget.me ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          row,
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 5, 8, 0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [Text(widget.time, style: style), const SizedBox(width: 4), ?copy, ?review, ?correct],
            ),
          ),
        ],
      );
    }
    row = MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: row,
    );
    final arrival = _arrival;
    if (arrival == null || MediaQuery.disableAnimationsOf(context)) return row;
    final curve = CurvedAnimation(parent: arrival, curve: Curves.easeOutCubic);
    return FadeTransition(
      opacity: curve,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, .12), end: Offset.zero).animate(curve),
        child: row,
      ),
    );
  }
}
