import 'dart:io';

import 'secret_vault.dart';

/// Pure filesystem/digest helper that maintains `PROJECT_MEMORY.md` and
/// `PRODUCTION_LOG.md` inside a project workspace and produces compact digests
/// for prompt injection and cross-agent status Q&A.
abstract final class ProjectMemorySync {
  static const memoryFileName = 'PROJECT_MEMORY.md';
  static const logFileName = 'PRODUCTION_LOG.md';
  static const maxLogVideos = 50;
  static const maxDigestChars = 1200;

  static const _hiddenMemoryStatuses = {
    'forgotten',
    'proposed',
    'paused',
    'upcoming',
    'superseded',
    'historical',
    'archived',
    'deleted',
    'expired',
  };

  static const _videoExts = {'.mp4', '.mov', '.webm', '.mkv', '.m4v'};
  static const _imageExts = {'.png', '.jpg', '.jpeg', '.webp'};
  static const _captionExts = {'.srt', '.vtt'};

  static final _cookieSecretPattern = RegExp(
    r'\b(cookie|set-cookie|sessionid|auth_token|ct0|xsrf[-_]?token|refresh[-_]?token|access[-_]?token|api[-_]?key)\s*[:=]\s*[^\s;,"]+',
    caseSensitive: false,
  );
  static final _bearerPattern = RegExp(
    r'\bBearer\s+[A-Za-z0-9._\-+/=]{8,}',
    caseSensitive: false,
  );

  /// Atomically writes or updates `PROJECT_MEMORY.md` and `PRODUCTION_LOG.md`
  /// inside [projectDir], skipping writes when the rendered contents are
  /// unchanged. Never writes private, forgotten, or secret-bearing entries.
  static Future<void> syncFiles({
    required String projectDir,
    required Map<String, dynamic> project,
    required List<Map<String, dynamic>> memories,
    required List<Map<String, dynamic>> artifacts,
    required List<Map<String, dynamic>> contentItems,
    required List<Map<String, dynamic>> posts,
    required List<Map<String, dynamic>> tasks,
    required bool Function(String path) isSupportingPath,
    String? ownerStyleNote,
  }) async {
    final trimmedDir = projectDir.trim();
    if (trimmedDir.isEmpty) return;
    final dir = Directory(trimmedDir);
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }

    final memoryMd = _renderProjectMemory(
      project: project,
      memories: memories,
      ownerStyleNote: ownerStyleNote,
    );
    final logMd = _renderProductionLog(
      project: project,
      artifacts: artifacts,
      contentItems: contentItems,
      posts: posts,
      tasks: tasks,
      isSupportingPath: isSupportingPath,
    );

