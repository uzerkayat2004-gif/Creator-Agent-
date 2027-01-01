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

/// Splits a finished reply calmly: ordinary replies, short headings, and short
/// lists stay inline in a single bubble; only genuinely long replies, fenced
/// code blocks, or tables with 3+ rows collapse into a titled card.
/// Text is never dropped or reworded.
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
  if (blocks.isEmpty) return const [];

  bool isHeading(String b) => _heading.hasMatch(b.split('\n').first);
  bool isLong(String s) => s.length > 700 || '\n'.allMatches(s).length >= 12;
  bool hasCodeOrTable(String b) {
    final lines = b.split('\n');
    return lines.any((l) => l.trimLeft().startsWith('```')) ||
        lines.where((l) => l.trimLeft().startsWith('|')).length >= 3;
  }

  final codeOrTable = blocks.indexWhere(hasCodeOrTable);
  if (codeOrTable < 0 && !isLong(text)) {
    return [ReplyPart(text)];
  }

  final firstHeading = blocks.indexWhere(isHeading);
  final int first;
  if (codeOrTable >= 0) {
    final canPullToHeading =
        firstHeading >= 0 &&
        firstHeading < codeOrTable &&
        (firstHeading == 0 ||
            !isLong(blocks.sublist(0, firstHeading).join('\n\n')));
    first = canPullToHeading ? firstHeading : codeOrTable;
  } else if (firstHeading >= 0 &&
      (firstHeading == 0 ||
          !isLong(blocks.sublist(0, firstHeading).join('\n\n')))) {
    first = firstHeading;
  } else {
    first = blocks.length > 1 && !isLong(blocks.first) ? 1 : 0;
  }

  final parts = <ReplyPart>[];
  if (first > 0) {
    final lead = blocks.sublist(0, first);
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
  }

  // A closing remark after the last section reads as its own message.
  var end = blocks.length;
  if (end - first > 2 &&
      !hasCodeOrTable(blocks.last) &&
      !isHeading(blocks.last) &&
      !_item.hasMatch(blocks.last) &&
      blocks.last.length < 200 &&
      blocks.last.trim().endsWith('?')) {
    end--;
  }
  final body = blocks.sublist(first, end);
  var title = '';
  final firstLine = body.first.split('\n').first;
  final m = _heading.firstMatch(firstLine);
  final headings = body.where(isHeading).length;
  final topLevel = firstLine.trimLeft().startsWith(RegExp(r'#{1,2}\s'));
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
