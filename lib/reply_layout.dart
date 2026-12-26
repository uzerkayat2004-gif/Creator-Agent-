import 'package:material_ui/material_ui.dart';

import 'design.dart';
import 'rich_text.dart';

/// A piece of a reply: a short message, or a titled card for structured text.
class ReplyPart {
  const ReplyPart(this.text, {this.card = false, this.title = ''});
  final String text;
  final bool card;
  final String title;
}

final _heading = RegExp(r'^\s{0,3}#{1,4}\s+(.+?)\s*#*$');
final _item = RegExp(r'^\s*(?:[-*•+]|\d+[.)])\s+');

/// Splits a finished reply the way people send messages: short paragraphs
/// become separate messages, and headings, long lists, tables and code move
/// into one card. Text is never dropped or reworded.
List<ReplyPart> splitReply(String raw) {
  final text = raw.replaceAll('\r\n', '\n').trim();
  final blocks = <String>[];
  final open = <String>[];
  var fenced = false;
  void close() {
    if (open.isNotEmpty) blocks.add(open.join('\n'));
    open.clear();
  }

  for (final line in text.split('\n')) {
    if (line.trimLeft().startsWith('```')) fenced = !fenced;
    if (!fenced && line.trim().isEmpty) {
      close();
      continue;
    }
    if (!fenced && _heading.hasMatch(line)) close();
    open.add(line);
  }
  close();

  bool structured(String b) {
    final lines = b.split('\n');
    return _heading.hasMatch(lines.first) ||
        lines.first.trimLeft().startsWith('```') ||
        lines.where((l) => l.trimLeft().startsWith('|')).length > 1 ||
        lines.where(_item.hasMatch).length > 5;
  }

  final first = blocks.indexWhere(structured);
  final lead = first < 0 ? blocks : blocks.sublist(0, first);
  final parts = <ReplyPart>[];
  var run = '';
  void send() {
    if (run.isNotEmpty) parts.add(ReplyPart(run));
    run = '';
  }

  for (final b in lead) {
    // A list stays with the sentence that introduces it.
    final list = _item.hasMatch(b);
    if (run.isNotEmpty && !list && run.length + b.length > 260) send();
    run = run.isEmpty ? b : '$run\n\n$b';
  }
  send();
  if (first >= 0) {
    // A closing remark after the last section reads as its own message.
    var end = blocks.length;
    if (end - first > 2 && !structured(blocks.last) && !_item.hasMatch(blocks.last) &&
        blocks.last.length < 200 && blocks.last.trim().endsWith('?')) {
      end--;
    }
    final body = blocks.sublist(first, end);
    var title = '';
    final m = _heading.firstMatch(body.first.split('\n').first);
    final headings = body.where((b) => _heading.hasMatch(b.split('\n').first)).length;
    final topLevel = body.first.startsWith(RegExp(r'#{1,2}\s'));
    if (m != null && (topLevel || headings == 1)) {
      title = m.group(1)!;
      final rest = body.first.split('\n').skip(1).join('\n').trim();
      rest.isEmpty ? body.removeAt(0) : body[0] = rest;
    }
    if (body.isEmpty) {
      parts.add(ReplyPart(title));
    } else {
      parts.add(ReplyPart(body.join('\n\n'), card: true, title: title));
    }
    if (end < blocks.length) parts.add(ReplyPart(blocks.last));
  }
  return parts;
}

/// The white (or night) bubble used for replies on the main chat.
BoxDecoration replyBubble() => BoxDecoration(
  color: tone(0xFCFFFFFF, 0xEB1D212B),
  borderRadius: BorderRadius.circular(24),
  boxShadow: [
    BoxShadow(color: tone(0x0F16283C, 0x33000000), blurRadius: 18, offset: const Offset(0, 5)),
  ],
);

/// Shows a finished reply in any chat. [bubbles] is on for the main chat;
/// agent chats use the same rhythm without bubbles.
class ReplyBody extends StatelessWidget {
  const ReplyBody(
    this.text, {
    super.key,
    required this.bubbles,
    required this.fontSize,
    this.cache,
    this.onOpenUrl,
  });

  final String text;
  final bool bubbles;
  final double fontSize;
  final MainChatMarkdownCache? cache;
  final ValueChanged<String>? onOpenUrl;

  @override
  Widget build(BuildContext context) {
    final parts = splitReply(text);
    Widget body(ReplyPart p) => RichMessageBody(
      p.text,
      color: ink,
      fontSize: p.card ? fontSize - .5 : fontSize,
      fitParagraphWidth: !p.card,
      parseCache: cache,
      onOpenUrl: onOpenUrl,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, p) in parts.indexed)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : (bubbles ? 6 : 12)),
            child: p.card
                ? _ReplyCard(part: p, glassy: bubbles, onOpenUrl: onOpenUrl, child: body(p))
                : bubbles
                ? Container(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                    decoration: replyBubble(),
                    child: body(p),
                  )
                : body(p),
          ),
      ],
    );
  }
}

class _ReplyCard extends StatefulWidget {
  const _ReplyCard({required this.part, required this.glassy, required this.child, this.onOpenUrl});
  final ReplyPart part;
  final bool glassy;
  final ValueChanged<String>? onOpenUrl;
  final Widget child;

  @override
  State<_ReplyCard> createState() => _ReplyCardState();
}

class _ReplyCardState extends State<_ReplyCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.part;
    final long = p.text.length > 1100 || '\n'.allMatches(p.text).length > 26;
    final closed = long && !_open;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: widget.glassy ? glassStrong : studioCard,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: widget.glassy ? glassEdge : studioLine),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (p.title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(11, 9, 11, 12),
              child: RichMessageBody(
                '# ${p.title}',
                color: ink,
                onOpenUrl: widget.onOpenUrl,
                headingStyle: const TextStyle(
                  fontFamily: 'Georgia',
                  fontFamilyFallback: ['Noto Serif', 'serif'],
                  fontSize: 20,
                  height: 1.25,
                  fontWeight: FontWeight.w400,
                  letterSpacing: -.3,
                ),
              ),
            ),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 15),
            decoration: BoxDecoration(
              color: widget.glassy ? tone(0xC8FFFFFF, 0x12FFFFFF) : studioRaised,
              borderRadius: BorderRadius.circular(19),
            ),
            child: closed
                ? ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (r) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.white, Colors.white, Color(0x00FFFFFF)],
                      stops: [0, .78, 1],
                    ).createShader(r),
                    child: SizedBox(
                      height: 340,
                      child: SingleChildScrollView(
                        physics: const NeverScrollableScrollPhysics(),
                        child: widget.child,
                      ),
                    ),
                  )
                : widget.child,
          ),
          if (long)
            TextButton(
              onPressed: () => setState(() => _open = !_open),
              child: Text(_open ? 'Show less' : 'Show all'),
            ),
        ],
      ),
    );
  }
}
