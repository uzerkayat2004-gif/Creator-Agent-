part of 'workspace.dart';

/// The model's reading of a message, a creator message put right, answers
/// from setup and measured results. A reading only says what kind of story a
/// message tells and which choices its own words make. It never saves a rule
/// and is never a reason to start or publish anything.
extension MemoryReading on Workspace {
  static String _plain(String s) => clean(s.replaceAll('’', "'")).toLowerCase();

  Data? storyOfMessage(String? messageId, {String? key}) {
    if (messageId == null) return null;
    final projectId = key == null ? null : PreferenceLearning._storyProject(key);
    return creatorStories.where((s) =>
        (key == null || s['projectId'] == projectId) &&
        (s['messageIds'] as List? ?? const []).contains(messageId)).firstOrNull;
  }

  /// The words of a message its choices are read from.
  String wordsOf(Data msg) => msg['pair'] == true ? Continuity._pairStory('${msg['body']}') : '${msg['body']}';

  /// Takes the reading a model gave with its tool call for the creator's
  /// message [messageId]. Anything outside the fixed lists, or not backed by
  /// the creator's own words in that message, is left out and named.
  Data takeReading(String key, String? messageId, Object? raw) {
    Data no(String why) => {'used': false, 'why': why};
    if (raw is! Map) return no('The reading has the wrong shape.');
    final kind = '${raw['kind'] ?? ''}'.trim();
    if (kind != 'other' && !storyClassNames.containsKey(kind)) return no('Unknown kind of story.');
    if (!learnEnabled) return no('Learning is off.');
    final msg = messageId == null ? null : messages(key).where((m) => m['id'] == messageId).firstOrNull;
    if (msg == null || msg['me'] != true || msg['automated'] == true || msg['delegationId'] != null) {
      return no('There is no message from the creator to read.');
    }
    final body = wordsOf(msg);
    if (msg['noRecall'] == true || keepPrivateCue.hasMatch(body) || containsProtectedContent(body) || carriesForgotten(body)) {
      return no('This message is not used for learning.');
    }
    final mine = [
      for (final s in segmentsOf(body))
        if (s.kind != SegmentKind.otherVoice && (s.kind != SegmentKind.question)) s,
    ];
    final picks = <Data>[], left = <String>[];
    for (final c in (raw['choices'] as List? ?? const []).whereType<Map>().take(12)) {
      final dimension = '${c['dimension']}';
      final value = dimension == 'duration' ? num.tryParse('${c['value']}')?.toInt() ?? 0 : '${c['value']}';
      if (value == 'not_stated' && creativeValues.containsKey(dimension)) {
        picks.add({'dimension': dimension, 'value': value});
        continue;
      }
      final words = _plain('${c['words'] ?? ''}');
      final where = words.length < 2 ? null : mine.where((s) => _plain(s.text).contains(words)).firstOrNull;
      final known = dimension == 'duration' ? value is int && value > 0 && value <= 4 * 3600 : creativeValues[dimension]?.contains(value) == true;
      final place = c['only_for'] == null ? null : destinationId('${c['only_for']}');
      final avoid = c['avoid'] == true;
      // The creator's plain words win over a reading that turns them around.
      final turned = where != null && picksIn(where.text).any((p) => p.dimension == dimension && '${p.value}' == '$value' && p.exclude != avoid);
      // A sentence that states a rule is already saved as that rule.
      final rule = where != null && where.kind == SegmentKind.statement && standingCue.hasMatch(where.text);
      if (!known || where == null || turned || rule || place != null && !destinationLabels.containsKey(place)) {
        left.add('$dimension=$value');
        continue;
      }
      picks.add(CreativePick(dimension, value, destination: place, exclude: avoid).toJson());
    }
    msg['reading'] = <String, dynamic>{
      'kind': kind,
      'choices': picks,
      if (raw['once'] == true) 'once': true,
      'words': contentHash(body),
    };
    if (msg['learnChecked'] == true || msg['choicesRead'] == true) {
      applyReading(key, msg);
      save();
    }
    return {'used': true, 'kind': kind, 'choices': picks.length, if (left.isNotEmpty) 'leftOut': left};
  }

