import 'dart:io';

import 'workspace.dart';

/// One folder the creator shares with a project. Agents can list it and copy a
/// file out. Nothing here ever writes to it.
class SharedFolder {
  SharedFolder(this.workspace, {required this.dataDir});

  final Workspace workspace;
  final String dataDir;

  static const maxBytes = 200 * 1024 * 1024;
  static const _maxListed = 200;
  static final _private = RegExp(
    r'^(\.|~\$|id_(rsa|dsa|ecdsa|ed25519))|\.(pem|key|pfx|p12|jks|keystore|kdbx|dpapi|sqlite|ppk)$|^(credentials|secrets?|passwords?)\b',
    caseSensitive: false,
  );

  String? of(Data project) => project['sharedFolder'] as String?;

  /// Returns why the folder cannot be shared, or null once it is.
  String? share(Data project, String path) {
    final String real;
    try {
      real = Directory(path).resolveSymbolicLinksSync();
    } on FileSystemException {
      return 'That folder could not be opened.';
    }
    if (_tooWide(real)) {
      return 'That folder holds more than one project needs. Pick a folder inside it.';
    }
    project['sharedFolder'] = real;
    _note(project, 'folder_shared');
    return null;
  }

  void stop(Data project) {
    if (project.remove('sharedFolder') == null) return;
    _note(project, 'folder_unshared');
  }

  void _note(Data project, String action) {
    workspace.recordAudit(actor: 'creator', projectId: '${project['id']}', action: action, outcome: 'ok');
    workspace.save();
  }

  bool _tooWide(String real) {
    if (Directory(real).parent.path == real || real.startsWith(r'\\')) return true;
    final env = Platform.environment;
    // The app's own data, the system and a whole user folder stay out, both
    // directly and by sharing something that contains them.
    for (final path in [dataDir, env['WINDIR'], env['USERPROFILE'], env['HOME'], env['APPDATA'], env['LOCALAPPDATA']]) {
      if (path == null || path.isEmpty) continue;
      final String kept;
      try {
        kept = Directory(path).resolveSymbolicLinksSync();
      } on FileSystemException {
        continue;
      }
      if (_same(kept, real) || _inside(real, kept)) return true;
      final userFolder = path == env['USERPROFILE'] || path == env['HOME'];
      if (!userFolder && _inside(kept, real)) return true;
    }
    return false;
  }

  static String _fold(String v) => Platform.isWindows ? v.toLowerCase() : v;
  static bool _same(String a, String b) => _fold(a) == _fold(b);
  static bool _inside(String root, String path) =>
      _fold(path).startsWith(_fold(root.endsWith(Platform.pathSeparator) ? root : '$root${Platform.pathSeparator}'));

  static const _none = {
    'ok': false,
    'needsUser': true,
    'error': 'No folder is shared with this project, so this step needs permission. '
        'The creator can share one in the project under Files.',
  };

  /// The real path of [relative], or null when it leaves the folder or is private.
  String? _resolve(String root, String relative) {
    final parts = relative.replaceAll('\\', '/').split('/').where((p) => p.isNotEmpty && p != '.').toList();
    if (parts.any((p) => p == '..' || p.contains(':') || _private.hasMatch(p))) return null;
    if (relative.startsWith('/') || relative.startsWith('\\')) return null;
    if (parts.isEmpty) return root;
    try {
      final real = File([root, ...parts].join(Platform.pathSeparator)).resolveSymbolicLinksSync();
      if (!_inside(root, real)) return null;
      // A link must not hand over a file its own name would have kept back.
      final reached = real.substring(root.length).split(Platform.pathSeparator);
      return reached.any(_private.hasMatch) ? null : real;
    } on FileSystemException {
      return null;
    }
  }

  String? _root(Data project) {
    final saved = of(project);
    if (saved == null) return null;
    try {
      // A folder swapped for a link to somewhere else is not what was shared.
      final real = Directory(saved).resolveSymbolicLinksSync();
      return _same(real, saved) && !_tooWide(real) ? real : null;
    } on FileSystemException {
      return null;
    }
  }

  /// Returns the resolved path of an existing file in the shared folder.
  String? sourceFile(Data project, String file) {
    final root = _root(project);
    if (root == null) return null;
    final resolved = _resolve(root, file);
    return resolved != null && FileSystemEntity.isFileSync(resolved) ? resolved : null;
  }

  Map<String, dynamic> list(Data project, [String folder = '']) {
    if (of(project) == null) return {..._none};
    final root = _root(project);
    if (root == null) return {'ok': false, 'needsUser': true, 'error': 'The shared folder was moved or removed.'};
    final at = _resolve(root, folder);
    if (at == null || !FileSystemEntity.isDirectorySync(at)) {
      return {'ok': false, 'error': 'That folder is not inside the shared folder.'};
    }
    final List<FileSystemEntity> found;
    try {
      found = Directory(at).listSync(followLinks: false)..sort((a, b) => a.path.compareTo(b.path));
    } on FileSystemException {
      return {'ok': false, 'error': 'Windows did not allow this folder to be read.'};
    }
    final seen = found.where((e) => e is! Link && !_private.hasMatch(_name(e.path))).toList();
    return {
      'ok': true,
      'folders': [for (final e in seen.take(_maxListed)) if (e is Directory) e.path.substring(root.length + 1)],
      'files': [
        for (final e in seen.take(_maxListed))
          if (e is File) {'file': e.path.substring(root.length + 1), 'bytes': e.lengthSync()},
      ],
      if (seen.length > _maxListed) 'notShown': seen.length - _maxListed,
    };
  }

  /// Copies one file into the project, where the usual file tools can edit it.
  Future<Map<String, dynamic>> copy(Data project, String file, Directory output) async {
    if (of(project) == null) return {..._none};
    final root = _root(project);
    if (root == null) return {'ok': false, 'needsUser': true, 'error': 'The shared folder was moved or removed.'};
    final from = _resolve(root, file);
    if (from == null || !FileSystemEntity.isFileSync(from)) {
      return {'ok': false, 'error': 'That file is not inside the shared folder.'};
    }
    final source = File(from);
    if (source.lengthSync() > maxBytes) return {'ok': false, 'error': 'That file is over 200 MB.'};
    final name = _name(from), dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name, end = dot > 0 ? name.substring(dot) : '';
    final into = Directory('${output.path}${Platform.pathSeparator}shared')..createSync(recursive: true);
    var target = File('${into.path}${Platform.pathSeparator}$name');
    for (var n = 2; target.existsSync(); n++) {
      target = File('${into.path}${Platform.pathSeparator}$stem-$n$end');
    }
    try {
      await source.copy(target.path);
    } on FileSystemException {
      return {'ok': false, 'error': 'The file could not be copied.'};
    }
    return {
      'ok': true,
      'relativePath': 'shared/${_name(target.path)}',
      'path': target.path,
      'note': 'This is a copy. Edits do not change the original.',
    };
  }

  static String _name(String path) => path.split(RegExp(r'[\\/]')).last;
}
