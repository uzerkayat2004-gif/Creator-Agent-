import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import '../data/workspace.dart' show contentHash, workspaceRecoveryFolder;
import 'run_store.dart';

class UpgradeException implements Exception {
  const UpgradeException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Copies the creator's data before its format changes, then opens the copy and
/// compares it. Returns the copy, or null when no upgrade is needed. Throws,
/// leaving the original untouched, when a trustworthy copy cannot be made.
File? backUpBeforeUpgrade(Database db, String dataDir, {DateTime? at}) {
  final version = db.select('PRAGMA user_version').first.values.first as int;
  if (version > RunStore.schemaVersion) {
    throw const UpgradeException('This data was saved by a newer version of Creator Agent. Install that version to open it.');
  }
  if (version == RunStore.schemaVersion) return null;
  final tables = db.select("SELECT 1 FROM sqlite_master WHERE type='table' AND name='local_state'");
  if (tables.isEmpty) return null;
  final before = _describe(db);
  if (before == null) return null;

  final stamp = (at ?? DateTime.now()).toUtc().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
  final folder = Directory('$dataDir${Platform.pathSeparator}backups');
  final target = File('${folder.path}${Platform.pathSeparator}before-v${RunStore.schemaVersion}-$stamp.sqlite');
  final part = File('${target.path}.part');
  try {
    folder.createSync(recursive: true);
    if (part.existsSync()) part.deleteSync();
    db.execute('VACUUM INTO ?', [part.path]);
    final copy = sqlite3.open(part.path, mode: OpenMode.readOnly);
    try {
      final healthy = copy.select('PRAGMA integrity_check').first.values.first == 'ok';
      final after = _describe(copy);
      if (!healthy || jsonEncode(after) != jsonEncode(before)) {
        throw const UpgradeException('The backup did not match your data.');
      }
    } finally {
      copy.dispose();
    }
    part.renameSync(target.path);
    File('${target.path}.json').writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({'bytes': target.lengthSync(), ...before}),
      flush: true,
    );
    return target;
  } catch (e) {
    if (part.existsSync()) part.deleteSync();
    throw UpgradeException(
      'Your data was not changed, because a safe copy could not be made first. '
      'Free some disk space, then reopen Creator Agent. (${e is UpgradeException ? e.message : e.runtimeType})',
    );
  }
}

const _unreadable =
    'Your saved data could not be read. Nothing was changed. '
    'Restore a backup if one is offered below. Otherwise keep the CreatorAgent folder as it is and ask for help.';

/// Counts and a fingerprint only, never content.
Map<String, Object>? _describe(Database db) {
  final rows = db.select('SELECT content FROM local_state WHERE id=1');
  if (rows.isEmpty) return null;
  final text = rows.first['content'] as String;
  final Object? data;
  try {
    data = jsonDecode(text);
  } on FormatException {
    throw const UpgradeException(_unreadable);
  }
  if (data is! Map) throw const UpgradeException(_unreadable);
  final threads = data['threads'];
  return {
    'fingerprint': contentHash(text),
    'counts': {
      for (final MapEntry(:key, :value) in data.entries)
        if (value is List) '$key': value.length,
      'messages': threads is Map
          ? threads.values.whereType<List>().fold<int>(0, (n, t) => n + t.length)
          : 0,
    },
  };
}

const _restored = 'creator.sqlite.restored';

/// Runs [work] while no other Creator Agent process can upgrade or restore the
/// same data. The lock ends with the process, so a crash never leaves it stuck.
T withUpgradeLock<T>(String dataDir, T Function() work) {
  final file = File('$dataDir${Platform.pathSeparator}upgrade.lock').openSync(mode: FileMode.append);
  try {
    try {
      file.lockSync(FileLock.exclusive);
    } on FileSystemException {
      throw const UpgradeException('Another Creator Agent window is updating your data. Close it, then try again.');
    }
    return work();
  } finally {
    file.closeSync();
  }
}

/// Backups that can be restored, newest first.
List<File> restorePoints(String dataDir) {
  final folder = Directory('$dataDir${Platform.pathSeparator}backups');
  if (!folder.existsSync()) return const [];
  return folder
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.sqlite') && File('${f.path}.json').existsSync())
      .toList()
    ..sort((a, b) => b.path.compareTo(a.path));
}

