import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'design.dart' show tone, studioHover, mint;

import '../platform/desktop_shell.dart';

/// Strip markdown syntax for compact single-line previews (sidebar agent rows,
/// notifications, tooltips, search snippets) so raw `**`, `` ` ``, `#`, `|`,
/// or link brackets never leak into UI chrome.
String stripMarkdown(String input) {
  var s = input.replaceAll('\r\n', '\n');
  s = s.replaceAll(RegExp(r'```[\s\S]*?```'), ' [code] ');
  s = s.replaceAllMapped(
    RegExp(r'\[([^\]]+)\]\((https?://(?:[^()\s]|\([^()\s]*\))+)\)'),
    (m) => m.group(1) ?? '',
  );
  s = s.replaceAll(RegExp(r'^#{1,6}\s+', multiLine: true), '');
  s = s.replaceAll(RegExp(r'^\s*[-*_]{3,}\s*$', multiLine: true), ' ');
  s = s.replaceAll(RegExp(r'^\s*\|[:\s|-]+\|\s*$', multiLine: true), ' ');
  s = s.replaceAll(RegExp(r'^\s*>\s?', multiLine: true), '');
  s = s.replaceAll(RegExp(r'^\s*[-*•]\s+', multiLine: true), '');
  s = s.replaceAll(RegExp(r'^\s*\d+\.\s+', multiLine: true), '');
  s = s.replaceAll(RegExp(r'\*{1,3}|`|~~'), '');
  s = s.replaceAll(RegExp(r'\|'), ' · ');
  s = s.replaceAll(RegExp(r'(?<![A-Za-z0-9])_+|_+(?![A-Za-z0-9])'), '');
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return s;
}

/// Bounded display-only cache for completed Main Chat messages. It does not
/// write to disk or keep every partial token emitted during a reply.
class MainChatMarkdownCache {
  final _parsed = LinkedHashMap<String, List<_Block>>();
  int _characters = 0;
  int get entryCount => _parsed.length;

  List<_Block> _blocks(String input) {
    if (input.length > 12000) return _parseBlocks(input);
    final existing = _parsed.remove(input);
    if (existing != null) {
      _parsed[input] = existing;
      return existing;
    }

    final blocks = _parseBlocks(input);
    _parsed[input] = blocks;
    _characters += input.length;
    while (_parsed.length > 72 || _characters > 112000) {
      final oldest = _parsed.keys.first;
      _characters -= oldest.length;
      _parsed.remove(oldest);
    }
    return blocks;
  }
}

/// Clean, dependency-free GitHub-Flavored Markdown renderer tailored for
/// Creator Agent chat streams (Antigravity / Codex / Claude Code editorial style).
///
/// Supports:
/// - Headings `#`..`####`
/// - Horizontal rules (`---`, `***`, `___`)
/// - GFM tables (`| col | col |` + `|---|---|`) with alignment, wrapping, and scroll
/// - Fenced code blocks with language tag and Copy button
/// - Blockquotes (`> `)
/// - Nested bullet & numbered lists with proper hanging indentation
/// - Recursive inline parsing: `[label](url)`, bare `https://...` URLs
///   (protected so underscores in video IDs NEVER trigger italics!),
///   `` `code` ``, `***bold italic***`, `**bold**`, `*italic*`, and word-boundary `_italic_`
class RichMessageBody extends StatelessWidget {
  const RichMessageBody(
    this.text, {
    super.key,
    required this.color,
    this.fontSize = 15,
    this.fitParagraphWidth = false,
    this.parseCache,
    this.onOpenUrl,
    this.headingStyle,
  });

  final String text;
  final Color color;
  final double fontSize;
  final bool fitParagraphWidth;
  final MainChatMarkdownCache? parseCache;
  final ValueChanged<String>? onOpenUrl;

  /// Replaces the default heading look, for card titles.
  final TextStyle? headingStyle;

