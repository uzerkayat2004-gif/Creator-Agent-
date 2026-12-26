import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_finish.dart';
import 'design.dart';
import 'rich_text.dart';
import 'smooth_scroll.dart';

const readerTitle = TextStyle(
  fontFamily: 'Georgia',
  fontFamilyFallback: ['Noto Serif', 'serif'],
  fontWeight: FontWeight.w400,
  letterSpacing: -.3,
  height: 1.25,
);

/// Opens [builder] over a blurred view of the current screen. Escape, the
/// back button and a click beside the content all close it.
Future<T?> openViewer<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool dark = false,
}) {
  final still = MediaQuery.disableAnimationsOf(context);
  final veil = dark ? const Color(0xB8080B12) : tone(0x59EEF2F7, 0x66080B12);
  return Navigator.of(context).push<T>(
    PageRouteBuilder<T>(
      opaque: false,
      transitionDuration: Duration(milliseconds: still ? 0 : 260),
      reverseTransitionDuration: Duration(milliseconds: still ? 0 : 180),
      pageBuilder: (context, _, _) => builder(context),
      transitionsBuilder: (context, animation, _, child) {
        final curve = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
        return AnimatedBuilder(
          animation: curve,
          child: child,
          builder: (context, child) => Stack(
            fit: StackFit.expand,
            children: [
              BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 24 * curve.value, sigmaY: 24 * curve.value),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.maybePop(context),
                  child: ColoredBox(
                    color: veil.withValues(alpha: veil.a * curve.value),
                  ),
                ),
              ),
              Opacity(
                opacity: curve.value,
                child: Transform.translate(offset: Offset(0, 22 * (1 - curve.value)), child: child),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// Header, body and optional footer shared by every full-screen view.
class ViewerFrame extends StatelessWidget {
  const ViewerFrame({
    super.key,
    required this.title,
    required this.child,
    this.actions = const [],
    this.dark = false,
    this.shrink = false,
    this.onClose,
  });

  final String title;
  final Widget child;
  final List<Widget> actions;
  final bool dark;

  /// Shows the shrink arrows instead of a cross.
  final bool shrink;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final color = dark ? Colors.white : ink;
    void close() => onClose == null ? Navigator.maybePop(context) : onClose!();
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
      child: Focus(
        autofocus: true,
        child: Material(
          type: MaterialType.transparency,
          child: SafeArea(
            child: Column(
              children: [
                SizedBox(
                  height: 74,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    child: NavigationToolbar(
                      leading: Center(
                        widthFactor: 1,
                        child: viewerButton(
                          shrink ? Icons.close_fullscreen_rounded : Icons.close_rounded,
                          'Close',
                          close,
                          dark: dark,
                        ),
                      ),
                      middle: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w500,
                          letterSpacing: -.35,
                          color: color,
                        ),
                      ),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: actions),
                    ),
                  ),
                ),
                Expanded(child: child),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget viewerButton(
  IconData icon,
  String tip,
  VoidCallback? tap, {
  bool dark = false,
  double size = 44,
}) => IconButton(
  tooltip: tip,
  onPressed: tap,
  style: IconButton.styleFrom(
    backgroundColor: dark ? Colors.white : tone(0xF2FFFFFF, 0xD92B2E36),
    foregroundColor: dark ? const Color(0xFF141416) : ink,
    disabledBackgroundColor: tone(0x99FFFFFF, 0x802B2E36),
    fixedSize: Size.square(size),
    minimumSize: Size.square(size),
    padding: EdgeInsets.zero,
  ),
  icon: Icon(icon, size: size * .43),
);

/// The white label used for work in progress and for finished steps.
class WorkPill extends StatelessWidget {
  const WorkPill(this.text, {super.key, this.busy = false, this.icon, this.onTap});
  final String text;
  final bool busy;
  final IconData? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xFFFDFDFE),
    elevation: 2,
    shadowColor: const Color(0x55101828),
    borderRadius: BorderRadius.circular(99),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(99),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(13, 9, 16, 9),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(
              dimension: 15,
              child: busy
                  ? const CircularProgressIndicator(strokeWidth: 1.8, color: Color(0xFF5B6270))
                  : Icon(icon ?? Icons.check_rounded, size: 15, color: const Color(0xFF16885F)),
            ),
            const SizedBox(width: 9),
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13.5,
                  height: 1.25,
                  letterSpacing: -.2,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF17181B),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Opens long text on its own page: white by day, near black at night.
Future<void> openReader(
  BuildContext context, {
  required String label,
  required String text,
  String title = '',
  ValueChanged<String>? onOpenUrl,
  VoidCallback? onEdit,
}) => openViewer<void>(
  context,
  builder: (context) => ReaderPage(
    label: label,
    title: title,
    text: text,
    onEdit: onEdit == null
        ? null
        : () {
            Navigator.pop(context);
            onEdit();
          },
    onOpenUrl: onOpenUrl == null
        ? null
        : (url) {
            Navigator.pop(context);
            onOpenUrl(url);
          },
  ),
);

class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    required this.label,
    required this.text,
    this.title = '',
    this.onOpenUrl,
    this.onEdit,
  });
  final String label, text, title;
  final ValueChanged<String>? onOpenUrl;
  final VoidCallback? onEdit;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  final _scroll = SmoothScrollController();
  bool _copied = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _copy() async {
    final title = widget.title.isEmpty ? '' : '${widget.title}\n\n';
    await Clipboard.setData(ClipboardData(text: '$title${widget.text}'));
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 700;
    final side = compact ? 20.0 : 34.0;
    return ViewerFrame(
      title: widget.label,
      shrink: true,
      actions: [
        if (widget.onEdit != null) ...[
          viewerButton(Icons.edit_outlined, 'Edit', widget.onEdit),
          const SizedBox(width: 8),
        ],
        viewerButton(
          _copied ? Icons.check_rounded : Icons.copy_rounded,
          _copied ? 'Copied' : 'Copy text',
          _copy,
        ),
      ],
      child: Padding(
        padding: EdgeInsets.fromLTRB(compact ? 10 : 24, compact ? 4 : 26, compact ? 10 : 24, compact ? 10 : 24),
        child: Align(
          alignment: Alignment.topCenter,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 740, minHeight: 220),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: tone(0xFFFFFFFF, 0xFF17181A),
              borderRadius: BorderRadius.circular(28),
              boxShadow: const [
                BoxShadow(color: Color(0x33101828), blurRadius: 44, offset: Offset(0, 18)),
              ],
            ),
            child: AnimatedBuilder(
              animation: _scroll,
              builder: (context, child) {
                final p = _scroll.hasClients && _scroll.position.hasContentDimensions
                    ? _scroll.position
                    : null;
                return EdgeFade(
                  top: ((p?.extentBefore ?? 0) * .7).clamp(0.0, 44.0),
                  bottom: ((p?.extentAfter ?? 60) * .7).clamp(0.0, 44.0),
                  child: child!,
                );
              },
              child: Scrollbar(
                controller: _scroll,
                child: SingleChildScrollView(
                  controller: _scroll,
                  padding: EdgeInsets.fromLTRB(side, compact ? 24 : 34, side, 44),
                  child: SizedBox(
                    width: double.infinity,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (widget.title.isNotEmpty) ...[
                          RichMessageBody(
                            '# ${widget.title}',
                            color: ink,
                            onOpenUrl: widget.onOpenUrl,
                            headingStyle: readerTitle.copyWith(fontSize: compact ? 26 : 31),
                          ),
                          const SizedBox(height: 22),
                        ],
                        RichMessageBody(
                          widget.text,
                          color: ink,
                          fontSize: compact ? 16 : 17,
                          onOpenUrl: widget.onOpenUrl,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens a picture large, with room to zoom.
Future<void> openImage(BuildContext context, String path, {VoidCallback? onReveal}) => openViewer<void>(
  context,
  dark: true,
  builder: (context) => ViewerFrame(
    title: path.split(RegExp(r'[\\/]')).last,
    dark: true,
    actions: [
      if (onReveal != null)
        viewerButton(Icons.folder_open_rounded, 'Show in folder', onReveal, dark: true),
    ],
    child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 6, 24, 24),
      child: Center(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: InteractiveViewer(maxScale: 5, child: Image.file(File(path), fit: BoxFit.contain)),
        ),
      ),
    ),
  ),
);

/// Shows the top of [child] and fades the rest. Reports when text is hidden.
class PeekBox extends StatefulWidget {
  const PeekBox({super.key, required this.height, required this.child, this.onOverflow});
  final double height;
  final Widget child;
  final ValueChanged<bool>? onOverflow;

  @override
  State<PeekBox> createState() => _PeekBoxState();
}

class _PeekBoxState extends State<PeekBox> {
  bool _more = false;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: widget.height),
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) {
          final more = n.metrics.maxScrollExtent > 1;
          if (more != _more) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted || more == _more) return;
              setState(() => _more = more);
              widget.onOverflow?.call(more);
            });
            WidgetsBinding.instance.ensureVisualUpdate();
          }
          return true;
        },
        child: EdgeFade(
          bottom: _more ? 62 : 0,
          child: IgnorePointer(
            ignoring: _more,
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
              child: SingleChildScrollView(
                primary: false,
                physics: const NeverScrollableScrollPhysics(),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A titled card that previews long text and opens it in the reader.
class PeekCard extends StatefulWidget {
  const PeekCard({
    super.key,
    required this.label,
    required this.text,
    required this.child,
    this.title = '',
    this.subtitle,
    this.height = 132,
    this.onOpenUrl,
    this.onEdit,
  });

  final String label, text, title;
  final String? subtitle;
  final Widget child;
  final double height;
  final ValueChanged<String>? onOpenUrl;
  final VoidCallback? onEdit;

  @override
  State<PeekCard> createState() => _PeekCardState();
}

class _PeekCardState extends State<PeekCard> {
  bool _more = false;
  bool _hover = false;

  void _open() => openReader(
    context,
    label: widget.label,
    title: widget.title,
    text: widget.text,
    onOpenUrl: widget.onOpenUrl,
    onEdit: widget.onEdit,
  );

  @override
  Widget build(BuildContext context) {
    final titled = widget.title.isNotEmpty;
    final plain = widget.subtitle != null;
    final expand = viewerButton(Icons.open_in_full_rounded, 'Open full message', _open, size: 32);
    return MouseRegion(
      cursor: _more ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: _more ? _open : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: double.infinity,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: _hover && _more ? tone(0xFFFFFFFF, 0xF8343A47) : tone(0xF2FAFBFC, 0xF02A2F3A),
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: glassEdge),
            boxShadow: [
              BoxShadow(color: tone(0x0F16283C, 0x33000000), blurRadius: 18, offset: const Offset(0, 5)),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (titled)
                Padding(
                  padding: const EdgeInsets.fromLTRB(11, 6, 4, 9),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: plain
                              ? Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(widget.title, style: label.copyWith(fontSize: 15)),
                                    Text(widget.subtitle!, style: caption),
                                  ],
                                )
                              : RichMessageBody(
                                  '# ${widget.title}',
                                  color: ink,
                                  onOpenUrl: widget.onOpenUrl,
                                  headingStyle: readerTitle.copyWith(fontSize: 20),
                                ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (widget.onEdit != null) ...[
                        viewerButton(Icons.edit_outlined, 'Edit drafts', widget.onEdit, size: 32),
                        const SizedBox(width: 6),
                      ],
                      expand,
                    ],
                  ),
                ),
              Container(
                clipBehavior: Clip.antiAlias,
                padding: const EdgeInsets.fromLTRB(14, 13, 14, 0),
                decoration: BoxDecoration(
                  color: tone(0xFFF3F5F8, 0x4D05070B),
                  borderRadius: BorderRadius.circular(19),
                ),
                child: Stack(
                  children: [
                    Padding(
                      padding: EdgeInsets.only(right: titled ? 0 : 38),
                      child: PeekBox(
                        height: widget.height,
                        onOverflow: (more) => setState(() => _more = more),
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: widget.child,
                        ),
                      ),
                    ),
                    if (!titled) Positioned(top: 0, right: 0, child: expand),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Whether a plain message is long enough to be shown as a preview.
bool isLongMessage(String text) => text.length > 900 || '\n'.allMatches(text).length > 16;