String restoreLabel(File backup) {
  final t = backup.lastModifiedSync();
  String two(int n) => '$n'.padLeft(2, '0');
  return 'Backup from ${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}

/// Removes every backup, and any restore that was still waiting for a restart.
void eraseBackups(String dataDir) => withUpgradeLock(dataDir, () {
  final folder = Directory('$dataDir${Platform.pathSeparator}backups');
  if (folder.existsSync()) folder.deleteSync(recursive: true);
  final waiting = File('$dataDir${Platform.pathSeparator}$_restored');
  if (waiting.existsSync()) waiting.deleteSync();
  _eraseMigrationCopies(dataDir);
});

void eraseWorkspaceMigrationCopies(String dataDir) =>
    withUpgradeLock(dataDir, () => _eraseMigrationCopies(dataDir));

void _eraseMigrationCopies(String dataDir) {
  final folder = Directory('$dataDir${Platform.pathSeparator}$workspaceRecoveryFolder');
  if (folder.existsSync()) folder.deleteSync(recursive: true);
}

/// Checks a backup and leaves it ready, so the next start switches to it. Safe
/// while the workspace is open.
void prepareRestore(String dataDir, File backup) => withUpgradeLock(dataDir, () {
  final ready = _verifiedCopy(dataDir, backup);
  final target = File('$dataDir${Platform.pathSeparator}$_restored');
  if (target.existsSync()) target.deleteSync();
  ready.renameSync(target.path);
});

File _verifiedCopy(String dataDir, File backup) {
  final sep = Platform.pathSeparator;
  final part = File('$dataDir$sep$_restored.part');
  try {
    backup.copySync(part.path);
    final copy = sqlite3.open(part.path, mode: OpenMode.readOnly);
    try {
      final note = jsonDecode(File('${backup.path}.json').readAsStringSync()) as Map;
      if (copy.select('PRAGMA integrity_check').first.values.first != 'ok' ||
          _describe(copy)?['fingerprint'] != note['fingerprint']) {
        throw const UpgradeException('This backup is damaged.');
      }
    } finally {
      copy.dispose();
    }
  } catch (e) {
    if (part.existsSync()) part.deleteSync();
    throw UpgradeException('Nothing was restored and your data was not changed. (${e is UpgradeException ? e.message : e.runtimeType})');
  }
  return part;
}

/// Puts a verified backup back. The data it replaces is kept beside the backups.
/// The workspace must be closed first.
Directory restoreBackup(String dataDir, File backup, {DateTime? at}) => withUpgradeLock(dataDir, () {
  final sep = Platform.pathSeparator;
  final part = _verifiedCopy(dataDir, backup);
  final stamp = (at ?? DateTime.now()).toUtc().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
  final aside = Directory('$dataDir${sep}backups${sep}replaced-$stamp')..createSync(recursive: true);
  // Fold the log into the old file, so an interrupted swap cannot separate them.
  try {
    final old = sqlite3.open('$dataDir${sep}creator.sqlite');
    try {
      old.execute('PRAGMA wal_checkpoint(TRUNCATE)');
    } finally {
      old.dispose();
    }
  } on SqliteException {
    // Unreadable data is still set aside as it is.
  }
  // From here on, finishRestore completes the swap if the app closes midway.
  part.renameSync('$dataDir$sep$_restored');
  _swap(dataDir, aside);
  return aside;
});

/// Completes a restore that was cut off after its copy was verified.
void finishRestore(String dataDir) {
  final sep = Platform.pathSeparator;
  if (!File('$dataDir$sep$_restored').existsSync()) return;
  withUpgradeLock(dataDir, () {
    final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
    _swap(dataDir, Directory('$dataDir${sep}backups${sep}replaced-$stamp')..createSync(recursive: true));
  });
}

void _swap(String dataDir, Directory aside) {
  final sep = Platform.pathSeparator;
  // The log files belong to the old database and must never meet the new one.
  for (final name in ['creator.sqlite-wal', 'creator.sqlite-shm', 'creator.sqlite']) {
    final old = File('$dataDir$sep$name');
    if (old.existsSync()) old.renameSync('${aside.path}$sep$name');
  }
  File('$dataDir$sep$_restored').renameSync('$dataDir${sep}creator.sqlite');
}
