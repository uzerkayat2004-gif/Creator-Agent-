import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../tools/skill.dart';
import '../footage_analysis.dart';
import '../../data/memory_meaning.dart' show destinationId;
import '../../data/workspace.dart';
import '../../data/workspace_contracts.dart';
import '../phase1_contracts.dart';
import '../project_brief.dart';
import '../read_intent.dart';
import '../turn_policy.dart';

enum DesiredOutcome {
  advice,
  ideaOnly,
  researchOnly,
  save,
  scriptOnly,
  recordingDirection,
  analyzeOnly,
  roughCut,
  preview,
  finish,
  revise,
  export,
}

/// Read only the creator's own instruction, before the attachment envelope.
String creatorRequest(String input) => unquoted(input)
    .split(
      RegExp(
        r'(?:^|\n)\s*(?:attached files?|attachments?|(?:pasted )?(?:transcript|metadata|web ?page|file contents?|chat log))\s*:',
        caseSensitive: false,
      ),
    )
    .first
    .trim();

bool conversationOnly(String input) {
  final text = creatorRequest(input);
  return text.isEmpty ||
      marksPrivate(text) ||
      RegExp(
        r"^(?:here (?:it is|you go|are the files)|fyi|for reference|just sharing|file attached|attached|here.s (?:the|my) (?:file|clip|video))[.! ]*$"
        r"|\b(?:just (?:talking|chatting|thinking out loud)|hear me out|nothing to make|only sharing|no action|don.t start|do not start|don.t make anything|hold off on production)\b"
        r"|^(?:if |suppose |imagine |what if |i wonder |i was thinking |the (?:page|transcript|website|file) (?:says|reads)[: ])",
        caseSensitive: false,
      ).hasMatch(text);
}

bool rehearsalRequest(String text) =>
    RegExp(
      r'\b(?:rehears\w*|dry run|run[- ]of[- ]show)\b',
      caseSensitive: false,
    ).hasMatch(text) &&
    RegExp(
      r'\b(?:live[- ]?stream|stream|broadcast|live show)\b',
      caseSensitive: false,
    ).hasMatch(text);

/// Refine the Phase 1 clause reader. Merely mentioning an output format or
/// quoting a previous instruction doesn't authorize a stage.
DesiredOutcome desiredOutcome(String input, CreatorIntent read) {
  final text = creatorRequest(input).toLowerCase();
  bool has(String p) => RegExp(p).hasMatch(text);
  if (conversationOnly(input) || read.private || TurnLimits.parse(text).noTools) {
    return DesiredOutcome.advice;
  }
  if (read.goal == CreatorGoal.saveOnly) return DesiredOutcome.save;
  if (read.goal == CreatorGoal.ideaOnly) return DesiredOutcome.ideaOnly;
  if (read.stopAt == 'research') return DesiredOutcome.researchOnly;
  final action = text.replaceFirst(
    RegExp(
      r"^(?:(?:hey|ok|okay|please|now|just|only|then|can you|could you|would you|will you|i want you to|i need you to|go ahead and|let.s)[, ]+)*",
    ),
    '',
  );
  bool starts(String p) => RegExp('^(?:$p)\\b').hasMatch(action);
  if (starts(
    r'how do i edit|should|why|where|when|would it|is it|do you think|any tips|what do you think|explain',
  )) {
    return DesiredOutcome.advice;
  }
  final ask =
      read.goal == CreatorGoal.make ||
      starts(
        r'give|show|send|assemble|put|cut|edit|make|build|produce|render|create|finish|generate|preview|export|bundle|package|prepare|plan|rehearse|i need|i want|i.d like|let me see|do|turn|stitch|deliver|finali[sz]e',
      );
  if (starts(
            r'analy[sz]e|inspect|evaluate|audit|assess|review|compare|check|go through|look through|look over|pick the best',
          ) &&
          has(
            r'\b(?:footage|takes?|recordings?|clips?|rushes|dailies|raw files|camera rolls?|audio tracks?|these files)\b',
          ) &&
          !has(
            r'\b(?:then|and) (?:make|produce|cut|build|assemble|render)\b',
          ) ||
      ask && has(r'\b(?:analysis only|analy[sz]e only)\b')) {
    return DesiredOutcome.analyzeOnly;
  }
  if (read.stopAt == 'shot_list' ||
      has(
        r'\b(?:what (?:else |exactly )?(?:do|should|must) i (?:need to )?(?:record|shoot|film|capture)|what (?:shots?|footage|angles?) (?:do|are|should)|how (?:do|should) i (?:record|film|shoot)|which (?:shots|takes|angles) (?:are missing|do i need))\b',
      ) ||
      (ask || starts(r'direct|guide|tell|list|write|draft')) &&
          has(
            r'\b(?:shot ?list|recording (?:guide|directions?|checklist)|what to (?:record|film|shoot)|shooting plan|missing shots?)\b',
          )) {
    return DesiredOutcome.recordingDirection;
  }
  if (const {'script', 'outline'}.contains(read.stopAt) ||
      starts(
            r'script|outline|write|draft|give|prepare|create|make|i need|i want|send|sketch',
          ) &&
          has(
            r'\b(?:script|outline|story beats|beat sheet|teleprompter (?:text|copy))\b',
          ) &&
          !has(
            r'\b(?:from|using|use|with|based on) (?:this |the |my |that |our )?(?:approved )?script\b|\b(?:and|then) (?:cut|render|film|make|produce)\b',
          )) {
    return DesiredOutcome.scriptOnly;
  }
  if (read.stopAt == 'discussion' || starts(r'how')) {
    return DesiredOutcome.advice;
  }
  if (ask &&
      has(
        r'\b(?:rough[ -](?:cut|edit|pass|assembly)|first (?:pass|cut|assembly)|string[- ]?out|assembly cut)\b',
      ) &&
      !has(r'\b(?:finish|finali[sz]e|export|preview|revise)\b')) {
    return DesiredOutcome.roughCut;
  }
  if (ask &&
      has(
        r'\b(?:preview|proof cut|low[- ]res(?:olution)? (?:copy|version)|test render|draft cut)\b',
      ) &&
      !has(
        r"\b(?:skip|no|without|don.t|do not) (?:a |the )?preview\b|\b(?:finish|export|finali[sz]e) (?:the |this )?preview\b",
      )) {
    return DesiredOutcome.preview;
  }
  if (read.stopAt == 'no_render') return DesiredOutcome.scriptOnly;
  if (starts(
        r'export|bundle|package (?:this|the|my|it)|deliver (?:the |a )?(?:files|bundle|package)',
      ) ||
      ask &&
          has(
            r'\b(?:editor handoff|export package|portable bundle|export it)\b',
          )) {
    return DesiredOutcome.export;
  }
  if (ask && rehearsalRequest(text) ||
      starts(r'finish|finali[sz]e|render|stitch')) {
    return DesiredOutcome.finish;
  }
  if (read.goal == CreatorGoal.revise ||
      starts(
        r'use (?:the )?(?:second |first |last )?take|swap|replace|re[- ]?cut|tighten|retime|trim|rewrite|shorten',
      )) {
    return DesiredOutcome.revise;
  }
  if (read.goal == CreatorGoal.currentResearch) {
    return DesiredOutcome.researchOnly;
  }
  return read.goal == CreatorGoal.make
      ? DesiredOutcome.finish
      : DesiredOutcome.advice;
}