  /// Puts a saved reading over what the local patterns made of the message.
  void applyReading(String key, Data msg) {
    final read = msg['reading'];
    if (read is! Map || !learnEnabled) return;
    final body = wordsOf(msg);
    if (read['words'] != contentHash(body)) {
      msg.remove('reading');
      return;
    }
    final messageId = '${msg['id']}', kind = '${read['kind']}';
    final at = DateTime.tryParse('${msg['at']}') ?? readClock();
    var story = storyOfMessage(messageId, key: key);
    if (story == null && kind != 'other' && storyIn(body).isNotEmpty) {
      story = noteStory(body, key: key, at: at, messageId: messageId, storyClass: kind);
    }
    // Only the message that told the story says what kind it is.
    if (story != null && (story['messageIds'] as List).first == messageId) {
      final cls = kind == 'other' ? null : kind;
      if (story['readBy'] == null) story['localClass'] = storyClassOf(body);
      story
        ..['readBy'] = 'model'
        ..['class'] = cls;
      for (final c in creatorChoices.where((c) => c['storyId'] == story!['id'])) {
        c['storyClass'] = cls;
      }
    }
    final given = [for (final p in (read['choices'] as List).whereType<Map>()) p];
    if (given.isNotEmpty) {
      final about = story ?? currentStory(key, at);
      final row = creatorChoices.where((c) => c['messageId'] == messageId && const {'asked', 'corrected'}.contains(c['kind'])).firstOrNull;
      final picks = [
        if (row != null)
          for (final p in PreferenceLearning._picksOf(row))
            if (!given.any((g) => g['dimension'] == p.dimension)) p,
        for (final g in given)
          if (g['value'] != 'not_stated') CreativePick.fromJson(g),
      ];
      final once = read['once'] == true || isOneOffRequest(body);
      if (row != null) {
        if (picks.isEmpty) {
          creatorChoices.remove(row);
        } else {
          row['picks'] = [for (final p in picks) p.toJson()];
          if (once) row['oneOff'] = true;
        }
      } else if (about != null) {
        recordChoice(story: about, kind: story == null ? 'corrected' : 'asked', picks: picks, key: key, at: at, messageId: messageId, oneOff: once);
      }
    } else if (read['once'] == true) {
      for (final c in creatorChoices.where((c) => c['messageId'] == messageId)) {
        c['oneOff'] = true;
      }
    }
    rebuildLearned();
  }

  /// Replaces the words of one of the creator's own messages, typed or heard.
  /// What was learned from the old words goes and the new words are read in
  /// their place, so one event stays one event. Later decisions stay.
  bool correctMessage(String key, String messageId, String text) {
    final msg = messages(key).where((m) => m['id'] == messageId).firstOrNull;
    final words = text.trim();
    if (msg == null || msg['me'] != true || msg['automated'] == true || msg['state'] == 'sending' || words.isEmpty || words == msg['body']) {
      return false;
    }
    final said = DateTime.tryParse('${msg['at']}') ?? readClock();
    msg
      ..['body'] = words
      ..['correctedAt'] = readClock().toIso8601String();
    for (final k in const ['reading', 'learnChecked', 'choicesRead', 'pair']) {
      msg.remove(k);
    }
    creatorChoices.removeWhere((c) => c['messageId'] == messageId && const {'asked', 'corrected'}.contains(c['kind']));

    final next = _plain(words);
    for (final m in memoryItems.where((m) => m['messageId'] == messageId && m['source'] == 'Your chat').toList()) {
      // The same rule, still in the corrected words, stays as it is.
      if (m['status'] == 'active' && next.contains(_plain('${m['text']}').replaceAll(RegExp(r'[.!\s]+$'), ''))) continue;
      recheckWorkUsing('${m['id']}');
      for (final o in memoryItems.where((o) => o['supersededBy'] == m['id'] || o['id'] == m['supersedesId']).toList()) {
        if (o['status'] != 'historical') continue;
        if (o['inferred'] == true && _learnedFrom['${o['slot']}'] == o['replacedAt']) _learnedFrom.remove('${o['slot']}');
        o['status'] = 'active';
        o
          ..remove('replacedAt')
          ..remove('supersededBy');
      }
      memoryItems.remove(m);
    }

    final story = storyOfMessage(messageId, key: key);
    if (story != null && (story['messageIds'] as List).first == messageId) {
      final marks = PreferenceLearning._marks(storyIn(words));
      final twin = _matchingStory(marks, story['projectId'], except: story);
      final kept = creatorChoices.where((c) => c['storyId'] == story['id']).toList();
      if (twin != null) {
        // Heard right, this is a story that is already known.
        for (final c in kept) {
          c['storyId'] = twin['id'];
          c['storyClass'] = twin['class'];
        }
        for (final p in rows('posts').where((p) => p['storyId'] == story['id'])) {
          linkStory(twin, p);
        }
        creatorStories.remove(story);
      } else if (marks.length < 2 && kept.isEmpty && (story['postIds'] as List? ?? const []).isEmpty) {
        creatorStories.remove(story);
      } else {
        story
          ..['marks'] = marks
          ..['class'] = storyClassOf(words)
          ..remove('readBy')
          ..remove('localClass')
          ..remove('series');
        if (seriesIn(words) case final s?) story['series'] = s;
        for (final c in kept) {
          c['storyClass'] = story['class'];
        }
      }
    }
    (data['briefs'] as Map?)?.remove(key);
    data['privacyEdits'] = ((data['privacyEdits'] as num?)?.toInt() ?? 0) + 1;
    rebuildLearned();
    learnFromTurn(key, msg, now: said);
    // The day counts from when it was said, but patterns are as of now.
    rebuildLearned();
    recordAudit(actor: 'creator', action: 'message_corrected', outcome: 'ok', detail: messageId);
    save();
    return true;
  }

