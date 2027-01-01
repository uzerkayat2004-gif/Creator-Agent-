import 'dart:io';

/// Lightweight file metadata captured before a Studio CLI turn.
typedef FileSnapshotEntry = ({int size, int modifiedMillis});

/// Captures `{normalizedPath: (size, modifiedMillis)}` recursively inside a
/// project output directory so media created or updated by native Antigravity
/// CLI tools can be discovered and attached to the reply automatically.
class WorkspaceSnapshot {
  const WorkspaceSnapshot(this.rootDir, this.files);

  final String rootDir;
  final Map<String, FileSnapshotEntry> files;

  static const int defaultMaxFiles = 4000;
  static const int defaultMaxDepth = 6;

  static const Set<String> skipDirs = {
    'node_modules',
    '.git',
    '.agents',
    '.remotion',
    '__pycache__',
    '.cache',
    '.next',
    '.turbo',
    '.parcel-cache',
    '.venv',
    'venv',
    '.tmp',
  };

  static const Set<String> videoExtensions = {
    '.mp4',
    '.mov',
    '.m4v',
    '.webm',
    '.mkv',
  };

  static const Set<String> audioExtensions = {
    '.mp3',
    '.wav',
    '.m4a',
    '.aac',
    '.ogg',
    '.flac',
  };

  static const Set<String> imageExtensions = {
    '.png',
    '.jpg',
    '.jpeg',
    '.webp',
    '.gif',
  };

  static const Set<String> captionExtensions = {
    '.srt',
    '.vtt',
  };

  static const Set<String> mediaExtensions = {
    ...videoExtensions,
    ...audioExtensions,
    ...imageExtensions,
    ...captionExtensions,
  };

  /// Walks [dir] safely without following symlinks and skips dependency,
  /// metadata, cache, hidden temp folders, and 0-byte files.
  static WorkspaceSnapshot capture(
    String dir, {
    int maxFiles = defaultMaxFiles,
    int maxDepth = defaultMaxDepth,
  }) {
    final files = <String, FileSnapshotEntry>{};
    _walk(
      dir,
      maxFiles: maxFiles,
      maxDepth: maxDepth,
      onFile: (path, stat) {
        if (stat.size <= 0) return;
        final key = normalizeArtifactKey(path);
        files[key] = (
          size: stat.size,
          modifiedMillis: stat.modified.millisecondsSinceEpoch,
        );
      },
    );
    return WorkspaceSnapshot(dir, files);
  }
}

/// Normalizes a file path for cross-call equality checks (case-insensitive
/// with backslash separators on Windows).
String normalizeArtifactKey(String path) {
  final trimmed = path.trim();
  if (Platform.isWindows) {
    return trimmed.replaceAll('/', '\\').toLowerCase();
  }
  return trimmed;
}

/// Returns the lowercase extension including the leading dot, or empty string.
String _extensionOf(String path) {
  final slash = path.lastIndexOf(RegExp(r'[/\\]'));
  final name = slash >= 0 ? path.substring(slash + 1) : path;
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return '';
  return name.substring(dot).toLowerCase();
}

String _basenameOf(String path) {
  final trimmed = path.replaceAll(RegExp(r'[/\\]+$'), '');
  final slash = trimmed.lastIndexOf(RegExp(r'[/\\]'));
  return slash >= 0 ? trimmed.substring(slash + 1) : trimmed;
}

bool _shouldSkipDir(String dirPath) {
  final name = _basenameOf(dirPath).toLowerCase();
  if (name.isEmpty) return false;
  if (WorkspaceSnapshot.skipDirs.contains(name)) return true;
  if (name.startsWith('.') || name.startsWith('~')) return true;
  if (name == 'cache') {
    final sep = dirPath.lastIndexOf(RegExp(r'[/\\]'));
    if (sep > 0) {
      final parent = _basenameOf(dirPath.substring(0, sep)).toLowerCase();
      if (parent == 'dist') return true;
    }
  }
  return false;
}

const Set<String> _supportingFolderSegments = {
  'stills',
  'frames',
  'keyframes',
  'checks',
  'verify',
  'qa',
  'debug',
  'screenshots',
  'preview',
  'previews',
  'tmp',
  'temp',
  'intermediate',
  'intermediates',
  'raw_frames',
  'contact_sheets',
  'browser',
  'sfx',
  'sound_effects',
  'soundeffects',
  'fxsound',
  'foley',
  'bgm_stems',
};

final RegExp _supportingBasename = RegExp(
  r'^(frame-|frames?[_-]\d+|.*[-_]frame[-_]?\d+|(verify|check|qa|debug|probe|preview|tmp|temp|test)[_-])',
  caseSensitive: false,
);

