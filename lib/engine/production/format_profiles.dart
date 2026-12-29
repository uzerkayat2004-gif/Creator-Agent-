import '../../data/memory_meaning.dart';

/// Local composition targets. Online limits can depend on account entitlements
/// and are deliberately left unknown until a verified source supplies them.
final class FormatProfile {
  const FormatProfile._(
    this.destination,
    this.format,
    this.canvas,
    this.supported,
  );

  static const version = 1;
  final String destination;
  final String format;
  final (int, int)? canvas;
  final bool supported;
  static const _vertical = (1080, 1920);
  static const _wide = (1920, 1080);
  static const _square = (1080, 1080);
  static const _feed = (1080, 1350);
  static const _targets = <String, Map<String, (int, int)?>>{
    'x': {
      'post': null,
      'thread': null,
      'still': _square,
      'video': _wide,
      'short_video': _vertical,
    },
    'linkedin': {
      'post': null,
      'article': null,
      'video': _wide,
      'document': _feed,
    },
    'youtube': {
      'short': _vertical,
      'short_video': _vertical,
      'long_video': _wide,
      'thumbnail': (1280, 720),
      'cover': _vertical,
      'community': null,
    },
    'instagram': {
      'reel': _vertical,
      'feed': _feed,
      'carousel': _feed,
      'story': _vertical,
      'cover': _vertical,
      'still': _square,
    },
    'tiktok': {
      'short_video': _vertical,
      'video': _vertical,
      'cover': _vertical,
    },
    'newsletter': {'newsletter': null},
    'blog': {'article': null},
    'podcast': {'show_notes': null, 'audio': null},
    'editor': {'handoff': null},
  };

  factory FormatProfile.forDestination(String destination, String format) {
    final key = destinationId(destination.split(' · ').first);
    final name = format.trim().toLowerCase();
    final choices = _targets[key];
    return FormatProfile._(
      key,
      name,
      choices?[name],
      choices?.containsKey(name) == true,
    );
  }

  Map<String, dynamic> toJson() => {
    'version': version,
    'destination': destination,
    'format': format,
    'supported': supported,
    'delivery': 'private_manual_export',
    if (canvas case (final w, final h)) 'canvas': {'width': w, 'height': h},
    'unknownLimits': [
      if (!supported) 'format support',
      'account eligibility',
      'text length',
      'attachment count',
      'upload size',
      'duration',
    ],
  };
}

/// Framing is independent of running time (e.g. a square cut of a talk).
enum VideoCanvas {
  portrait(FormatProfile._vertical, 'portrait 9:16'),
  landscape(FormatProfile._wide, 'landscape 16:9'),
  square(FormatProfile._square, 'square 1:1'),
  feed(FormatProfile._feed, 'feed 4:5');

  const VideoCanvas(this.size, this.label);
  final (int, int) size;
  final String label;
  String get description => '$label (${size.$1}×${size.$2})';
  Map<String, int> toJson() => {'width': size.$1, 'height': size.$2};

  static VideoCanvas? saved(Object? data) => data is Map
      ? values
            .where((v) => v.size == (data['width'], data['height']))
            .firstOrNull
      : null;

  static final _framing = RegExp(
    r'\b(?:(landscape|horizontal|widescreen|16:9|1920x1080)|'
    r'(portrait|vertical|9:16|1080x1920)|(square|1:1|1080x1080)|'
    r'(4:5|1080x1350))\b',
  );

  static VideoCanvas? requested(String text) {
    final input = text.toLowerCase().replaceAllMapped(
      RegExp(r'(\d)\s*([:×x])\s*(?=\d)'),
      (m) => m[1]! + (m[2] == ':' ? ':' : 'x'),
    );
    for (final match in _framing.allMatches(input)) {
      final before = input.substring(0, match.start);
      if (RegExp(
        r"\b(?:not|no|avoid|instead of|rather than|without) (?:a |the )?$",
      ).hasMatch(before)) {
        continue;
      }
      if (match[1] != null) return landscape;
      if (match[2] != null) return portrait;
      if (match[3] != null) return square;
      return feed;
    }
    return null;
  }
}

/// A verified, self-contained thought. Boundaries are exclusive at the end
/// and expressed in the original recording's integer timebase.
final class ClipChoice {
  const ClipChoice({
    required this.assetId,
    required this.sha256,
    required this.start,
    required this.end,
    required this.ticksPerSecond,
    required this.context,
  });

  final String assetId, sha256, context;
  final int start, end, ticksPerSecond;

  /// Use a single range, including pauses between cues. Refuse to shorten a
  /// thought to fit the destination or to round a cut across a spoken cue.
  static List<ClipChoice> fromCues({
    required String assetId,
    required String sha256,
    required int duration,
    required int ticksPerSecond,
    required List<Map<String, dynamic>> cues,
    int? maximumTicks,
  }) {
    if (assetId.isEmpty ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256) ||
        duration <= 0 ||
        ticksPerSecond <= 0) {
      throw const FormatException('Choose a verified recording and clock.');
    }
    final choices = <ClipChoice>[];
    int? start;
    int previous = 0;
    final words = <String>[];
    for (final cue in cues) {
      final left = cue['start'] as int;
      final right = cue['end'] as int;
      if (left < previous ||
          right <= left ||
          right > duration ||
          (cue['assetId'] ?? assetId) != assetId ||
          (cue['sha256'] ?? sha256) != sha256) {
        throw const FormatException(
          'Check the recording and original cue order.',
        );
      }
      previous = right;
      if (cue['startsThought'] == true ||
          cue['verified'] != true ||
          cue['uncertain'] == true) {
        words.clear();
        start = null;
      }
      if (cue['verified'] != true || cue['uncertain'] == true) continue;
      if (cue['startsThought'] == true) start = left;
      if (start == null) continue;
      final text = (cue['text'] as String).trim();
      if (text.isEmpty) throw const FormatException('Check the spoken words.');
      words.add(text);
      if (cue['endsThought'] == true) {
        if (maximumTicks == null || right - start <= maximumTicks) {
          choices.add(
            ClipChoice(
              assetId: assetId,
              sha256: sha256,
              start: start,
              end: right,
              ticksPerSecond: ticksPerSecond,
              context: words.join(' '),
            ),
          );
        }
        start = null;
      }
    }
    return choices;
  }

  Map<String, dynamic> toJson() => {
    'assetId': assetId,
    'sha256': sha256,
    'sourceIn': '$start/$ticksPerSecond',
    'sourceOut': '$end/$ticksPerSecond',
    'context': context,
  };
}
