part of 'agent_controller.dart';

/// Pauses, cancels or resumes saved private work. Returns what happened in one
/// sentence, or null when there was nothing to act on.
typedef ControlPrivateWork =
    Future<String?> Function(
      CreatorGoal action, {
      required String threadKey,
      String? projectId,
      String? itemId,
    });

enum _Act { stop, control, setup, correct, save, work, clarify }

/// What the app does itself with one creator message.
class _Entry {
  const _Entry(this.act, this.intent, {this.project, this.reply = '', this.subject});
  final _Act act;
  final CreatorIntent intent;
  final Data? project;
  final String reply;
  final String? subject;
}

/// Turns a clear request into its one application operation. Anything that
/// needs a conversation returns null and goes to the creator's AI.
extension MessageEntry on AgentController {
  /// [stated] is a goal the creator's AI read where the app could not. It meets
  /// the same limits as one the app read itself.
  _Entry? _entryFor(String text, String threadKey, Data? project, {CreatorIntent? stated, Data? named, String? about}) {
    if (project != null && (project['closed'] == true || threadKey != '${project['id']}/0') ||
        project == null && threadKey != 'home' ||
        isBlockedContent(text) ||
        workspace.carriesForgotten(text) ||
        text.trimLeft().startsWith('/')) {
      return null;
    }
    var intent = stated ?? directionIntent(workspace, text, threadKey);
    if (stated == null && isBusy(threadKey)) {
      return intent.goal == CreatorGoal.cancel ? _Entry(_Act.stop, intent) : null;
    }
    if (intent.private) return null;
    final limits = TurnLimits.parse(text);
    if (limits.noTools || limits.readOnly) return null;
    if (stated == null && intent.goal == CreatorGoal.make && startPrivateWork != null) {
      final follow = _researchFollowUp(creatorRequest(text), threadKey, project, intent);
      if (follow != null) return follow;
    }
    // From Main Chat a request may name a project, or continue the one just
    // set up there. A project is never assumed.
    var target = project ?? named;
    if (target == null && intent.goal != CreatorGoal.setup) {
      final low = creatorRequest(text).toLowerCase();
      final named = [
        for (final p in workspace.active)
          if (RegExp('(?<![\\w])${RegExp.escape(clean('${p['name']}').toLowerCase())}(?![\\w])').hasMatch(low)) p,
      ];
      if (named.length == 1) target = named.single;
      if (named.isEmpty && RegExp(r"\b(?:first|second|third|another|next|last) one\b|\bthe (?:first|second|third|last)\b|\banother\b").hasMatch(low)) {
        final mark = workspace.messages('home').lastWhere((m) => m['setupProject'] != null, orElse: () => const {});
        final p = workspace.find(mark['setupProject'] as String?);
        if (p != null && p['closed'] != true) target = p;
      }
      if (target != null && stated == null) intent = directionIntent(workspace, text, '${target['id']}/0');
      // A short follow-up is about the piece this chat made last.
      if (target == null && stated == null && const {CreatorGoal.revise, CreatorGoal.pause, CreatorGoal.cancel, CreatorGoal.resume}.contains(intent.goal)) {
        final recent = work.recentItem('home');
        if (recent != null) {
          target = workspace.find(recent.workspaceId);
          intent = _onItem(directionIntent(workspace, text, '${recent.workspaceId}/0'), recent.id);
        }
      }
    }
    switch (intent.goal) {
      case CreatorGoal.pause || CreatorGoal.cancel || CreatorGoal.resume:
        return controlPrivateWork == null ? null : _Entry(_Act.control, intent, project: target);
      case CreatorGoal.setup when project == null:
        final plan = planFromChat(workspace, latest: text);
        final named = classifyMessage(text, inProject: false).kind == MessageKind.createProject;
        final known = const ['platform', 'format', 'niche', 'concept', 'audience'].where((k) => plan[k].isNotEmpty).length;
        return named || known >= 2 || about != null ? _Entry(_Act.setup, intent) : null;
      case CreatorGoal.saveOnly:
        return (about ?? _ideaIn(text)) == null ? null : _Entry(_Act.save, intent, project: target);
      case CreatorGoal.make || CreatorGoal.revise || CreatorGoal.conversation:
        if (project != null && stated == null) {
          final fix = briefCorrection(project, text);
          if (fix != null) return _Entry(_Act.correct, intent, project: project, reply: fix.text);
        }
        if (intent.goal == CreatorGoal.conversation) {
          // A standing rule of the creator may allow private preparation.
          if (intent.contentClass == null || startPrivateWork == null) return null;
          final brief = _workingBrief(text, intent, target);
          return brief.startsWithoutAsking ? _Entry(_Act.work, intent, project: target) : null;
        }
        final piece = intent.format != null || intent.destinations.isNotEmpty || intent.itemId != null || target != null || intent.contentClass != null || about != null;
        if (!piece) return null;
        if (intent.goal == CreatorGoal.revise && intent.itemId == null) return null;
        if (startPrivateWork != null) {
          return stated == null && _staysInChat(text, intent, target) ? null : _Entry(_Act.work, intent, project: target);
        }
        // Without the job service, finished video work still has its runner.
        return target != null && intent.goal == CreatorGoal.make && _rendersHere(target) && (intent.format ?? 'short_video') == 'short_video' && bridge != null
            ? _Entry(_Act.work, intent, project: target)
            : null;
      default:
        return null;
    }
  }

