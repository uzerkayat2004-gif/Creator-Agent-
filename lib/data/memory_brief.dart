import 'dart:convert';

import '../engine/phase1_contracts.dart';
import 'memory_meaning.dart';
import 'workspace.dart';
import 'workspace_contracts.dart';

/// Picks the preferences one piece of work uses, from what the creator says
/// now, their own rules and the choices they keep making. Reads only; it never
/// starts work and never says anything about publishing.
WorkingBrief resolveBrief(
  Workspace workspace,
  String text,
  CreatorIntent intent, {
  String? projectId,
  String? accountId,
  DateTime? now,
}) => _Resolver(workspace, text, intent, projectId, accountId, now ?? workspace.readClock()).resolve();

const _limit = 24;

class _Rule {
  _Rule(this.row, this.pick, this.scope, this.classFit, this.learned, this.at);
  final Data row;
  final CreativePick pick;

  /// What the rule is limited to: project, account, story type, platform.
  final Set<String> scope;
  final int classFit;
  final bool learned;
  final DateTime at;
  String get id => '${row['id']}';
  bool get until => row['kind'] == 'temporary' || row['expiresAt'] != null;
}

class _Resolver {
  _Resolver(this.ws, this.text, this.intent, this.projectId, String? account, this.now)
    : accounts = _accountNames(ws, account);

  final Workspace ws;
  final String text;
  final CreatorIntent intent;
  final String? projectId;
  final Set<String> accounts;
  final DateTime now;

  /// An account may be given by name or by the id of its connection.
  static Set<String> _accountNames(Workspace ws, String? id) {
    if (id == null || id.trim().isEmpty) return const {};
    final row = ws.rows('connectionBindings').where((b) => b['id'] == id).firstOrNull;
    return {
      id.trim().toLowerCase(),
      for (final k in const ['externalAccountId', 'channelId', 'name'])
        if ('${row?[k] ?? ''}'.isNotEmpty) '${row![k]}'.toLowerCase(),
    };
  }

  String get _key => projectId == null ? 'home' : '$projectId/0';

