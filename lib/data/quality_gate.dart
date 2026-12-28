import 'workspace.dart';

/// Quality checks that stay separate from owner approval (REL-03, QUA-04).
class QualityGate {
  static Data evaluateShort({
    int? width,
    int? height,
    required bool hasAudio,
    required bool hasCaptions,
    double durationSec = 0,
    String? noveltyHit,
  }) {
    return evaluateVideo(
      width: width, height: height, hasAudio: hasAudio, hasCaptions: hasCaptions,
      durationSec: durationSec, noveltyHit: noveltyHit, short: true,
    );
  }

  static Data evaluateVideo({
    int? width,
    int? height,
    required bool hasAudio,
    required bool hasCaptions,
    double durationSec = 0,
    String? noveltyHit,
    bool short = false,
  }) {
    final issues = <String>[];
    if (short && (width != 1080 || height != 1920)) {
      issues.add('Cut must be 1080×1920.');
    } else if (!short && (width == null || height == null ||
        width < 1080 || height < 1080 || width.isOdd || height.isOdd)) {
      issues.add('Check the output resolution and framing.');
    }
    if (!hasAudio) issues.add('Narration audio is missing.');
    if (!hasCaptions) issues.add('Timed captions are missing.');
    if (short && durationSec > 0 && (durationSec < 12 || durationSec > 60)) {
      issues.add('Duration ${durationSec.toStringAsFixed(1)}s is outside the 12–60s Short window.');
    }
    if (noveltyHit != null && noveltyHit.isNotEmpty) {
      issues.add('This angle is close to a recent post: $noveltyHit');
    }
    return {
      'ok': issues.isEmpty,
      'ready': issues.isEmpty,
      'issues': issues,
    };
  }

  /// [where] picks the drafts this reader may see, before the newest 20 are taken.
  static String? draftNovelty(
    Workspace ws,
    String text, {
    String? angle,
    String? hook,
    bool Function(Data post)? where,
  }) {
    final repeated = ws.repeated(text, where: where);
    if (repeated != null) return repeated;
    final needle = clean('${angle ?? ''} ${hook ?? ''} $text').toLowerCase();
    if (needle.length < 8) return null;
    for (final post in ws.rows('posts').where(where ?? (_) => true).take(20)) {
      final hay = clean(
        '${post["angle"] ?? ""} ${post["source"] ?? ""} ${((post["X"] as List?)?.lastOrNull ?? "")}',
      ).toLowerCase();
      if (hay.isEmpty) continue;
      final a = _terms(needle);
      final b = _terms(hay);
      if (a.length >= 3 &&
          b.isNotEmpty &&
          a.intersection(b).length / (a.length < b.length ? a.length : b.length) >=
              0.7) {
        return clip(post['source'].toString(), 70);
      }
    }
    return null;
  }

  static Set<String> _terms(String s) => s
      .toLowerCase()
      .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
      .where((w) => w.length > 3)
      .toSet();
}
