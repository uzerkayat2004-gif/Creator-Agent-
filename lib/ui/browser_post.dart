part of '../main.dart';

const _uploadSites = [
  'youtube',
  'x',
  'linkedin',
  'instagram',
  'tiktok',
  'threads',
  'facebook',
];

const _postSites = {
  'x',
  'linkedin',
  'youtube',
  'instagram',
  'threads',
  'tiktok',
  'facebook',
};

final _uploadVideoExt = RegExp(r'\.(mp4|mov|webm|m4v)$', caseSensitive: false);
final _wantsDraftRe = RegExp(r'\bdraft\b', caseSensitive: false);
final _postSiteToken =
    r'(?:twitter|x|linkedin|youtube|instagram|threads|tik\s?tok|facebook)';
final _postRequestRe = RegExp(
  r'^(?:(?:please\s+)?(?:(?:can|could|would|will)\s+you\s+(?:please\s+)?(?:help\s+me\s+)?|(?:help\s+me|go\s+ahead\s+and|let\x27?s|i\s+(?:want|need|would\s+like|\x27d\s+like)\s+to)\s+)|please\s+)?'
  r'(?:(?:automate|auto)\s+)?'
  r'(?:post(?:ing)?|publish(?:ing)?|upload(?:ing)?|share|sharing)'
  r'(?<obj>\s+(?:(?:(?:this|that|the|my|our)(?:\s+(?:latest|last|approved|saved|new|final|finished|rendered))?\s+(?:(?:video|short|reel|clip|file)\s+)?)?["\x27]?[A-Za-z0-9][A-Za-z0-9._-]*\.(?:mp4|mov|webm|m4v)["\x27]?|(?:this|that|the|my|our|a)(?:\s+(?:latest|last|approved|saved|new|final|finished|rendered))?\s+(?:video|short|reel|clip|draft|post)|this|that|it))?'
  r'(?:\s+(?:on|to)\s+(?:my\s+|our\s+)?(?<dest>.+?)|\s+(?<all>everywhere))?'
  r'(?:\s+(?:now|please|for\s+me))?[.!?]*$',
  caseSensitive: false,
);
final _allAccountsRe = RegExp(
  r'^(?:all(?:\s+(?:of\s+)?(?:my|our))?(?:\s+(?:accounts?|platforms?|channels?|sites?|socials?))?|everywhere|(?:my|our)\s+(?:accounts?|platforms?|channels?|sites?|socials?)|every\s+(?:account|platform|channel|site))$',
  caseSensitive: false,
);
final _destListRe = RegExp(
  '^$_postSiteToken(?:\\s*(?:,\\s*(?:and\\s+|&\\s+)?|(?:and|&|/)\\s+)\\s*(?:my\\s+)?$_postSiteToken)*(?:\\s+(?:accounts?|channels?|platforms?))?\$',
  caseSensitive: false,
);
final _siteExtractRe = RegExp(_postSiteToken, caseSensitive: false);

bool canUploadVideoFile(String path) => _uploadVideoExt.hasMatch(path);

List<String>? browserPostTargets(String s) {
  final text = s.trim();
  if (text.isEmpty) return null;
  final match = _postRequestRe.firstMatch(text);
  if (match == null) return null;
  final obj = match.namedGroup('obj')?.trim() ?? '';
  final all = match.namedGroup('all')?.trim() ?? '';
  final dest = match.namedGroup('dest')?.trim() ?? '';
  if (all.isNotEmpty) return List<String>.of(_uploadSites);
  if (obj.isEmpty && dest.isEmpty) return null;
  if (dest.isEmpty) return const [];
  if (_allAccountsRe.hasMatch(dest)) return List<String>.of(_uploadSites);
  if (!_destListRe.hasMatch(dest)) return null;
  final seen = <String>{};
  final out = <String>[];
  for (final m in _siteExtractRe.allMatches(dest)) {
    final site = destinationId(m[0]!.replaceAll(RegExp(r'\s+'), ''));
    if (_postSites.contains(site) && seen.add(site)) out.add(site);
  }
  return out.isEmpty ? null : out;
}

