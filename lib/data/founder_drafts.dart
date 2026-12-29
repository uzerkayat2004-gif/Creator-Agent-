part of 'workspace.dart';

/// What a private version for one destination should hold, and where it goes
/// next. Nothing here can publish.
class DeliverableGuide {
  const DeliverableGuide(this.parts, this.next, {this.needs = const []});
  final List<String> parts;
  final List<String> needs;
  final String next;
}

const _guides = <String, DeliverableGuide>{
  'x': DeliverableGuide(['Post', 'Image description'], 'Copy or export it, then post it yourself.'),
  'x/thread': DeliverableGuide(['Post 1', 'Post 2', 'Post 3', 'Image description'], 'Copy or export it, then post it yourself.'),
  'linkedin': DeliverableGuide(['Post', 'Image or document idea'], 'Copy or export it, then post it yourself.'),
  'linkedin/article': DeliverableGuide(['Headline', 'Opening', 'Sections', 'Closing thought'], 'Write it up from this outline.'),
  'instagram': DeliverableGuide(['Caption', 'Slides', 'Image guidance', 'Image description', 'Story beats', 'Reel hook', 'Cover text'], 'Add the pictures or a vertical video, then export it.', needs: ['Pictures or a vertical video']),
  'youtube': DeliverableGuide(['Title', 'Description', 'Hook', 'Thumbnail brief', 'Community post'], 'Add a finished video, then export it.', needs: ['A finished video']),
  'youtube/long_video': DeliverableGuide(['Title', 'Premise', 'Chapters', 'Evidence to gather', 'Description', 'Thumbnail brief'], 'Agree the chapters before recording.', needs: ['Recordings or footage for each chapter']),
  'tiktok': DeliverableGuide(['Opening', 'Pacing', 'Caption', 'Cover text', 'Clip'], 'Add a vertical clip, then export it.', needs: ['A vertical clip']),
  'newsletter': DeliverableGuide(['Subject line', 'Opening', 'Body', 'Links', 'Sign-off'], 'Paste it into your newsletter tool.'),
  'podcast': DeliverableGuide(['Episode title', 'Show notes', 'Segments and timing', 'Questions', 'Closing'], 'Record from these notes.', needs: ['Your recording']),
  'livestream': DeliverableGuide(['Title', 'Run of show', 'Segments and timing', 'Audience prompts', 'Before you go live'], 'Rehearse it, then go live yourself.', needs: ['Your stream setup']),
  'brand': DeliverableGuide(['Deliverable', 'Key message', 'What must be disclosed', 'Sponsor checklist', 'Approval steps'], 'Check it against the agreement with the sponsor.', needs: ['The sponsor agreement', 'Approved product claims']),
  'shot list': DeliverableGuide(['Scenes'], 'Send the clips here in any order.', needs: ['Your clips']),
  'carousel': DeliverableGuide(['Cover slide', 'Slides', 'Image guidance', 'Image description', 'Caption'], 'Make the slides from this brief.', needs: ['Finished slides']),
  'image': DeliverableGuide(['Visual brief', 'Text on the image', 'Image description', 'Caption'], 'Make the image from this brief.', needs: ['A finished image']),
};

const _anyGuide = DeliverableGuide(['Main text', 'Visuals', 'Format notes'], 'Export it and adapt it to that place.');

DeliverableGuide deliverableGuide(String channel, {String? format}) {
  final at = destinationId(channel.split(' · ').first);
  return _guides['$at/$format'] ?? _guides[at] ?? _anyGuide;
}

/// One story, any set of private versions. Each version has its own history,
/// files, review and next step; changing one never changes another. X and
/// LinkedIn pairs saved by older versions are read the same way.
extension FounderDrafts on Workspace {
  static const _reserved = {'X', 'LinkedIn'};

  static String draftLabel(String channel) {
    final bits = channel.trim().split(' · ');
    return [destinationLabel(destinationId(bits.first)), ...bits.skip(1).map((s) => s.trim())].join(' · ');
  }