  void _defaultOpenUrl(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return;
    if (Platform.isWindows) {
      unawaited(DesktopShell.openExternal(uri.toString()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLight = color.computeLuminance() < 0.5;
    final blocks = parseCache?._blocks(text) ?? _parseBlocks(text);
    final palette = _MdPalette(
      isLight: isLight,
      fg: color,
      muted: isLight ? const Color(0xFF5A5F69) : color.withValues(alpha: 0.72),
      link: isLight ? tone(0xFF1D4ED8, 0xFF8AB4FF) : const Color(0xFF8AB4FF),
      codeBg: isLight ? studioHover : const Color(0x2E000000),
      codeFg: color,
      border: isLight ? const Color(0x1C18181B) : const Color(0x24FFFFFF),
      headerBg: isLight ? const Color(0x0918181B) : const Color(0x18FFFFFF),
      altRowBg: isLight ? const Color(0x0418181B) : const Color(0x0BFFFFFF),
      quoteBg: isLight ? const Color(0x0618181B) : const Color(0x12FFFFFF),
      quoteBar: isLight ? const Color(0x3818181B) : const Color(0x55FFFFFF),
    );
    final opener = onOpenUrl ?? _defaultOpenUrl;

    return SelectionArea(
      child: Column(
        crossAxisAlignment: fitParagraphWidth && blocks.every((b) => b.kind == _BlockKind.paragraph)
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < blocks.length; i++) ...[
            if (i > 0) SizedBox(height: _gapBefore(blocks[i - 1], blocks[i])),
            _buildBlock(context, blocks[i], palette, opener),
          ],
        ],
      ),
    );
  }

  double _gapBefore(_Block prev, _Block cur) {
    if (cur.kind == _BlockKind.heading) return 20;
    if (cur.kind == _BlockKind.rule) return 12;
    if (prev.kind == _BlockKind.rule) return 12;
    if (cur.kind == _BlockKind.table || prev.kind == _BlockKind.table) return 12;
    if (cur.kind == _BlockKind.code || prev.kind == _BlockKind.code) return 10;
    if (prev.kind == _BlockKind.heading) return 7;
    if (prev.kind == _BlockKind.bullet && cur.kind == _BlockKind.bullet) return 7;
    return 11;
  }

  Widget _buildBlock(
    BuildContext context,
    _Block block,
    _MdPalette pal,
    ValueChanged<String> opener,
  ) {
    final baseStyle = TextStyle(
      fontSize: fontSize,
      height: 1.45,
      letterSpacing: -0.25,
      color: pal.fg,
    );

    switch (block.kind) {
      case _BlockKind.rule:
        return Divider(height: 1, thickness: 1, color: pal.border);

      case _BlockKind.code:
        return _CodeBlockView(
          code: block.text,
          language: block.lang,
          palette: pal,
          fontSize: fontSize - 1.5,
        );

      case _BlockKind.heading:
        final delta = switch (block.level) {
          1 => 4.0,
          2 => 2.5,
          3 => 1.0,
          _ => 0.0,
        };
        return Text.rich(
          TextSpan(
            children: _buildInlineSpans(
              block.text,
              baseStyle.copyWith(
                fontSize: fontSize + delta,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.35,
                height: 1.32,
              ).merge(headingStyle),
              pal,
              opener,
            ),
          ),
        );

      case _BlockKind.quote:
        return Container(
          padding: const EdgeInsets.fromLTRB(13, 8, 12, 8),
          decoration: BoxDecoration(
            color: pal.quoteBg,
            borderRadius: const BorderRadius.only(
              topRight: Radius.circular(8),
              bottomRight: Radius.circular(8),
            ),
            border: Border(left: BorderSide(color: pal.quoteBar, width: 3)),
          ),
          child: Text.rich(
            TextSpan(
              children: _buildInlineSpans(
                block.text,
                baseStyle.copyWith(color: pal.muted),
                pal,
                opener,
              ),
            ),
          ),
        );

      case _BlockKind.bullet:
        final isOrdered = block.prefix != '•';
        return Padding(
          padding: EdgeInsets.only(left: 4.0 + block.indent * 16.0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: isOrdered ? 25 : 18,
                child: Padding(
                  padding: EdgeInsets.only(top: isOrdered ? 0 : 1),
                  child: Text(
                    block.prefix,
                    style: baseStyle.copyWith(
                      fontWeight: FontWeight.w500,
                      color: pal.muted,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: _buildInlineSpans(block.text, baseStyle, pal, opener),
                  ),
                ),
              ),
            ],
          ),
        );

      case _BlockKind.table:
        return _TableBlockView(
          headers: block.headers,
          rows: block.rows,
          alignments: block.alignments,
          baseStyle: baseStyle.copyWith(fontSize: fontSize - 1.2, height: 1.42),
          palette: pal,
          opener: opener,
        );

      case _BlockKind.paragraph:
        return Text.rich(
          TextSpan(
            children: _buildInlineSpans(block.text, baseStyle, pal, opener),
          ),
          textWidthBasis: fitParagraphWidth ? TextWidthBasis.longestLine : null,
        );
    }
  }
}