  // --- Answers from setup ---------------------------------------------------

  static const _answers = {
    'xVoice': 'On X: ',
    'linkedinTone': 'On LinkedIn: ',
    'historyNarration': 'For history videos: ',
    'voice': '',
    'support': '',
  };

  /// Saves the working choices in the creator's own setup answers as their
  /// rules. An answer already read is not read again, so opening setup later
  /// does not undo a newer rule from chat.
  int learnFromProfile({DateTime? at}) {
    if (!learnEnabled) return 0;
    final sources = profile['provenance'] as Map? ?? const {};
    var n = 0;
    for (final e in _answers.entries) {
      final answer = '${profile[e.key] ?? ''}'.trim(), field = 'setup:${e.key}';
      if (answer.isNotEmpty && sources[e.key] != 'creator-confirmed') continue;
      final earlier = memoryItems.where((m) => m['field'] == field).toList();
      final text = clip(clean('${e.value}$answer'), 300);
      if (answer.isNotEmpty && earlier.any((m) => m['text'] == text)) continue;
      final usable = answer.isNotEmpty && !containsProtectedContent(answer) && !carriesForgotten(answer) && !answer.endsWith('?') && picksIn(text).isNotEmpty;
      final old = earlier.where((m) => m['status'] == 'active').firstOrNull;
      Data? made;
      if (usable) {
        made = remember(kind: 'preference', text: text, source: 'Owner', reason: 'Your answer in setup', at: at ?? readClock())
          ..['field'] = field
          ..['consent'] = 'learning_on';
        structureRule(made, at: at);
        n++;
      }
      if (old != null && old['status'] == 'active') {
        recheckWorkUsing('${old['id']}');
        old
          ..['status'] = 'historical'
          ..['replacedAt'] = (at ?? readClock()).toIso8601String();
        if (made != null) old['supersededBy'] = made['id'];
      }
    }
    return n;
  }

  // --- Measured results -----------------------------------------------------

  static const _madeAs = {
    'short_video': r'\b(?:shorts?|reels?|clips?|video)\b',
    'long_video': r'\blong|documentary',
    'thread': r'\bthread',
    'carousel': r'\bcarousel',
    'text': r'\btext|\bpost\b',
    'article': r'\barticle',
    'image': r'\bimage|\bphoto',
  };

  /// What the creator's own checked readings say about posts made the way [m]
  /// asks. It sits beside the choice as information; nothing here changes it.
  String? resultNote(Data m) {
    final picks = choicesOf(m).where((p) => !p.exclude).toList();
    final format = picks.where((p) => p.dimension == 'format').firstOrNull?.value;
    final place = picks.where((p) => p.dimension == 'destination').firstOrNull?.value ?? picks.map((p) => p.destination).nonNulls.firstOrNull;
    if (format == null && place == null) return null;
    final account = accountOf(m);
    final notes = <String>[];
    for (final r in releases) {
      if (place != null && destinationId('${r['channel']}') != place) continue;
      if (format != null && !RegExp(_madeAs['$format'] ?? r'$^', caseSensitive: false).hasMatch('${r['format']}')) continue;
      if (account != null && '${r['account']}'.toLowerCase() != account) continue;
      final p = checks(r).where((p) => p['source'] != 'import' && p['window'] != 'other').firstOrNull;
      if (p == null) continue;
      notes.add('${clip('${r['title']}', 50)}: ${p['count']} ${metricLabel(r)} at ${p['window']}');
      if (notes.length == 3) break;
    }
    return notes.isEmpty ? null : 'Measured, not your choice: ${notes.join('; ')}. Your preference stays unless you change it.';
  }
}