  WorkingBrief resolve() {
    final said = [
      for (final s in segmentsOf(text))
        if (s.own && !ws.containsProtectedContent(s.text)) ...picksIn(s.text),
    ];
    final project = projectId == null ? null : ws.find(projectId);
    if (projectId != null && (project == null || project['closed'] == true)) {
      return const WorkingBrief();
    }
    final named = {for (final d in intent.destinations) destinationId(d)};
    final picks = [
      for (final d in named)
        if (!said.any((p) => p.dimension == 'destination' && p.value == d)) CreativePick('destination', d),
      if (intent.format != null && !said.any((p) => p.dimension == 'format' && !p.exclude)) CreativePick('format', intent.format!),
      if (intent.stopAt != null && !said.any((p) => p.dimension == 'stop_point')) CreativePick('stop_point', intent.stopAt!),
      ...said,
    ];
    final current = [
      for (final p in picks)
        if (!p.exclude) CreativeChoice(p.dimension, p.value, ChoiceSource.currentRequest, destination: p.destination),
    ];
    final refused = [for (final p in picks) if (p.exclude) p];
    if (!ws.recallEnabled) return WorkingBrief(choices: _tidy(current));

    final story = ws.knownStory(text, projectId: projectId);
    final hasStory = storyClassOf(text) != null || ws.storyIn(text).trim().isNotEmpty;
    final earlier = hasStory ? null : ws.currentStory(_key, now, within: const Duration(days: 2));
    // A model's reading of the story picks the style, never the permission to
    // start: that rests on the creator's rule and the words themselves.
    final read = story?['readBy'] == null ? null : story;
    final local = intent.contentClass ?? storyClassOf(text) ?? (earlier == null ? null : (earlier['readBy'] == null ? earlier['class'] : earlier['localClass'])?.toString());
    final storyClass = intent.contentClass ?? (read != null ? read['class']?.toString() : storyClassOf(text) ?? earlier?['class']?.toString());
    final series = ws.seriesIn(text)?.toLowerCase() ?? (story ?? earlier)?['series']?.toString().toLowerCase();

    final rules = <_Rule>[], notes = <CreativeChoice>[];
    final likely = <_Rule>[];
    Data? preparation;
    for (final m in ws.memoryItems) {
      if (m['private'] == true || m['excluded'] == true) continue;
      if (ws.standingAt(m, now) != 'current') continue;
      final learned = m['inferred'] == true && m['confirmed'] != true;
      if (!learned && !ws.ownerConfirmed(m)) continue;
      if (ws.containsProtectedContent('${m['text']}') || ws.carriesForgotten('${m['text']}')) continue;
      final owner = m['projectId']?.toString();
      if (owner != null && owner != projectId) continue;
      final account = ws.accountOf(m);
      if (account != null && !accounts.contains(account)) continue;
      final inSeries = ws.seriesOf(m);
      if (inSeries != null && inSeries != series) continue;
      final cls = ws.storyClassOfRule(m);
      var fit = storyClassFit(cls, storyClass);
      // The kind of story is not clear: offer the pattern, never apply it.
      final unsure = fit == null && hasStory && read == null && storyKindUnsure(text, storyClass) && '$cls'.startsWith('founder_');
      if (fit == null && !unsure) continue;
      fit ??= 1;
      if (!unsure && m['preparesPrivately'] == true && (m['place'] == null || m['place'] == _key)) {
        if (storyClassFit(cls, local) != null && (cls != null || local != null)) preparation ??= m;
      }
      final found = ws.choicesOf(m);
      final kind = ws.kindOf(m);
      if (found.isEmpty) {
        if (!unsure && !learned && m['preparesPrivately'] != true && notes.length < 4 && const {'preference', 'platform_voice', 'temporary'}.contains(kind)) {
          notes.add(CreativeChoice('instruction', clip('${m['text']}', 160), ChoiceSource.explicitRule,
              recordId: '${m['id']}', destination: ws.channelOf(m) == null ? null : destinationId(ws.channelOf(m)!)));
        }
        continue;
      }
      if (!learned && !ruleKindOf(kind)) continue;
      for (final p in found) {
        final rule = _Rule(
          m,
          p,
          {if (owner != null) 'project', if (account != null) 'account', if (inSeries != null) 'series', if (fit > 0) 'story', if (p.destination != null) 'platform'},
          fit,
          learned,
          ws.fromOf(m),
        );
        if (unsure) {
          likely.add(rule);
        } else if (!learned || m['strength'] == 'usual') {
          rules.add(rule);
        } else if (m['strength'] == 'likely') {
          likely.add(rule);
        }
      }
    }

    final out = [...current];
    String? question;
    final undecided = <String>{};
    final adding = RegExp(r'\b(?:also|as well|too|in addition|plus)\b', caseSensitive: false).hasMatch(text);
    final slots = <String, List<_Rule>>{};
    for (final r in rules) {
      (slots['${r.pick.dimension}|${r.pick.destination ?? ''}'] ??= []).add(r);
    }
    for (final e in slots.entries) {
      final many = manyValued.contains(e.value.first.pick.dimension);
      final dimension = e.value.first.pick.dimension;
      final spoken = current.any((c) => c.dimension == dimension && (c.destination == null || e.value.first.pick.destination == null || c.destination == e.value.first.pick.destination));
      if (spoken && !(adding && many)) continue;
      final (lead, asks) = _choose(e.value);
      question ??= asks;
      if (asks != null) {
        undecided.add(dimension);
        continue;
      }
      for (final r in lead) {
        if (r.pick.exclude) {
          refused.add(r.pick);
          continue;
        }
        out.add(CreativeChoice(
          dimension,
          r.pick.value,
          r.learned ? ChoiceSource.learned : ChoiceSource.explicitRule,
          recordId: r.id,
          destination: r.pick.destination,
        ));
      }
      // A thing ruled out stays ruled out beside a narrower choice.
      refused.addAll([for (final r in e.value) if (r.pick.exclude && !r.learned && !lead.any((l) => !l.pick.exclude && '${l.pick.value}' == '${r.pick.value}' && _beats(l, r))) r.pick]);
    }
    out.removeWhere((c) => c.source != ChoiceSource.currentRequest && refused.any((p) => p.dimension == c.dimension && '${p.value}' == '${c.value}'));
    out.addAll(notes);
    if (project != null) _projectDefaults(project, out);
    out.removeWhere((c) => c.source == ChoiceSource.projectDefault && undecided.contains(c.dimension));
    final choices = _tidy(out);
    if (project != null && choices.any((c) => c.dimension == 'format' && (isVideoFormat(c.value) || c.value == 'image' || c.value == 'carousel'))) {
      choices.addAll(_assets(project).take(_limit - choices.length));
    }

    final work = story == null ? null : ws.workForStory(story);
    final repeat = work != null && hasStory;
    final guarded = intent.private || keepPrivateCue.hasMatch(text) || text.trim().endsWith('?');
    final starts = preparation != null &&
        !guarded &&
        !repeat &&
        question == null &&
        hasStory &&
        const {CreatorGoal.conversation, CreatorGoal.discussion, CreatorGoal.make}.contains(intent.goal);
    return WorkingBrief(
      choices: choices,
      explanation: repeat && intent.goal != CreatorGoal.revise
          ? 'You already have private work for this story, so I can revise it or find a fresh angle.'
          : _explain(choices, storyClass),
      question: question,
      startsWithoutAsking: starts,
      startedByRuleId: starts ? '${preparation['id']}' : null,
      suggestions: [
        for (final r in likely)
          if (!choices.any((c) => c.dimension == r.pick.dimension && c.destination == r.pick.destination) && !r.pick.exclude)
            CreativeChoice(r.pick.dimension, r.pick.value, ChoiceSource.learned, recordId: r.id, destination: r.pick.destination),
      ].take(8).toList(),
      existingWorkId: repeat ? '${work['id']}' : null,
    );
  }