final RegExp _supportingAudioBasename = RegExp(
  r'^(mix_pre|audio_master|vo_\d+k|stem[_-]|raw[_-]|temp[_-]).*\.(wav|mp3|m4a|aac|flac|ogg)$'
  r'|[_-](pre|raw|stem|draft|tmp|48k)\.(wav|mp3|m4a|aac|flac|ogg)$',
  caseSensitive: false,
);

final RegExp _coverOrThumbBasename = RegExp(
  r'(^|[-_])(cover|thumb|thumbnail|poster)([-_.]|$)',
  caseSensitive: false,
);

/// Returns true when [path] looks like an intermediate frame, storyboard still,
/// QA/verify image, browser screenshot, temp/debug asset, or intermediate audio
/// file rather than a primary deliverable.
///
/// When [rootDir] is provided and contains [path], only parent folder segments
/// relative to [rootDir] are inspected so workspace ancestors (for example
/// `%LOCALAPPDATA%\Temp` in tests) never cause false positives.
bool isSupportingMediaPath(String path, {String? rootDir}) {
  final trimmed = path.trim().replaceAll(RegExp(r'[/\\]+$'), '');
  if (trimmed.isEmpty) return false;

  final base = _basenameOf(trimmed);
  if (base.isEmpty) return false;
  if (_supportingBasename.hasMatch(base)) return true;
  if (_supportingAudioBasename.hasMatch(base)) return true;

  var inspectPath = trimmed;
  if (rootDir != null && rootDir.trim().isNotEmpty) {
    final normPath = normalizeArtifactKey(trimmed);
    var normRoot = normalizeArtifactKey(rootDir).replaceAll(RegExp(r'[/\\]+$'), '');
    if (normRoot.isNotEmpty) {
      final sep = Platform.isWindows ? '\\' : '/';
      final rootPrefix = '$normRoot$sep';
      if (normPath.startsWith(rootPrefix)) {
        inspectPath = trimmed.substring(rootPrefix.length);
      } else if (normPath.startsWith('${normRoot.replaceAll('\\', '/')}/')) {
        inspectPath = trimmed.substring(normRoot.length + 1);
      }
    }
  }

  final parts = inspectPath.split(RegExp(r'[/\\]+')).where((s) => s.isNotEmpty).toList();
  if (parts.length <= 1) return false;
  final parentCount = parts.length - 1;
  for (var i = 0; i < parentCount; i++) {
    final seg = parts[i].toLowerCase();
    if (!_supportingFolderSegments.contains(seg)) continue;
    // Ignore Windows's own ...\AppData\Local\Temp ancestor when no rootDir is given.
    if (rootDir == null &&
        seg == 'temp' &&
        i >= 2 &&
        parts[i - 2].toLowerCase() == 'appdata' &&
        parts[i - 1].toLowerCase() == 'local') {
      continue;
    }
    return true;
  }
  return false;
}

/// Returns true when [path] is a non-supporting image whose basename indicates
/// a cover, thumbnail, or poster deliverable.
bool isCoverOrThumbImage(String path) {
  final ext = _extensionOf(path);
  if (!WorkspaceSnapshot.imageExtensions.contains(ext)) return false;
  if (isSupportingMediaPath(path)) return false;
  return _coverOrThumbBasename.hasMatch(_basenameOf(path));
}

bool _isExistingDirectory(String path) {
  try {
    return Directory(path).existsSync();
  } on FileSystemException {
    return false;
  }
}

