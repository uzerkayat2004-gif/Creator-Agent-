part of 'workspace.dart';

/// Three different things, each with one meaning:
///
/// * Hide an exchange ([Continuity.hideExchange]): both sides stay on this
///   device for the creator to read, and are left out of recall, search,
///   summaries, handoffs, sync and exports.
/// * Remove a learned preference ([Workspace.forgetMemory]): its words are
///   erased from every store here, what was built on it is checked again, and
///   a result that arrives later carrying those words is refused.
/// * Delete a conversation ([Forgetting.deleteConversation]): the chat and what
///   was kept only because of it go. Preferences the creator approved from it
///   stay, without their link to the chat.
///
/// Erased words are recognised later by a fingerprint of their words, never by
/// a kept copy. The fingerprints also sit in a small file beside the database,
/// so an older backup put back does not bring the words back.
extension Forgetting on Workspace {
  static const removed = '[Removed by owner]';
  static const withheld = '[private detail withheld]';
  static final _word = RegExp(r'[\p{L}\p{N}]+', unicode: true);
  static const _part = 6;

  static List<String> _wordsOf(String s) =>
      [for (final m in _word.allMatches(s.toLowerCase())) m[0]!];
  static String _print(Iterable<String> words) => contentHash('forgotten|${words.join(' ')}');

  List get _prints => (data['forgotten'] ??= <dynamic>[]) as List;
  File? get _printsFile => dbPath == null ? null : File('${File(dbPath!).parent.path}${Platform.pathSeparator}forgotten.json');

  /// Keeps a fingerprint of words that must not come back. One short word is
  /// too common to match on its own, so it is only removed where it is linked.
  bool noteForgotten(String text) {
    final words = _wordsOf(text);
    if (words.isEmpty || words.length == 1 && words.single.runes.length < 4) return false;
    final known = {for (final p in _prints) '${p['n']}|${p['h']}'};
    void add(List<String> run) {
      final row = {'n': run.length, 'h': _print(run), 'f': contentHash('first|${run.first}')};
      if (known.add('${row['n']}|${row['h']}')) _prints.add(row);
    }
    data['forgottenAt'] = now();
    add(words);
    // A long note is also recognised by any six words in a row from it.
    for (var i = 0; words.length > _part + 1 && i + _part <= words.length && i < 60; i++) {
      add(words.sublist(i, i + _part));
    }
    _savePrints();
    return true;
  }

  /// Patterns and messages that must not be learned from again. Kept beside
  /// the database with the fingerprints, so an older copy cannot undo them.
  List get _unlearned => (data['unlearned'] ??= <dynamic>[]) as List;

  void _keepForgotten(Data row) {
    _unlearned
      ..removeWhere((r) => row['slot'] != null ? r['slot'] == row['slot'] : r['message'] == row['message'])
      ..add(row);
    _savePrints();
  }

  void _savePrints() {
    final file = _printsFile;
    if (file == null) return;
    try {
      // Written whole and then swapped in, so a crash cannot cut it short.
      final part = File('${file.path}.part')..writeAsStringSync(jsonEncode([..._prints, ..._unlearned]), flush: true);
      part.renameSync(file.path);
      data.remove('forgetListUnsaved');
    } on FileSystemException {
      // The copy inside the database still applies, but not to an older one.
      if (data['forgetListUnsaved'] != true) {
        data['forgetListUnsaved'] = true;
        _tellForgetting('I could not save the list of things you asked me to forget on this device. They are gone here, but restoring an older backup could bring them back. Check that the disk is not full.');
      }
    }
  }

  void _tellForgetting(String text) => add('home', text, source: 'Creator manager', origin: 'local', state: 'local');

  static const listMissing = 'A backup was restored without the list of things you asked me to forget, because that list was not next to it. '
      'Anything you removed after the backup was made may be back. Ask “What have you learned about my style?” and forget it again.';

  /// True when the text holds words the creator removed.
  bool carriesForgotten(Object? value) {
    if (value == null || _prints.isEmpty) return false;
    final text = value is String ? value : jsonEncode(value);
    final starts = <String, List<Map>>{};
    for (final p in _prints.whereType<Map>()) {
      (starts['${p['f']}'] ??= []).add(p);
    }
    final words = _wordsOf(text);
    for (var i = 0; i < words.length; i++) {
      final here = starts[contentHash('first|${words[i]}')];
      if (here == null) continue;
      for (final p in here) {
        final n = (p['n'] as num).toInt();
        if (i + n <= words.length && _print(words.getRange(i, i + n)) == p['h']) return true;
      }
    }
    return false;
  }

  /// What may be written into the history: nothing private and nothing removed.
  String? auditSafe(String? detail) {
    if (detail == null) return null;
    return containsProtectedContent(detail) || carriesForgotten(detail) ? withheld : detail;
  }