  static bool ruleKindOf(String kind) =>
      const {'preference', 'platform_voice', 'temporary', 'project_decision'}.contains(kind);

  /// [a] is at least as narrow as [b] and narrower somewhere.
  static bool _narrower(_Rule a, _Rule b) =>
      a.scope.containsAll(b.scope) && (a.scope.length > b.scope.length || a.classFit > b.classFit);

  static bool _beats(_Rule a, _Rule b) =>
      a.until && !b.until || !a.learned && b.learned || a.learned == b.learned && _narrower(a, b);

  /// The rules that decide one dimension, or the one question to ask.
  (List<_Rule>, String?) _choose(List<_Rule> all) {
    var left = all;
    if (left.any((r) => r.until)) left = left.where((r) => r.until).toList();
    if (left.any((r) => !r.learned)) left = left.where((r) => !r.learned).toList();
    left = left.where((r) => !left.any((o) => !identical(o, r) && _narrower(o, r))).toList();
    if (left.isEmpty) return (const [], null);
    final yes = left.where((r) => !r.pick.exclude).toList();
    if (yes.isEmpty) return (left, null);
    // One record can choose several platforms; two records are two decisions.
    final byRecord = <String, List<_Rule>>{};
    for (final r in yes) {
      (byRecord[r.learned && manyValued.contains(r.pick.dimension) ? 'learned' : r.id] ??= []).add(r);
    }
    if (byRecord.length == 1) return (byRecord.values.single, null);
    String said(List<_Rule> g) => ([for (final r in g) '${r.pick.value}']..sort()).join('|');
    if ({for (final g in byRecord.values) said(g)}.length == 1) return (byRecord.values.first, null);
    final scopes = {for (final r in yes) (r.scope.toList()..sort()).join('|')};
    final groups = byRecord.values.toList()..sort((a, b) => b.first.at.compareTo(a.first.at));
    if (scopes.length == 1) return (groups.first, null);
    final a = groups.first.first.row, b = groups.firstWhere((g) => g.first.scope.length != groups.first.first.scope.length || !g.first.scope.containsAll(groups.first.first.scope)).first.row;
    return (const [], 'Two of your rules differ here: “${clip('${a['text']}', 90)}” and “${clip('${b['text']}', 90)}”. Which one should I follow for this?');
  }

  void _projectDefaults(Data project, List<CreativeChoice> out) {
    bool open(String d) => !out.any((c) => c.dimension == d);
    final policy = WorkspacePolicy.fromLegacyProject(project);
    void add(String d, Object v) {
      if (open(d) && '$v'.trim().isNotEmpty && !ws.containsProtectedContent('$v')) {
        out.add(CreativeChoice(d, v is String ? clip(v, 160) : v, ChoiceSource.projectDefault));
      }
    }
    for (final e in policy.defaults.entries) {
      if (e.value is String || e.value is num) add(e.key, e.value as Object);
    }
    if (policy.style.isNotEmpty) add('style', policy.style);
    if (kinds[(project['kind'] as num?)?.toInt() ?? 3] == 'YouTube Short' && open('format') && open('destination')) {
      add('format', 'short_video');
      add('destination', 'youtube');
    }
  }

