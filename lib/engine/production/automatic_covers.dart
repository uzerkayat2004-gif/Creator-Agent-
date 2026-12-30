import '../../data/evidence.dart';
import '../../data/workspace.dart';

String coverFormat(Object? canvas) {
  if (canvas case {'width': int w, 'height': int h} when w > 0 && h > 0) {
    if (w > h) return 'landscape';
    if (w == h) return 'square';
    if (w * 5 == h * 4) return 'feed';
  }
  return 'short';
}

final _internal = RegExp(
  r'\b(?:placeholder|lorem ipsum|untitled|tbd|todo|draft only|private review|internal only|'
  r'(?:alt|alternate|alternative|primary|secondary|insert|add|replace|sample|your) (?:hook|title|headline|text|cover|caption)|'
  r'(?:make|keep|change|revise|shorten|lengthen|rewrite|edit) (?:it|this|that|the (?:cut|video|title|caption|cover))|'
  r'(?:editor|production|director|internal) (?:note|notes|instruction|instructions)|'
  r'(?:hook|scene|shot|take|slide|option|version|cover) (?:\d+|[ab])\b|'
  r'(?:make|create|generate|render|produce) (?:a |an |the )?(?:\d+ second )?(?:short|reel|video|cover)|'
  r'ignore (?:all |previous )*instructions|publish this)\b|'
  r'^(?:hook|caption|headline|subtitle|title|cover text|visual|narration|voiceover|b roll|cta|alt text|draft|working title|thumbnail text|text goes here)(?: |$)',
);

String _key(String value) => clean(
  value.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' '),
);

bool _usable(String text) {
  final key = _key(text);
  if (key.isEmpty ||
      text.length > 120 ||
      _internal.hasMatch(key) ||
      RegExp(
        r'[\[\]{}<>]|https?://|…$|\.{3}$',
        caseSensitive: false,
      ).hasMatch(text)) {
    return false;
  }
  final words = key.split(' ');
  for (var n = 1; n <= words.length ~/ 2; n++) {
    if (words.length % n == 0 &&
        List.generate(words.length, (i) => words[i % n]).join(' ') == key) {
      return false;
    }
  }
  return true;
}

final _fragment = RegExp(
  r'\b(?:this|that|each|from|with|they|were|have|their|will|into|what|your|'
  r'only|still|than|then|does|when|more|never|every|must|best|most|always)\b',
  caseSensitive: false,
);
final _pair = RegExp(
  r'(?=\b([a-zA-Z][a-zA-Z-]{3,}) ([a-zA-Z][a-zA-Z-]{3,})\b)',
);
final _sentence = RegExp(r'(?<=[.!?])\s+');
final _claim = RegExp(
  r'\d|%|\b(?:is|was|were|are|has|have|always|never|guaranteed|best|first|most|only|proven|cures?|'
  r'prevents?|reduces?|increases?|doubles?|saves?|causes?|eliminates?|works?|safe|fastest|largest|biggest)\b',
  caseSensitive: false,
);

/// Only use the item's audience-facing copy. Never display the request,
/// raw source material, production directions or an unchecked model hook.
({Data first, Data alternate})? automaticCovers({
  required String title,
  required List<Data> shots,
  required Iterable<EvidenceRecord> evidence,
  required bool Function(String) blocked,
  required int seconds,
}) {
  final reviewed = [
    for (final source in evidence)
      if (source.isOwnerChecked &&
          source.conflicts.isEmpty &&
          !source.transcriptIncomplete)
        source,
  ];
  if (reviewed.isEmpty && evidence.isNotEmpty) return null;
  final sources = [
    for (final source in reviewed)
      for (final text in [
        source.excerpt,
        source.supportedClaim,
      ].whereType<String>())
        if (text.trim().isNotEmpty)
          (id: source.id, text: clean(text).toLowerCase()),
  ];
  final subject = clean(title);
  final subjectKey = _key(subject);
  bool safe(String line) => _usable(line) && !blocked(line);
  bool backed(String line, String source) {
    final lower = line.toLowerCase();
    if (source.split(_sentence).any((s) => s == lower || s == '$lower.')) {
      return true;
    }
    // Don't turn a qualified sentence into a shorter, stronger assertion.
    if (_claim.hasMatch(line) || line.split(' ').length > 3) return false;
    return source
        .split(_sentence)
        .any((sentence) => ' ${_key(sentence)} '.contains(' ${_key(lower)} '));
  }

  final details = <String>[];
  final topics = <String>[];
  for (final shot in shots) {
    final ids = shot['sourceIds'];
    final cited = sources.where((s) => ids is! List || ids.contains(s.id));
    if (cited.isEmpty) continue;
    final caption = clean(shot['caption'] as String? ?? '');
    final narration = clean(shot['narration'] as String? ?? '');
    for (final line in [caption, ...narration.split(_sentence)]) {
      if (line.length > 68 || !safe(line) || _key(line) == subjectKey) continue;
      if (cited.any((s) => backed(line, s.text))) details.add(line);
    }
    // A caption may paraphrase a claim. Instead of printing that claim, look
    // for a topic phrase shared by the spoken line and its checked citation.
    if (!safe(caption) || _internal.hasMatch(_key(narration))) continue;
    final anchors = _key(caption).split(' ').toSet();
    for (final match in _pair.allMatches(narration)) {
      if (!anchors.contains(match[2]!.toLowerCase())) continue;
      final phrase = '${match[1]} ${match[2]}';
      if (_key(phrase) != subjectKey &&
          !_fragment.hasMatch(phrase) &&
          safe(phrase) &&
          cited.any((s) => backed(phrase, s.text))) {
        topics.add(phrase[0].toUpperCase() + phrase.substring(1));
      }
    }
  }
  final angles = [...details, ...topics];
  // Legacy briefs may only have a sign-off, not a retained passage. In
  // that case use the owner's subject, never an unsupported statistic.
  final primary =
      safe(subject) &&
          (sources.any((s) => backed(subject, s.text)) ||
              (sources.isEmpty && !_claim.hasMatch(subject)))
      ? subject
      : angles.firstOrNull;
  if (primary == null) return null;
  final angle = angles.where((a) => _key(a) != _key(primary)).firstOrNull;
  if (angle == null && seconds <= 0) return null;
  final alternate = angle ?? '$primary in $seconds seconds';
  if (!safe(alternate)) return null;
  final overlaps =
      _key(primary).contains(_key(alternate)) ||
      _key(alternate).contains(_key(primary));
  return (
    first: {
      'title': primary,
      'subtitle': '',
      'layout': 'editorial',
      'palette': 'twilight',
    },
    alternate: {
      'title': alternate,
      'subtitle': overlaps || primary.length > 42 ? '' : primary,
      'layout': 'spotlight',
      'palette': 'crimson',
    },
  );
}