  /// Carry a topic, never an instruction, out of a completed turn. The
  /// answer itself isn't evidence; normal production source checks still run.
  _Entry? _researchFollowUp(String text, String thread, Data? project, CreatorIntent intent) {
    final index = selectedIdea(text);
    final staged = RegExp(r'\b(?:research|investigate|look into) (?:it|this|that)\b', caseSensitive: false).hasMatch(text);
    if (index == null && !staged) return null;
    final ask = _Entry(_Act.clarify, intent, project: project,
        reply: 'Which topic should I use? Paste the idea here and I’ll work from that.');
    final recent = workspace.recallable(thread).reversed.take(16);
    final answer = recent.where((m) => m['me'] != true && m['state'] == 'complete' && m['source'] != 'Morning brief').firstOrNull;
    if (answer == null || answer['researchRequest'] == null ||
        answer['researchAccount'] != project?['accountRef']) {
      return staged && intent.itemId != null ? null : ask;
    }
    final request = recent.where((m) => m['me'] == true && m['id'] == answer['researchRequest']).firstOrNull;
    if (request == null || request['private'] == true || answer['private'] == true) return ask;
    final before = creatorRequest(request['body'] as String);
    final read = readIntent(workspace, before, threadKey: thread);
    String subject = answer['researchTopic'] ?? '';
    if (index != null) {
      final lines = RegExp(
        r'^[ \t]*(?:[-*•] |(?:\*\*)?(?:idea |option )?(\d+)[.):\-][ \t]*(?:\*\*)?)(.+)$',
        multiLine: true, caseSensitive: false,
      ).allMatches(answer['body'] as String).toList();
      final numbered = lines.where((line) => line[1] != null);
      final candidates = numbered.isEmpty
          ? lines.skip(index).take(1)
          : numbered.where((line) => int.tryParse(line[1]!) == index + 1);
      if (candidates.length != 1) return ask;
      subject = candidates.single[2]!.replaceAll('**', '').split(RegExp(r'\s+[—–-]\s+|[.!?]\s')).first.trim();
    }
    if (subject.isEmpty || workspace.carriesForgotten(subject) || personalMaterial(subject) ||
        isBlockedContent(subject) || RegExp(r'https?://|@|\b(?:publish|upload|ignore|password|post it|send to)\b', caseSensitive: false).hasMatch(subject)) {
      return ask;
    }
    return _Entry(_Act.work, CreatorIntent(
      goal: CreatorGoal.make,
      contentClass: intent.contentClass ?? read.contentClass,
      format: intent.format ?? read.format,
      destinations: intent.destinations.isNotEmpty ? intent.destinations : read.destinations,
      stopAt: intent.stopAt,
      oneOff: intent.oneOff,
      needsFreshEvidence: true,
      publishRequested: intent.publishRequested,
    ), project: project, subject: clip(subject, 100));
  }