List<String> requestedDestinations(String text, List<String> fallback) {
  final own = creatorRequest(text).toLowerCase();
  final excluded = {
    for (final m in RegExp(
      r"\b(?:leave|skip|except|exclude|don.t (?:change|touch|edit)|do not (?:change|touch|edit)|without|no|not) (?:the )?(x|twitter|linkedin|youtube|instagram|tiktok|facebook|threads|newsletter|podcast|blog)\b",
    ).allMatches(own))
      destinationId(m[1]!),
  };
  final only = RegExp(
    r'\b(?:just|only) (?:the )?(x|twitter|linkedin|youtube|instagram|tiktok|facebook|threads|newsletter|podcast|blog)\b|\b(x|twitter|linkedin|youtube|instagram|tiktok|facebook|threads|newsletter|podcast|blog)[- ]only\b',
  ).firstMatch(own);
  final places = only == null ? fallback : [only[1] ?? only[2]!];
  return places.map(destinationId).toSet().difference(excluded).toList();
}

CreatorIntent directionIntent(Workspace ws, String input, String threadKey) {
  final own = creatorRequest(input);
  final base = readIntent(ws, own, threadKey: threadKey);
  if (conversationOnly(input)) {
    return const CreatorIntent(goal: CreatorGoal.conversation, private: true);
  }
  if (const {
    CreatorGoal.cancel,
    CreatorGoal.pause,
    CreatorGoal.resume,
    CreatorGoal.status,
  }.contains(base.goal)) {
    return base;
  }
  final outcome = desiredOutcome(own, base);
  final goal = switch (outcome) {
    DesiredOutcome.advice
        when base.goal == CreatorGoal.make || base.goal == CreatorGoal.revise =>
      CreatorGoal.discussion,
    DesiredOutcome.revise => CreatorGoal.revise,
    DesiredOutcome.analyzeOnly ||
    DesiredOutcome.roughCut ||
    DesiredOutcome.preview ||
    DesiredOutcome.export ||
    DesiredOutcome.recordingDirection ||
    DesiredOutcome.scriptOnly ||
    DesiredOutcome.finish => CreatorGoal.make,
    _ => base.goal,
  };
  final stop = switch (outcome) {
    DesiredOutcome.recordingDirection => 'shot_list',
    DesiredOutcome.scriptOnly => base.stopAt ?? 'script',
    DesiredOutcome.analyzeOnly ||
    DesiredOutcome.roughCut ||
    DesiredOutcome.preview ||
    DesiredOutcome.export => outcome.name,
    _ => base.stopAt,
  };
  final follow =
      const {
        DesiredOutcome.export,
        DesiredOutcome.revise,
        DesiredOutcome.preview,
        DesiredOutcome.roughCut,
        DesiredOutcome.analyzeOnly,
        DesiredOutcome.recordingDirection,
      }.contains(outcome) ||
      RegExp(
        r'\b(?:finish|render|edit|cut) (?:it|this|that|the)\b',
        caseSensitive: false,
      ).hasMatch(own);
  final item = follow
      ? ws.itemForThread(threadKey == 'home' ? '${HomeWork.id}/0' : threadKey)
      : null;
  final video =
      const {
        DesiredOutcome.recordingDirection,
        DesiredOutcome.scriptOnly,
        DesiredOutcome.analyzeOnly,
        DesiredOutcome.roughCut,
        DesiredOutcome.preview,
      }.contains(outcome) ||
      RegExp(
        r'\b(?:reaction|interview|screen recording|vlog|tutorial|documentary|final cut)\b',
        caseSensitive: false,
      ).hasMatch(own);
  return CreatorIntent(
    goal: goal,
    format: rehearsalRequest(own)
        ? 'rehearsal'
        : base.format ?? (video ? 'short_video' : null),
    destinations: requestedDestinations(own, base.destinations),
    itemId: base.itemId ?? item?.id,
    contentClass: base.contentClass,
    stopAt: stop,
    private: base.private,
    oneOff: base.oneOff,
    needsFreshEvidence: base.needsFreshEvidence,
    publishRequested: base.publishRequested,
  );
}

