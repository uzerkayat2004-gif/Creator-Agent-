part of 'agent_controller.dart';

const _statedGoals = {
  'make': CreatorGoal.make,
  'revise': CreatorGoal.revise,
  'setup': CreatorGoal.setup,
  'save': CreatorGoal.saveOnly,
  'status': CreatorGoal.status,
  'pause': CreatorGoal.pause,
  'cancel': CreatorGoal.cancel,
  'resume': CreatorGoal.resume,
};

/// Words for "no" and "only" in other common languages. Any of them makes the
/// app ask once before starting, because it cannot read the sentence itself.
final _caution = RegExp(
  r"(?<![\p{L}])(?:no|not|never|don'?t|won'?t|can'?t|isn'?t|without|yet|nunca|sin|todavía|aún|solo|sólo|não|nao|sem|ainda|apenas|somente|non|senza|soltanto|ne|n'|pas|jamais|sans|seulement|nicht|kein\p{L}*|nie|ohne|nur|niet|geen|alleen|nahi+n?|mat|sirf|bas|नहीं|मत|सिर्फ|केवल|अभी|نہیں|مت|صرف|لا|ليس|فقط|bukan|jangan|hanya|değil|yok|sadece|нет|не|только|不|没|只|ない|だけ)(?![\p{L}])",
  caseSensitive: false,
  unicode: true,
);
final _secret = RegExp(
  r'(?<![\p{L}])(?:privad\p{L}*|privé\p{L}*|privat\p{L}*|confiden\p{L}*|vertraulich|geheim|secret\p{L}*|segret\p{L}*|entre nous|entre nosotros|unter uns|niji|raaz|निजी|गुप्त|راز|نجی|سري|خاص|секрет\p{L}*|秘密|内緒)(?![\p{L}])',
  caseSensitive: false,
  unicode: true,
);

/// Lets the creator's AI say what a message asks for when the app could not
/// read it. The app decides: it checks the claim against the creator's own
/// words and runs its usual operation, or asks, or refuses.
extension StatedGoal on AgentController {
  /// Tells the model when stating the goal is useful.
  String? _goalNote(String text, String agent, String threadKey) {
    if (!autoPrivateWork || !canRoleUseTool(agent, 'ca_state_goal') || !(threadKey == 'home' || threadKey.endsWith('/0'))) return null;
    final read = readIntent(workspace, text, threadKey: threadKey);
    if (read.private || read.stopAt == 'discussion' || !_open.contains(read.goal)) return null;
    return 'If this message asks, in any language, for work, a pause or progress, call ca_state_goal first. If refused, ask one question.';
  }

  static const _open = {CreatorGoal.conversation, CreatorGoal.discussion};
  static const _starts = {CreatorGoal.make, CreatorGoal.revise, CreatorGoal.setup, CreatorGoal.resume};