  /// History rows written by older builds could hold the creator's own words.
  /// Their source is gone, so every row that is not plainly a count, an id or a
  /// fixed phrase loses its detail.
  void redactOldAudit() {
    if (data['auditPolicy'] == 2) return;
    final plain = RegExp(r'^(?:[\w-]{1,40}|\d+ [a-z ]{1,30}|\w+ \((?:private|shared)\)(?: \S+)?|Upgraded local schema .*|Owner erased local workspace data\.|Workspace access ended\..*)$');
    for (final row in rows('audit')) {
      final detail = row['detail'];
      if (detail is! String || detail.isEmpty) continue;
      if (!plain.hasMatch(detail) || containsProtectedContent(detail)) {
        row['detail'] = '[detail removed in a privacy update]';
      }
    }
    data['auditPolicy'] = 2;
  }

  /// Reads fingerprints kept beside the database and removes what they match.
  /// This is what stops a restored backup from undoing a removal.
  void applyForgotten() {
    final file = _printsFile;
    var grew = false, unlearned = false;
    if (file != null && file.existsSync()) {
      try {
        final known = {for (final p in _prints) '${p['n']}|${p['h']}'};
        for (final p in (jsonDecode(file.readAsStringSync()) as List).whereType<Map>()) {
          if (p['missing'] == true) {
            _tellForgetting(listMissing);
            _savePrints();
            save();
            continue;
          }
          if (p['h'] == null) {
            if (_unlearnAgain(Map<String, dynamic>.from(p))) unlearned = true;
            continue;
          }
          if (known.add('${p['n']}|${p['h']}')) {
            _prints.add(Map<String, dynamic>.from(p));
            grew = true;
          }
        }
      } on FormatException {
        _tellForgetting('The list of things you asked me to forget could not be read. If you restored an older backup, something you removed may be back. Ask “What have you learned about my style?” to check.');
        _savePrints();
        save();
      }
    }
    if (grew || unlearned) {
      if (grew) purgeForgotten();
      _savePrints();
      recordAudit(actor: 'system', action: 'removed_content_reapplied', outcome: 'ok');
      save();
    }
  }

  /// Repeats one removal in a database that does not know about it yet.
  bool _unlearnAgain(Data row) {
    final id = row['message'], slot = row['slot'];
    if (id != null) {
      if (_unlearned.any((r) => r['message'] == id)) return false;
      _unlearned.add(row);
      if (messages('${row['thread']}').any((m) => m['id'] == id)) hideExchange('${row['thread']}', '$id');
      unlearnMessage('$id');
      for (final m in memoryItems.where((m) => m['messageId'] == id && m['source'] == 'Your chat' && m['status'] == 'active').toList()) {
        m
          ..['status'] = 'forgotten'
          ..['text'] = removed;
      }
      return true;
    }
    final after = DateTime.tryParse('${row['after']}');
    if (slot == null || after == null) return false;
    final have = DateTime.tryParse('${(data['learnAfter'] as Map?)?[slot] ?? ''}');
    if (have != null && !have.isBefore(after)) return false;
    // A database without this mark is older than the removal.
    final old = memoryItems.where((m) => m['inferred'] == true && m['slot'] == slot && m['status'] != 'forgotten').toList();
    for (final m in old) {
      recheckWorkUsing('${m['id']}');
      forgetPattern(m, at: after);
    }
    ((data['learnAfter'] ??= <String, dynamic>{}) as Map)[slot] = after.toIso8601String();
    _unlearned
      ..removeWhere((r) => r['slot'] == slot)
      ..add(row);
    rebuildLearned();
    return true;
  }

  /// Removes the forgotten words from every store in the workspace. Returns
  /// how many places changed.
  int purgeForgotten() {
    if (_prints.isEmpty) return 0;
    var changed = 0;
    final erasedMessages = <String>{};
    final threads = data['threads'] as Map;
    for (final key in threads.keys.toList().cast<String>()) {
      for (final m in messages(key)) {
        if (!_scrub(m)) continue;
        changed++;
        erasedMessages.add('${m['id']}');
        // A removed message has nothing left to show, send or learn from.
        for (final extra in ['steps', 'sourceCards', 'actionSummary', 'errorDetail']) {
          m.remove(extra);
        }
        hideExchange(key, '${m['id']}');
      }
    }
    for (final entry in data.entries.toList()) {
      if (const {'threads', 'profile', 'forgotten', 'unlearned', 'sessionMap'}.contains(entry.key)) continue;
      final value = entry.value;
      if (value is String) {
        if (carriesForgotten(value)) {
          data[entry.key] = removed;
          changed++;
        }
        continue;
      }
      if (value is List) {
        for (final row in value) {
          if (row is! Map) continue;
          if (!_scrub(row)) continue;
          changed++;
          switch (entry.key) {
            case 'posts':
              row['needsRecheck'] = true;
            case 'approvals':
              _supersede(row);
            case 'contentRevisions':
              row['approvalState'] = PublicationState.stale.toWire();
              row['approvalFingerprint'] = null;
              row['stale'] = true;
            case 'routines':
              row['enabled'] = false;
            case 'memory':
              if (row['status'] != 'forgotten') {
                row['status'] = 'forgotten';
                row['forgottenAt'] = now();
              }
            case 'artifacts' || 'attachments':
              row['needsRecheck'] = true;
          }
        }
        value.removeWhere((x) => x is String && carriesForgotten(x));
      } else if (value is Map) {
        if (_scrub(value)) changed++;
      }
    }
    // A retry or a queued request that pointed at a removed message is dropped.
    final waiting = data['waitingRetry'];
    if (waiting is Map) waiting.removeWhere((_, w) => w is Map && erasedMessages.contains('${w['id']}'));
    if (changed > 0) data['privacyEdits'] = ((data['privacyEdits'] as num?)?.toInt() ?? 0) + 1;
    return changed;
  }

