import '../data/workspace.dart';

/// What the creator wants done with a message. Being told a story is
/// [conversation]; only an explicit or authorized request is [make].
enum CreatorGoal {
  conversation,
  discussion,
  currentResearch,
  ideaOnly,
  saveOnly,
  setup,
  make,
  revise,
  status,
  pause,
  cancel,
  resume,
}

/// The reading of one creator-authored message, shared by every entry point.
class CreatorIntent {
  const CreatorIntent({
    required this.goal,
    this.contentClass,
    this.destinations = const [],
    this.format,
    this.itemId,
    this.stopAt,
    this.private = false,
    this.oneOff = false,
    this.needsFreshEvidence = false,
    this.publishRequested = false,
  });

  final CreatorGoal goal;

  /// For example `founder_setback` or `history_story`.
  final String? contentClass;

  /// Platforms named in this message, such as `x` or `linkedin`. Empty means
  /// the creator did not say, so the working brief decides.
  final List<String> destinations;

  /// Format named in this message, such as `text` or `short_video`.
  final String? format;
  final String? itemId;

  /// Where to stop, for example `outline`, `research` or `no_render`.
  final String? stopAt;
  final bool private;

  /// The choices apply to this message only and never change a standing rule.
  final bool oneOff;
  final bool needsFreshEvidence;

  /// The creator asked to post. This is recorded and never authorizes it.
  final bool publishRequested;
}

/// Where a creative choice came from, most binding first.
enum ChoiceSource { currentRequest, explicitRule, learned, projectDefault }

class CreativeChoice {
  const CreativeChoice(
    this.dimension,
    this.value,
    this.source, {
    this.recordId,
    this.destination,
  });

  /// For example `destination`, `format`, `duration`, `voice` or `captions`.
  final String dimension;
  final Object value;
  final ChoiceSource source;

  /// The memory record behind it, so the choice can be explained or revoked.
  final String? recordId;

  /// The platform this applies to, when it is not for every version.
  final String? destination;
}

/// The bounded, inspectable set of preferences one piece of work uses.
class WorkingBrief {
  const WorkingBrief({
    this.choices = const [],
    this.explanation = '',
    this.question,
    this.startsWithoutAsking = false,
    this.suggestions = const [],
    this.existingWorkId,
    this.startedByRuleId,
  });

  final List<CreativeChoice> choices;

  /// One truthful sentence for the creator about the precedent used.
  final String explanation;

  /// The single question to ask when explicit rules truly conflict.
  final String? question;

  /// True when an explicit creator rule authorizes private preparation of this
  /// kind of story without a further command.
  final bool startsWithoutAsking;

  /// Likely choices with too little evidence to apply without asking.
  final List<CreativeChoice> suggestions;

  /// Saved private work for this same story, to revise or give a fresh angle.
  final String? existingWorkId;

  /// The creator's rule behind [startsWithoutAsking]. Work it started stops
  /// when the rule is gone.
  final String? startedByRuleId;

  List<Object> valuesOf(String dimension) => [
    for (final c in choices)
      if (c.dimension == dimension) c.value,
  ];
}

typedef ReadIntent =
    CreatorIntent Function(
      Workspace workspace,
      String text, {
      required String threadKey,
    });

typedef ResolveBrief =
    WorkingBrief Function(
      Workspace workspace,
      String text,
      CreatorIntent intent, {
      String? projectId,
      String? accountId,
      DateTime? now,
    });

/// Starts or resumes private work once per [requestId] and returns the job
/// record. It never publishes.
typedef StartPrivateWork =
    Future<Data> Function({
      required String text,
      required CreatorIntent intent,
      required WorkingBrief brief,
      required String threadKey,
      required String requestId,
      String? projectId,
    });