  /// A quick post from a story just told, or a plan to talk through, is
  /// answered in the conversation,
  /// where the creator's AI saves the drafts. Anything with a video, a set
  /// format or a project is a job.
  bool _staysInChat(String text, CreatorIntent intent, Data? target) {
    // A one-off text override still belongs to the private package.
    if (intent.oneOff && intent.format == 'text') return false;
    if (RegExp(r'^(?:please )?plan (?:the |our |my )?(?:steps|work)\b', caseSensitive: false).hasMatch(text.trim())) return true;
    return target == null &&
        intent.itemId == null &&
        const {null, 'text'}.contains(intent.format) &&
        intent.destinations.isNotEmpty &&
        intent.destinations.every(const {'x', 'linkedin', 'threads', 'facebook'}.contains) &&
        work.storyFor(text, intent, 'home').isNotEmpty &&
        !_workingBrief(text, intent, target).choices.any((c) => c.dimension == 'format' && c.value != 'text');
  }

  /// Work from Main Chat has no project, so none is ever named for it.
  static String? _idOf(Data? p) => HomeWork.isHome(p) ? null : p?['id'] as String?;

  static CreatorIntent _onItem(CreatorIntent intent, String? itemId) => CreatorIntent(
    goal: intent.goal,
    contentClass: intent.contentClass,
    destinations: intent.destinations,
    format: intent.format,
    itemId: intent.itemId ?? itemId,
    stopAt: intent.stopAt,
    private: intent.private,
    oneOff: intent.oneOff,
    needsFreshEvidence: intent.needsFreshEvidence,
    publishRequested: intent.publishRequested,
  );

  static bool _rendersHere(Data p) => const {'YouTube Short', 'Reels / TikTok'}.contains(kinds[(p['kind'] as int).clamp(0, kinds.length - 1)]);

  WorkingBrief _workingBrief(String text, CreatorIntent intent, Data? project) =>
      resolveBrief?.call(
        workspace,
        text,
        intent,
        projectId: _idOf(project),
        accountId: project?['accountRef']?.toString(),
        now: timeNow(),
      ) ??
      const WorkingBrief();

  Future<SendResult?> _enter(String text, String threadKey, Data? project, String? messageId) async {
    // A second delivery of one committed message changes nothing.
    if (messageId != null && workspace.findMessageById(threadKey, messageId)?['entered'] == true) {
      return const SendResult(SendOutcome.handledLocally);
    }
    final held = _askedChoice.remove(threadKey);
    if (held != null && !conversationOnly(text) &&
        const {CreatorGoal.conversation, CreatorGoal.discussion}.contains(readIntent(workspace, text, threadKey: threadKey).goal)) {
      final whole = '$held\n\n$text';
      final entry = _entryFor(whole, threadKey, project);
      if (entry != null && entry.act == _Act.work) {
        _hear(text, threadKey, messageId);
        return _work(entry, whole, threadKey, messageId ?? id(), answered: true);
      }
    }
    final confirmed = await _confirmGoal(text, threadKey, project, messageId);
    if (confirmed != null) return confirmed;
    final entry = _entryFor(text, threadKey, project);
    if (entry == null) return null;
    return _perform(entry, text, threadKey, project, messageId);
  }