  static List<String> draftChannels(Data post) => [
    for (final c in (post['channels'] as List? ?? _reserved.toList()).cast<String>())
      if (post[c] is List && (post[c] as List).isNotEmpty) c,
  ];

  static String draftOf(Data post, String channel) => '${(post[channel] as List?)?.lastOrNull ?? ''}';

  Data _draftRow(Data post, String channel) =>
      (((post['versions'] ??= <String, dynamic>{}) as Map)[channel] ??= <String, dynamic>{}) as Data;

  void _requireChannel(Data post, String channel) {
    if (!draftChannels(post).contains(channel)) throw ArgumentError('There is no $channel version of this story.');
  }

  /// Saves private versions for exactly the destinations given.
  Data saveDrafts({
    required String source,
    required Map<String, String> drafts,
    required String origin,
    required String key,
    String? projectId,
    String? angle,
    Map<String, List<Data>> parts = const {},
    Map<String, Data> production = const {},
    String? format,
    String? itemId,
    bool emitBubble = true,
    String? messageId,
  }) {
    final written = <String, String>{
      for (final e in drafts.entries)
        if (e.value.trim().isNotEmpty) draftLabel(e.key): e.value.trim(),
    };
    if (written.isEmpty) throw ArgumentError('Write at least one version.');
    final names = written.keys.toList();
    final p = <String, dynamic>{
      'id': id(),
      'at': now(),
      'source': source,
      'origin': origin,
      'projectId': ?projectId,
      'itemId': ?itemId,
      if (angle != null && angle.trim().isNotEmpty) 'angle': clean(angle),
      'editNotes': <Data>[],
      'channels': names,
      'format': ?format,
      if (exclusionsIn(source).isNotEmpty) 'exclusions': exclusionsIn(source),
      for (final e in written.entries) e.key: [e.value],
    };
    rows('posts').insert(0, p);
    for (final e in production.entries) {
      final row = _draftRow(p, draftLabel(e.key));
      row['production'] = _mutableWorkspaceRecord(e.value);
      row['account'] = e.value['accountRef'];
    }
    for (final e in parts.entries) {
      if (e.value.isNotEmpty) _draftRow(p, draftLabel(e.key))['parts'] = e.value;
    }
    final at = readClock();
    final storyKey = projectId == null ? 'home' : key.startsWith('$projectId/') ? key : '$projectId/0';
    final story = knownStory(source, projectId: projectId) ??
        storyOfMessage(messageId, key: storyKey) ??
        (storyIn(source).isEmpty ? currentStory(storyKey, at) : noteStory(source, key: storyKey, at: at));
    if (story != null) linkStory(story, p);
    indexFounderDraft(p);
    final what = names.length == 2 && names.toSet().containsAll(_reserved)
        ? 'X & LinkedIn draft pair'
        : '${names.join(', ')} draft${names.length == 1 ? '' : 's'}';
    if (projectId != null) {
      addArtifact(projectId: projectId, role: 3, kind: 'draft', title: clip(source, 60), postId: p['id'], summary: '$what ($origin)');
    }
    if (emitBubble) {
      const count = ['', 'One', 'Two', 'Three', 'Four', 'Five', 'Six'];
      add(
        key,
        names.length == 1
            ? 'One private ${names.single} draft · $origin'
            : '${names.length < count.length ? count[names.length] : names.length} private drafts · $origin',
        post: p['id'],
        source: 'Draft studio',
        origin: 'local',
      );
    }
    return p;
  }

  /// Adds one more destination to a saved story. The rest is untouched.
  void addDraftVersion(Data post, String channel, String text, {List<Data> parts = const []}) {
    final label = draftLabel(channel);
    if (draftChannels(post).contains(label)) throw ArgumentError('$label is already there. Revise it instead.');
    if (text.trim().isEmpty) throw ArgumentError('Write the $label version first.');
    post['channels'] = [...draftChannels(post), label];
    post[label] = [text.trim()];
    if (parts.isNotEmpty) _draftRow(post, label)['parts'] = parts;
    post['updatedAt'] = now();
    indexFounderDraft(post);
  }