enum StoryKind {
  founder,
  history,
  reaction,
  interview,
  podcast,
  tutorial,
  screen,
  vlog,
  documentary,
  rehearsal,
}

StoryKind storyKind(String text, String? contentClass) {
  final low = text.toLowerCase();
  if (rehearsalRequest(low)) return StoryKind.rehearsal;
  for (final (p, k) in const [
    (r'\b(?:reaction|react to|reacting)\b', StoryKind.reaction),
    (r'\b(?:documentary|long[- ]form)\b', StoryKind.documentary),
    (r'\b(?:interview|q&a)\b', StoryKind.interview),
    (r'\bpodcast\b', StoryKind.podcast),
    (
      r'\b(?:screencast|screen[- ](?:recording|demo|capture|walkthrough))\b',
      StoryKind.screen,
    ),
    (r'\b(?:tutorial|how[- ]to)\b', StoryKind.tutorial),
    (r'\bvlog\b', StoryKind.vlog),
    (r'\b(?:history|historical|ancient|roman|medieval)\b', StoryKind.history),
  ]) {
    if (RegExp(p).hasMatch(low)) return k;
  }
  return contentClass == 'history_story'
      ? StoryKind.history
      : StoryKind.founder;
}

// Purpose, action, picture, sound, coverage.
typedef _Cue = (String, String, String, String, String);
const _arcs = <StoryKind, List<_Cue>>{
  StoryKind.founder: [
    (
      'Result',
      'Show the change or setback first',
      'Visible outcome',
      'Natural voice',
      'founder',
    ),
    (
      'Obstacle',
      'Name the constraint once',
      'Detail of the failure',
      'Room tone',
      'detail',
    ),
    (
      'Decision',
      'Demonstrate the decision in one action',
      'Product in use',
      'Action sound',
      'demo',
    ),
    (
      'Lesson',
      'Return to what changed for the user',
      'Before and after',
      'Leave a breath',
      'founder',
    ),
  ],
  StoryKind.history: [
    (
      'Puzzle',
      'Ask what the surviving evidence can explain',
      'Present-day detail',
      'Question and a beat',
      'reference',
    ),
    (
      'Place',
      'Locate the site and period',
      'Attributed map',
      'Narration',
      'map',
    ),
    (
      'Mechanism',
      'Connect one verified fact to the detail',
      'Annotated cross section',
      'Measured explanation',
      'diagram',
    ),
    (
      'Limits',
      'Distinguish evidence from inference',
      'Source and date',
      'Quiet close',
      'reference',
    ),
  ],
  StoryKind.reaction: [
    (
      'Context',
      'Show the permitted lead-in without rearranging it',
      'Source full frame',
      'Source sound',
      'source',
    ),
    (
      'Response',
      'Keep the spontaneous response in sync',
      'Face alongside source',
      'Separate microphone',
      'face',
    ),
    (
      'Pause',
      'Hold the real pause before commentary',
      'Continuous face angle',
      'Natural room sound',
      'mic',
    ),
    (
      'Reflection',
      'Keep the creator’s actual follow-up',
      'Face and source detail',
      'Original commentary',
      'face',
    ),
  ],
  StoryKind.interview: [
    (
      'Cold open',
      'Choose a self-contained answer',
      'Guest close-up',
      'Guest mic',
      'guest',
    ),
    (
      'Question',
      'Restore the exact question and context',
      'Interviewer',
      'Host mic',
      'host',
    ),
    (
      'Exchange',
      'Keep the full qualification',
      'Two-shot',
      'Both isolated mics',
      'wide',
    ),
    (
      'Return',
      'Close on the guest’s own conclusion',
      'Guest',
      'Guest mic',
      'guest',
    ),
  ],
  StoryKind.podcast: [
    (
      'Promise',
      'Open with the episode question',
      'Episode title',
      'Host mic',
      'mic',
    ),
    (
      'Discussion',
      'Group arguments without moving replies',
      'Topic cards',
      'Speaker tracks',
      'guest',
    ),
    (
      'Callback',
      'Return to the question',
      'Chapter marker',
      'Host mic and room tone',
      'mic',
    ),
  ],
  StoryKind.tutorial: [
    (
      'Outcome',
      'Show the completed task',
      'Finished example',
      'Short introduction',
      'result',
    ),
    (
      'Prerequisites',
      'Lay out what the viewer needs',
      'Overhead detail',
      'Spoken list',
      'setup',
    ),
    (
      'Procedure',
      'Show each irreversible step in order',
      'Close-up of hands',
      'Action cues',
      'process',
    ),
    (
      'Check',
      'Repeat the test the viewer can run',
      'Visible pass condition',
      'Result cue',
      'result',
    ),
  ],
  StoryKind.screen: [
    (
      'Goal',
      'Show the working interface first',
      'Full readable window',
      'Clean mic',
      'screen',
    ),
    (
      'Path',
      'Follow the cursor through the controls',
      'Focused control insert',
      'Explain each click',
      'screen',
    ),
    (
      'Proof',
      'Run once and hold the output',
      'Uncropped result',
      'Wait for confirmation',
      'screen',
    ),
  ],
  StoryKind.vlog: [
    (
      'Moment',
      'Start inside the day’s turning point',
      'Handheld action',
      'Location sound',
      'action',
    ),
    (
      'Orientation',
      'Establish where we are',
      'Wide location',
      'Ambience',
      'wide',
    ),
    (
      'Journey',
      'Follow a change in time or place',
      'Moving detail',
      'Sound bridge',
      'detail',
    ),
    (
      'Reflection',
      'Return to the opening moment',
      'Face at location',
      'Direct address',
      'face',
    ),
  ],
  StoryKind.documentary: [
    (
      'Prologue',
      'Open on the central unanswered question',
      'Observed event',
      'Location sound',
      'event',
    ),
    (
      'Origins',
      'Establish the chronology',
      'Dated archive',
      'Attributed narration',
      'archive',
    ),
    (
      'Testimony',
      'Give a witness room to speak',
      'Interview',
      'Isolated voice',
      'interview',
    ),
    (
      'Counterpoint',
      'Test the claim against conflicting evidence',
      'Source comparison',
      'Pause for reading',
      'reference',
    ),
    (
      'Resolution',
      'Return to the question and state uncertainty',
      'Return to location',
      'Let ambience resolve',
      'event',
    ),
  ],
  StoryKind.rehearsal: [
    ('Welcome', 'Ask the opening question', 'Host camera', 'Host mic', 'host'),
    (
      'Demonstration',
      'Walk through the example',
      'Screen and host inset',
      'Mic and app on separate tracks',
      'screen',
    ),
    (
      'Questions',
      'Rehearse one audience question',
      'Host and question card',
      'Mic only',
      'host',
    ),
    (
      'Close',
      'Recap the outcome and mark the clip',
      'Closing slide',
      'Hold room tone',
      'slide',
    ),
  ],
};