class _MdPalette {
  const _MdPalette({
    required this.isLight,
    required this.fg,
    required this.muted,
    required this.link,
    required this.codeBg,
    required this.codeFg,
    required this.border,
    required this.headerBg,
    required this.altRowBg,
    required this.quoteBg,
    required this.quoteBar,
  });

  final bool isLight;
  final Color fg;
  final Color muted;
  final Color link;
  final Color codeBg;
  final Color codeFg;
  final Color border;
  final Color headerBg;
  final Color altRowBg;
  final Color quoteBg;
  final Color quoteBar;
}

class _CodeBlockView extends StatefulWidget {
  const _CodeBlockView({
    required this.code,
    required this.language,
    required this.palette,
    required this.fontSize,
  });

  final String code;
  final String language;
  final _MdPalette palette;
  final double fontSize;

  @override
  State<_CodeBlockView> createState() => _CodeBlockViewState();
}

class _CodeBlockViewState extends State<_CodeBlockView> {
  bool _copied = false;

  @override
  Widget build(BuildContext context) {
    final pal = widget.palette;
    return Container(
      decoration: BoxDecoration(
        color: pal.codeBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: pal.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: pal.headerBg,
              border: Border(bottom: BorderSide(color: pal.border)),
            ),
            child: Row(
              children: [
                Text(
                  widget.language.isEmpty ? 'code' : widget.language,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: pal.muted,
                  ),
                ),
                const Spacer(),
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: widget.code));
                    if (!mounted) return;
                    setState(() => _copied = true);
                    await Future<void>.delayed(const Duration(seconds: 2));
                    if (mounted) setState(() => _copied = false);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _copied ? Icons.check_rounded : Icons.copy_rounded,
                          size: 13,
                          color: _copied ? mint : pal.muted,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _copied ? 'Copied' : 'Copy',
                          style: TextStyle(fontSize: 11, color: pal.muted),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(12),
            child: Text(
              widget.code,
              style: TextStyle(
                fontFamily: 'Consolas',
                fontSize: widget.fontSize,
                height: 1.45,
                color: pal.codeFg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TableBlockView extends StatelessWidget {
  const _TableBlockView({
    required this.headers,
    required this.rows,
    required this.alignments,
    required this.baseStyle,
    required this.palette,
    required this.opener,
  });

  final List<String> headers;
  final List<List<String>> rows;
  final List<TextAlign> alignments;
  final TextStyle baseStyle;
  final _MdPalette palette;
  final ValueChanged<String> opener;

  @override
  Widget build(BuildContext context) {
    final colCount = headers.length;
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth.isFinite ? constraints.maxWidth : 640.0;
        // Size columns proportionally to their content so short labels like
        // "Shot" or "Time" stay compact while description columns get room.
        final weights = <double>[];
        for (int c = 0; c < colCount; c++) {
          var maxLen = headers[c].trim().length;
          for (final row in rows) {
            if (c < row.length) {
              final len = row[c].trim().length;
              if (len > maxLen) maxLen = len;
            }
          }
          weights.add(maxLen.clamp(6, 96).toDouble());
        }
        final totalWeight = weights.fold<double>(0, (a, b) => a + b);
        final minPerCol = <double>[
          for (final w in weights)
            (w <= 10 ? 54.0 : (w <= 20 ? 84.0 : (w <= 42 ? 140.0 : 210.0))),
        ];
        final desiredW = minPerCol.fold<double>(0, (a, b) => a + b).clamp(0.0, 1400.0);
        final needsScroll = desiredW > maxW + 1;
        final colWidths = <int, TableColumnWidth>{
          for (int c = 0; c < colCount; c++)
            c: needsScroll
                ? FixedColumnWidth(minPerCol[c])
                : FlexColumnWidth(weights[c] / (totalWeight == 0 ? 1 : totalWeight)),
        };

        final table = Table(
          columnWidths: colWidths,
          defaultVerticalAlignment: TableCellVerticalAlignment.top,
          border: TableBorder(
            horizontalInside: BorderSide(color: palette.border, width: 1),
            verticalInside: BorderSide(color: palette.border.withValues(alpha: 0.55), width: 0.8),
          ),
          children: [
            TableRow(
              decoration: BoxDecoration(color: palette.headerBg),
              children: [
                for (int c = 0; c < colCount; c++)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                    child: Text.rich(
                      TextSpan(
                        children: _buildInlineSpans(
                          headers[c],
                          baseStyle.copyWith(fontWeight: FontWeight.w700),
                          palette,
                          opener,
                        ),
                      ),
                      textAlign: c < alignments.length ? alignments[c] : TextAlign.left,
                    ),
                  ),
              ],
            ),
            for (int r = 0; r < rows.length; r++)
              TableRow(
                decoration: BoxDecoration(
                  color: r.isOdd ? palette.altRowBg : Colors.transparent,
                ),
                children: [
                  for (int c = 0; c < colCount; c++)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                      child: Text.rich(
                        TextSpan(
                          children: _buildInlineSpans(
                            c < rows[r].length ? rows[r][c] : '',
                            baseStyle,
                            palette,
                            opener,
                          ),
                        ),
                        textAlign: c < alignments.length ? alignments[c] : TextAlign.left,
                      ),
                    ),
                ],
              ),
          ],
        );

        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: palette.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: needsScroll
              ? SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(width: desiredW, child: table),
                )
              : table,
        );
      },
    );
  }
}

