import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import '../workspace.dart' show contentHash;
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

/// Counts and a fingerprint only, never content.
Map<String, Object>? _describe(Database db) {
  final rows = db.select('SELECT content FROM local_state WHERE id=1');
  if (rows.isEmpty) return null;
  final text = rows.first['content'] as String;
  final Object? data;
  try {
    data = jsonDecode(text);
  } on FormatException {
    throw const UpgradeException('Your saved data could not be read.');
  }
  if (data is! Map) throw const UpgradeException('Your saved data could not be read.');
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