class StoryBeat {
  const StoryBeat({
    required this.id,
    required this.purpose,
    required this.words,
    required this.action,
    required this.durationSec,
    required this.visual,
    required this.sound,
    required this.needs,
    required this.evidenceIds,
  });
  final String id, purpose, words, action, visual, sound;
  final double durationSec;
  final List<String> needs, evidenceIds;
  factory StoryBeat.fromJson(Data row) => StoryBeat(
    id: row['id'],
    purpose: row['purpose'],
    words: row['words'],
    action: row['action'],
    durationSec: (row['durationSec'] as num).toDouble(),
    visual: row['visual'],
    sound: row['sound'],
    needs: List<String>.from(row['needs']),
    evidenceIds: List<String>.from(row['evidenceIds']),
  );
  Data toJson() => {
    'id': id,
    'purpose': purpose,
    'words': words,
    'action': action,
    'durationSec': durationSec,
    'visual': visual,
    'sound': sound,
    'needs': needs,
    'evidenceIds': evidenceIds,
  };
}

List<StoryBeat> storyBeats(
  StoryKind kind, {
  required int seconds,
  List<Data> shots = const [],
  List<String> lines = const [],
}) {
  final arc = _arcs[kind]!;
  final count = shots.isEmpty ? arc.length : shots.length;
  final unique = lines
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toSet()
      .toList();
  final beats = <StoryBeat>[];
  for (var i = 0; i < count; i++) {
    final (purpose, action, visual, sound, role) =
        arc[i == count - 1 && i > 0
            ? arc.length - 1
            : (i * arc.length / count).floor()];
    final shot = shots.isEmpty ? <String, dynamic>{} : shots[i];
    final unscripted = kind == StoryKind.reaction;
    final words = unscripted
        ? ''
        : shot['narration']?.toString() ??
              unique.skip(i).take(i == count - 1 ? unique.length : 1).join(' ');
    beats.add(
      StoryBeat(
        id: '${shot['id'] ?? '${kind.name}-${i + 1}'}',
        purpose: '${shot['purpose'] ?? purpose}',
        action: unscripted ? action : '${shot['action'] ?? action}',
        words: words,
        durationSec:
            (shot['durationSec'] as num?)?.toDouble() ?? seconds / count,
        visual: '${shot['visual'] ?? visual}',
        sound: '${shot['audio'] ?? sound}',
        needs: ['${shot['shotRole'] ?? role}'],
        evidenceIds: List<String>.from(shot['sourceIds'] ?? const []),
      ),
    );
  }
  return beats;
}

