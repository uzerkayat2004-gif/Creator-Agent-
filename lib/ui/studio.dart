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
          'Turn one real experience into distinct X & LinkedIn drafts',
          Icons.edit_note,
          studio,
        ),
        for (final p in ws.rows('posts'))
          choose(
            c,
            clip(p['source'].toString(), 68),
            '${p["origin"]}${p["angle"] != null ? " · ${p["angle"]}" : ""} · ${p["at"].toString().substring(0, 10)}',
            Icons.description_outlined,
            () => editPost(p),
          ),
      ],
    );
  }

  Future<void> studio() async {
    String source = input.text.trim(), lesson = '', angle = '';
    final mode = await panel<String>('One story, two posts', (c, u) {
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
          'What did you learn or change?',
          (s) => u(() => lesson = s.trim()),
          lines: 2,
        ),
        field(
          'Angle tag (optional, helps check repetition)',
          (s) => u(() => angle = s.trim()),
        ),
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
          onPressed: source.isEmpty || lesson.isEmpty || secret
              ? null
              : () => Navigator.pop(c, 'local'),
          child: const Text('Make local drafts'),
        ),
        if (Platform.isWindows)
          TextButton.icon(
            onPressed: !ctrl.isConnected
                ? modelSettings
                : source.isEmpty || secret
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
          'Local drafts combine only your exact words into two starting templates. AI drafting uses the model you chose in Models.',
          style: caption,
        ),
      ];
    });
    if (!mounted || mode == null) return;
    if (mode == 'ai') {
      final prompt =
          'Story:\n$source\n\nLesson:\n$lesson${angle.isNotEmpty ? "\n\nAngle: $angle" : ""}\n\nWrite genuinely distinct X (<=280 chars) and LinkedIn drafts using only these facts.';
      final res = await ctrl.sendMessage(
        rawText: prompt,
        threadKey: thread,
        project: project,
        roleIdx: agent,
        forceAi: true,
        isPairDraft: true,
        review: ws.chatMode==chatModeReview ? (payload)=>_confirmSend(payload) : null,
      );
      if (res.message != null) tell(res.message!);
      refresh();
      return;
    }
    final post = ws.post(
      source,
      clip('$lesson\n\n$source', 280),
      '$source\n\nWhat I learned\n$lesson',
      'Local template',
      thread,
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
  Future<void> editPost(Data post) async {
    String platform = 'X';
    String value = (post[platform] as List).last.toString();
    String editReason = '';
    bool rememberLesson = false;
    int edit = 0;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, u) {
          final isWide = MediaQuery.sizeOf(ctx).width >= 760;
          final xVersions = post['X'] as List;
          final liVersions = post['LinkedIn'] as List;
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
                                '${post["origin"]} · Private · Publishing off'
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
                            if (isWide)
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: pane(
                                      Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Text('X', style: label),
                                              const Spacer(),
                                              Text('v${xVersions.length} · ${xVersions.last.toString().characters.length}/280', style: caption),
                                            ],
                                          ),
                                          const SizedBox(height: 6),
                                          Text(xVersions.last.toString(), style: small),
                                        ],
                                      ),
                                      color: platform == 'X'
                                          ? studioCard
                                          : studioCard,
                                      borderColor: platform == 'X' ? iris : line,
                                      padding: const EdgeInsets.all(12),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: pane(
                                      Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Text('LinkedIn', style: label),
                                              const Spacer(),
                                              Text('v${liVersions.length} · ${liVersions.last.toString().characters.length} chars', style: caption),
                                            ],
                                          ),
                                          const SizedBox(height: 6),
                                          Text(liVersions.last.toString(), style: small),
                                        ],
                                      ),
                                      color: platform == 'LinkedIn'
                                          ? studioCard
                                          : studioCard,
                                      borderColor: platform == 'LinkedIn' ? iris : line,
                                      padding: const EdgeInsets.all(12),
                                    ),
                                  ),
                                ],
                              ),
                            gap,
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                for (final ch in channels.take(2))
                                  ChoiceChip(
                                    label: Text('Edit $ch'),
                                    selected: platform == ch,
                                    onSelected: changed
                                        ? null
                                        : (_) => u(() {
                                            platform = ch;
                                            value = (post[ch] as List).last.toString();
                                            edit++;
                                          }),
                                  ),
                                if (ctrl.isConnected)
                                  ActionChip(
                                    avatar: Icon(Icons.auto_awesome, size: 15, color: iris),
                                    label: Text(platform == 'X' ? 'Shorten X only' : 'Tighten LinkedIn only'),
                                    onPressed: () {
                                      Navigator.pop(ctx);
                                      unawaited(
                                        send(
                                          platform == 'X'
                                              ? 'Revise ONLY this X draft to be sharper and strictly under 240 characters. Keep the facts unchanged and do not rewrite LinkedIn:\n\n$value'
                                              : 'Tighten ONLY this LinkedIn draft so it reads more clearly. Keep the facts unchanged, add no new lesson and do not rewrite X:\n\n$value',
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
                                          ws.reviseDraftChannel(post, platform, value);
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
