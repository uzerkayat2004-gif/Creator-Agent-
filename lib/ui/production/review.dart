import '../../data/workspace.dart';

enum ReviewPhase {
  planned('planned', 'Planned'),
  analyzing('analyzing', 'Analyzing'),
  footage('needs_footage', 'Needs footage'),
  editing('editing', 'Editing'),
  preview('preview_ready', 'Preview ready'),
  rendering('rendering', 'Rendering'),
  checking('checking', 'Checking'),
  blocked('blocked', 'Blocked'),
  failed('failed', 'Failed'),
  ready('ready_for_review', 'Ready for private review');

  const ReviewPhase(this.key, this.title);
  final String key, title;

  static ReviewPhase? read(Object? value) =>
      values.where((phase) => phase.key == value).firstOrNull;
}

enum ReviewAction {
  pause,
  resume,
  retry,
  cancel,
  revise,
  feedback,
  cover,
  pin,
  undo,
  redo,
  approve,
  export,
  preview,
  finish,
}

/// An adapter must recheck the scope and current revision before writing.
/// Selection indexes refer to the displayed version, starting at zero.
typedef ReviewScope = ({String projectId, String itemId, String jobId});

class ReviewCommand {
  const ReviewCommand(
    this.scope,
    this.action, {
    this.variant,
    this.text = '',
    this.slide,
    this.cover,
    this.positionMs,
  });
  final ReviewScope scope;
  final ReviewAction action;
  final ReviewVariant? variant;
  final String text;
  final int? slide, cover, positionMs;
}

class ReviewResult {
  const ReviewResult({this.message = '', this.question = ''});
  final String message, question;
}

abstract interface class ReviewStore {
  ReviewStatus status();
  Future<List<ReviewVariant>> load();
  Future<ReviewResult> apply(ReviewCommand command);
}

class ReviewStatus {
  const ReviewStatus({
    required this.scope,
    required this.title,
    required this.phase,
    this.decision = '',
    this.detail = '',
    this.progress,
    this.paused = false,
    this.cancelled = false,
    this.controls = const {},
    this.revision,
    this.steps = const [],
  });
  final ReviewScope scope;
  final String title, decision, detail;
  final ReviewPhase phase;
  final double? progress;
  final bool paused, cancelled;
  final Set<ReviewAction> controls;
  final Object? revision;
  final List<({String title, bool done})> steps;

  String get label => cancelled
      ? 'Cancelled'
      : paused
      ? 'Paused'
      : phase.title;
}

class ReviewVariant {
  const ReviewVariant({
    required this.id,
    required this.destination,
    required this.current,
    this.accountRef = '',
    this.accountLabel = '',
    this.draftDigest,
    this.renderTarget,
    this.before,
    this.actions = const {},
    this.approved = false,
    this.pinned = false,
    this.feedback = const [],
    this.beforeFeedback = const [],
  });
  final String id, destination, accountRef, accountLabel;
  final String? draftDigest;
  final ({String layout, int version, String? account})? renderTarget;
  final ReviewVersion current;
  final ReviewVersion? before;
  final bool approved, pinned;
  final List<String> feedback, beforeFeedback;
  final Set<ReviewAction> actions;
}

/// Media paths here are resolved local files, after store scope/rights checks.
/// The id identifies the revision, not the destination.
class ReviewVersion {
  const ReviewVersion({
    required this.id,
    required this.number,
    this.title = '',
    this.copy = '',
    this.description = '',
    this.changed = '',
    this.video,
    this.captionsBurned = false,
    this.timeline,
    this.poster,
    this.durationMs = 0,
    this.covers = const [],
    this.slides = const [],
    this.cover,
    this.notes = const [],
    this.warnings = const [],
    this.missingMedia = false,
    this.cut,
  });
  final String id, title, copy, description, changed;
  final int number;
  final String? video, poster;
  final bool captionsBurned;
  final int durationMs;
  final ReviewTimeline? timeline;
  final List<ReviewImage> covers, slides;
  final int? cover;
  final List<String> notes, warnings;
  final bool missingMedia;

  /// The timeline this destination version was rendered from.
  final int? cut;

  String get label =>
      cut == null ? 'Version $number' : 'Version $number · Timeline $cut';
}

typedef ReviewImage = ({String path, String alt});
typedef ReviewCue = ({int startMs, int endMs, String text});

/// Accepts Timeline.toJson() for the exact version being watched. Keep
/// rounding at the player boundary, never sum rounded clip lengths.
class ReviewTimeline {
  ReviewTimeline.fromJson(Data json) {
    final rate = (json['rate'] as String).split('/').map(int.parse).toList();
    if (rate.length != 2 || rate.any((v) => v <= 0)) {
      throw const FormatException('Invalid frame rate');
    }
    int time(int frame) => (frame * 1000 * rate.last / rate.first).round();
    Iterable<Map> rows(String key) =>
        (json[key] as List? ?? []).whereType<Map>();
    ReviewCue cue(Map row, String text) => (
      startMs: time(row['start'] as int),
      endMs: time(row['end'] as int),
      text: text,
    );
    final video = {
      for (final t in rows('tracks'))
        if (t['kind'] == 'video') t['id']: t['role'],
    };
    final clips =
        rows('clips').where((c) => video.containsKey(c['trackId'])).toList()
          ..sort((a, b) => (a['start'] as int).compareTo(b['start'] as int));
    for (final (i, clip) in clips.indexed) {
      final kind = switch (video[clip['trackId']]) {
        'screen' => 'Screen',
        'camera' => 'Camera',
        'broll' => 'Cutaway',
        'graphics' => 'Graphic',
        'titles' => 'Title',
        _ => 'Picture',
      };
      shots.add(cue(clip, 'Shot ${i + 1} · $kind'));
    }
    for (final (i, chapter) in rows('chapters').indexed) {
      chapters.add(cue(chapter, plain(chapter['title'], 'Chapter ${i + 1}')));
    }
    for (final c in rows('captions')) {
      final speaker = plain(c['speaker']);
      captions.add(
        cue(
          c,
          [
            if (speaker.isNotEmpty) '$speaker:',
            plain(c['text']),
            if (c['uncertain'] == true) '(check wording)',
          ].join(' '),
        ),
      );
    }
    captions.sort((a, b) => a.startMs.compareTo(b.startMs));
  }

  final chapters = <ReviewCue>[],
      shots = <ReviewCue>[],
      captions = <ReviewCue>[];
}

String reviewTime(int ms) {
  final seconds = ms ~/ 1000;
  final minutes = seconds ~/ 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return '${minutes >= 60 ? '${minutes ~/ 60}:' : ''}${two(minutes % 60)}:${two(seconds % 60)}';
}

// Job failures can contain paths, command names or provider diagnostics.
// Never pass a raw exception to a review surface.
final _technical = RegExp(
  r'''\\|(?:^|\s|[("'=])/(?:\S+)|\b(?:production|items|outputs)/|\b[A-Z]:/|\b\w+_\w+\b|\b(?:ffmpeg|ffprobe|exception|traceback)\b|\b[A-Z]\d{3,}\b|\b[a-f\d]{32,}\b''',
  caseSensitive: false,
);
String plain(Object? value, [String fallback = '']) {
  if (value is! String || value.trim().isEmpty || _technical.hasMatch(value)) {
    return fallback;
  }
  return value.trim();
}