String? browserPostRequest(String s) {
  final targets = browserPostTargets(s);
  return targets != null && targets.length == 1 ? targets.single : null;
}

String _videoBaseName(String path) {
  final parts = path.split(RegExp(r'[\\/]'));
  return parts.lastWhere((part) => part.isNotEmpty, orElse: () => path);
}

bool _isRegularUploadVideo(String path) {
  if (!canUploadVideoFile(path)) return false;
  if (path.startsWith(r'\\') || path.startsWith('//')) return false;
  final file = File(path);
  if (!file.isAbsolute) return false;
  if (FileSystemEntity.typeSync(path, followLinks: false) !=
      FileSystemEntityType.file) {
    return false;
  }
  try {
    return file.lengthSync() > 0;
  } catch (_) {
    return false;
  }
}

extension _BrowserPost on _DeskState {
  String? _latestUploadVideo(String key, Data? p) {
    for (final m in ws.messages(key).reversed) {
      final paths = mergeMessageArtifactPaths(
        existing: m['artifactPaths'],
        legacyPath: m['artifactPath'],
        added: const [],
      );
      for (final artifact in paths.reversed) {
        if (_isRegularUploadVideo(artifact)) return artifact;
      }
    }
    if (p == null) return null;
    final pid = p['id']?.toString();
    if (pid == null || pid.isEmpty) return null;
    final outDir =
        ctrl.bridge?.toolkit.outputDirFor(pid) ??
        Directory(
          '${ctrl.dataDir}${Platform.pathSeparator}Outputs${Platform.pathSeparator}${WorkspaceContractCompat.safeSegment(pid)}',
        );
    if (!outDir.existsSync()) return null;
    File? newest;
    DateTime? newestAt;
    try {
      for (final entity in outDir.listSync(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File || !_isRegularUploadVideo(entity.path)) continue;
        final modified = entity.lastModifiedSync();
        if (newestAt == null || modified.isAfter(newestAt)) {
          newest = entity;
          newestAt = modified;
        }
      }
    } catch (_) {
      return null;
    }
    return newest?.path;
  }

