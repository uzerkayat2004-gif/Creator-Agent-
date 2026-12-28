import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'timeline.dart';

/// Also checks intermediate junctions and links, including a missing leaf.
File projectFile(Directory project, String relative) {
  requireEdit(
    safeMediaPath(relative),
    'Choose a file inside this project.',
    'scope',
  );
  String key(String s) => Platform.isWindows ? s.toLowerCase() : s;
  var path = project.absolute.path;
  void check(String path, bool directory) {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return;
    requireEdit(
      type ==
              (directory
                  ? FileSystemEntityType.directory
                  : FileSystemEntityType.file) &&
          key(File(path).resolveSymbolicLinksSync()) == key(path),
      'Choose a file inside this project.',
      'scope',
    );
  }

  check(path, true);
  final parts = relative.split('/');
  for (final (i, part) in parts.indexed) {
    path = '$path${Platform.pathSeparator}$part';
    check(path, i < parts.length - 1);
  }
  return File(path);
}

Future<void> checkMediaHash(
  Directory project,
  String relative,
  String expected,
) async {
  final file = projectFile(project, relative);
  requireEdit(
    file.existsSync(),
    'Add the missing recording before continuing.',
    'missing_input',
  );
  final actual = await sha256.bind(file.openRead()).first;
  requireEdit(
    actual.toString() == expected,
    'A source changed. Analyze the replacement first.',
    'stale_source',
  );
}

void writeTimelineRecord(File file, TimelineJson record) {
  file.parent.createSync(recursive: true);
  final temp = file.parent.createTempSync('.writing-');
  try {
    File('${temp.path}${Platform.pathSeparator}record')
      ..writeAsStringSync(jsonEncode(record), flush: true)
      ..renameSync(file.path);
  } finally {
    temp.deleteSync(recursive: true);
  }
}

class TimelineStore {
  TimelineStore(this.projectDir);
  final Directory projectDir;
  String get projectId =>
      projectDir.absolute.uri.pathSegments.where((s) => s.isNotEmpty).last;
  File file(String itemId, String name) {
    requireEdit(
      safeTimelineId(itemId),
      'Choose an item in this project.',
      'scope',
    );
    return projectFile(projectDir, 'production/$itemId/$name');
  }

  File timelineFile(String itemId, int version) =>
      file(itemId, 'timeline_v$version.json');
  List<int> versions(String itemId) {
    final dir = file(itemId, 'state.json').parent;
    if (!dir.existsSync()) return [];
    final pattern = RegExp(r'^timeline_v(\d+)\.json$');
    return [
      for (final f in dir.listSync(followLinks: false).whereType<File>())
        if (pattern.firstMatch(f.uri.pathSegments.last) case final m?)
          int.parse(m[1]!),
    ]..sort();
  }

  TimelineJson _state(String id) {
    final state = file(id, 'state.json');
    if (!state.existsSync()) {
      return {'current': null, 'redo': [], 'pinned': null};
    }
    return jsonDecode(state.readAsStringSync());
  }

  T _write<T>(String id, T Function(TimelineJson state) update) {
    final lock = file(id, 'history.lock');
    lock.parent.createSync(recursive: true);
    final handle = lock.openSync(mode: FileMode.append);
    try {
      handle.lockSync();
      final state = _state(id);
      final result = update(state);
      writeTimelineRecord(file(id, 'state.json'), state);
      return result;
    } finally {
      handle.closeSync();
    }
  }

  // A command may be delivered again after another edit or after an undo.
  // Keep digests only, never requests or chat text.
  bool _seen(TimelineJson state, String key) =>
      state['commandKey'] == key ||
      (state['applied'] as List? ?? const []).contains(timelineDigest(key));

  void _remember(TimelineJson state, String? key) {
    final previous = state.remove('commandKey') as String?;
    final applied = (state['applied'] ??= <dynamic>[]) as List;
    if (previous != null) applied.add(timelineDigest(previous));
    if (key != null) applied.add(timelineDigest(key));
  }

  bool applied(String id, String key) => _seen(_state(id), key);
  int? pinned(String id) => _state(id)['pinned'];
  Timeline? load(String id, [int? version]) {
    version ??= _state(id)['current'];
    if (version == null) return null;
    final path = timelineFile(id, version);
    requireEdit(
      path.existsSync(),
      'Choose a saved version of this cut.',
      'version',
    );
    final timeline = Timeline.fromJson(jsonDecode(path.readAsStringSync()));
    requireEdit(
      timeline.projectId == projectId &&
          timeline.itemId == id &&
          timeline.version == version,
      'Choose a version from this item.',
      'scope',
    );
    return timeline;
  }

  /// A retry after a crash between the two renames reuses the orphaned
  /// immutable version. A different edit branches from the last visible cut.
  Timeline save(Timeline timeline, {String? commandKey}) =>
      _write(timeline.itemId, (state) {
        requireEdit(
          timeline.projectId == projectId,
          'Choose the current project.',
          'scope',
        );
        final id = timeline.itemId;
        final current = state['current'] as int?;
        if (commandKey != null && _seen(state, commandKey)) {
          return load(id, current)!;
        }
        requireEdit(
          current == null || timeline.version == current,
          'The cut changed. Review the latest version first.',
          'stale_version',
        );
        _remember(state, commandKey);
        final history = versions(id);
        final latest = history.lastOrNull ?? 0;
        Timeline proposed(int n) =>
            timeline.withChanges({'version': n, 'basedOn': current});
        final next = proposed(latest + 1);
        if (current != null &&
            timelineDigest(load(id, current)!.data) ==
                timelineDigest(timeline.data)) {
          return timeline;
        }
        var saved = next;
        if (latest > 0 &&
            latest != current &&
            timelineDigest(load(id, latest)!.data) ==
                timelineDigest(proposed(latest).data)) {
          saved = load(id, latest)!;
        } else {
          writeTimelineRecord(timelineFile(id, saved.version), saved.toJson());
        }
        state.addAll({'current': saved.version, 'redo': []});
        return saved;
      });

  Timeline? undo(String id, {String? commandKey}) => _write(id, (state) {
    final current = load(id);
    if (commandKey != null && _seen(state, commandKey)) return current;
    _remember(state, commandKey);
    if (current?.basedOn == null) return current;
    final parent = load(id, current!.basedOn);
    (state['redo'] as List).add(current.version);
    state['current'] = parent!.version;
    return parent;
  });
  Timeline? redo(String id, {String? commandKey}) => _write(id, (state) {
    final redo = state['redo'] as List;
    if (commandKey != null && _seen(state, commandKey)) return load(id);
    _remember(state, commandKey);
    if (redo.isEmpty) return load(id);
    final next = load(id, redo.removeLast())!;
    requireEdit(
      next.basedOn == state['current'],
      'Choose a version from this edit history.',
    );
    state['current'] = next.version;
    return next;
  });
  void pin(String id, int? version) => _write(id, (state) {
    if (version != null) load(id, version);
    state['pinned'] = version;
  });
}