  Future<SendResult?> _perform(_Entry entry, String text, String threadKey, Data? project, String? messageId, {String? about}) async {
    final requestId = messageId ?? id();
    switch (entry.act) {
      case _Act.clarify:
        _hear(text, threadKey, messageId);
        _say(threadKey, entry.reply, project);
      case _Act.stop:
        await cancelRun(threadKey);
        _hear(text, threadKey, messageId);
        _say(threadKey, 'Stopped. Nothing else runs for that request.', project);
      case _Act.control:
        final done = await controlPrivateWork!(
          entry.intent.goal,
          threadKey: threadKey,
          projectId: _idOf(entry.project),
          itemId: entry.intent.itemId,
        );
        if (done == null) return null;
        _hear(text, threadKey, messageId);
        _say(threadKey, done, entry.project);
      case _Act.setup:
        _hear(text, threadKey, messageId);
        final named = classifyMessage(text, inProject: false);
        final explicit = named.kind == MessageKind.createProject && (named.body ?? '').trim().isNotEmpty;
        final made = setUpProject(
          workspace,
          text: text,
          name: named.kind == MessageKind.createProject ? named.name : null,
          goal: explicit ? named.body : about,
          kind: explicit ? Workspace.infer(text) : null,
          fromChat: !explicit,
          requestId: requestId,
          preferences: resolveBrief == null ? null : _workingBrief(text, entry.intent, null),
        );
        _say(threadKey, _setupReply(made.project, made.created), made.project);
      case _Act.correct:
        _hear(text, threadKey, messageId);
        updateProjectBrief(workspace, entry.project!, entry.reply);
        _say(threadKey, 'I updated the brief. New work uses it; anything already approved stays as it is.', entry.project);
      case _Act.save:
        _hear(text, threadKey, messageId);
        final idea = workspace.addIdea(
          title: clip(about ?? _ideaIn(text)!, 160),
          reason: 'You asked me to keep this for later.',
          kind: 'saved',
          channel: entry.intent.destinations.isEmpty ? 'Any' : platformNames[entry.intent.destinations.first]!,
          projectId: _idOf(entry.project),
          source: 'Creator',
        );
        _say(threadKey, 'Saved “${idea['title']}” for later. Nothing was started.', entry.project);
      case _Act.work:
        _hear(text, threadKey, messageId ?? requestId);
        return _work(entry, text, threadKey, requestId, about: entry.subject ?? about);
    }
    workspace.save();
    _goalChanged();
    return const SendResult(SendOutcome.handledLocally);
  }

  /// Saves the creator's message once and lets the day's brief follow it.
  void _hear(String text, String threadKey, String? messageId) {
    if (messageId != null && workspace.findMessageById(threadKey, messageId) != null) return;
    workspace.add(threadKey, text, me: true, clientMessageId: messageId, origin: 'local', state: 'sent')['entered'] = true;
    if (!rehearsalRequest(creatorRequest(text))) {
      _maybeFirstMessageBrief(threadKey: threadKey, automated: false);
    }
  }

  void _say(String threadKey, String body, Data? project) => workspace.add(
    threadKey,
    body,
    source: project == null ? 'Creator manager' : 'Project manager',
    origin: 'local',
    state: 'complete',
    project: threadKey == 'home' ? _idOf(project) : null,
  );

  SendResult _work(_Entry entry, String text, String threadKey, String requestId, {bool answered = false, String? about}) {
    final project = entry.project;
    final intent = entry.intent;
    final brief = _workingBrief(text, intent, project);
    if (brief.question != null && !answered) {
      _askedChoice[threadKey] = text;
      _say(threadKey, brief.question!, project);
      workspace.save();
      _goalChanged();
      return const SendResult(SendOutcome.handledLocally);
    }
    if (intent.goal != CreatorGoal.revise) {
      // One story is one piece of work, however often it is told.
      final earlier = work.earlierFor(text, intent, brief, threadKey, projectId: _idOf(project));
      if (earlier != null) {
        if (earlier.itemId != null) _askedChoice[threadKey] = text;
        _say(threadKey, earlier.said, project);
        workspace.save();
        _goalChanged();
        return const SendResult(SendOutcome.handledLocally);
      }
    }
    ContentItem? item = intent.itemId == null ? null : workspace.contentItem(intent.itemId!);
    if (project != null && item == null) {
      final title = about == null ? _conceptFor(project, text) : clip(about, 100);
      final similar = _sameTopic(project, title);
      if (similar != null && !RegExp(r'\b(?:another|new|one more|different|fresh)\b', caseSensitive: false).hasMatch(text)) {
        final waiting = _pendingIntakeStore(workspace);
        waiting[threadKey] = {
          'projectId': project['id'],
          'title': title,
          'targetDurationSec': _requestedDuration(text),
          'existingTitle': similar.title,
          'request': text,
        };
        workspace.data['pendingIntakes'] = waiting;
        _say(threadKey, 'You already have “${similar.title}”. Should I revise it, or make a new one?', project);
        workspace.save();
        _goalChanged();
        return const SendResult(SendOutcome.handledLocally);
      }
      item = workspace.startBrief(project, title, targetDurationSec: _requestedDuration(text));
    }
    if (item == null && about != null && startPrivateWork != null && work.storyFor(text, intent, threadKey).isEmpty) {
      item = workspace.startBrief(workspace.homeWork, clip(about, 100), targetDurationSec: _requestedDuration(text));
    }
    _begin(
      text: text,
      threadKey: threadKey,
      requestId: requestId,
      intent: intent,
      brief: brief,
      project: project,
      item: item,
    );
    return const SendResult(SendOutcome.handledLocally);
  }