class Direction {
  const Direction({
    required this.outcome,
    required this.projectId,
    required this.itemId,
    required this.accountRef,
    required this.audience,
    required this.destinations,
    required this.language,
    required this.tone,
    required this.format,
    required this.deadline,
    required this.beats,
    required this.kind,
  });
  final DesiredOutcome outcome;
  final StoryKind kind;
  final String itemId, projectId, audience, language, tone, format;
  final String? deadline, accountRef;
  final List<String> destinations;
  final List<StoryBeat> beats;
  factory Direction.fromJson(Data j) => Direction(
    outcome: DesiredOutcome.values.byName(j['outcome']),
    projectId: j['projectId'],
    itemId: j['itemId'],
    accountRef: j['accountRef'],
    audience: j['audience'],
    destinations: List<String>.from(j['destinations']),
    language: j['language'],
    tone: j['tone'],
    format: j['format'],
    deadline: j['deadline'],
    beats: [for (final b in j['beats']) StoryBeat.fromJson(b)],
    kind: StoryKind.values.byName(j['kind']),
  );
  Data toJson() => {
    'outcome': outcome.name,
    'projectId': projectId,
    'itemId': itemId,
    'accountRef': accountRef,
    'audience': audience,
    'destinations': destinations,
    'language': language,
    'tone': tone,
    'format': format,
    'deadline': deadline,
    'kind': kind.name,
    'beats': [for (final b in beats) b.toJson()],
  };

  /// Round absolute boundaries, never individual interval lengths.
  List<Data> timelineCues({int numerator = 30, int denominator = 1}) {
    if (numerator <= 0 || denominator <= 0) {
      throw ArgumentError('Choose a positive frame rate.');
    }
    final seen = <String>{};
    var elapsed = 0.0, start = 0;
    final cues = <Data>[];
    for (final b in beats) {
      if (!seen.add(b.id) ||
          b.id.isEmpty ||
          !b.durationSec.isFinite ||
          b.durationSec <= 0 ||
          b.purpose.isEmpty ||
          b.visual.isEmpty ||
          b.sound.isEmpty ||
          b.words.isEmpty && b.action.isEmpty ||
          b.needs.isEmpty && b.evidenceIds.isEmpty) {
        throw const FormatException(
          'Check the words, coverage and timing of each beat.',
        );
      }
      elapsed += b.durationSec;
      final end = (elapsed * numerator / denominator).round();
      if (end <= start) {
        throw const FormatException('A beat is shorter than one frame.');
      }
      cues.add({
        'id': b.id,
        'start': start,
        'end': end,
        'title': b.purpose,
        'roles': b.needs,
        'evidenceIds': b.evidenceIds,
        'layout': {
          'fit': kind == StoryKind.screen ? 'contain' : 'pad',
          'rect': [0, 0, 1, 1],
          'focus': [0.5, 0.5],
        },
      });
      start = end;
    }
    return cues;
  }

  String get rehearsal => [
    'Offline run of show',
    for (final b in beats)
      '${b.purpose} (${b.durationSec.toStringAsFixed(1)}s) — ${b.action}. ${b.visual}. ${b.sound}.',
    'Capture check — hide notifications, check framing and record ten seconds locally. Replay with headphones. Check mic peaks below clipping, echo and clap sync.',
    'Backup cue — if capture drops, return to the host and describe the saved slides. If sound fails, hold the break card and check the spare mic.',
    'After the stream, mark the question, demo result and answer. Trim each with context and handles, check permissions and captions, then save privately for review.',
  ].join('\n');
}

