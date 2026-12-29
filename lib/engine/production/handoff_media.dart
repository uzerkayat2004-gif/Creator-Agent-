part of 'private_handoff.dart';

/// Resolve media exclusively from the checked output manifest. Review is
/// revision-specific; a pin or a successful preview isn't private approval.
final class _Cut {
  _Cut(this.host, this.job);
  final PrivateHandoff host;
  final Data job;
  Workspace get ws => host.ws;
  late final String project = job['workspaceId'];
  late final String item = job['itemId'];
  late final root = host.toolkit.workspaceOutputDir(project);
  late final store = TimelineStore(root);
  late final paths = List<String>.from(job['files']);
  late final bool timeline = job['timelineJob'] == true;
  late final Timeline edit = store.load(item, job['timelineVersion'])!;
  final assets = <Data>[];
  String? snapshot;

  bool permits(Data asset) => assets.any(
    (a) =>
        a['path'] == asset['path'] &&
        a['sha256'] == asset['sha256'] &&
        a['role'] == asset['role'] &&
        a['rightsStatus'] == asset['rightsStatus'],
  );

  ContentRevision check() {
    host._checkScope(project, item, timeline ? 'ca_timeline' : null);
    final p = ws.find(project)!;
    final content = ws.contentItem(item)!;
    if (!ws.goals.contains(job) ||
        job['workspaceId'] != project ||
        job['itemId'] != item ||
        job['accountRef'] != p['accountRef'] ||
        job['inputVersion'] != ws.goalInputVersion(content) ||
        !const {'awaiting_review', 'reviewed'}.contains(job['status']) ||
        job['checked']?['decoded'] != true ||
        paths.isEmpty ||
        job['fileVersion'] != ws.mediaVersion(paths) ||
        job['fileVersion'] == '') {
      throw StateError(
        'Check the current cut, files and account before exporting.',
      );
    }
    final revision = ws
        .rows('contentRevisions')
        .where((r) => r['id'] == job['revisionId'])
        .singleOrNull;
    if (revision == null) throw StateError('Choose the finished revision.');
    final r = ContentRevision.fromJson(revision);
    final variant = ws.contentVariant(r.variantId);
    final approved =
        r.approvalState == PublicationState.approvedPrivate ||
        !timeline &&
            ws.approvals.any(
              (a) =>
                  a['action'] == 'review_cut' &&
                  a['status'] == 'approved' &&
                  a['id'] == job['approvalId'] &&
                  a['projectId'] == project &&
                  a['itemId'] == item &&
                  a['contentVersion'] == '${r.id}-${job['fileVersion']}',
            );
    if (!approved ||
        r.stale ||
        r.itemId != item ||
        r.workspaceId != project ||
        r.content['jobId'] != job['id'] ||
        r.content['preview'] != paths.first ||
        variant?.currentRevisionId != r.id ||
        variant?.itemId != item ||
        variant?.workspaceId != project) {
      throw StateError(
        'Approve the current finished cut privately before export.',
      );
    }
    if (timeline) {
      final active = store.load(item);
      final label = job['variant'];
      if (job['quality'] != 'finish' ||
          job['variantId'] != r.variantId ||
          job['policyVersion'] !=
              WorkspacePolicy.fromLegacyProject(p).policyVersion ||
          edit.version != r.content['timelineVersion'] ||
          edit.payloadKey(label) != job['payloadKey'] ||
          active == null ||
          (active.data['preservedVariants']?[label] != edit.version &&
              active.payloadKey(label) != job['payloadKey'])) {
        throw StateError('Review the current timeline and permissions again.');
      }
    } else if (job['qualityGate']?['ok'] != true ||
        r.outputManifest.where((m) => m['kind'] == 'video').single['provenance']
            is! List ||
        !(r.outputManifest
                    .where((m) => m['kind'] == 'video')
                    .single['provenance']
                as List)
            .every((s) => s['rightsApproved'] == true)) {
      throw StateError('Confirm the shot permissions before export.');
    }
    final key = timelineDigest([
      r.id,
      job['files'],
      job['fileVersion'],
      job['accountRef'],
      job['variant'],
      job['videoSha256'],
      job['payloadKey'],
      if (!timeline) _cover,
    ]);
    snapshot ??= key;
    if (snapshot != key) throw StateError('The selected version changed.');
    return r;
  }

  String? get _cover => ws
      .itemCovers(ws.find(project)!, item)
      .where(
        (c) => c['revisionId'] == job['revisionId'] && c['selected'] == true,
      )
      .singleOrNull?['path'];

  Future<Data> _file(String role, String path, {String? expected}) async {
    final prefix = '${root.absolute.path.replaceAll('\\', '/')}/';
    final normalized = path.replaceAll('\\', '/');
    final relative = normalized.startsWith(prefix)
        ? normalized.substring(prefix.length)
        : normalized;
    final base = timeline
        ? 'production/$item/renders/'
        : 'items/$item/jobs/${job['id']}/';
    if (!relative.startsWith(base) &&
        !(role == 'timeline' &&
            relative == 'production/$item/timeline_v${edit.version}.json')) {
      throw StateError('Choose checked files from this job.');
    }
    final file = projectFile(root, relative);
    final hash = (await sha256.bind(file.openRead()).first).toString();
    if (expected != null && hash != expected) {
      throw StateError('A reviewed file changed.');
    }
    return {
      'path': relative,
      'role': role,
      'sha256': hash,
      'rightsStatus': 'creatorOwned',
      'projectId': project,
      'itemId': item,
    };
  }

