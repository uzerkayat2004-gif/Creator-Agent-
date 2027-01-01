part of '../main.dart';

extension _Studio on _DeskState {
  Future<void> modelSettings() async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ModelPanel(
        controller: ctrl,
        backend: const AccountBackend(),
        onChanged: refresh,
      ),
    );
  }

  void draftLibrary() {
    panel<void>(
      'Private drafts',
      (c, u) => [
        choose(
          c,
          'Draft a post',
          'Turn one real experience into private drafts for the places you choose',
          Icons.edit_note,
          studio,
        ),
        for (final p in ws.rows('posts'))
          choose(
            c,
            clip(p['source'].toString(), 68),
            '${FounderDrafts.draftChannels(p).join(', ')} · ${p["origin"]}${p["angle"] != null ? " · ${p["angle"]}" : ""} · ${p["at"].toString().substring(0, 10)}',
            Icons.description_outlined,
            () => editPost(p),
          ),
      ],
    );
  }

  Future<void> studio() async {
    String source = input.text.trim(), lesson = '', angle = '';
    final places = <String>{'X', 'LinkedIn'};
    final mode = await panel<String>('One story, your choice of places', (c, u) {
      final previous = ws.repeated(source);
      final secret = ctrl.isBlockedContent('$source $lesson $angle');
      return [
        Text(
          'Use real facts you are comfortable sharing. Drafts stay private — publishing is off.',
          style: small,
        ),
        gap,
        field(
          'What happened?',
          (s) => u(() => source = s.trim()),
          initial: source,
          lines: 3,
        ),
        field(
          'What did you learn or change? (optional)',
          (s) => u(() => lesson = s.trim()),
          lines: 2,
        ),
        field(
          'Angle tag (optional, helps check repetition)',
          (s) => u(() => angle = s.trim()),
        ),
        Text('Where is it for?', style: caption),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final place in const ['X', 'LinkedIn', 'Instagram', 'YouTube', 'TikTok', 'Newsletter', 'Podcast'])
              FilterChip(
                label: Text(place),
                selected: places.contains(place),
                onSelected: (on) => u(() => on ? places.add(place) : places.remove(place)),
              ),
          ],
        ),
        gap,
        if (previous != null) ...[
          Text(
            'Similar to a recent story · $previous\nPick a fresh example or angle to avoid repeating yourself.',
            style: TextStyle(color: amber),
          ),
          gap,
        ],
        if (secret) ...[
          Text(
            'Remove protected words or possible credentials.',
            style: TextStyle(color: amber),
          ),
          gap,
        ],
        FilledButton(
          onPressed: source.isEmpty || places.isEmpty || secret
              ? null
              : () => Navigator.pop(c, 'local'),
          child: const Text('Make local drafts'),
        ),
        if (Platform.isWindows)
          TextButton.icon(
            onPressed: !ctrl.isConnected
                ? modelSettings
                : source.isEmpty || places.isEmpty || secret
                ? null
                : () => Navigator.pop(c, 'ai'),
            icon: const Icon(Icons.auto_awesome),
            label: Text(
              ctrl.isConnected
                  ? 'Draft with AI'
                  : 'Connect an AI to draft',
            ),
          ),
        gap,
        Text(
          'Local drafts combine only your exact words into starting drafts. AI drafting uses the model you chose in Models.',
          style: caption,
        ),
      ];
    });
    if (!mounted || mode == null) return;
    if (mode == 'ai') {
      final pair = places.length == 2 && places.containsAll(const {'X', 'LinkedIn'});
      final facts = 'Story:\n$source${lesson.isEmpty ? "" : "\n\nLesson:\n$lesson"}${angle.isNotEmpty ? "\n\nAngle: $angle" : ""}';
      final prompt = pair
          ? '$facts\n\nWrite genuinely distinct X (<=280 chars) and LinkedIn drafts using only these facts.'
          : '$facts\n\nMake private drafts of this for ${places.join(', ')} only, using only these facts.';
      final res = await ctrl.sendMessage(
        rawText: prompt,
        threadKey: thread,
        project: project,
        roleIdx: agent,
        forceAi: true,
        isPairDraft: pair,
        review: ws.chatMode==chatModeReview ? (payload)=>_confirmSend(payload) : null,
      );
      if (res.message != null) tell(res.message!);
      refresh();
      return;
    }
    final full = lesson.isEmpty ? source : '$source\n\nWhat I learned\n$lesson';
    final post = ws.saveDrafts(
      source: source,
      drafts: {
        for (final place in places)
          place: place == 'X' ? clip(lesson.isEmpty ? source : '$lesson\n\n$source', 280) : full,
      },
      origin: 'Local template',
      key: thread,
      projectId: project?['id']?.toString(),
      angle: angle,
    );
    if (input.text.trim() == source) input.clear();
    refresh();
    if (mounted) editPost(post);
  }

  /// Upgraded Founder Story editor (TXT-02..04, MEM-05):
  /// - Side-by-side comparison on wide desktop, tabbed on narrow/mobile
  /// - Independent revision saving (editing X leaves LinkedIn untouched)
  /// - One-channel AI revision buttons
  /// - Optional "Why did you edit?" saved straight into Memory as an active lesson!
  Future<String?> _correctStoryDialog(BuildContext context, String story) {
    var text = story;
    return showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Correct the story'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Your drafts keep their words. Any that no longer match are marked for you to check.', style: small),
              gap,
              field('What happened', (s) => text = s, initial: story, lines: 5),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, text.trim().isEmpty ? null : text), child: const Text('Save story')),
        ],
      ),
    );
  }

  Future<void> editPost(Data post, {String? initialChannel}) async {
    final open = FounderDrafts.draftChannels(post);
    if (open.isEmpty) return;
    String platform = open.contains(initialChannel) ? initialChannel! : open.first;
    String value = (post[platform] as List).last.toString();
    String editReason = '';
    bool rememberLesson = false;
    int edit = 0;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, u) {
          final isWide = MediaQuery.sizeOf(ctx).width >= 760;
          final places = FounderDrafts.draftChannels(post);
          final needs = ws.draftNeeds(post, platform);
          final problems = ws.draftProblems(post, platform);
          final files = ws.draftFiles(post, platform);
          final versions = post[platform] as List;
          final changed = value != versions.last.toString();
          final secret = ctrl.isBlockedContent(value);

          return Dialog(
            backgroundColor: shade,
            insetPadding: const EdgeInsets.all(14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
              side: BorderSide(color: line),
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: isWide ? 820 : 520,
                maxHeight: 780,
              ),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Private drafts',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                '${post["origin"]} · Private draft'
                                '${post["angle"] != null ? " · Angle: ${post["angle"]}" : ""}',
                                style: small,
                              ),
                            ],
                          ),
                        ),
                        action(Icons.close, 'Close', () => Navigator.pop(ctx)),
                      ],
                    ),
                    gap,
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text('Source · ${post["source"]}', style: caption),
                            gap,
                            if (isWide && places.length > 1)
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  for (final (i, ch) in places.take(3).indexed) ...[
                                    if (i > 0) const SizedBox(width: 10),
                                    Expanded(
                                      child: pane(
                                        Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(child: Text(ch, style: label)),
                                                Text(
                                                  'v${(post[ch] as List).length} · ${FounderDrafts.draftOf(post, ch).characters.length}${ch == 'X' ? '/280' : ' chars'}',
                                                  style: caption,
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 6),
                                            Text(FounderDrafts.draftOf(post, ch), style: small),
                                          ],
                                        ),
                                        color: studioCard,
                                        borderColor: platform == ch ? iris : line,
                                        padding: const EdgeInsets.all(12),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            gap,
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                for (final ch in places)
                                  ChoiceChip(
                                    label: Text('Edit $ch'),
                                    selected: platform == ch,
                                    onSelected: changed
                                        ? null
                                        : (_) => u(() {
                                            platform = ch;
                                            value = FounderDrafts.draftOf(post, ch);
                                            edit++;
                                          }),
                                  ),
                                if (ctrl.isConnected)
                                  ActionChip(
                                    avatar: Icon(Icons.auto_awesome, size: 15, color: iris),
                                    label: Text(platform == 'X' ? 'Shorten X only' : 'Tighten $platform only'),
                                    onPressed: () {
                                      Navigator.pop(ctx);
                                      unawaited(
                                        send(
                                          platform == 'X'
                                              ? 'Revise ONLY this X draft to be sharper and strictly under 240 characters. Keep the facts unchanged and do not rewrite any other version:\n\n$value'
                                              : 'Tighten ONLY this $platform draft so it reads more clearly. Keep the facts unchanged, add no new lesson and do not rewrite any other version:\n\n$value',
                                          true,
                                        ),
                                      );
                                    },
                                  ),
                              ],
                            ),
                            gap,
                            field(
                              '$platform · Version ${versions.length}',
                              (s) => u(() => value = s),
                              initial: value,
                              lines: 5,
                              key: ValueKey(edit),
                            ),
                            Text(
                              '${value.characters.length} characters${platform == "X" && value.characters.length > 280 ? " · Over 280" : ""}',
                              style: caption,
                            ),
                            Text(ws.draftStatus(post, platform), style: caption),
                            if (needs.isNotEmpty) Text('Still needed: ${needs.join(', ')}', style: caption),
                            for (final p in problems) Text(p, style: TextStyle(color: amber)),
                            for (final f in files) Text('Attached: ${f["name"]} · permission ${f["rights"]}', style: caption),
                            if (versions.length > 1)
                              Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text('Earlier versions', style: caption),
                                  for (var i = versions.length - 2; i >= 0 && i >= versions.length - 6; i--)
                                    TextButton(
                                      onPressed: () => u(() {
                                        value = versions[i].toString();
                                        editReason = 'Restored version ${i + 1}';
                                        edit++;
                                      }),
                                      child: Text('Restore ${i + 1}'),
                                    ),
                                ],
                              ),
                            if (secret)
                              Text(
                                'Contains a private word or possible credential.',
                                style: TextStyle(color: amber),
                              ),
                            if (changed) ...[
                              const SizedBox(height: 8),
                              field(
                                'Why did you change this? (optional)',
                                (s) => u(() => editReason = s.trim()),
                              ),
                              CheckboxListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                controlAffinity: ListTileControlAffinity.leading,
                                value: rememberLesson,
                                title: const Text('Save this lesson into Memory for future drafts'),
                                onChanged: (v) => u(() => rememberLesson = v == true),
                              ),
                              TextButton(
                                onPressed: () => u(() {
                                  value = versions.last.toString();
                                  editReason = '';
                                  rememberLesson = false;
                                  edit++;
                                }),
                                child: const Text('Discard unsaved edit'),
                              ),
                            ],
                            gap,
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                FilledButton(
                                  onPressed: !changed || secret || value.trim().isEmpty
                                      ? null
                                      : () {
                                          ws.editDraft(post, platform, value);
                                          if (editReason.isNotEmpty) {
                                            final notes = ((post['editNotes'] ??= <Data>[]) as List).cast<Data>();
                                            notes.insert(0, {'at': now(), 'channel': platform, 'reason': editReason});
                                            if (rememberLesson) {
                                              ws.saveMemory(
                                                category: 'lesson',
                                                text: '[$platform] $editReason',
                                                source: 'Draft edit',
                                                reason: 'Learned from editing "${clip(post["source"].toString(), 40)}"',
                                              );
                                            }
                                          }
                                          editReason = '';
                                          rememberLesson = false;
                                          refresh();
                                          u(() {});
                                        },
                                  child: Text('Save $platform revision'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: secret || changed
                                      ? null
                                      : () async {
                                          await Clipboard.setData(ClipboardData(text: value));
                                          if (ctx.mounted) Navigator.pop(ctx);
                                          tell('$platform draft copied.');
                                        },
                                  icon: const Icon(Icons.copy, size: 16),
                                  label: const Text('Copy draft'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: secret || changed
                                      ? null
                                      : () {
                                          ws.reviewDraft(post, platform, keep: true);
                                          refresh();
                                          u(() {});
                                        },
                                  icon: const Icon(Icons.check, size: 16),
                                  label: const Text('Keep'),
                                ),
                                if (!ctrl.phoneLink.isReader && Platform.isWindows &&
                                    _postSites.contains(destinationId(platform.split(' · ').first)))
                                  OutlinedButton.icon(
                                    onPressed: secret || changed || ws.draftReview(post, platform) != 'approved'
                                        ? null
                                        : () => _stageBrowserPost(post, platform),
                                    icon: const Icon(Icons.open_in_browser, size: 16),
                                    label: const Text('Post in browser'),
                                  ),
                                if (!ctrl.phoneLink.isReader)
                                  OutlinedButton.icon(
                                    onPressed: secret || changed || ws.draftReview(post, platform) != 'approved'
                                        ? null
                                        : () => _prepareRelease(post, platform),
                                    icon: const Icon(Icons.event_available_outlined, size: 16),
                                    label: const Text('Release review'),
                                  ),
                                OutlinedButton.icon(
                                  onPressed: changed
                                      ? null
                                      : () {
                                          ws.reviewDraft(post, platform, keep: false);
                                          refresh();
                                          u(() {});
                                        },
                                  icon: const Icon(Icons.close, size: 16),
                                  label: const Text('Set aside'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: () async {
                                    final path = await AttachmentService(dataDir: ctrl.dataDir).pickPath();
                                    if (path == null || !ctx.mounted) return;
                                    try {
                                      final owned = await confirm('Attachment rights', 'Do you own this file and have permission to include it in a release? You can keep it privately without confirming.', 'I own this file');
                                      if (!ctx.mounted) return;
                                      ws.attachDraftFile(post, platform, path, rights: owned ? 'creatorOwned' : null);
                                    } on ArgumentError catch (e) {
                                      tell('${e.message}');
                                    }
                                    refresh();
                                    u(() {});
                                  },
                                  icon: const Icon(Icons.attach_file, size: 16),
                                  label: const Text('Attach file'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: secret || changed
                                      ? null
                                      : () {
                                          try {
                                            final folder = ws.exportDrafts(post, '${ctrl.dataDir}${Platform.pathSeparator}exports');
                                            tell('Exported. Nothing was posted.');
                                            openFileDirect(folder.path);
                                          } on StateError catch (e) {
                                            tell(e.message);
                                          } on FileSystemException {
                                            tell('Could not write the export. Check free space and try again.');
                                          }
                                          refresh();
                                          u(() {});
                                        },
                                  icon: const Icon(Icons.folder_zip_outlined, size: 16),
                                  label: const Text('Export all'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: changed
                                      ? null
                                      : () async {
                                          final text = await _correctStoryDialog(ctx, '${post['source']}');
                                          if (text == null || !ctx.mounted) return;
                                          if (ctrl.isBlockedContent(text)) return tell('That contains a private word or possible credential.');
                                          ws.correctStory(post, text);
                                          refresh();
                                          u(() {});
                                        },
                                  icon: const Icon(Icons.edit_note, size: 16),
                                  label: const Text('Correct the story'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: changed
                                      ? null
                                      : () async {
                                          final from = DateTime.now();
                                          final d = await showDatePicker(context: ctx, firstDate: from, lastDate: from.add(const Duration(days: 365)), initialDate: from.add(const Duration(days: 1)));
                                          if (d == null || !ctx.mounted) return;
                                          final t = await chooseTime(9 * 60);
                                          if (t == null || !ctx.mounted) return;
                                          final at = DateTime(d.year, d.month, d.day, t ~/ 60, t % 60);
                                          if (!at.isAfter(DateTime.now())) return tell('Choose a time that is still ahead.');
                                          ws.remindDraft(post, platform, at);
                                          refresh();
                                          u(() {});
                                        },
                                  icon: const Icon(Icons.notifications_none, size: 16),
                                  label: const Text('Remind me'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: changed
                                      ? null
                                      : () {
                                          ws.markDraftPostedByCreator(post, platform);
                                          refresh();
                                          u(() {});
                                        },
                                  icon: const Icon(Icons.done_all, size: 16),
                                  label: const Text('I posted this'),
                                ),
                              ],
                            ),
                            if (versions.length > 1) ...[
                              gap,
                              Text('Previous versions', style: caption),
                              for (int i = versions.length - 2; i >= 0; i--)
                                tile(
                                  'Version ${i + 1}',
                                  clip(versions[i].toString(), 90),
                                  Icons.restore,
                                  () => u(() {
                                    value = versions[i].toString();
                                    edit++;
                                  }),
                                ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