Direction resolveDirection({
  required String text,
  required CreatorIntent intent,
  required WorkingBrief brief,
  required Data project,
  required ContentItem item,
  Direction? previous,
  List<String> destinations = const [],
  String? format,
  int? seconds,
}) {
  if (item.workspaceId != project['id'] ||
      item.archived ||
      project['closed'] == true ||
      intent.itemId != null && intent.itemId != item.id) {
    throw StateError('Choose the current item in this project.');
  }
  final own = creatorRequest(text);
  final policy = WorkspacePolicy.fromLegacyProject(project);
  final plan = ProjectBrief.of(project);
  final account = project['accountRef']?.toString();
  if (previous != null &&
      (previous.itemId != item.id ||
          previous.projectId != item.workspaceId ||
          previous.accountRef != account)) {
    throw StateError('Check the item and selected account.');
  }
  final outcome =
      brief.startsWithoutAsking &&
          intent.goal == CreatorGoal.conversation &&
          !conversationOnly(text)
      ? DesiredOutcome.finish
      : desiredOutcome(text, intent);
  final kind = storyKind(
    '$own ${item.title} ${plan['niche']}',
    intent.contentClass,
  );
  final history =
      kind == StoryKind.history || intent.contentClass == 'history_story';
  String? match(String p) =>
      RegExp(p, caseSensitive: false).firstMatch(own)?[1]?.trim();
  final places = requestedDestinations(
    own,
    [
      intent.destinations,
      previous?.destinations ?? const <String>[],
      plan.platforms,
      destinations,
      brief.valuesOf('destination').map((v) => '$v').toList(),
    ].firstWhere((l) => l.isNotEmpty, orElse: () => const []),
  );
  String choice(
    String name,
    List<Object?> decided, {
    String? explicit,
    String fallback = '',
  }) {
    final fit = brief.choices.where(
      (c) =>
          c.dimension == name &&
          (c.destination == null ||
              places.length == 1 && places.contains(c.destination)),
    );
    final values = [
      explicit,
      ...fit
          .where((c) => c.source == ChoiceSource.currentRequest)
          .map((c) => c.value),
      ...decided,
      policy.defaults[name],
      ...fit
          .where(
            (c) => !history || !const {'tone', 'voice', 'style'}.contains(name),
          )
          .map((c) => c.value),
      fallback,
    ];
    return values
        .whereType<Object>()
        .map((c) => '$c'.trim())
        .firstWhere((s) => s.isNotEmpty, orElse: () => '');
  }

  final tone = choice(
    'tone',
    [previous?.tone, plan['voice'], policy.style],
    explicit: match(
      r'\b(?:tone[: ]+|keep it |make it |in a )((?:\w+ )?(?:warm|casual|plain|formal|calm|direct|playful|serious|dry|friendly|conversational))\b',
    ),
    fallback: history ? 'documentary' : 'natural',
  );
  final due = choice(
    'deadline',
    [item.deadline, previous?.deadline, project['deadline']],
    explicit: match(
      r'\b(?:by|due|before) ((?:next )?(?:today|tonight|tomorrow|monday|tuesday|wednesday|thursday|friday|saturday|sunday|\d{4}-\d\d-\d\d|\d{1,2}(?::\d\d)? ?[ap]m)(?: (?:at )?\d{1,2}(?::\d\d)? ?[ap]m)?)\b',
    ),
  );
  final medium = choice('format', [
    previous?.format,
    format,
    item.format,
  ], explicit: intent.format);
  return Direction(
    outcome: outcome,
    projectId: item.workspaceId,
    itemId: item.id,
    accountRef: account,
    destinations: places,
    audience: choice(
      'audience',
      [previous?.audience, plan['audience'], policy.audience],
      explicit: match(
        r'\b(?:aimed at|targeting|audience(?: is|:)|meant for|for an audience of) ([^.,;!?]+?)(?= (?:in |by |on |with )|[.,;!?]|$)',
      ),
    ),
    language: choice(
      'language',
      [previous?.language, policy.language],
      explicit: match(
        r'\b(?:in|language[: ]+) (English|Hindi|Spanish|French|German|Portuguese|Arabic|Urdu|Bengali|Japanese|Mandarin|Italian|Korean)\b',
      ),
      fallback: 'original',
    ),
    tone: history && tone.toLowerCase().contains('founder')
        ? 'documentary'
        : tone,
    format: medium,
    deadline: due.isEmpty ? null : due,
    kind: kind,
    beats:
        const {
              DesiredOutcome.advice,
              DesiredOutcome.ideaOnly,
              DesiredOutcome.save,
              DesiredOutcome.researchOnly,
            }.contains(outcome) ||
            medium == 'text'
        ? []
        : storyBeats(
            kind,
            seconds: seconds ?? item.targetDurationSec ?? 30,
            shots: item.shots,
          ),
  );
}

