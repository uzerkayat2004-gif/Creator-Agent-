import 'package:material_ui/material_ui.dart';

import 'design.dart';
import 'rich_text.dart';
import 'viewer.dart';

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
  } else if (parts.length > 4 || parts.any((p) => isLongMessage(p.text))) {
    // Long plain answers: the first message stays, the rest opens on demand.
    final keep = parts.length > 1 && !isLongMessage(parts.first.text);
    final rest = keep ? parts.sublist(1) : parts;
    return [
      if (keep) parts.first,
      ReplyPart(rest.map((p) => p.text).join('\n\n'), card: true),
    ];
  }
  return parts;
}

/// The white (or night) bubble used for replies.
BoxDecoration replyBubble() => BoxDecoration(
  color: tone(0xFCFFFFFF, 0xF02A2F3A),
  borderRadius: BorderRadius.circular(24),
  boxShadow: [
    BoxShadow(color: tone(0x0F16283C, 0x33000000), blurRadius: 18, offset: const Offset(0, 5)),
  ],
);

/// Shows a finished reply. Every chat uses this, so they all read the same.
class ReplyBody extends StatelessWidget {
  const ReplyBody(
    this.text, {
    super.key,
    required this.fontSize,
    this.cache,
    this.onOpenUrl,
  });

  final String text;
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
            padding: EdgeInsets.only(top: i == 0 ? 0 : 6),
            child: p.card
                ? PeekCard(
                    label: p.title.isEmpty ? 'Full message' : 'Summary',
                    title: p.title,
                    text: p.text,
                    onOpenUrl: onOpenUrl,
                    child: body(p),
                  )
                : Container(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                    decoration: replyBubble(),
                    child: body(p),
                  ),
          ),
      ],
    );
  }
}