/// Short readable label for a bare URL (keeps YouTube video links compact
/// without throwing away the destination).
String _formatBareUrlLabel(String rawUrl) {
  final uri = Uri.tryParse(rawUrl);
  if (uri == null) return rawUrl;
  final host = uri.host.replaceFirst(RegExp(r'^www\.'), '');
  if (host == 'youtube.com' || host == 'm.youtube.com') {
    if (uri.path == '/watch') {
      final v = uri.queryParameters['v'];
      if (v != null && v.isNotEmpty) return 'youtube.com/watch?v=$v';
    }
    if (uri.path.startsWith('/shorts/')) {
      return 'youtube.com${uri.path}';
    }
    if (uri.path.startsWith('/@')) {
      return 'youtube.com${uri.path}';
    }
  }
  final path = uri.path == '/' ? '' : uri.path;
  final label = '$host$path';
  return label.length <= 54 ? label : '${label.substring(0, 51)}…';
}

/// Recursive CommonMark-safe inline tokenizer.
///
/// Priority order prevents the exact bugs from the user's screenshot:
/// 1. `[label](https://...)` markdown link
/// 2. `` `inline code` `` (never swallowed by surrounding `*...*`)
/// 3. Bare `https://...` URL (matched BEFORE `*`/`_` so underscores in
///    YouTube IDs like `8H_kI3jisUc` or `l6wc3_g3phc` never turn text italic!)
/// 4. `***bold italic***`
/// 5. `**bold**` (recursively parses inner `` `code` ``, `*italic*`, and links)
/// 6. `*italic*` (recursively parses inner `` `code` ``, `**bold**`, and links)
/// 7. Word-boundary `_italic_`
List<InlineSpan> _buildInlineSpans(
  String text,
  TextStyle style,
  _MdPalette pal,
  ValueChanged<String> opener, {
  int depth = 0,
}) {
  if (text.isEmpty || depth > 5) {
    return [TextSpan(text: text, style: style)];
  }
  final spans = <InlineSpan>[];
  final tokenRe = RegExp(
    r'\[([^\]]+)\]\((https?://(?:[^()\s]|\([^()\s]*\))+)\)'
    r'|`([^`\n]+)`'
    r'|(https?://(?:\([^()\s<>]*\)|[^\s<>\]\)])+)'
    r'|\*\*\*([^\n]+?)\*\*\*'
    r'|\*\*([^\n]+?)\*\*'
    r'|\*([^\s*\n](?:[^\n]*?[^\s*\n])?)\*'
    r'|(?<![A-Za-z0-9_])_([^\s_\n](?:[^\n]*?[^\s_\n])?)_(?![A-Za-z0-9_])',
  );

  var cursor = 0;
  for (final m in tokenRe.allMatches(text)) {
    if (m.start > cursor) {
      spans.add(TextSpan(text: text.substring(cursor, m.start), style: style));
    }

    final linkLabel = m.group(1);
    final linkUrl = m.group(2);
    final codeTxt = m.group(3);
    final bareUrl = m.group(4);
    final boldItalic = m.group(5);
    final bold = m.group(6);
    final italicStar = m.group(7);
    final italicUnder = m.group(8);

    if (linkLabel != null && linkUrl != null) {
      spans.add(TextSpan(
        text: linkLabel,
        style: style.copyWith(
          color: pal.link,
          decoration: TextDecoration.underline,
          decorationColor: pal.link.withValues(alpha: 0.42),
          fontWeight: style.fontWeight ?? FontWeight.w500,
        ),
        recognizer: TapGestureRecognizer()..onTap = () => opener(linkUrl),
      ));
    } else if (codeTxt != null) {
      spans.add(TextSpan(
        text: ' $codeTxt ',
        style: style.copyWith(
          fontFamily: 'Consolas',
          fontSize: (style.fontSize ?? 15) - 1.3,
          color: pal.codeFg,
          backgroundColor: pal.codeBg,
          fontStyle: FontStyle.normal,
          letterSpacing: 0,
        ),
      ));
    } else if (bareUrl != null) {
      // Trim trailing punctuation commonly attached to prose URLs.
      var cleanUrl = bareUrl;
      var trailing = '';
      while (cleanUrl.isNotEmpty &&
          RegExp(r'[.,;:!?]').hasMatch(cleanUrl[cleanUrl.length - 1])) {
        trailing = cleanUrl[cleanUrl.length - 1] + trailing;
        cleanUrl = cleanUrl.substring(0, cleanUrl.length - 1);
      }
      spans.add(TextSpan(
        text: _formatBareUrlLabel(cleanUrl),
        style: style.copyWith(
          color: pal.link,
          fontStyle: FontStyle.normal,
          decoration: TextDecoration.underline,
          decorationColor: pal.link.withValues(alpha: 0.36),
        ),
        recognizer: TapGestureRecognizer()..onTap = () => opener(cleanUrl),
      ));
      if (trailing.isNotEmpty) {
        spans.add(TextSpan(text: trailing, style: style));
      }
    } else if (boldItalic != null) {
      spans.addAll(_buildInlineSpans(
        boldItalic,
        style.copyWith(fontWeight: FontWeight.w700, fontStyle: FontStyle.italic),
        pal,
        opener,
        depth: depth + 1,
      ));
    } else if (bold != null) {
      spans.addAll(_buildInlineSpans(
        bold,
        style.copyWith(fontWeight: FontWeight.w600),
        pal,
        opener,
        depth: depth + 1,
      ));
    } else if (italicStar != null) {
      spans.addAll(_buildInlineSpans(
        italicStar,
        style.copyWith(fontStyle: FontStyle.italic),
        pal,
        opener,
        depth: depth + 1,
      ));
    } else if (italicUnder != null) {
      spans.addAll(_buildInlineSpans(
        italicUnder,
        style.copyWith(fontStyle: FontStyle.italic),
        pal,
        opener,
        depth: depth + 1,
      ));
    }

    cursor = m.end;
  }

  if (cursor < text.length) {
    spans.add(TextSpan(text: text.substring(cursor), style: style));
  }
  return spans;
}