bool personalMaterial(String text) =>
    marksPrivate(text) ||
    RegExp(
      r"\b(?:my|our) (?:own |personal )?(?:story|experience|setback|life|family|childhood|journey|diary|struggle|mistake|failure|breakup|recording|footage|interview|health)\b|\b(?:i|we) (?:spent|lost|met|failed|broke|grew|had|felt|went|struggled|built|shipped|launched|remember|worked|missed|fixed|started)\b",
      caseSensitive: false,
    ).hasMatch(text);

/// Reuse checked records only within their scope. Project-level evidence needs
/// topical overlap and a current claim needs an explicit freshness window.
List<Data> reusableSources(
  Workspace ws,
  ContentItem item, {
  required bool current,
}) {
  final ids = item.sourceRefs.map((s) => s['id']).toSet();
  final rows = <Data>[];
  final terms =
      RegExp(r'[a-z]{5,}')
          .allMatches('${item.title} ${item.objective}'.toLowerCase())
          .map((m) => m[0]!)
          .toSet()
        ..removeAll({
          'about',
          'video',
          'short',
          'today',
          'current',
          'create',
          'latest',
        });
  for (final r in ws.evidenceRecords(
    workspaceId: item.workspaceId,
    itemId: item.id,
    revisionId: item.currentRevisionId,
  )) {
    if (!r.isOwnerChecked ||
        r.workspaceId != item.workspaceId ||
        r.itemId != null && r.itemId != item.id ||
        r.revisionId != null && r.revisionId != item.currentRevisionId ||
        r.conflicts.isNotEmpty ||
        r.id.isEmpty ||
        ids.contains(r.id)) {
      continue;
    }
    final claim = (r.excerpt ?? r.supportedClaim ?? '').trim();
    if (claim.isEmpty || ws.carriesForgotten(claim) || marksPrivate(claim)) {
      continue;
    }
    if (r.itemId == null &&
        !terms.any('${r.title} $claim'.toLowerCase().contains)) {
      continue;
    }
    if (current &&
        r.queryDate?.isAfter(
              DateTime.now().subtract(const Duration(days: 1)),
            ) !=
            true) {
      continue;
    }
    ids.add(r.id);
    rows.add({
      ...r.toJson(),
      'id': r.id,
      'title': r.title,
      'url': r.canonicalUrl,
      'excerpt': claim,
      'status': 'verified',
      'reviewedByOwner': true,
    });
  }
  return rows;
}

Set<String> directionTools(
  String request,
  Iterable<String> available,
  Set<String> granted,
) {
  final limits = TurnLimits.parse(request);
  final blocked = skillBlocks('project-manager', request);
  return {
    for (final name in available)
      if (granted.contains(name) &&
          !blocked.contains(name) &&
          limits.refuses(name) == null)
        name,
  };
}

typedef DirectionExecutor = Future<({bool complete, String message})> Function(
  Data job,
  Direction direction,
  Set<String> tools,
  void Function() checkCurrent,
);

bool usesFootage(Direction d, String text) =>
    const {
      DesiredOutcome.analyzeOnly,
      DesiredOutcome.recordingDirection,
      DesiredOutcome.roughCut,
      DesiredOutcome.preview,
    }.contains(d.outcome) ||
    d.outcome == DesiredOutcome.finish &&
        (d.kind == StoryKind.reaction ||
            RegExp(
              r'\b(?:footage|rushes|my clips|these clips|recordings|my takes|rough cut|the cut)\b',
              caseSensitive: false,
            ).hasMatch(text));