  Future<Data> prepare(int? extract) async {
    final r = check();
    if (!timeline) {
      if (extract != null) {
        throw StateError('Choose a finished timeline with verified cues.');
      }
      final selected = _cover;
      if (selected == null) {
        throw StateError('Choose a cover for this version.');
      }
      for (final record in r.outputManifest) {
        final path = record['path'] as String;
        if (!paths.contains(path)) {
          throw StateError('Check the reviewed files.');
        }
        final role = record['kind'];
        if (role == 'video' || role == 'captions' || path == selected) {
          assets.add(await _file(path == selected ? 'cover' : role, path));
        }
      }
      if (!assets.any((a) => a['role'] == 'cover')) {
        throw StateError('Review the selected cover.');
      }
      return {'format': 'video', 'assets': assets};
    }
    await PlanImport(root).verify(edit);
    final video = await _file(
      'video',
      paths.single,
      expected: job['videoSha256'],
    );
    if (job['videoSha256'] == null) {
      throw StateError('Finish and approve the cut again to verify its media.');
    }
    final cues =
        edit.captions.where((c) => !edit.track(c.trackId).muted).toList()
          ..sort((a, b) => a.start.compareTo(b.start));
    int start = 0, end = edit.frames;
    final notes = <String>[];
    if (extract != null) {
      final clock = edit.timebase;
      final choices = ClipChoice.fromCues(
        assetId: r.id,
        sha256: video['sha256'],
        duration: edit.frames * clock.denominator,
        ticksPerSecond: clock.numerator,
        cues: [
          for (final c in cues)
            {
              'start': c.start * clock.denominator,
              'end': c.end * clock.denominator,
              'text': c.text,
              'verified': c.data['verified'] == true,
              'uncertain': c.uncertain,
              'startsThought': c.data['startsThought'],
              'endsThought': c.data['endsThought'],
            },
        ],
      );
      if (extract < 1 || extract > choices.length) {
        throw StateError(
          'Select a complete verified thought. ${choices.length} available.',
        );
      }
      final choice = choices[extract - 1];
      start = choice.start ~/ clock.denominator;
      end = choice.end ~/ clock.denominator;
      notes.add(
        'Extract $extract · frames [$start, $end) at ${edit.rate}: ${choice.context}',
      );
    } else {
      assets.add(video);
      assets.add(
        await _file('timeline', store.timelineFile(item, edit.version).path),
      );
    }
    final active = edit.clips.where(
      (c) => c.start < end && c.end > start && !edit.track(c.trackId).muted,
    );
    final audio = active.where((c) => edit.track(c.trackId).kind == 'audio');
    final stems =
        audio.isNotEmpty &&
        audio.every(
          (c) =>
              c.assetId != null &&
              edit.asset(c.assetId!).rightsStatus == 'creatorOwned' &&
              edit.asset(c.assetId!).data['allowExport'] == true,
        );
    final cap = cues.any((c) => c.start < end && c.end > start);
    final args = <String, dynamic>{
      'timelinePath': store.timelineFile(item, edit.version).path,
      'variant': ?job['variant'],
      if (extract != null) 'range': [start, end],
      'quality': 'final',
    };
    final key = timelineDigest([snapshot, start, end, stems, cap, extract]);
    final saved = (job['handoffMedia'] ??= <String, dynamic>{}) as Data;
    final derived = <Data>[];
    Future<Data> invoke(String tool, [Data extra = const {}]) async {
      check();
      final result = await host.toolkit.invoke(
        tool,
        {...args, ...extra},
        projectId: project,
        timeout: const Duration(hours: 3),
      );
      check();
      if (result['ok'] != true) {
        throw StateError(
          'Check the ${tool.replaceAll('_', ' ')} output and retry.',
        );
      }
      return result;
    }

    if (saved[key] case final List prior) {
      for (final file in prior) {
        derived.add(
          await _file(file['role'], file['path'], expected: file['sha256']),
        );
      }
    } else {
      for (final mode in [if (extract != null) 'burned', if (cap) 'clean']) {
        final result = await invoke('timeline_render', {'captions': mode});
        final file = await _file(
          mode == 'clean' ? 'clean' : 'video',
          result['path'],
        );
        final checked = await invoke('timeline_check', {
          'videoPath': projectFile(root, file['path']).path,
          'captions': mode,
        });
        if (result['frames'] != end - start ||
            (checked['findings'] as List).any(
              (f) =>
                  const {'error', 'fatal', 'blocking'}.contains(f['severity']),
            )) {
          throw StateError('Check the exported cut and captions.');
        }
        derived.add(file);
      }
      if (cap) {
        final captions = await invoke('captions_export');
        for (final format in ['srt', 'vtt']) {
          derived.add(await _file('captions', captions['${format}Path']));
        }
      }
      if (stems) {
        final result = await invoke('timeline_stems');
        for (final stem in result['stems']) {
          derived.add(await _file('stem', stem['path']));
        }
      }
      saved[key] = derived;
      ws.save();
    }
    assets.addAll(derived);
    await PlanImport(root).verify(edit);
    check();
    return {
      'format': 'video',
      'assets': assets,
      if (cap)
        'captions': assets.firstWhere((a) => a['role'] == 'captions')['path'],
      'shotNotes': notes,
      'chapters': [
        for (final c in edit.chapters)
          if (c.start < end && c.end > start)
            {
              'title': c.title,
              'start': (c.start - start).clamp(0, end - start),
              'end': (c.end - start).clamp(0, end - start),
            },
      ],
      'credits': [
        for (final id in active.map((c) => c.assetId).nonNulls.toSet())
          if (edit.asset(id).data['attribution'] case final String credit)
            credit,
      ],
    };
  }
}