  /// Files the creator approved for reuse in this project.
  List<CreativeChoice> _assets(Data project) {
    final allowed = WorkspacePolicy.fromLegacyProject(project).reusableAssetIds.toSet();
    return [
      for (final a in ws.assetsForWorkspace('${project['id']}'))
        if (allowed.contains(a.id)) CreativeChoice('asset', a.relativePath, ChoiceSource.projectDefault, recordId: a.id),
    ].take(6).toList();
  }

  /// Drops choices that no longer mean anything beside the others.
  List<CreativeChoice> _tidy(List<CreativeChoice> all) {
    final formats = [for (final c in all) if (c.dimension == 'format') c.value];
    final places = {for (final c in all) if (c.dimension == 'destination') '${c.value}'};
    final video = formats.isEmpty || formats.any(isVideoFormat) || formats.contains('shot_list');
    final seen = <String>{};
    return [
      for (final c in all)
        if ((video || !videoOnly.contains(c.dimension) || c.source == ChoiceSource.currentRequest) &&
            (c.destination == null || places.isEmpty || places.contains(c.destination)) &&
            seen.add('${c.dimension}|${c.value}|${c.destination ?? ''}'))
          c,
    ].take(_limit).toList();
  }

  String _explain(List<CreativeChoice> choices, String? storyClass) {
    final own = choices.where((c) => c.source == ChoiceSource.explicitRule && c.dimension != 'instruction').toList();
    final learned = choices.where((c) => c.source == ChoiceSource.learned).toList();
    final said = choices.where((c) => c.source == ChoiceSource.currentRequest).toList();
    String list(List<CreativeChoice> l) {
      const order = ['format', 'duration', 'presence', 'voice', 'visual_style', 'captions', 'destination'];
      int rank(CreativeChoice c) => order.contains(c.dimension) ? order.indexOf(c.dimension) : 99;
      final sorted = l.where((c) => c.destination == null || !order.contains(c.dimension)).toList()..sort((a, b) => rank(a).compareTo(rank(b)));
      final words = [for (final c in sorted.take(6)) pickLabel(c.dimension, c.value)];
      return words.length < 2 ? words.join() : '${words.sublist(0, words.length - 1).join(', ')} and ${words.last}';
    }

    final name = storyClassName(storyClass);
    if (learned.isNotEmpty) {
      final counts = [for (final c in learned) (ws.memoryById(c.recordId!)?['evidenceCount'] as num?)?.toInt() ?? 0]..sort();
      return 'You chose ${list(learned)} for at least ${counts.first} separate $name${own.isEmpty ? '' : ', and your rule adds ${list(own)}'}, so I used that again'
          '${said.isEmpty ? '' : ' with what you asked for now'}.';
    }
    if (own.isNotEmpty) return 'Your rule for $name says ${list(own)}, so I followed it.';
    return said.isEmpty ? '' : 'I used what you asked for in this message.';
  }
}

/// Keeps the last brief of a chat, so "why did you choose this?" can be
/// answered from what was really used.
void noteBrief(Workspace ws, String threadKey, WorkingBrief brief, {DateTime? now}) {
  if (brief.choices.isEmpty) return;
  final all = (ws.data['briefs'] ??= <String, dynamic>{}) as Map;
  all[threadKey] = <String, dynamic>{
    'at': (now ?? ws.readClock()).toIso8601String(),
    'explanation': brief.explanation,
    'choices': [
      for (final c in brief.choices)
        {'dimension': c.dimension, 'value': c.value, 'source': c.source.name, 'recordId': ?c.recordId, 'destination': ?c.destination},
    ],
  };
}