/// Copy only media registered in this chat and explicitly attached to the
/// current turn. Role and rights come from the creator, never the file name.
Future<List<Data>> directionInputs(
  Workspace ws,
  Direction d,
  String input,
  String root,
  List<String> missing,
) async {
  final own = creatorRequest(input).toLowerCase();
  final listed = ws
      .rows('attachments')
      .where(
        (a) =>
            (a['projectId'] == d.projectId ||
                a['projectId'] == null && HomeWork.isHome(d.projectId)) &&
            input.contains('(${a['path']})') &&
            RegExp(
              r'\.(?:mp4|mov|m4v|webm|mkv|wav|m4a|mp3)$',
              caseSensitive: false,
            ).hasMatch('${a['path']}'),
      )
      .toList()
      .reversed;
  if (listed.length > 12) {
    throw const FormatException('Send up to twelve recordings at a time.');
  }
  final roles = RegExp(
    r'\b(screen|demo|detail|face|mic|microphone|source|main|guest|host|wide|founder|action|result|setup|process|reference|diagram|map)\b',
  ).allMatches(own).map((m) => m[1] == 'microphone' ? 'mic' : m[1]!).toList();
  final owned =
      RegExp(
        r'\b(?:i (?:own|recorded|shot|filmed)|my (?:own |original )?(?:recordings?|footage|clips?|takes?|tracks?|video)|we (?:own|recorded|filmed))\b',
      ).hasMatch(own) &&
      !RegExp(r'\b(?:except|unknown|unclear|unsure|not mine|third.party)\b')
          .hasMatch(own);
  final assets = <Data>[];
  for (final (index, a) in listed.indexed) {
    final source = File(a['path']);
    if (!source.existsSync() ||
        FileSystemEntity.typeSync(source.path, followLinks: false) !=
            FileSystemEntityType.file) {
      throw const FormatException('Reattach the original recording.');
    }
    final role = roles.length == listed.length
        ? roles[index]
        : roles.length == 1
        ? roles.first
        : missing.length == 1
        ? missing.single
        : 'main';
    final hash = await sha256.bind(source.openRead()).first;
    final ext = source.path
        .substring(source.path.lastIndexOf('.'))
        .toLowerCase();
    final assetId = 'take-${hash.toString().substring(0, 24)}';
    final dest = ws.resolveItemOutputFile(
      root,
      d.itemId,
      'recordings/$assetId$ext',
    );
    dest.parent.createSync(recursive: true);
    if (!dest.existsSync()) await source.copy(dest.path);
    if (await sha256.bind(dest.openRead()).first != hash) {
      throw const FormatException('The recording changed. Attach it again.');
    }
    assets.add({
      'path': dest.path.substring(root.length + 1).replaceAll(r'\', '/'),
      'assetId': assetId,
      'role': role,
      'rightsStatus': owned ? 'creatorOwned' : 'unknownReviewRequired',
    });
  }
  return assets;
}

List<String> coverageRoles(
  Direction d,
  List<String> prior,
  List<String> inventory,
) {
  if (d.kind == StoryKind.reaction) return ['face', 'mic', 'source'];
  if (prior.isNotEmpty) return prior;
  if (d.outcome == DesiredOutcome.recordingDirection) {
    return d.beats.expand((b) => b.needs).toSet().toList();
  }
  return inventory.isEmpty ? ['main'] : inventory;
}

String shotInstructions(
  Direction d,
  DirectorShotList list,
  List<String> missing,
) {
  final lines = <String>[
    if (d.kind == StoryKind.reaction) 'Keep separate face, microphone and permitted source tracks. Clap once on camera for sync and mark playback start. Respond naturally. Keep real pauses.',
    for (final shot in list.shots.where(
      (s) => missing.contains(s.shotRole),
    )) ...[
      '${shot.shotRole} — ${shot.framing} ${shot.lighting} ${shot.microphone}',
      '${d.beats.where((b) => b.needs.contains(shot.shotRole)).firstOrNull?.action ?? shot.action} Aim for ${shot.durationSec.toStringAsFixed(1)} seconds.',
    ],
    if (missing.isNotEmpty) 'Set the camera at eye level on a steady support. Leave two seconds at both ends. Replay once and retake if clipped, blurred or interrupted. Attach each recording with its role and confirm ownership.',
  ];
  return lines.join('\n');
}

/// Keep the Phase 2 plan as the source of truth. A cached selection alone
/// cannot certify the current bytes on disk.
Future<void> checkDirectionMedia(
  String root,
  Direction d,
  FootageInventory inventory,
  RoughEditPlan plan,
) async {
  if (plan.projectId != d.projectId ||
      plan.itemId != d.itemId ||
      inventory.projectId != d.projectId ||
      inventory.itemId != d.itemId ||
      plan.validationErrors.isNotEmpty) {
    throw const FormatException(
      'Check the project, rights and ranges before editing.',
    );
  }
  for (final cut in plan.decisions) {
    final a = inventory.assets
        .where((a) => a.assetId == cut.sourceAssetId)
        .firstOrNull;
    if (a == null ||
        a.sourceVersion != cut.sourceVersion ||
        !a.rightsStatus.eligibleForEdit ||
        a.rightsStatus != cut.rightsStatus ||
        a.shotRole != cut.shotRole ||
        cut.sourceInSec < 0 ||
        cut.sourceOutSec > a.durationSec ||
        cut.sourceInSec >= cut.sourceOutSec) {
      throw const FormatException(
        'Check recording permissions and source ranges.',
      );
    }
    final file = File('$root${Platform.pathSeparator}${a.relativePath}');
    if (!WorkspaceContractCompat.isCanonicalItemPath(
          root,
          d.itemId,
          file.path,
        ) ||
        !file.existsSync() ||
        (await sha256.bind(file.openRead()).first).toString() != a.contentHash) {
      throw const FormatException(
        'A selected recording moved or changed. Analyze it again.',
      );
    }
  }
}