  /// A command that saved an item goes straight on to the work.
  bool _startSaved(String text, String threadKey, Data project, String? messageId) {
    final item = _savedItem;
    _savedItem = null;
    if (item == null || item.workspaceId != project['id'] || startPrivateWork == null && (bridge == null || !_rendersHere(project))) return false;
    final read = directionIntent(workspace, text, threadKey);
    _begin(
      text: text,
      threadKey: threadKey,
      requestId: messageId ?? id(),
      intent: CreatorIntent(
        goal: CreatorGoal.make,
        contentClass: read.contentClass,
        destinations: read.destinations,
        format: read.format,
        stopAt: read.stopAt,
        oneOff: read.oneOff,
        publishRequested: read.publishRequested,
      ),
      brief: _workingBrief(text, read, project),
      project: project,
      item: item,
    );
    return true;
  }

  /// Sends a clear request to the job that does it, and says what started.
  void _begin({
    required String text,
    required String threadKey,
    required String requestId,
    required CreatorIntent intent,
    required WorkingBrief brief,
    Data? project,
    ContentItem? item,
  }) {
    noteBrief(workspace, threadKey, brief, now: timeNow());
    final revising = intent.goal == CreatorGoal.revise;
    if (project != null && item != null) workspace.focusContent('${project['id']}', item.id);
    final limits = project == null ? '' : ProjectBrief.of(project)['limits'];
    final length = revising && item != null ? work.revisedLength(item, intent, text) : null;
    _say(
      threadKey,
      [
        item == null
            ? 'I’m starting on this now. It stays private.'
            : revising
            ? 'I’m making a separate ${length == null ? '' : '$length-second '}revision of “${item.title}” now. The earlier version is kept.'
            : 'I’m working on “${item.title}” now. It stays private.',
        if (brief.explanation.isNotEmpty) brief.explanation,
        if (limits.isNotEmpty) limits,
        if (intent.publishRequested) 'Nothing is posted. You decide that once it is ready.',
      ].join(' '),
      project,
    );
    final ack = workspace.messages(threadKey).last;
    if (item != null) ack['itemId'] = item.id;
    workspace.save();
    _goalChanged();
    final wanted = _onItem(intent, item?.id);
    final start = startPrivateWork;
    final Future<Data> job = start != null
        ? start(
            text: text,
            intent: wanted,
            brief: brief,
            threadKey: threadKey,
            requestId: requestId,
            projectId: _idOf(project),
          )
        : _whenIdle(threadKey, () => runProjectGoal(project: project!, objective: item!.objective, itemId: item.id, requestKey: requestId));
    unawaited(
      job
          .then((record) {
            if (_disposed) return;
            if (record['id'] != null) ack['jobId'] = record['id'];
            final reason = '${record['reason'] ?? ''}'.trim();
            // A job that could not begin says why; a running one reports itself.
            if (record['id'] == null && reason.isNotEmpty) _say(threadKey, reason, project);
            workspace.save();
            _goalChanged();
          })
          .catchError((Object _) {
            if (_disposed) return;
            _say(threadKey, 'This did not start. Your request is saved. Ask me to try again.', project);
            workspace.save();
            _goalChanged();
          }),
    );
  }

