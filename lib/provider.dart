import 'dart:convert';

/// Pure draft formatting helpers.
/// Note: The legacy one-shot CLI writer (`WritingProvider`) was removed in 0.3.0.
/// All chat and project drafting requests route exclusively through OpenClaw.
Map<String, dynamic> readPair(String s) {
  final start = s.indexOf('{');
  final end = s.lastIndexOf('}');
  if (start < 0 || end <= start) {
    throw const FormatException('Missing JSON object in draft response');
  }
  final j = jsonDecode(s.substring(start, end + 1));
  if (j is! Map<String, dynamic> ||
      j['X'] is! String ||
      j['LinkedIn'] is! String ||
      (j['X'] as String).trim().isEmpty ||
      (j['LinkedIn'] as String).trim().isEmpty) {
    throw const FormatException('Missing X or LinkedIn draft text');
  }
  return j;
}