  /// The creator's own edit. Unlike a rewrite by an agent, it says how they
  /// like this platform written.
  void editDraft(Data post, String channel, String text) {
    final before = draftOf(post, channel);
    if (before == text) return;
    reviseDraftChannel(post, channel, text);
    _choose(post, 'edited', [CreativePick('destination', destinationId(channel.split(' · ').first)), ...picksFromEdit(channel, before, text)]);
  }

  void _choose(Data post, String kind, List<CreativePick> picks) {
    final story = storyOfPost(post);
    if (story == null || post['private'] == true) return;
    recordChoice(
      story: story,
      kind: kind,
      picks: picks,
      key: post['projectId'] == null ? 'home' : '${post['projectId']}/0',
      at: readClock(),
      postId: '${post['id']}',
    );
  }

  /// The creator corrected what happened. Only this story's work changes; its
  /// drafts keep their words and are marked to be checked against the facts.
  void correctStory(Data post, String corrected) {
    final text = corrected.trim(), old = '${post['source']}';
    if (text.isEmpty || text == old) return;
    ((post['sourceHistory'] ??= <dynamic>[]) as List).insert(0, {'at': now(), 'text': old});
    post['source'] = text;
    final hidden = exclusionsIn(text);
    if (hidden.isNotEmpty) post['exclusions'] = {...(post['exclusions'] as List? ?? const []).cast<String>(), ...hidden}.toList();
    for (final c in draftChannels(post)) {
      if (draftProblems(post, c).isNotEmpty) _draftRow(post, c)['checkFacts'] = true;
    }
    final story = storyOfPost(post);
    if (story != null) story['marks'] = PreferenceLearning._marks(storyIn(text));
    post['updatedAt'] = now();
    save();
  }

  // --- Facts and privacy ----------------------------------------------------

  static final _keepOut = RegExp(
    r"\b(?:keep|leave)\s+(?:the |my |our |their )?([\w' -]{2,40}?)\s+(?:private|out|anonymous|secret|unnamed|confidential)\b|\b(?:don'?t|do not|never|without)\s+(?:mention(?:ing)?|nam(?:e|ing)|show(?:ing)?|includ(?:e|ing)|reveal(?:ing)?)\s+(?:the |my |our |any |their )?([\w' -]{2,40}?)(?=[.,;!?\n]|\s+(?:and|or|in|on|by)\b|$)",
    caseSensitive: false,
  );

  /// What the creator asked to leave out of anything public.
  static List<String> exclusionsIn(String text) => {
    for (final m in _keepOut.allMatches(text.replaceAll('’', "'")))
      clean((m[1] ?? m[2] ?? '').toLowerCase()),
  }.where((s) => s.isNotEmpty && !const {'it', 'this', 'that', 'them'}.contains(s)).toList();

  static final _person = RegExp(r'\b(customer|client|user|company|supplier|partner|investor|team|person|employer|name)s?\b', caseSensitive: false);
  static final _name = RegExp(r"(?<![.!?]\s)(?<!^)(?<![“”\x22]\s?)\b[A-Z][a-z]{2,}(?:\s[A-Z][\w]+)*");
  static const _amounts = {
    'two': '2', 'three': '3', 'four': '4', 'five': '5', 'six': '6', 'seven': '7', 'eight': '8', 'nine': '9', 'ten': '10',
    'twelve': '12', 'twenty': '20', 'thirty': '30', 'fifty': '50', 'hundred': '100', 'thousand': '1000',
  };
  static Set<String> _numbers(String s) => {
    for (final m in RegExp(r'\d[\d,.]*').allMatches(withoutUrls(s))) m[0]!.replaceAll(RegExp(r'[.,](?!\d)|,'), ''),
    for (final w in RegExp(r'[a-z]+').allMatches(s.toLowerCase())) ?_amounts[w[0]],
  };