List<String> _splitTableRow(String line) {
  var trimmed = line.trim();
  if (trimmed.startsWith('|')) trimmed = trimmed.substring(1);
  if (trimmed.endsWith('|')) trimmed = trimmed.substring(0, trimmed.length - 1);
  final cells = <String>[];
  final buf = StringBuffer();
  for (int i = 0; i < trimmed.length; i++) {
    final ch = trimmed[i];
    if (ch == '\\' && i + 1 < trimmed.length && trimmed[i + 1] == '|') {
      buf.write('|');
      i++;
    } else if (ch == '|') {
      cells.add(buf.toString().trim());
      buf.clear();
    } else {
      buf.write(ch);
    }
  }
  cells.add(buf.toString().trim());
  return cells;
}

bool _isTableSeparator(String line) {
  final t = line.trim();
  if (!t.contains('|') || !t.contains('-')) return false;
  final cells = _splitTableRow(t);
  return cells.isNotEmpty &&
      cells.every((c) => RegExp(r'^:?-{2,}:?$').hasMatch(c.trim()));
}

TextAlign _parseTableAlign(String cell) {
  final c = cell.trim();
  if (c.startsWith(':') && c.endsWith(':')) return TextAlign.center;
  if (c.endsWith(':')) return TextAlign.right;
  return TextAlign.left;
}