/// True while every remembered choice behind [brief] still stands. Work that
/// was queued before a correction or a removal must be planned again.
bool briefStillStands(Workspace ws, WorkingBrief brief, {DateTime? now}) {
  final at = now ?? ws.readClock();
  return brief.choices.every((c) {
    if (c.recordId == null || c.dimension == 'asset') return true;
    if (!ws.recallEnabled) return false;
    final m = ws.memoryById(c.recordId!);
    return m != null && ws.standingAt(m, at) == 'current' && m['private'] != true && m['excluded'] != true;
  });
}

final _making = RegExp(
  r"\b(?:make|turn|create|write|draft|prepare|produce|render|post|tweet|video|short|reel|carousel|thread|caption|content|script|revise|rewrite|shorten)\b",
  caseSensitive: false,
);

/// The choices for this message, as a model is told them. Empty when nothing
/// is being made.
String briefContext(Workspace ws, String threadKey, String text, {bool draft = false}) {
  final pid = threadKey == 'home' ? null : threadKey.split('/').first;
  if (!draft && keepPrivateCue.hasMatch(text)) return '';
  if (!draft && !_making.hasMatch(text)) return _byKind(ws, text, pid);
  final brief = resolveBrief(
    ws,
    text,
    const CreatorIntent(goal: CreatorGoal.make),
    projectId: pid,
  );
  final useful = brief.choices.where((c) => c.source != ChoiceSource.currentRequest).toList();
  if (useful.isEmpty && brief.suggestions.isEmpty && brief.question == null && brief.existingWorkId == null) return _byKind(ws, text, pid);
  noteBrief(ws, threadKey, brief);
  return [
    'How the creator wants this kind of work made. What they ask for now comes first. This is about style only and never permission to publish, spend or share. Do not ask for these again.',
    for (final c in useful)
      jsonEncode({'choice': c.dimension, 'value': c.value, 'only_for': ?c.destination, 'from': c.source == ChoiceSource.explicitRule ? 'creator rule' : c.source == ChoiceSource.learned ? 'creator’s usual choice' : 'project default'}),
    for (final c in brief.suggestions)
      if (ws.memoryItems.where((m) => m['id'] == c.recordId).firstOrNull case final m?)
        jsonEncode({'possible_choice': c.dimension, 'value': c.value, 'only_for': ?c.destination, 'used_for': storyClassName(ws.storyClassOfRule(m)), 'stories': m['evidenceCount'] ?? 'creator rule'}),
    if (brief.suggestions.isNotEmpty) 'Use a possible choice only if this story is clearly the same kind by its meaning and at least 3 stories or a creator rule stand behind it. Otherwise mention it once as an idea.',
    if (brief.explanation.isNotEmpty) 'Say why in one sentence: ${brief.explanation}',
    if (brief.existingWorkId != null) 'Saved work for this story: draft ${brief.existingWorkId}. Offer to revise it or find a fresh angle; do not make a duplicate.',
    if (brief.question != null) 'Ask only this before making it: ${brief.question}',
  ].join('\n');
}

/// The creator's usual ways by kind of story, for a story whose kind the words
/// alone do not settle, whatever its language. The model says which kind it is
/// with its tool call; until then nothing here is applied.
String _byKind(Workspace ws, String text, String? pid) {
  if (!ws.recallEnabled || text.trim().endsWith('?') || storyClassOf(text) != null) return '';
  if (ws.knownStory(text, projectId: pid)?['readBy'] != null || ws.storyIn(text).isEmpty || ws.containsProtectedContent(text)) return '';
  final lines = <String>[];
  for (final kind in storyClassNames.keys) {
    final brief = resolveBrief(ws, text, CreatorIntent(goal: CreatorGoal.make, contentClass: kind), projectId: pid);
    final usual = [
      for (final c in brief.choices)
        if (c.recordId != null && c.dimension != 'asset' && ws.storyClassOfRule(ws.memoryById(c.recordId!) ?? const {}) == kind)
          {'choice': c.dimension, 'value': c.value, 'only_for': ?c.destination},
    ];
    if (usual.isNotEmpty) lines.add(jsonEncode({'kind': kind, 'means': storyClassName(kind), 'usual': usual.take(8).toList()}));
  }
  if (lines.isEmpty) return '';
  return [
    'If the creator wants something made from this and its meaning is clearly one of these kinds, make it their usual way and give that kind in reading with your tool call. What they ask for now comes first. This is style only, never permission to start, publish, spend or share.',
    ...lines.take(4),
  ].join('\n');
}