  /// What to check before the creator relies on this version: private details
  /// that came through and numbers they never gave.
  List<String> draftProblems(Data post, String channel) =>
      textProblems('${post['source']}', draftOf(post, channel), exclusions: (post['exclusions'] as List? ?? const []).cast<String>());

  List<String> textProblems(String source, String text, {List<String> exclusions = const []}) {
    final out = <String>[];
    for (final e in {...exclusions, ...exclusionsIn(source)}) {
      final word = RegExp('\\b${RegExp.escape(e)}\\b', caseSensitive: false);
      if (_person.hasMatch(e)) {
        // "The customer" may be mentioned; who it was may not.
        for (final n in _name.allMatches(source)) {
          final name = n[0]!;
          if (destinationLabels.containsValue(name)) continue;
          if (text.contains(name)) out.add('It names $name, and you asked to keep the $e private.');
        }
      } else if (word.hasMatch(text)) {
        out.add('It mentions “$e”, which you asked to leave out.');
      }
    }
    final extra = _numbers(text).difference(_numbers(source)).where((n) => !RegExp(r'^1$|^20\d\d$').hasMatch(n)).toList();
    if (extra.isNotEmpty) out.add('${extra.take(4).join(', ')} ${extra.length == 1 ? 'is a number' : 'are numbers'} you did not give.');
    return out.toSet().toList();
  }

  // --- Files ----------------------------------------------------------------

  /// Links a file the creator supplied or a finished render to one version.
  Data attachDraftFile(Data post, String channel, String path, {String role = 'media', String? rights}) {
    _requireChannel(post, channel);
    final f = File(path);
    if (!f.existsSync() || f.lengthSync() == 0) throw ArgumentError('That file is missing or empty.');
    final row = <String, dynamic>{
      'path': f.absolute.path,
      'name': f.uri.pathSegments.last,
      'sha256': sha256.convert(f.readAsBytesSync()).toString(),
      'role': role,
      'rights': rights ?? 'not confirmed',
      'at': now(),
    };
    final files = (_draftRow(post, channel)['files'] ??= <dynamic>[]) as List;
    // One finished cut per version: the newest. Earlier files stay on disk.
    files.removeWhere((x) => x['path'] == row['path'] || role == 'cut' && x['role'] == 'cut');
    files.add(row);
    post['updatedAt'] = now();
    save();
    return row;
  }

  List<Data> draftFiles(Data post, String channel) =>
      ((((post['versions'] as Map?) ?? const {})[channel] as Map?)?['files'] as List? ?? const []).cast<Data>();

  // --- Review, one version at a time ----------------------------------------

  String draftDigest(Data post, String channel) => sha256.convert(utf8.encode(jsonEncode([
    post['id'],
    channel,
    draftOf(post, channel),
    ((post['versions'] as Map?)?[channel] as Map?)?['parts'],
    [for (final f in draftFiles(post, channel)) f['sha256']],
    ?((post['versions'] as Map?)?[channel] as Map?)?['account'],
    ?((post['versions'] as Map?)?[channel] as Map?)?['production'],
  ]))).toString();

  /// `review`, `approved`, `rejected` or `changed` since it was reviewed.
  String draftReview(Data post, String channel) {
    final row = ((post['versions'] as Map?)?[channel] as Map?);
    final state = row?['review'];
    if (state == null) return 'review';
    return row!['reviewed'] == draftDigest(post, channel) ? '$state' : 'changed';
  }

  /// Keeping a draft approves its words, not its publication.
  void reviewDraft(Data post, String channel, {required bool keep, String note = ''}) {
    _requireChannel(post, channel);
    _draftRow(post, channel)
      ..['review'] = keep ? 'approved' : 'rejected'
      ..['reviewed'] = draftDigest(post, channel)
      ..['reviewedAt'] = now()
      ..remove('checkFacts');
    if (note.trim().isNotEmpty) _draftRow(post, channel)['reviewNote'] = clean(note);
    final said = picksIn(note);
    _choose(post, keep ? 'approved' : 'rejected', [
      if (keep) CreativePick('destination', destinationId(channel.split(' · ').first)),
      ...said,
    ]);
    save();
  }