List<_Block> _parseBlocks(String input) {
  final out = <_Block>[];
  final lines = input.replaceAll('\r\n', '\n').split('\n');
  var i = 0;
  final para = <String>[];

  void flushPara() {
    if (para.isNotEmpty) {
      out.add(_Block(_BlockKind.paragraph, para.join('\n')));
      para.clear();
    }
  }

  while (i < lines.length) {
    final line = lines[i];
    final trimmed = line.trim();

    // Fenced code block
    if (trimmed.startsWith('```')) {
      flushPara();
      final lang = trimmed.substring(3).trim();
      final code = <String>[];
      i++;
      while (i < lines.length && !lines[i].trim().startsWith('```')) {
        code.add(lines[i]);
        i++;
      }
      out.add(_Block(_BlockKind.code, code.join('\n'), lang: lang));
      i++;
      continue;
    }

    if (trimmed.isEmpty) {
      flushPara();
      i++;
      continue;
    }

    // Horizontal rule
    if (RegExp(r'^([-*_])\s*(?:\1\s*){2,}$').hasMatch(trimmed)) {
      flushPara();
      out.add(const _Block(_BlockKind.rule, ''));
      i++;
      continue;
    }

    // GFM Table (header row + separator row)
    if (line.contains('|') && i + 1 < lines.length && _isTableSeparator(lines[i + 1])) {
      flushPara();
      final headers = _splitTableRow(line);
      final sepCells = _splitTableRow(lines[i + 1]);
      final aligns = sepCells.map(_parseTableAlign).toList();
      i += 2;
      final rows = <List<String>>[];
      while (i < lines.length) {
        final rLine = lines[i].trim();
        if (rLine.isEmpty || !rLine.contains('|')) break;
        if (_isTableSeparator(rLine)) {
          i++;
          continue;
        }
        rows.add(_splitTableRow(rLine));
        i++;
      }
      out.add(_Block(
        _BlockKind.table,
        '',
        headers: headers,
        rows: rows,
        alignments: aligns,
      ));
      continue;
    }

    // Heading (#..####)
    final heading = RegExp(r'^(#{1,4})\s+(.+)$').firstMatch(trimmed);
    if (heading != null) {
      flushPara();
      out.add(_Block(
        _BlockKind.heading,
        heading.group(2)!.trim(),
        level: heading.group(1)!.length,
      ));
      i++;
      continue;
    }

    // Blockquote
    if (trimmed.startsWith('>')) {
      flushPara();
      final qLines = <String>[];
      while (i < lines.length && lines[i].trim().startsWith('>')) {
        qLines.add(lines[i].trim().replaceFirst(RegExp(r'^>\s?'), ''));
        i++;
      }
      out.add(_Block(_BlockKind.quote, qLines.join('\n')));
      continue;
    }

    // Bullet list
    final bullet = RegExp(r'^(\s*)[-*•]\s+(.+)$').firstMatch(line);
    if (bullet != null) {
      flushPara();
      final indent = (bullet.group(1)!.length ~/ 2).clamp(0, 3);
      out.add(_Block(_BlockKind.bullet, bullet.group(2)!, prefix: '•', indent: indent));
      i++;
      continue;
    }

    // Numbered list
    final numbered = RegExp(r'^(\s*)(\d+\.)\s+(.+)$').firstMatch(line);
    if (numbered != null) {
      flushPara();
      final indent = (numbered.group(1)!.length ~/ 2).clamp(0, 3);
      out.add(_Block(
        _BlockKind.bullet,
        numbered.group(3)!,
        prefix: numbered.group(2)!,
        indent: indent,
      ));
      i++;
      continue;
    }

    para.add(line);
    i++;
  }
  flushPara();
  return out;
}

enum _BlockKind { paragraph, heading, bullet, code, quote, rule, table }

class _Block {
  const _Block(
    this.kind,
    this.text, {
    this.prefix = '',
    this.level = 1,
    this.indent = 0,
    this.lang = '',
    this.headers = const [],
    this.rows = const [],
    this.alignments = const [],
  });

  final _BlockKind kind;
  final String text;
  final String prefix;
  final int level;
  final int indent;
  final String lang;
  final List<String> headers;
  final List<List<String>> rows;
  final List<TextAlign> alignments;
}