  void _supersede(Map approval) {
    if (approval['status'] != 'pending') return;
    approval['status'] = 'superseded';
    approval['note'] = 'Something this relied on was removed. Ask again for a fresh review.';
    approval['resolvedAt'] = now();
  }

  /// Replaces every string under [node] that carries forgotten words. Keys
  /// that carry them are replaced too.
  bool _scrub(Object? node) {
    var hit = false;
    if (node is Map) {
      for (final key in node.keys.toList()) {
        final v = node[key];
        if (v is String) {
          if (carriesForgotten(v)) {
            node[key] = removed;
            hit = true;
          }
        } else if (_scrub(v)) {
          hit = true;
        }
        if (key is String && carriesForgotten(key)) {
          node['removed-${node.length}'] = node.remove(key);
          hit = true;
        }
      }
    } else if (node is List) {
      for (var i = 0; i < node.length; i++) {
        final v = node[i];
        if (v is String) {
          if (carriesForgotten(v)) {
            node[i] = removed;
            hit = true;
          }
        } else if (_scrub(v)) {
          hit = true;
        }
      }
    }
    return hit;
  }

  /// What was built while a removed note could be used is checked again:
  /// drafts are flagged and waiting approvals must be asked afresh. Work from
  /// before the note existed, from another project, or built on a private note
  /// that was never sent to a model, is left as it is.
  void recheckDependents(Data memory) {
    if (memory['private'] == true) return;
    final since = '${memory['createdAt'] ?? ''}';
    final pid = memory['projectId'];
    bool depends(Map row, String timeKey) =>
        (pid == null || row['projectId'] == pid) && '${row[timeKey] ?? ''}'.compareTo(since) >= 0;
    for (final post in rows('posts')) {
      if (depends(post, 'at')) post['needsRecheck'] = true;
    }
    for (final approval in approvals) {
      if (depends(approval, 'createdAt')) _supersede(approval);
    }
  }

  /// Deletes one chat: its messages, its unsent draft and its waiting retry. Approved preferences learned in it stay, unlinked.
  void deleteConversation(String key) {
    (data['threads'] as Map).remove(key);
    (data['drafts'] as Map?)?.remove(key);
    (data['waitingRetry'] as Map?)?.remove(key);
    (data['scroll'] as Map?)?.remove(key);
    for (final m in memoryItems) {
      if (m['thread'] == key) {
        m.remove('thread');
        m.remove('messageId');
      }
    }
    delegations.removeWhere((d) => d['fromThread'] == key || d['toThread'] == key);
    data['privacyEdits'] = ((data['privacyEdits'] as num?)?.toInt() ?? 0) + 1;
    recordAudit(
      actor: 'creator',
      projectId: key == 'home' ? null : key.split('/').first,
      action: 'conversation_deleted',
      outcome: 'ok',
    );
  }
}

/// The other half of removal: what the creator says again is theirs to say.
extension SayAgain on Workspace {
  /// When the creator types removed words afresh, they stop being refused.
  void allowAgain(String text) {
    if (!carriesForgotten(text)) return;
    final list = (data['forgotten'] ??= <dynamic>[]) as List;
    final words = Forgetting._wordsOf(text);
    final present = <String>{
      for (var i = 0; i < words.length; i++)
        for (final n in {for (final p in list.whereType<Map>()) (p['n'] as num).toInt()})
          if (i + n <= words.length) '$n|${Forgetting._print(words.getRange(i, i + n))}',
    };
    list.removeWhere((p) => p is Map && present.contains('${p['n']}|${p['h']}'));
    _savePrints();
  }

  /// Removes forgotten words from a store kept outside the workspace.
  bool scrubForgotten(Object? node) => _scrub(node);

  /// True for something written before the latest removal that carries removed
  /// words: a stale copy, never a fresh instruction.
  bool staleForgotten(Object? text, Object? writtenAt) {
    final last = '${data['forgottenAt'] ?? ''}';
    return last.isNotEmpty && '${writtenAt ?? ''}'.compareTo(last) < 0 && carriesForgotten(text);
  }
}