  // --- What happens next. None of these publishes. --------------------------

  /// "Post this on my company X tomorrow". Kept as a wish until a verified
  /// connection exists and the exact version is approved for release.
  Data wantDraftPosted(Data post, String channel, {String? account, DateTime? when}) {
    _requireChannel(post, channel);
    final provider = destinationId(channel.split(' · ').first);
    final known = rows('connectionBindings').any((b) =>
        b['provider'] == provider && b['status'] == 'active' && (account == null || '${b['name'] ?? b['externalAccountId']}'.toLowerCase() == account.toLowerCase()));
    final row = <String, dynamic>{
      'account': ?account,
      'when': ?when?.toIso8601String(),
      'status': 'not_posted',
      'why': known ? 'It needs your approval of this exact version.' : '${account ?? destinationLabel(provider)} is not a checked destination, so it was not posted.',
    };
    _draftRow(post, channel)['wanted'] = row;
    save();
    return row;
  }

  /// Sends this version to another account. Its words stay until they are
  /// revised, and a review of the old account's version no longer counts.
  void setDraftAccount(Data post, String channel, String account) {
    _requireChannel(post, channel);
    final name = clean(account), base = channel.split(' · ').first;
    if (draftChannels(post).any((c) => c != channel && c.split(' · ').first == base && (c.toLowerCase().endsWith(' · ${name.toLowerCase()}') || '${((post['versions'] as Map?)?[c] as Map?)?['account']}'.toLowerCase() == name.toLowerCase()))) {
      throw ArgumentError('This story already has a $base version for $name.');
    }
    final row = _draftRow(post, channel)..['account'] = name;
    if (row['wanted'] is Map) {
      wantDraftPosted(post, channel, account: name, when: DateTime.tryParse('${row['wanted']['when'] ?? ''}'));
    }
    save();
  }

  /// Leaves this version out until [until]. Only its own plans are dropped.
  void skipDraft(Data post, String channel, DateTime until) {
    _requireChannel(post, channel);
    _draftRow(post, channel)
      ..['skippedUntil'] = until.toIso8601String()
      ..remove('remindAt')
      ..remove('wanted');
    save();
  }

  void remindDraft(Data post, String channel, DateTime at) {
    _requireChannel(post, channel);
    _draftRow(post, channel)['remindAt'] = at.toIso8601String();
    save();
  }

  void markDraftPostedByCreator(Data post, String channel, {String url = ''}) {
    _requireChannel(post, channel);
    _draftRow(post, channel)['postedByCreator'] = <String, dynamic>{'at': now(), if (url.isNotEmpty) 'url': url, 'digest': draftDigest(post, channel)};
    save();
  }

  /// One plain line about where this version stands.
  String draftStatus(Data post, String channel) {
    final row = ((post['versions'] as Map?)?[channel] as Map?) ?? const {};
    if (row['postedByCreator'] != null) return 'You said you posted this';
    final skipped = DateTime.tryParse('${row['skippedUntil'] ?? ''}');
    if (skipped != null && skipped.isAfter(readClock())) return 'Skipped until ${day(skipped)} · not posted';
    if (row['wanted'] is Map) return 'Not posted · ${row['wanted']['why']}';
    final review = switch (draftReview(post, channel)) {
      'approved' => 'Kept',
      'rejected' => 'Set aside',
      'changed' => 'Changed since you reviewed it',
      _ => 'Ready for your review',
    };
    return [
      review,
      if (post['needsRecheck'] == true) 'needs a look: something you told me behind it changed',
      if (row['account'] != null) 'for ${row['account']}',
      if (row['checkFacts'] == true) 'check it against your correction',
      if (row['remindAt'] != null) 'reminder ${day(DateTime.parse('${row['remindAt']}'))}',
      if (row['exportedAt'] != null) 'exported',
      'not posted',
    ].join(' · ');
  }