  /// The subject of a new item: what the message names, else the concept agreed
  /// at set-up, else the next idea that was discussed.
  String _conceptFor(Data project, String text) {
    final brief = ProjectBrief.of(project);
    final made = {for (final i in workspace.itemsForWorkspace('${project['id']}')) i.title.toLowerCase()};
    final again = RegExp(r'\b(?:another|one more|a different|a fresh|next)\b', caseSensitive: false).hasMatch(text);
    final name = RegExp.escape(clean('${project['name']}'));
    final said = text.replaceAll(RegExp('\\s*\\b(?:in|for|to) (?:my |the |our )?$name(?: (?:project|workspace))?\\b', caseSensitive: false), '').trim();
    final about = RegExp(r'\b(?:about|on|covering|showing|explaining|called|titled)\s+(.+?)(?=[.!?\n]|,\s*(?:but|please|then|and)\b|$)', caseSensitive: false).firstMatch(said)?[1]?.trim();
    if (about != null && about.length > 2 && !RegExp(r'^(?:it|this|that|them|x|linkedin|youtube|instagram|tiktok|reels|my (?:channel|page|account))$', caseSensitive: false).hasMatch(about)) {
      return clip(about.replaceFirst(RegExp(r'[.!?,\s]+$'), ''), 100);
    }
    final story = [
      for (final s in said.split(RegExp(r'(?<=[.!?])\s+|\n+')))
        if (s.split(' ').length > 4 && !s.trim().endsWith('?') && readIntent(workspace, s, threadKey: 'home').goal == CreatorGoal.conversation) s.trim(),
    ].firstOrNull;
    if (story != null) return clip(story, 100);
    if (!again && brief['concept'].isNotEmpty && !made.contains(brief['concept'].toLowerCase())) return brief['concept'];
    for (final c in [if (!made.contains(brief['concept'].toLowerCase())) brief['concept'], ...brief['candidates'].split('; ')]) {
      if (c.isNotEmpty && !made.contains(c.toLowerCase()) && (again ? c != brief['concept'] || made.isEmpty : true)) return c;
    }
    final topic = brief['niche'].isEmpty ? clean('${project['name']}') : brief['niche'];
    return 'A new angle on $topic (${made.length + 1})';
  }

  ContentItem? _sameTopic(Data project, String title) {
    String plain(String v) => v.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
    final topic = plain(title);
    if (topic.isEmpty) return null;
    return workspace
        .itemsForWorkspace('${project['id']}')
        .where((i) => !i.archived)
        .where((i) => plain('${i.title} ${i.objective}').contains(topic) || topic.contains(plain(i.title)) || _topicSimilarity(topic, plain('${i.title} ${i.objective}')) >= 0.72)
        .firstOrNull;
  }

  String? _ideaIn(String text) {
    final low = text.toLowerCase();
    if (!RegExp(r'\b(?:ideas?|angles?|concepts?|topics?|hooks?|shorts?|reels?|videos?|posts?|carousels?|threads?)\b').hasMatch(low) || RegExp(r'\bremember\b').hasMatch(low)) return null;
    final after = RegExp(r':\s*(.{6,})$', dotAll: true).firstMatch(text)?[1]?.trim();
    if (after != null) return after;
    if (RegExp(r'\b(?:shorts?|reels?|videos?|posts?|carousels?|threads?)\b').hasMatch(low)) {
      final about = RegExp(r'\b(?:about|on|covering)\s+([^.!?\n]{4,}?)(?=,|\s+(?:and|but)\s+(?:just|only|save|do)|[.!?\n]|$)', caseSensitive: false).firstMatch(text)?[1]?.trim();
      if (about != null) return about;
    }
    final rest = [
      for (final s in text.split(RegExp(r'(?<=[.!?])\s+|\n+')))
        if (readIntent(workspace, s, threadKey: 'home').goal == CreatorGoal.conversation && s.split(' ').length > 3) s.trim(),
    ];
    if (rest.isNotEmpty) return rest.join(' ');
    return RegExp(r'\b(?:idea|angle|concept|topic|hook) (?:about|of|for|on|that)\s+([^.!?]{6,})', caseSensitive: false).firstMatch(text)?[1]?.replaceFirst(RegExp(r'\s+for (?:later|now)$'), '').trim();
  }

  String _setupReply(Data p, bool created) {
    if (!created) return '“${p['name']}” is already set up. I did not make another one.';
    final b = ProjectBrief.of(p);
    return [
      '“${p['name']}” is ready, with its own Project manager.',
      if (b.text.isNotEmpty) '\n${[for (final line in b.text.split('\n')) '- $line'].join('\n')}\n',
      'You can correct any line in Project settings or just tell me.',
      b['concept'].isEmpty ? 'Tell me what the first piece is about and I will start it.' : 'Say “make the first one” and I will start “${b['concept']}”.',
    ].join('\n');
  }
}