  static String _flat(String s) => normalizeCreatorText(s).toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  Future<Map<String, dynamic>> _onStatedGoal(String threadKey, Map<String, dynamic> args) async {
    Map<String, dynamic> no(String why) => {'ok': false, 'refused': true, 'error': why};
    if (!autoPrivateWork) {
      return no('Automatic private-work prompts are turned off. Handle the creator’s request directly in chat using your tools.');
    }
    final run = _activeRuns[threadKey];
    final user = run == null ? null : workspace.findMessageById(threadKey, run.userMessageId);
    final goal = _statedGoals[args['goal']];
    if (run == null || run.intent == null || run.automated || goal == null || user == null || user['me'] != true || user['automated'] == true || '${user['body']}' != run.asked) {
      return no('Only a message the creator just sent can start this.');
    }
    if (user['statedGoal'] != null) {
      return {'ok': true, 'alreadyDone': true, 'stop': true, 'said': user['statedGoal']};
    }
    if (run.evidence?.readOutside ?? false) {
      return no('Outside text was already read in this reply, so nothing can be started from it. Answer, and let the creator ask.');
    }
    final text = run.asked, own = creatorRequest(text), read = run.intent!, limits = run.limits;
    final quote = _flat('${args['quote']}'), spoken = _flat(own);
    if (quote.length < 2 || !spoken.contains(quote)) {
      return no('Those are not the creator’s own words in this message.');
    }
    if (read.private || limits.privateTalk || _secret.hasMatch(own)) {
      return no('The creator told this in confidence. Just listen and answer.');
    }
    if (read.goal != goal && !_open.contains(read.goal)) {
      return no('The creator’s message asks for something else. Answer that.');
    }
    final starts = _starts.contains(goal);
    if (starts && (read.stopAt == 'discussion' || limits.saveOnly || limits.readOnly || limits.researchOnly || limits.noTools || limits.offlineOnly)) {
      return no('The creator said not to start anything here. Respect that.');
    }
    final held = _heldGoal(threadKey);
    if (starts && held == null) {
      final line = own.split(RegExp(r'(?<=[.!?\n])')).firstWhere((s) => _flat(s).contains(quote), orElse: () => own).trim();
      if (line.endsWith('?') && RegExp(r"^(?:so |and |but |ok |hey )*(?:how|what|why|when|which|who|where|should|would it|is|are|do|does|did|has|have)\b", caseSensitive: false).hasMatch(line)) {
        return no('That is a question. Answer it.');
      }
    }

    // A yes to the app's own question starts what that question was about.
    if (held != null && starts) {
      final heldAbout = held['about']?.toString() ?? '';
      final ownWithoutTitle = _stripQuotedTitle(own, heldAbout);
      if (_caution.hasMatch(ownWithoutTitle) || own.trim().split(RegExp(r'\s+')).length > 8) {
        workspace.dropAskedGoal(threadKey);
        return no('The creator did not agree. Nothing was started.');
      }
      workspace.dropAskedGoal(threadKey);
      return _runStated(run, user, held);
    }

    final said = [
      for (final m in workspace.recallable(threadKey))
        if (m['me'] == true && m['automated'] != true && !marksPrivate('${m['body']}')) _flat(unquoted('${m['body']}')),
      spoken,
    ];
    bool theirs(Object? v) => v != null && _flat('$v').length > 2 && said.any((s) => s.contains(_flat('$v')));
    final about = theirs(args['about']) ? clip('${args['about']}'.trim(), 160) : null;
    var projectId = threadKey == 'home' ? null : threadKey.split('/').first;
    if (projectId == null && goal != CreatorGoal.setup && args['project'] != null) {
      final named = workspace.active.where((p) => p['id'] == args['project'] || _flat('${p['name']}') == _flat('${args['project']}')).toList();
      final last = workspace.messages('home').lastWhere((m) => m['setupProject'] != null, orElse: () => const {})['setupProject'];
      if (named.length != 1 || !theirs(named.single['name']) && named.single['id'] != last) return no('Ask the creator which project this is for.');
      projectId = '${named.single['id']}';
    }
    // A new piece with its own subject is not the piece last open.
    String? itemId = goal == CreatorGoal.make && about != null ? null : referencedItem(workspace, own, projectId);
    if (itemId == null && projectId != null && args['item'] != null) {
      final hits = workspace.openItems(projectId).where((i) => i.id == args['item'] || _flat(i.title) == _flat('${args['item']}')).toList();
      if (hits.length == 1) itemId = hits.single.id;
    }
    if (goal == CreatorGoal.revise && itemId == null) return no('Ask the creator which piece they mean.');
    if (goal == CreatorGoal.setup && about == null) return no('Ask the creator what the project is about.');
    if (goal == CreatorGoal.saveOnly && about == null) return no('Copy the idea in the creator’s exact words.');

    final claim = {
      'goal': goal.name,
      'text': text,
      'about': ?about,
      'format': ?(read.format ?? args['format']),
      'itemId': ?itemId,
      'projectId': ?projectId,
    };
    // Unsure readings are put to the creator instead of being acted on.
    // Ignore caution words inside a quoted or matched piece title (e.g.
    // "Automate the Edit, Never the Opinion").
    final checkText = _stripQuotedTitle(own, about ?? '');
    final sure = !_caution.hasMatch(checkText) && read.contentClass != 'founder_setback' && read.contentClass != 'founder_win' && (goal != CreatorGoal.make || namesPiece(quote) || itemId != null);
    if (starts && !sure) {
      final asked = switch (goal) {
        CreatorGoal.setup => 'Should I set up a project about “$about”?',
        CreatorGoal.revise => 'Should I revise “${workspace.contentItem(itemId!)?.title}” now?',
        CreatorGoal.resume => 'Should I carry on with the paused work?',
        _ => about == null ? 'Should I start making this now?' : 'Should I start making something about “$about” now?',
      };
      ((workspace.data['askedGoals'] ??= <String, dynamic>{}) as Map)[threadKey] = {...claim, 'after': user['id']};
      _say(threadKey, '$asked It stays private.', _idProject(projectId));
      workspace.save();
      _goalChanged();
      return {'ok': true, 'asked': true, 'stop': true, 'said': asked, 'note': 'The app asked the creator. Do not ask again and do not say it started.'};
    }
    return _runStated(run, user, claim);
  }