  Future<void> _openVideoUploadSheet(
    String videoPath, {
    List<String> preselected = const [],
  }) async {
    if (!Platform.isWindows) {
      tell('Browser uploads are available on Windows desktop.');
      return;
    }
    final client = ctrl.bridge?.browser;
    final p = project;
    final pid = p?['id']?.toString();
    final key = thread;
    final absPath = File(videoPath).absolute.path;
    final fileName = _videoBaseName(absPath);
    bool baseEligible() =>
        mounted &&
        key == thread &&
        !ctrl.phoneLink.isReader &&
        !ctrl.allPaused &&
        ws.data['publishPaused'] != true &&
        (pid == null ||
            (p != null &&
                p['closed'] != true &&
                identical(ws.find(pid), p) &&
                !ws.publishBlocked(p))) &&
        _isRegularUploadVideo(absPath);
    if (client == null || !baseEligible()) {
      tell(
        'Check that the video exists, the project is active, and publishing is not paused.',
      );
      return;
    }
    if (!client.shared && pid != null) {
      tell('Turn on shared sign-ins in Accounts to post from projects.');
      return;
    }

    final shared = client.shared;
    final selected = <String>{
      for (final site in preselected)
        if (_postSites.contains(site)) site,
    };
    final signedIn = <String, bool>{};
    final results = <String, String>{};
    final resultColors = <String, Color>{};
    final resultNotes = <String, String>{};
    final titleCtrl = TextEditingController();
    final captionCtrl = TextEditingController();
    var didLoad = false;
    var checking = true;
    var submitting = false;
    var sheetOpen = true;
    String? signingInSite;

    Future<void> refreshSignIns(BuildContext ctx, StateSetter update) async {
      if (!sheetOpen || !ctx.mounted) return;
      update(() => checking = true);
      try {
        final check = await client.call({
          'action': 'signed_in_all',
          'projectId': 'home',
          'role': 'creator-manager',
          'fromAgent': false,
        });
        if (!sheetOpen || !ctx.mounted) return;
        if (check['ok'] == true && check['sites'] is Map) {
          final raw = check['sites'] as Map;
          update(() {
            for (final site in _uploadSites) {
              signedIn[site] = raw[site] == true;
            }
          });
        }
      } catch (_) {
        // Keep badges unknown if check fails.
      } finally {
        if (sheetOpen && ctx.mounted) update(() => checking = false);
      }
    }

    Future<void> startSignIn(
      BuildContext ctx,
      StateSetter update,
      String site,
    ) async {
      if (signingInSite != null || submitting) return;
      final labelText = destinationLabel(site);
      update(() => signingInSite = site);
      try {
        final res = await client.call({
          'action': 'sign_in',
          'site': site,
          'projectId': 'home',
          'role': 'creator-manager',
          'fromAgent': false,
        });
        if (!sheetOpen || !ctx.mounted) return;
        if (res['ok'] != true || res['signInOpen'] != true) {
          tell(
            res['error']?.toString() ??
                'Could not open the $labelText sign-in window.',
          );
          return;
        }
        tell(
          'Sign in to $labelText in the browser window, then close it to save.',
        );
        for (var i = 0; i < 150 && sheetOpen && mounted && ctx.mounted; i++) {
          await Future<void>.delayed(const Duration(seconds: 2));
          if (!sheetOpen || !mounted || !ctx.mounted) return;
          final status = await client.call({
            'action': 'status',
            'projectId': 'home',
            'role': 'creator-manager',
            'fromAgent': false,
          });
          if (!sheetOpen || !mounted || !ctx.mounted) return;
          if (status['ok'] != true || status['signInOpen'] == true) continue;
          await refreshSignIns(ctx, update);
          return;
        }
      } catch (_) {
        if (mounted) tell('Could not open the $labelText sign-in window.');
      } finally {
        if (sheetOpen && ctx.mounted) update(() => signingInSite = null);
      }
    }

    Future<void> submitUploads(BuildContext ctx, StateSetter update) async {
      if (selected.isEmpty || submitting) return;
      final title = titleCtrl.text.trim();
      final caption = captionCtrl.text.trim();
      if (title.length > 200) {
        tell('Title must be 200 characters or fewer.');
        return;
      }
      if (caption.length > 12000) {
        tell('Caption must be 12,000 characters or fewer.');
        return;
      }
      if (!baseEligible() || client.shared != shared) {
        tell('The video or permissions changed. Review again.');
        return;
      }
      for (final text in [if (selected.contains('youtube')) title, caption]) {
        if (text.isNotEmpty &&
            (ctrl.isBlockedContent(text) ||
                ws.carriesForgotten(text) ||
                ws.containsProtectedContent(text))) {
          tell('Remove private or protected details before opening composers.');
          return;
        }
      }
      final targets = _uploadSites.where(selected.contains).toList();
      if (targets.length > 1) {
        final ok = await confirm(
          'Open ${targets.length} browser composers?',
          'Creator Agent will open ${targets.map(destinationLabel).join(', ')} and attach $fileName. You click Publish on each site.',
          'Open & attach',
        );
        if (!ok || !sheetOpen || !ctx.mounted) return;
      }
      if (!baseEligible() || client.shared != shared) {
        tell('The video or permissions changed. Review again.');
        return;
      }
      update(() {
        submitting = true;
        results.clear();
        resultColors.clear();
        resultNotes.clear();
      });
      String digest;
      try {
        digest = (await sha256.bind(File(absPath).openRead()).first).toString();
      } catch (_) {
        if (sheetOpen && ctx.mounted) update(() => submitting = false);
        tell('Could not read the video file to verify it.');
        return;
      }
      final summary = <String>[];
      for (final site in targets) {
        if (!sheetOpen || !mounted || !ctx.mounted) break;
        if (!baseEligible() || client.shared != shared) {
          summary.add('${destinationLabel(site)}: Stopped');
          break;
        }
        String outcome;
        Color badgeColor;
        String? note;
        try {
          final wantsTitle = site == 'youtube' && title.isNotEmpty;
          final wantsCaption = caption.isNotEmpty;
          final res = await client.call({
            'action': 'prepare_post',
            'projectId': 'home',
            'role': 'creator-manager',
            'fromAgent': false,
            'confirmed': true,
            'site': site,
            if (wantsTitle) 'title': title,
            'text': caption,
            'attachment': {
              'path': absPath,
              'sha256': digest,
              'confirmed': true,
            },
          }, timeout: const Duration(seconds: 48));
          final rawErr = res['error']?.toString().trim() ?? '';
          if (res['ok'] != true) {
            if (res['signInOpen'] == true) {
              outcome = 'Close sign-in window';
              badgeColor = amber;
            } else if (res['needsSignIn'] == true) {
              outcome = 'Needs sign-in';
              badgeColor = amber;
            } else {
              outcome = 'Check composer';
              badgeColor = coral;
            }
            if (rawErr.isNotEmpty) note = rawErr;
          } else {
            final attached = res['attached'] == true;
            final titleFilled = res['titleFilled'] == true;
            final filled = res['filled'] == true;
            final added = [
              if (titleFilled) 'title',
              if (filled) 'caption',
            ];
            final missing = [
              if (wantsTitle && !titleFilled) 'title',
              if (wantsCaption && !filled) 'caption',
            ];
            if (!attached) {
              outcome = added.isEmpty
                  ? 'Opened · attach manually'
                  : 'Opened · ${added.join(' & ')} filled, attach manually';
              badgeColor = amber;
            } else if (missing.isEmpty) {
              outcome = added.isEmpty
                  ? 'Opened & attached'
                  : 'Attached · ${added.join(' & ')} filled';
              badgeColor = mint;
            } else {
              outcome = 'Attached · fill ${missing.join(' & ')}';
              badgeColor = amber;
            }
            if (rawErr.isNotEmpty) note = rawErr;
          }
        } catch (_) {
          outcome = 'Check composer';
          badgeColor = coral;
          note = 'Could not reach the browser window.';
        }
        summary.add(
          note == null || note.isEmpty
              ? '${destinationLabel(site)}: $outcome'
              : '${destinationLabel(site)}: $outcome ($note)',
        );
        if (sheetOpen && ctx.mounted) {
          update(() {
            results[site] = outcome;
            resultColors[site] = badgeColor;
            if (note != null && note.isNotEmpty) {
              resultNotes[site] = note;
            } else {
              resultNotes.remove(site);
            }
          });
        }
      }
      if (sheetOpen && ctx.mounted) update(() => submitting = false);
      if (mounted && summary.isNotEmpty) {
        tell('${summary.join(' · ')}. You click Publish.');
      }
    }

    try {
      await panel<void>('Upload video', (ctx, update) {
        if (!didLoad) {
          didLoad = true;
          Future.microtask(() {
            if (sheetOpen && ctx.mounted) {
              unawaited(refreshSignIns(ctx, update));
            }
          });
        }
        final showTitle = selected.contains('youtube');
        return [
          Text(
            fileName,
            style: label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          Text(
            'Opens your signed-in browser and attaches the video. You click Publish.',
            style: small,
          ),
          gap,
          for (final site in _uploadSites)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Checkbox(
                        value: selected.contains(site),
                        onChanged: submitting
                            ? null
                            : (v) => update(() {
                                if (v == true) {
                                  selected.add(site);
                                } else {
                                  selected.remove(site);
                                }
                              }),
                      ),
                      Expanded(
                        child: Text(
                          destinationLabel(site),
                          style: label.copyWith(fontSize: 14),
                        ),
                      ),
                      if (results[site] case final outcome?)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: statusBadge(
                            outcome,
                            color: resultColors[site] ?? muted,
                          ),
                        )
                      else if (checking && !signedIn.containsKey(site))
                        statusBadge('Checking…', color: muted)
                      else if (signedIn[site] == true)
                        statusBadge('Signed in', color: mint)
                      else ...[
                        statusBadge('Not signed in', color: muted),
                        const SizedBox(width: 6),
                        TextButton(
                          onPressed: signingInSite != null || submitting
                              ? null
                              : () => startSignIn(ctx, update, site),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            signingInSite == site ? 'Opening…' : 'Sign in',
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (resultNotes[site] case final note?)
                    Padding(
                      padding: const EdgeInsets.only(left: 48, bottom: 2),
                      child: Text(
                        note,
                        style: caption.copyWith(
                          color: resultColors[site] == coral ? coral : muted,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (showTitle) ...[
            gap,
            TextField(
              controller: titleCtrl,
              maxLength: 200,
              enabled: !submitting,
              decoration: const InputDecoration(
                labelText: 'Title (optional, YouTube)',
              ),
            ),
          ],
          gap,
          TextField(
            controller: captionCtrl,
            minLines: 2,
            maxLines: 5,
            enabled: !submitting,
            decoration: const InputDecoration(
              labelText: 'Caption / description (optional)',
              alignLabelWithHint: true,
            ),
          ),
          gap,
          FilledButton.icon(
            onPressed: selected.isEmpty || submitting
                ? null
                : () => submitUploads(ctx, update),
            icon: Icon(
              submitting
                  ? Icons.hourglass_top_rounded
                  : Icons.open_in_browser_rounded,
              size: 18,
            ),
            label: Text(
              submitting ? 'Opening composers…' : 'Open & attach in browser',
            ),
          ),
        ];
      });
    } finally {
      sheetOpen = false;
      titleCtrl.dispose();
      captionCtrl.dispose();
    }
  }
  Future<void> _chooseBrowserPost(String site, String key, Data? p) async {
    final versions = [
      for (final post in ws.rows('posts'))
        if (post['projectId'] == p?['id'])
          for (final channel in FounderDrafts.draftChannels(post))
            if (destinationId(channel.split(' · ').first) == site &&
                !ctrl.isBlockedContent(FounderDrafts.draftOf(post, channel)))
              (post, channel),
    ];
    if (versions.isEmpty) {
      tell(
        'No saved ${destinationLabel(site)} draft here yet. Ask for a draft first.',
      );
      return;
    }
    final choice = await showDialog<(Data, String)>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text('Choose a ${destinationLabel(site)} draft'),
        children: [
          for (final v in versions)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, v),
              child: Text(
                '${v.$2} · ${ws.draftReview(v.$1, v.$2)}\n${FounderDrafts.draftOf(v.$1, v.$2)}',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null || key != thread) return;
    if (ws.draftReview(choice.$1, choice.$2) != 'approved') {
      await editPost(choice.$1, initialChannel: choice.$2);
      return;
    }
    await _stageBrowserPost(choice.$1, choice.$2);
  }

  Future<void> _stageBrowserPost(Data post, String channel) async {
    final client = ctrl.bridge?.browser;
    final site = destinationId(channel.split(' · ').first);
    final pid = post['projectId']?.toString();
    final p = pid == null ? null : ws.find(pid);
    final key = thread;
    final text = FounderDrafts.draftOf(post, channel);
    final digest = ws.draftDigest(post, channel);
    bool eligible() =>
        mounted &&
        key == thread &&
        !ctrl.phoneLink.isReader &&
        !ctrl.allPaused &&
        ws.data['publishPaused'] != true &&
        (pid == null ||
            p != null && identical(ws.find(pid), p) && !ws.publishBlocked(p)) &&
        (project == null || project?['id'] == pid) &&
        ws.rows('posts').any((v) => identical(v, post)) &&
        !ctrl.isBlockedContent(text) &&
        !ws.carriesForgotten(text) &&
        !ws.containsProtectedContent(text) &&
        ws.draftReview(post, channel) == 'approved' &&
        ws.draftDigest(post, channel) == digest;
    if (client == null || !_postSites.contains(site) || !eligible()) {
      tell(
        'Check the project, privacy settings and approved revision before opening the composer.',
      );
      return;
    }
    if (!client.shared && (pid != null || project != null)) {
      tell('Turn on shared sign-ins in Accounts to post from projects.');
      return;
    }
    final files = ws.draftFiles(post, channel);
    final upload =
        files.length == 1 &&
            files.single['rights'] == 'creatorOwned' &&
            RegExp(
              r'\.(mp4|mov|webm|m4v|jpg|jpeg|png)$',
              caseSensitive: false,
            ).hasMatch('${files.single['path']}') &&
            _postSites.contains(site)
        ? files.single
        : null;
    final shared = client.shared;
    final approved = await confirm(
      'Open $channel for review?',
      'Use the account currently signed in on this PC. Verify the identity on the site before publishing. '
          'Creator Agent will try to fill this text in the composer (use Copy draft if the site does not accept it). The site may save it as a draft.'
          '${upload != null
              ? "\nOptional attachment: ${upload['name']}"
              : files.isNotEmpty
              ? "\nAttach manually in the browser: ${files.map((f) => f["name"]).join(", ")}"
              : ""}'
          '\n\n$text\n\nYou make the final Post or Publish click on the site.',
      'Open composer',
    );
    if (!approved || !mounted) return;
    var attach = false;
    if (upload != null) {
      attach = await confirm(
        'Attach your file?',
        'Send ${upload['name']} to the $channel account currently active in your browser? Uploading can save a draft on the site before you publish. If you are unsure which account is signed in, dismiss this to open the composer without attaching a file.',
        'Upload to $channel',
      );
    }
    if (!mounted) return;
    if (!eligible() || client.shared != shared) {
      tell('The draft or permissions changed. Review again.');
      return;
    }
    try {
      final result = await client.call({
        'action': 'prepare_post',
        'projectId': 'home',
        'role': 'creator-manager',
        'fromAgent': false,
        'confirmed': true,
        'site': site,
        'text': text,
        if (attach && upload != null)
          'attachment': {
            'path': upload['path'],
            'sha256': upload['sha256'],
            'confirmed': true,
          },
      }, timeout: const Duration(seconds: 48));
      if (!mounted) return;
      if (result['ok'] != true) {
        final rawErr = result['error']?.toString().trim() ?? '';
        tell(
          result['signInOpen'] == true
              ? (rawErr.isNotEmpty
                    ? rawErr
                    : 'Close the open sign-in window and try again.')
              : result['needsSignIn'] == true
              ? 'Sign in to $channel in Accounts and try again.'
              : (rawErr.isNotEmpty
                    ? rawErr
                    : 'Check the browser window and sign-in. No publication confirmed.'),
        );
        return;
      }
      final filled = result['filled'] == true;
      final titleFilled = result['titleFilled'] == true;
      if (attach && result['attached'] != true) {
        tell(
          filled || titleFilled
              ? 'Draft filled, but check the open composer — the attachment could not be verified.'
              : 'Check the open composer. The attachment could not be verified.',
        );
        return;
      }
      tell(
        filled || titleFilled
            ? '${[if (titleFilled) 'Title', if (filled) 'Draft'].join(' & ')} filled. Check the account and finish in the browser.'
            : 'Composer opened. Check the account and use Copy draft if needed.',
      );
    } catch (_) {
      if (mounted) tell('Check the browser. No publication confirmed.');
    }
  }
}