    final sep = Platform.pathSeparator;
    await _writeIfChanged(File('$trimmedDir$sep$memoryFileName'), memoryMd);
    await _writeIfChanged(File('$trimmedDir$sep$logFileName'), logMd);
  }

  /// Builds a compact plain-text digest (strictly ≤1,200 characters) covering
  /// recent videos, confirmed creator preferences, and unconfirmed project
  /// lessons for prompt injection and Main Chat ↔ PM status Q&A.
  static String buildDigest({
    required Map<String, dynamic> project,
    required List<Map<String, dynamic>> memories,
    required List<Map<String, dynamic>> artifacts,
    required List<Map<String, dynamic>> contentItems,
    required bool Function(String path) isSupportingPath,
    int maxVideos = 15,
  }) {
    final projectId = project['id']?.toString().trim() ?? '';
    final projectName = _safeText(
      project['name'] ?? project['title'] ?? projectId,
      maxLen: 80,
    );
    final entries = _buildVideoEntries(
      projectId: projectId,
      artifacts: artifacts,
      contentItems: contentItems,
      posts: const [],
      isSupportingPath: isSupportingPath,
      limit: maxVideos <= 0 ? 1 : maxVideos,
    );
    final split = _partitionMemories(projectId: projectId, memories: memories);

    final lines = <String>[
      'Project catalog ($projectName · ${entries.length} recent video${entries.length == 1 ? '' : 's'}):',
    ];
    if (entries.isEmpty) {
      lines.add('- No final deliverables logged yet.');
    } else {
      for (final e in entries) {
        final leaf = e.finalPath == null ? '' : ' — ${_leaf(e.finalPath!)}';
        final label = _safeText(e.title, maxLen: 48);
        lines.add('- ${e.date} $label [${e.status}]$leaf');
      }
    }
    if (split.confirmed.isNotEmpty) {
      lines.add('Preferences:');
      for (final m in split.confirmed.take(4)) {
        lines.add('- ${_safeText(m, maxLen: 90)}');
      }
    }
    if (split.lessons.isNotEmpty) {
      lines.add('Project notes (unconfirmed):');
      for (final m in split.lessons.take(3)) {
        lines.add('- ${_safeText(m, maxLen: 90)}');
      }
    }
    lines.add('Full history: $memoryFileName & $logFileName.');

    var out = lines.join('\n');
    if (out.length <= maxDigestChars) return out;
    const footer = '\nSee PROJECT_MEMORY.md & PRODUCTION_LOG.md.';
    final budget = maxDigestChars - footer.length;
    var cut = out.lastIndexOf('\n', budget);
    if (cut < 120) cut = budget;
    out = '${out.substring(0, cut).trimRight()}$footer';
    return out.length <= maxDigestChars ? out : out.substring(0, maxDigestChars);
  }

  static String _renderProjectMemory({
    required Map<String, dynamic> project,
    required List<Map<String, dynamic>> memories,
    String? ownerStyleNote,
  }) {
    final projectId = project['id']?.toString().trim() ?? '';
    final projectName = _safeText(
      project['name'] ?? project['title'] ?? (projectId.isEmpty ? 'Project' : projectId),
      maxLen: 120,
    );
    final policy = project['policy'] is Map
        ? Map<String, dynamic>.from(project['policy'] as Map)
        : const <String, dynamic>{};
    final kind = _safeText(policy['kind'] ?? project['kindLabel'] ?? '', maxLen: 80);
    final language = _safeText(policy['language'] ?? project['language'] ?? '', maxLen: 60);
    final style = _safeText(policy['style'] ?? project['style'] ?? '', maxLen: 200);
    final audience = _safeText(policy['audience'] ?? project['audience'] ?? '', maxLen: 200);
    final styleNote = _safeText(ownerStyleNote ?? '', maxLen: 500);

    final split = _partitionMemories(projectId: projectId, memories: memories);
    final buf = StringBuffer()
      ..writeln('# Project Memory — $projectName')
      ..writeln()
      ..writeln(
        '> Synced by Creator Agent. Private, forgotten, and secret entries are excluded. '
        'Read this file at the start of any new or compacted task.',
      )
      ..writeln();

    final profileLines = <String>[
      if (kind.isNotEmpty) '- **Format**: $kind',
      if (language.isNotEmpty) '- **Language**: $language',
      if (audience.isNotEmpty) '- **Audience**: $audience',
      if (style.isNotEmpty) '- **Style**: $style',
    ];
    if (profileLines.isNotEmpty) {
      buf
        ..writeln('## Profile')
        ..writeln()
        ..writeln(profileLines.join('\n'))
        ..writeln();
    }

    if (styleNote.isNotEmpty) {
      buf
        ..writeln('## Creator Style Note')
        ..writeln()
        ..writeln(styleNote)
        ..writeln();
    }

    buf
      ..writeln('## Confirmed Preferences & Rules')
      ..writeln();
    if (split.confirmed.isEmpty) {
      buf.writeln('- No confirmed preferences recorded yet.');
    } else {
      for (final line in split.confirmed.take(40)) {
        buf.writeln('- $line');
      }
    }
    buf.writeln();

    buf
      ..writeln('## Project Lessons (agent notes)')
      ..writeln();
    if (split.lessons.isEmpty) {
      buf.writeln('- No unconfirmed project lessons recorded yet.');
    } else {
      for (final line in split.lessons.take(30)) {
        buf.writeln('- [unconfirmed] $line');
      }
    }
    buf.writeln();
    return buf.toString();
  }

  static String _renderProductionLog({
    required Map<String, dynamic> project,
    required List<Map<String, dynamic>> artifacts,
    required List<Map<String, dynamic>> contentItems,
    required List<Map<String, dynamic>> posts,
    required List<Map<String, dynamic>> tasks,
    required bool Function(String path) isSupportingPath,
  }) {
    final projectId = project['id']?.toString().trim() ?? '';
    final projectName = _safeText(
      project['name'] ?? project['title'] ?? (projectId.isEmpty ? 'Project' : projectId),
      maxLen: 120,
    );
    final entries = _buildVideoEntries(
      projectId: projectId,
      artifacts: artifacts,
      contentItems: contentItems,
      posts: posts,
      isSupportingPath: isSupportingPath,
      limit: maxLogVideos,
    );

    final buf = StringBuffer()
      ..writeln('# Production Log — $projectName')
      ..writeln()
      ..writeln(
        '> Reverse-chronological catalog of deliverables built in this project '
        '(up to $maxLogVideos recent videos; intermediate stills/frames excluded).',
      )
      ..writeln();

    if (entries.isEmpty) {
      buf
        ..writeln('- No videos or final deliverables recorded yet.')
        ..writeln();
    } else {
      for (final e in entries) {
        buf.writeln('## ${e.date} — ${e.title} (${e.status})');
        if (e.itemId != null && e.itemId!.isNotEmpty) {
          buf.writeln('- **Item**: `${e.itemId}`');
        }
        if (e.finalPath != null && e.finalPath!.isNotEmpty) {
          buf.writeln('- **Deliverable**: `${e.finalPath}`');
        }
        if (e.coverPath != null && e.coverPath!.isNotEmpty) {
          buf.writeln('- **Cover**: `${e.coverPath}`');
        }
        if (e.captionsPath != null && e.captionsPath!.isNotEmpty) {
          buf.writeln('- **Captions**: `${e.captionsPath}`');
        }
        for (final extra in e.extraPaths) {
          buf.writeln('- **Asset**: `$extra`');
        }
        if (e.hook.isNotEmpty) {
          buf.writeln('- **Hook**: ${e.hook}');
        }
        if (e.notes.isNotEmpty) {
          buf.writeln('- **Notes**: ${e.notes}');
        }
        buf.writeln();
      }
    }

    final openTasks = tasks
        .where((t) {
          final tPid = t['projectId']?.toString().trim() ?? '';
          if (projectId.isNotEmpty && tPid.isNotEmpty && tPid != projectId) {
            return false;
          }
          if (t['private'] == true || t['forgotten'] == true || t['excluded'] == true) {
            return false;
          }
          final status = t['status']?.toString().toLowerCase() ?? '';
          return t['done'] != true &&
              status != 'done' &&
              status != 'completed' &&
              status != 'archived' &&
              status != 'cancelled';
        })
        .take(10)
        .toList();
    if (openTasks.isNotEmpty) {
      buf
        ..writeln('## Open Tasks')
        ..writeln();
      for (final t in openTasks) {
        final title = _safeText(t['title'] ?? t['text'] ?? '', maxLen: 140);
        if (title.isEmpty) continue;
        final due = _shortDate(t['due'] ?? t['dueAt']);
        buf.writeln(due == null ? '- $title' : '- $title (due $due)');
      }
      buf.writeln();
    }

    return buf.toString();
  }

  static ({List<String> confirmed, List<String> lessons}) _partitionMemories({
    required String projectId,
    required List<Map<String, dynamic>> memories,
  }) {
    final now = DateTime.now();
    final seen = <String>{};
    final confirmedProject = <String>[];
    final confirmedGlobal = <String>[];
    final lessons = <String>[];

    final sorted = List<Map<String, dynamic>>.from(memories)
      ..sort((a, b) => _parseTime(b['updatedAt'] ?? b['createdAt'])
          .compareTo(_parseTime(a['updatedAt'] ?? a['createdAt'])));

    for (final m in sorted) {
      if (m['private'] == true || m['excluded'] == true || m['forgotten'] == true) {
        continue;
      }
      final status = m['status']?.toString().toLowerCase().trim() ?? 'active';
      if (_hiddenMemoryStatuses.contains(status)) continue;
      if (m['kind']?.toString() == 'nickname') continue;
      final expiresRaw = m['expiresAt']?.toString();
      if (expiresRaw != null && expiresRaw.isNotEmpty) {
        final expires = DateTime.tryParse(expiresRaw);
        if (expires != null && expires.isBefore(now)) continue;
      }
      final mPid = m['projectId']?.toString().trim() ?? '';
      final isGlobal = mPid.isEmpty;
      final isProject = projectId.isNotEmpty && mPid == projectId;
      if (!isGlobal && !isProject) continue;

      final raw = m['text'] ?? m['value'] ?? m['body'] ?? '';
      final text = _safeText(raw, maxLen: 260);
      if (text.isEmpty) continue;
      final key = text.toLowerCase();
      if (!seen.add(key)) continue;

      final kind = m['kind']?.toString().trim() ?? '';
      final isConfirmed = m['confirmed'] == true;
      if (isConfirmed) {
        final tag = kind.isEmpty || kind == 'preference' ? '' : '[$kind] ';
        final line = '$tag$text';
        if (isProject) {
          confirmedProject.add(line);
        } else {
          confirmedGlobal.add(line);
        }
      } else if (isProject) {
        final tag = kind.isEmpty ? '' : '[$kind] ';
        lessons.add('$tag$text');
      }
    }

    return (
      confirmed: [...confirmedProject, ...confirmedGlobal],
      lessons: lessons,
    );
  }

  static List<_VideoEntry> _buildVideoEntries({
    required String projectId,
    required List<Map<String, dynamic>> artifacts,
    required List<Map<String, dynamic>> contentItems,
    required List<Map<String, dynamic>> posts,
    required bool Function(String path) isSupportingPath,
    required int limit,
  }) {
    final cleanArtifacts = <Map<String, dynamic>>[];
    for (final a in artifacts) {
      final aPid = a['projectId']?.toString().trim() ?? '';
      if (projectId.isNotEmpty && aPid.isNotEmpty && aPid != projectId) continue;
      if (a['private'] == true || a['forgotten'] == true || a['excluded'] == true) {
        continue;
      }
      final path = a['path']?.toString().trim() ?? '';
      if (path.isNotEmpty && isSupportingPath(path)) continue;
      if (path.isEmpty) continue;
      cleanArtifacts.add(a);
    }

    final validPosts = <Map<String, dynamic>>[
      for (final p in posts)
        if ((projectId.isEmpty ||
                (p['projectId']?.toString().trim() ?? '').isEmpty ||
                p['projectId']?.toString().trim() == projectId) &&
            p['private'] != true &&
            p['forgotten'] != true &&
            p['excluded'] != true)
          p,
    ];

    final entries = <_VideoEntry>[];
    final usedArtifactKeys = <String>{};

    for (final item in contentItems) {
      final itemPid =
          (item['workspaceId'] ?? item['projectId'])?.toString().trim() ?? '';
      if (projectId.isNotEmpty && itemPid.isNotEmpty && itemPid != projectId) {
        continue;
      }
      if (item['private'] == true || item['forgotten'] == true || item['excluded'] == true) {
        continue;
      }
      final itemId = item['id']?.toString().trim() ?? '';
      final linkedArtifacts = itemId.isEmpty
          ? const <Map<String, dynamic>>[]
          : cleanArtifacts
              .where((a) => a['itemId']?.toString().trim() == itemId)
              .toList();
      final linkedPosts = itemId.isEmpty
          ? const <Map<String, dynamic>>[]
          : validPosts
              .where((p) => p['itemId']?.toString().trim() == itemId)
              .toList();
      for (final a in linkedArtifacts) {
        usedArtifactKeys.add(_artifactKey(a));
      }
      entries.add(
        _entryFromItem(
          itemId: itemId.isEmpty ? null : itemId,
          item: item,
          artifacts: linkedArtifacts,
          posts: linkedPosts,
        ),
      );
    }

    // Group remaining unlinked deliverable artifacts by postId (when present),
    // otherwise one entry per unique normalized deliverable path.
    final unlinkedByPost = <String, List<Map<String, dynamic>>>{};
    final standalone = <Map<String, dynamic>>[];
    final seenPaths = <String>{};
    for (final a in cleanArtifacts) {
      final k = _artifactKey(a);
      if (usedArtifactKeys.contains(k)) continue;
      final pathKey = _normPath(a['path']?.toString() ?? '');
      if (pathKey.isNotEmpty && !seenPaths.add(pathKey)) continue;
      final postId = a['postId']?.toString().trim() ?? '';
      if (postId.isNotEmpty) {
        unlinkedByPost.putIfAbsent(postId, () => []).add(a);
      } else {
        standalone.add(a);
      }
    }

    for (final entry in unlinkedByPost.entries) {
      final post = validPosts
          .where((p) => p['id']?.toString().trim() == entry.key)
          .firstOrNull;
      entries.add(
        _entryFromArtifacts(
          artifacts: entry.value,
          post: post,
        ),
      );
    }
    for (final a in standalone) {
      entries.add(_entryFromArtifacts(artifacts: [a]));
    }

    entries.sort((a, b) => b.sortTime.compareTo(a.sortTime));
    return entries.take(limit).toList();
  }

  static _VideoEntry _entryFromItem({
    String? itemId,
    required Map<String, dynamic> item,
    required List<Map<String, dynamic>> artifacts,
    required List<Map<String, dynamic>> posts,
  }) {
    final paths = _classifyPaths(artifacts);
    final latestArtifactTime = artifacts.isEmpty
        ? DateTime.fromMillisecondsSinceEpoch(0)
        : artifacts
            .map((a) => _parseTime(a['updatedAt'] ?? a['createdAt']))
            .reduce((a, b) => a.isAfter(b) ? a : b);
    final itemTime = _parseTime(item['updatedAt'] ?? item['createdAt']);
    final sortTime = latestArtifactTime.isAfter(itemTime)
        ? latestArtifactTime
        : itemTime;
    final date = _shortDate(sortTime.millisecondsSinceEpoch > 0
            ? sortTime.toIso8601String()
            : null) ??
        'undated';

    final title = _safeText(
      item['title'] ?? posts.firstOrNull?['title'] ?? paths.fallbackTitle,
      maxLen: 120,
    );
    final status = _safeText(
      item['archived'] == true
          ? 'archived'
          : item['stage'] ?? posts.firstOrNull?['status'] ?? 'draft',
      maxLen: 32,
    );
    final hook = _safeText(
      item['hook'] ?? posts.firstOrNull?['hook'] ?? posts.firstOrNull?['angle'] ?? '',
      maxLen: 220,
    );
    final noteParts = <String>[
      if (_safeText(item['format'] ?? '', maxLen: 40).isNotEmpty)
        _safeText(item['format'], maxLen: 40),
      if (item['targetDurationSec'] is num && (item['targetDurationSec'] as num) > 0)
        '${item['targetDurationSec']}s',
      if (_safeText(item['objective'] ?? item['notes'] ?? '', maxLen: 220).isNotEmpty)
        _safeText(item['objective'] ?? item['notes'], maxLen: 220),
      for (final a in artifacts)
        if (_safeText(a['summary'] ?? '', maxLen: 180).isNotEmpty)
          _safeText(a['summary'], maxLen: 180),
    ];
    final dedupedNotes = _dedupeStrings(noteParts).join(' · ');

    return _VideoEntry(
      itemId: itemId,
      date: date,
      title: title.isEmpty ? 'Untitled deliverable' : title,
      status: status.isEmpty ? 'draft' : status,
      finalPath: paths.finalPath,
      coverPath: paths.coverPath,
      captionsPath: paths.captionsPath,
      extraPaths: paths.extraPaths,
      hook: hook,
      notes: _safeText(dedupedNotes, maxLen: 320),
      sortTime: sortTime,
    );
  }

  static _VideoEntry _entryFromArtifacts({
    required List<Map<String, dynamic>> artifacts,
    Map<String, dynamic>? post,
  }) {
    final paths = _classifyPaths(artifacts);
    final sortTime = artifacts
        .map((a) => _parseTime(a['updatedAt'] ?? a['createdAt']))
        .reduce((a, b) => a.isAfter(b) ? a : b);
    final date = _shortDate(sortTime.millisecondsSinceEpoch > 0
            ? sortTime.toIso8601String()
            : null) ??
        'undated';
    final title = _safeText(
      post?['title'] ?? artifacts.first['title'] ?? paths.fallbackTitle,
      maxLen: 120,
    );
    final status = _safeText(
      post?['status'] ?? artifacts.first['kind'] ?? 'built',
      maxLen: 32,
    );
    final hook = _safeText(post?['hook'] ?? post?['angle'] ?? '', maxLen: 220);
    final notes = _dedupeStrings([
      for (final a in artifacts)
        if (_safeText(a['summary'] ?? '', maxLen: 180).isNotEmpty)
          _safeText(a['summary'], maxLen: 180),
      if (_safeText(post?['source'] ?? '', maxLen: 180).isNotEmpty)
        _safeText(post?['source'], maxLen: 180),
    ]).join(' · ');

    return _VideoEntry(
      itemId: post?['itemId']?.toString(),
      date: date,
      title: title.isEmpty ? paths.fallbackTitle : title,
      status: status.isEmpty ? 'built' : status,
      finalPath: paths.finalPath,
      coverPath: paths.coverPath,
      captionsPath: paths.captionsPath,
      extraPaths: paths.extraPaths,
      hook: hook,
      notes: _safeText(notes, maxLen: 320),
      sortTime: sortTime,
    );
  }

  static ({
    String? finalPath,
    String? coverPath,
    String? captionsPath,
    List<String> extraPaths,
    String fallbackTitle,
  }) _classifyPaths(List<Map<String, dynamic>> artifacts) {
    String? video;
    String? cover;
    String? captions;
    final extras = <String>[];
    final seen = <String>{};

    for (final a in artifacts) {
      final raw = a['path']?.toString().trim() ?? '';
      if (raw.isEmpty) continue;
      final norm = _normPath(raw);
      if (!seen.add(norm)) continue;
      final ext = _ext(raw);
      final hint = '${a['kind'] ?? ''} ${a['title'] ?? ''} ${_leaf(raw)}'.toLowerCase();
      if (_videoExts.contains(ext) && video == null) {
        video = raw;
      } else if (_imageExts.contains(ext) &&
          cover == null &&
          (hint.contains('cover') || hint.contains('thumb') || hint.contains('poster'))) {
        cover = raw;
      } else if (_captionExts.contains(ext) && captions == null) {
        captions = raw;
      } else {
        extras.add(raw);
      }
    }

    String? finalPath = video;
    if (finalPath == null && extras.isNotEmpty) {
      finalPath = extras.removeAt(0);
    } else if (finalPath == null && cover != null) {
      finalPath = cover;
      cover = null;
    } else if (finalPath == null && captions != null) {
      finalPath = captions;
      captions = null;
    }

    return (
      finalPath: finalPath,
      coverPath: cover,
      captionsPath: captions,
      extraPaths: extras.take(4).toList(),
      fallbackTitle: finalPath == null ? 'Untitled deliverable' : _leaf(finalPath),
    );
  }

  static Future<void> _writeIfChanged(File target, String content) async {
    if (target.existsSync()) {
      try {
        if (await target.readAsString() == content) return;
      } catch (_) {}
    }
    final temp = File('${target.path}.tmp');
    await temp.writeAsString(content, flush: true);
    try {
      await temp.rename(target.path);
    } on FileSystemException {
      if (target.existsSync()) {
        await target.delete();
      }
      await temp.rename(target.path);
    }
  }

  static String _artifactKey(Map<String, dynamic> a) =>
      '${a['id'] ?? ''}|${_normPath(a['path']?.toString() ?? '')}';

  static String _normPath(String path) {
    var norm = path.trim().replaceAll('\\', '/');
    while (norm.length > 1 && norm.endsWith('/')) {
      norm = norm.substring(0, norm.length - 1);
    }
    return Platform.isWindows ? norm.toLowerCase() : norm;
  }

  static String _leaf(String path) {
    final parts = path.split(RegExp(r'[\\/]'));
    return parts.lastWhere((s) => s.isNotEmpty, orElse: () => path);
  }

  static String _ext(String path) {
    final leaf = _leaf(path).toLowerCase();
    final dot = leaf.lastIndexOf('.');
    return dot < 0 ? '' : leaf.substring(dot);
  }

  static String _safeText(Object? raw, {required int maxLen}) {
    final collapsed = (raw?.toString() ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (collapsed.isEmpty) return '';
    final redacted = SecretVault.redact(collapsed)
        .replaceAll(_bearerPattern, 'Bearer [redacted]')
        .replaceAllMapped(_cookieSecretPattern, (m) => '${m.group(1)}=[redacted]');
    if (redacted.length <= maxLen) return redacted;
    return '${redacted.substring(0, maxLen - 1).trimRight()}…';
  }

  static DateTime _parseTime(Object? raw) {
    if (raw is DateTime) return raw;
    if (raw is String && raw.trim().isNotEmpty) {
      return DateTime.tryParse(raw.trim()) ??
          DateTime.fromMillisecondsSinceEpoch(0);
    }
    return DateTime.fromMillisecondsSinceEpoch(0);
  }

  static String? _shortDate(Object? raw) {
    final t = _parseTime(raw);
    if (t.millisecondsSinceEpoch <= 0) return null;
    final y = t.year.toString().padLeft(4, '0');
    final m = t.month.toString().padLeft(2, '0');
    final d = t.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static List<String> _dedupeStrings(List<String> input) {
    final seen = <String>{};
    final out = <String>[];
    for (final s in input) {
      if (s.isEmpty) continue;
      if (seen.add(s.toLowerCase())) out.add(s);
    }
    return out;
  }
}

class _VideoEntry {
  const _VideoEntry({
    required this.itemId,
    required this.date,
    required this.title,
    required this.status,
    required this.finalPath,
    required this.coverPath,
    required this.captionsPath,
    required this.extraPaths,
    required this.hook,
    required this.notes,
    required this.sortTime,
  });

  final String? itemId;
  final String date;
  final String title;
  final String status;
  final String? finalPath;
  final String? coverPath;
  final String? captionsPath;
  final List<String> extraPaths;
  final String hook;
  final String notes;
  final DateTime sortTime;
}