  static String _stripQuotedTitle(String raw, String about) {
    var out = raw.replaceAll(RegExp(r'["“][^"”]{1,160}["”]'), ' ');
    final cleanAbout = about.trim();
    if (cleanAbout.length >= 3) {
      out = out.replaceAll(RegExp(RegExp.escape(cleanAbout), caseSensitive: false), ' ');
    }
    return out;
  }

  Data? _idProject(String? id) => id == null ? null : workspace.find(id);

  /// The question the app asked in reply to the message just before this one.
  Data? _heldGoal(String threadKey, {bool saved = true}) {
    final held = (workspace.data['askedGoals'] as Map?)?[threadKey];
    if (held is! Map) return null;
    final mine = [for (final m in workspace.messages(threadKey)) if (m['me'] == true) m['id']];
    final at = mine.lastIndexOf(held['after']);
    return at >= 0 && at == mine.length - (saved ? 2 : 1) ? Data.from(held) : null;
  }

  Future<Map<String, dynamic>> _runStated(ActiveThreadRun run, Data user, Data claim) async {
    final done = await _actOnGoal(claim, run.threadKey, '${user['id']}');
    if (done == null) return {'ok': false, 'error': 'The app cannot do this by itself here. Do what you can in this reply and say what is missing.'};
    user['statedGoal'] = done;
    workspace.save();
    final ends = claim['goal'] != CreatorGoal.status.name;
    return {'ok': true, if (ends) 'stop': true, 'said': done, 'note': 'The app did this and told the creator. Do not repeat it, do not redo it and do not claim it is finished.'};
  }

  /// Runs the app's own operation for a checked goal. Returns what the app
  /// told the creator, or null when it has no operation for it.
  Future<String?> _actOnGoal(Data claim, String threadKey, String requestId) async {
    final goal = CreatorGoal.values.byName('${claim['goal']}');
    final text = '${claim['text']}', projectId = claim['projectId'] as String?;
    final read = readIntent(workspace, text, threadKey: threadKey);
    final project = threadKey == 'home' ? null : _idProject(projectId);
    final target = _idProject(projectId);
    if (goal == CreatorGoal.status) return _progress(target);
    final intent = CreatorIntent(
      goal: goal,
      contentClass: read.contentClass,
      destinations: read.destinations,
      format: read.format ?? claim['format'] as String?,
      itemId: claim['itemId'] as String?,
      stopAt: read.stopAt,
      oneOff: read.oneOff,
      needsFreshEvidence: read.needsFreshEvidence,
      publishRequested: read.publishRequested,
    );
    final about = claim['about'] as String?;
    final entry = _entryFor(text, threadKey, project, stated: intent, named: target, about: about);
    if (entry == null) return null;
    final before = workspace.messages(threadKey).length;
    if (await _perform(entry, text, threadKey, project, requestId, about: about) == null) return null;
    return [for (final m in workspace.messages(threadKey).skip(before)) if (m['me'] != true) '${m['body']}'].join('\n');
  }

  String _progress(Data? only) {
    final lines = [
      for (final p in only == null ? [...workspace.active, ?workspace.homeWorkIfAny] : [only])
        for (final i in workspace.openItems('${p['id']}').reversed.take(4))
          '${p['name']}: “${i.title}” is ${[for (final g in workspace.goals) if (g['itemId'] == i.id) '${g['status']}'.replaceAll('_', ' ')].lastOrNull ?? 'at the ${i.stage} stage'}.',
    ];
    return lines.isEmpty ? 'Nothing has been started yet.' : lines.take(8).join('\n');
  }

  /// A plain yes to the app's question, read without the model.
  Future<SendResult?> _confirmGoal(String text, String threadKey, Data? project, String? messageId) async {
    final held = _heldGoal(threadKey, saved: false);
    if (held == null || isBusy(threadKey) || !agreesOnly(text)) return null;
    _hear(text, threadKey, messageId);
    workspace.dropAskedGoal(threadKey);
    return await _actOnGoal(held, threadKey, messageId ?? id()) == null ? null : const SendResult(SendOutcome.handledLocally);
  }

  Future<T> _whenIdle<T>(String threadKey, Future<T> Function() job) async {
    while (isBusy(threadKey) && !_disposed) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return job();
  }
}

extension on Workspace {
  void dropAskedGoal(String threadKey) => (data['askedGoals'] as Map?)?.remove(threadKey);
}