/// Splits chat artifact paths into primary [inline] deliverables and collapsed
/// [supporting] files, deduped via [normalizeArtifactKey].
({List<String> inline, List<String> supporting}) partitionArtifactsForDisplay(
  Iterable<String> paths,
) {
  final deduped = <String>[];
  final seen = <String>{};
  for (final raw in paths) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) continue;
    final key = normalizeArtifactKey(trimmed);
    if (seen.add(key)) deduped.add(trimmed);
  }
  if (deduped.isEmpty) {
    return (inline: const [], supporting: const []);
  }

  final primaryVideos = <String>[];
  final supportingVideos = <String>[];
  final covers = <String>[];
  final otherImages = <String>[];
  final primaryAudio = <String>[];
  final captions = <String>[];
  final dirs = <String>[];
  final supportingOther = <String>[];

  for (final path in deduped) {
    if (_isExistingDirectory(path)) {
      dirs.add(path);
      continue;
    }
    final ext = _extensionOf(path);
    final supporting = isSupportingMediaPath(path);
    if (WorkspaceSnapshot.videoExtensions.contains(ext)) {
      if (supporting) {
        supportingVideos.add(path);
      } else {
        primaryVideos.add(path);
      }
    } else if (supporting) {
      supportingOther.add(path);
    } else if (WorkspaceSnapshot.imageExtensions.contains(ext)) {
      if (isCoverOrThumbImage(path)) {
        covers.add(path);
      } else {
        otherImages.add(path);
      }
    } else if (WorkspaceSnapshot.audioExtensions.contains(ext)) {
      primaryAudio.add(path);
    } else if (WorkspaceSnapshot.captionExtensions.contains(ext)) {
      captions.add(path);
    } else {
      supportingOther.add(path);
    }
  }

  final hasVideo = primaryVideos.isNotEmpty || supportingVideos.isNotEmpty;
  final inline = <String>[];
  final supporting = <String>[];

  if (hasVideo) {
    if (primaryVideos.isNotEmpty) {
      inline.addAll(primaryVideos);
      supporting.addAll(supportingVideos);
    } else {
      inline.addAll(supportingVideos);
    }
    supporting
      ..addAll(covers)
      ..addAll(primaryAudio)
      ..addAll(otherImages)
      ..addAll(captions)
      ..addAll(dirs)
      ..addAll(supportingOther);
  } else {
    inline.addAll(primaryAudio);
    final rankedImages = [...covers, ...otherImages];
    inline.addAll(rankedImages.take(3));
    inline.addAll(dirs);
    supporting
      ..addAll(rankedImages.skip(3))
      ..addAll(captions)
      ..addAll(supportingOther);
  }

  return (inline: inline, supporting: supporting);
}

int _mediaRank(String path, {String? rootDir}) {
  final ext = _extensionOf(path);
  if (!WorkspaceSnapshot.mediaExtensions.contains(ext)) return 99;
  if (isSupportingMediaPath(path, rootDir: rootDir)) return 5;
  if (WorkspaceSnapshot.videoExtensions.contains(ext)) return 0;
  if (WorkspaceSnapshot.audioExtensions.contains(ext)) return 1;
  if (isCoverOrThumbImage(path)) return 2;
  if (WorkspaceSnapshot.imageExtensions.contains(ext)) return 3;
  if (WorkspaceSnapshot.captionExtensions.contains(ext)) return 4;
  return 99;
}

void _walk(
  String rootDir, {
  required int maxFiles,
  required int maxDepth,
  required void Function(String path, FileStat stat) onFile,
}) {
  if (rootDir.trim().isEmpty || maxFiles <= 0) return;
  final root = Directory(rootDir);
  try {
    if (!root.existsSync()) return;
  } on FileSystemException {
    return;
  }

  final stack = <({Directory dir, int depth})>[(dir: root, depth: 0)];
  var seen = 0;

  while (stack.isNotEmpty && seen < maxFiles) {
    final current = stack.removeLast();
    List<FileSystemEntity> entries;
    try {
      entries = current.dir.listSync(followLinks: false);
    } on FileSystemException {
      continue;
    }

    for (final entity in entries) {
      if (seen >= maxFiles) break;
      try {
        final type = FileSystemEntity.typeSync(entity.path, followLinks: false);
        if (type == FileSystemEntityType.directory) {
          if (current.depth < maxDepth && !_shouldSkipDir(entity.path)) {
            stack.add((dir: Directory(entity.path), depth: current.depth + 1));
          }
        } else if (type == FileSystemEntityType.file) {
          seen++;
          final stat = entity.statSync();
          if (stat.type == FileSystemEntityType.file) {
            onFile(entity.path, stat);
          }
        }
      } on FileSystemException {
        continue;
      }
    }
  }
}