  List<String> draftNeeds(Data post, String channel) {
    final guide = deliverableGuide(channel, format: post['format']?.toString());
    return draftFiles(post, channel).isEmpty ? guide.needs : const [];
  }

  /// Writes the chosen versions and their exact files into a new folder.
  /// Works with no account and no project.
  Directory exportDrafts(Data post, String parent, {List<String>? channels}) {
    final chosen = channels ?? draftChannels(post);
    for (final c in chosen) {
      _requireChannel(post, c);
      if (containsProtectedContent(draftOf(post, c))) throw StateError('$c contains one of your private words.');
      for (final f in draftFiles(post, c)) {
        final file = File('${f['path']}');
        if (!file.existsSync() || sha256.convert(file.readAsBytesSync()).toString() != f['sha256']) {
          throw StateError('${f['name']} changed or is missing. Attach it again.');
        }
      }
    }
    String safe(String s) => s.replaceAll(RegExp(r'[^\w.-]+'), '-').toLowerCase();
    final base = '$parent${Platform.pathSeparator}${safe(clip(clean('${post['source']}'), 40))}-${'${post['id']}'.hashCode.toUnsigned(20)}';
    var dir = Directory(base);
    for (var n = 2; dir.existsSync(); n++) {
      dir = Directory('$base-$n');
    }
    dir.createSync(recursive: true);
    final manifest = <Data>[];
    for (final c in chosen) {
      final row = _draftRow(post, c);
      final name = safe(c);
      final parts = (row['parts'] as List? ?? const []).cast<Map>();
      File('${dir.path}${Platform.pathSeparator}$name.txt').writeAsStringSync([
        draftOf(post, c),
        for (final p in parts) '\n${p['label'] ?? p['scene'] ?? 'Part'}\n${p['text'] ?? [for (final e in p.entries) if (e.key != 'scene' && e.key != 'file') '${e.key}: ${e.value}'].join('\n')}',
      ].join('\n'));
      final names = <String>[];
      for (final f in draftFiles(post, c)) {
        final to = '$name-${safe('${f['name']}')}';
        File('${f['path']}').copySync('${dir.path}${Platform.pathSeparator}$to');
        names.add(to);
      }
      row['exportedAt'] = now();
      manifest.add({'destination': c, 'version': (post[c] as List).length, 'text': '$name.txt', 'files': names, 'status': draftStatus(post, c), 'missing': draftNeeds(post, c), 'next': deliverableGuide(c, format: post['format']?.toString()).next});
      _choose(post, 'exported', [CreativePick('destination', destinationId(c.split(' · ').first))]);
    }
    File('${dir.path}${Platform.pathSeparator}contents.json').writeAsStringSync(const JsonEncoder.withIndent('  ').convert({'posted': false, 'versions': manifest}));
    save();
    return dir;
  }

  // --- Angles and scenes ----------------------------------------------------

  /// Earlier work on the same subject with how the creator judged it, so the
  /// next one can take a different angle.
  List<Data> earlierAngles(String source, {String? projectId, Duration within = const Duration(days: 30), DateTime? now}) {
    final time = now ?? readClock();
    final words = terms(source);
    return [
      for (final p in rows('posts'))
        if (p['projectId'] == projectId &&
            time.difference(DateTime.tryParse('${p['at']}') ?? time) <= within &&
            terms('${p['source']} ${p['angle'] ?? ''}').intersection(words).length >= 2)
          {
            'postId': p['id'],
            'angle': p['angle'] ?? clip('${p['source']}', 90),
            'decision': {for (final c in draftChannels(p)) c: draftReview(p, c)},
          },
    ].take(6).toList();
  }

  /// The scenes of a shot list, in order.
  List<Data> scenesOf(Data post) => [
    for (final p in (((post['versions'] as Map?)?['Shot list'] as Map?)?['parts'] as List? ?? const []).whereType<Data>())
      if (p['scene'] != null) p,
  ];

  Data? nextScene(Data post) => scenesOf(post).where((s) => s['file'] == null).firstOrNull;

  /// A clip arrived for a scene. Missing permission to use it stays visible.
  Data attachScene(Data post, String path, {int? scene, String? rights}) {
    final scenes = scenesOf(post);
    final to = scene == null ? nextScene(post) : scenes.elementAtOrNull(scene - 1);
    if (to == null) throw ArgumentError('There is no scene waiting for a clip.');
    final file = attachDraftFile(post, 'Shot list', path, role: 'scene', rights: rights);
    to
      ..['file'] = file['path']
      ..['rights'] = file['rights'];
    save();
    return to;
  }
}

typedef PlannedDrafts = ({Map<String, String> texts, Map<String, List<Data>> parts, List<String> dropped});

/// What an agent offers to save, held to what the creator asked for.
extension DraftRequests on Workspace {
  /// Destinations the creator named in their latest message here.
  Set<String> askedDestinations(String key) {
    final last = messages(key).where((m) => m['me'] == true).lastOrNull;
    if (last == null || last['pair'] == true) return const {};
    return {
      for (final s in segmentsOf('${last['body']}'))
        if (s.own)
          for (final p in picksIn(s.text))
            if (p.dimension == 'destination' && !p.exclude) '${p.value}',
    };
  }

  PlannedDrafts plannedDrafts(Data args, String key) {
    final texts = <String, String>{}, parts = <String, List<Data>>{};
    void take(String channel, Object? text, [Object? more]) {
      final t = '${text ?? ''}'.trim();
      if (t.isEmpty || channel.trim().isEmpty) return;
      final label = FounderDrafts.draftLabel(channel);
      texts[label] = t;
      if (more is List) parts[label] = [for (final p in more.whereType<Map>()) Map<String, dynamic>.from(p)];
    }

    take('X', args['xText']);
    take('LinkedIn', args['linkedInText']);
    for (final d in (args['drafts'] as List? ?? const []).whereType<Map>()) {
      take('${d['channel'] ?? ''}', d['text'], d['parts']);
    }
    // Only a platform can be uncalled for; a carousel or shot list is a format.
    final asked = askedDestinations(key);
    final dropped = [
      for (final c in texts.keys)
        if (destinationLabels.containsKey(destinationId(c.split(' · ').first)) && !asked.contains(destinationId(c.split(' · ').first))) c,
    ];
    if (asked.isEmpty || dropped.length == texts.length) dropped.clear();
    for (final c in dropped) {
      texts.remove(c);
      parts.remove(c);
    }
    return (texts: texts, parts: parts, dropped: dropped);
  }

  /// What was saved and what the creator should still look at.
  Data draftReport(Data post, List<String> dropped) {
    final channels = FounderDrafts.draftChannels(post);
    final check = {for (final c in channels) if (draftProblems(post, c).isNotEmpty) c: draftProblems(post, c)};
    final missing = {for (final c in channels) if (draftNeeds(post, c).isNotEmpty) c: draftNeeds(post, c)};
    return {
      'saved': channels,
      if (dropped.isNotEmpty) 'notRequested': dropped,
      if (check.isNotEmpty) 'fixBeforeSharing': check,
      if (missing.isNotEmpty) 'stillMissing': missing,
      if ({for (final c in channels) if (!deliverableGuide(c).parts.contains('Post')) c}.isNotEmpty)
        'usefulParts': {for (final c in channels) c: deliverableGuide(c, format: post['format']?.toString()).parts},
    };
  }