/// Returns new or modified non-empty media files inside [dir] compared against
/// [before], ordered deliverable-first (video -> non-supporting audio ->
/// cover/thumb image -> non-supporting image -> captions -> supporting media,
/// newest first within each group), capped at [maxResults].
List<String> diffMedia(
  WorkspaceSnapshot before,
  String dir, {
  int maxResults = 24,
  int maxFiles = WorkspaceSnapshot.defaultMaxFiles,
  int maxDepth = WorkspaceSnapshot.defaultMaxDepth,
}) {
  if (maxResults <= 0) return const [];
  final changed = <({String path, int rank, int modifiedMillis})>[];

  _walk(
    dir,
    maxFiles: maxFiles,
    maxDepth: maxDepth,
    onFile: (path, stat) {
      if (stat.size <= 0) return;
      final rank = _mediaRank(path, rootDir: dir);
      if (rank > 5) return;
      final key = normalizeArtifactKey(path);
      final modifiedMillis = stat.modified.millisecondsSinceEpoch;
      final prev = before.files[key];
      if (prev != null &&
          prev.size == stat.size &&
          prev.modifiedMillis == modifiedMillis) {
        return;
      }
      changed.add((path: path, rank: rank, modifiedMillis: modifiedMillis));
    },
  );

  changed.sort((a, b) {
    final rankCmp = a.rank.compareTo(b.rank);
    if (rankCmp != 0) return rankCmp;
    final timeCmp = b.modifiedMillis.compareTo(a.modifiedMillis);
    if (timeCmp != 0) return timeCmp;
    return a.path.compareTo(b.path);
  });

  final out = <String>[];
  final seen = <String>{};
  for (final item in changed) {
    final key = normalizeArtifactKey(item.path);
    if (seen.add(key)) out.add(item.path);
    if (out.length >= maxResults) break;
  }
  return out;
}

/// Maps a media file path to its proof kind (`'video'`, `'audio'`, `'image'`),
/// or `null` for captions and non-media files.
String? mediaProofKindFor(String path) {
  final ext = _extensionOf(path);
  if (WorkspaceSnapshot.videoExtensions.contains(ext)) return 'video';
  if (WorkspaceSnapshot.audioExtensions.contains(ext)) return 'audio';
  if (WorkspaceSnapshot.imageExtensions.contains(ext)) return 'image';
  return null;
}

/// Fast non-blocking header sanity check for harvested media files so empty or
/// text-renamed files do not satisfy `proof:video` / `proof:audio` / `proof:image`.
bool verifyQuickMediaHeader(String path) {
  final kind = mediaProofKindFor(path);
  if (kind == null) return false;
  final ext = _extensionOf(path);
  RandomAccessFile? raf;
  try {
    final file = File(path);
    if (!file.existsSync()) return false;
    final length = file.lengthSync();
    if (length <= 0) return false;
    final readLen = length < 16 ? length : 16;
    raf = file.openSync(mode: FileMode.read);
    final bytes = raf.readSync(readLen);
    if (bytes.length < 4) return false;

    bool asciiAt(int offset, String text) {
      if (offset + text.length > bytes.length) return false;
      for (var i = 0; i < text.length; i++) {
        if (bytes[offset + i] != text.codeUnitAt(i)) return false;
      }
      return true;
    }

    switch (ext) {
      case '.mp4':
      case '.mov':
      case '.m4v':
      case '.m4a':
        return bytes.length >= 8 &&
            (asciiAt(4, 'ftyp') ||
                asciiAt(4, 'moov') ||
                asciiAt(4, 'mdat') ||
                asciiAt(4, 'wide') ||
                asciiAt(4, 'free'));
      case '.webm':
      case '.mkv':
        return bytes[0] == 0x1A &&
            bytes[1] == 0x45 &&
            bytes[2] == 0xDF &&
            bytes[3] == 0xA3;
      case '.mp3':
        return asciiAt(0, 'ID3') ||
            (bytes[0] == 0xFF && (bytes[1] & 0xE0) == 0xE0);
      case '.wav':
        return bytes.length >= 12 && asciiAt(0, 'RIFF') && asciiAt(8, 'WAVE');
      case '.aac':
        return asciiAt(0, 'ID3') ||
            (bytes[0] == 0xFF && (bytes[1] & 0xF6) == 0xF0) ||
            (bytes.length >= 8 && asciiAt(4, 'ftyp'));
      case '.ogg':
        return asciiAt(0, 'OggS');
      case '.flac':
        return asciiAt(0, 'fLaC');
      case '.png':
        return bytes.length >= 8 &&
            bytes[0] == 0x89 &&
            bytes[1] == 0x50 &&
            bytes[2] == 0x4E &&
            bytes[3] == 0x47 &&
            bytes[4] == 0x0D &&
            bytes[5] == 0x0A &&
            bytes[6] == 0x1A &&
            bytes[7] == 0x0A;
      case '.jpg':
      case '.jpeg':
        return bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;
      case '.webp':
        return bytes.length >= 12 && asciiAt(0, 'RIFF') && asciiAt(8, 'WEBP');
      case '.gif':
        return bytes.length >= 6 &&
            (asciiAt(0, 'GIF87a') || asciiAt(0, 'GIF89a'));
      default:
        return false;
    }
  } on FileSystemException {
    return false;
  } finally {
    try {
      raf?.closeSync();
    } on FileSystemException {
      // Ignore close error on read-only handle.
    }
  }
}