  /// What a draft call asks for besides new words. Empty when it asks for
  /// nothing else. None of it publishes.
  Data noteOnDraft(Data post, String channel, Data args, String key) {
    String said(String k) => '${args[k] ?? ''}'.trim();
    final out = <String, dynamic>{};
    Data no(String why) => {'ok': false, 'error': why};
    try {
      if (said('correctedSource').isNotEmpty) {
        final own = messages(key).where((m) => m['me'] == true && m['automated'] != true).toList().reversed.take(6).map((m) => '${m['body']}').join('\n');
        final made = textProblems('${post['source']}\n$own', said('correctedSource')).where((p) => p.contains('you did not give')).toList();
        if (made.isNotEmpty) return no('The creator did not say that. ${made.join(' ')}');
        correctStory(post, said('correctedSource'));
        out['checkAgainstCorrection'] = [for (final c in FounderDrafts.draftChannels(post)) if (_draftRow(post, c)['checkFacts'] == true) c];
      }
      if (said('clip').isNotEmpty) {
        // Only a file the creator attached here or in no particular project.
        final want = said('clip').split(RegExp(r'[\\/]')).last.toLowerCase();
        final file = rows('attachments').where((a) =>
            (a['projectId'] == null || a['projectId'] == post['projectId']) &&
            (a['path'] == said('clip') || '${a['name']}'.toLowerCase() == want || '${a['path']}'.split(RegExp(r'[\\/]')).last.toLowerCase() == want)).firstOrNull;
        if (file == null) return no('The creator has not attached that file.');
        if (channel == 'Shot list') {
          final scene = attachScene(post, '${file['path']}', scene: (args['scene'] as num?)?.toInt());
          out
            ..['scene'] = scene
            ..['nextScene'] = nextScene(post);
        } else {
          out['file'] = attachDraftFile(post, channel, '${file['path']}');
        }
      }
      if (said('remindAt').isNotEmpty) {
        final at = DateTime.tryParse(said('remindAt'));
        if (at == null || !at.isAfter(readClock())) return no('Give a future date and time for the reminder.');
        remindDraft(post, channel, at);
        out['reminder'] = at.toIso8601String();
      }
      if (said('account').isNotEmpty) {
        final name = said('account'), low = name.toLowerCase();
        final own = messages(key).where((m) => m['me'] == true && m['automated'] != true).toList().reversed.take(6).map((m) => '${m['body']}'.toLowerCase());
        if (!knownAccounts.containsKey(low) && !own.any((t) => t.contains(low))) {
          return no('Ask which account. Known accounts: ${accountNames.isEmpty ? 'none' : accountNames.join(', ')}.');
        }
        setDraftAccount(post, channel, name);
        out['account'] = name;
      }
      if (said('skipUntil').isNotEmpty) {
        final at = DateTime.tryParse(said('skipUntil'));
        if (at == null || !at.isAfter(readClock())) return no('Give a future date to skip until.');
        skipDraft(post, channel, at);
        out['skippedUntil'] = at.toIso8601String();
      }
      if (said('wantedAccount').isNotEmpty || said('wantedAt').isNotEmpty) {
        out['wanted'] = wantDraftPosted(post, channel, account: said('wantedAccount').isEmpty ? null : said('wantedAccount'), when: DateTime.tryParse(said('wantedAt')));
      }
    } on ArgumentError catch (e) {
      return no('${e.message}');
    }
    if (out.isEmpty) return out;
    save();
    return {'ok': true, 'postId': post['id'], 'channel': channel, ...out, 'status': draftStatus(post, channel), 'publishing': 'off_private_draft_only'};
  }

  /// Tells the creator once that a version they asked about is due.
  bool remindDraftsDue(DateTime time) {
    var told = false;
    for (final p in rows('posts')) {
      for (final c in FounderDrafts.draftChannels(p)) {
        final row = (p['versions'] as Map?)?[c] as Map?;
        final at = DateTime.tryParse('${row?['remindAt'] ?? ''}');
        if (at == null || at.isAfter(time)) continue;
        row!.remove('remindAt');
        if (row['postedByCreator'] != null) continue;
        row['remindedAt'] = time.toIso8601String();
        add('home', 'You asked me to remind you about your $c draft: “${clip('${p['source']}', 80)}”. It has not been posted.', source: 'Creator manager', origin: 'local', state: 'local', post: '${p['id']}')['at'] = time.toIso8601String();
        told = true;
      }
    }
    if (told) save();
    return told;
  }
}
