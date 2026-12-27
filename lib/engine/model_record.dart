import 'dart:convert';
import 'dart:io';

/// What a model has actually done here. A model that is only listed, or whose
/// account is only signed in, stays [untried].
enum ModelProof { untried, answered, usedTools, signedOut, limited, unavailable, failing }

/// Remembers the last real result of each model on this device. It holds times
/// and outcomes only, never messages or account details.
class ModelRecords {
  ModelRecords(this._file);

  final File _file;
  Map<String, Map<String, String>>? _saved;

  Map<String, Map<String, String>> get _all {
    if (_saved != null) return _saved!;
    final out = <String, Map<String, String>>{};
    try {
      (jsonDecode(_file.readAsStringSync()) as Map)
          .forEach((k, v) => out['$k'] = Map<String, String>.from(v as Map));
    } catch (_) {
      // Nothing recorded yet, or unreadable: every model counts as untried.
    }
    return _saved = out;
  }

  ModelProof proof(String model) {
    final r = _all[model];
    if (r == null) return ModelProof.untried;
    final problem = ModelProof.values.asNameMap()[r['problem']];
    if (problem != null) return problem;
    if (r['toolAt'] != null) return ModelProof.usedTools;
    return r['replyAt'] != null ? ModelProof.answered : ModelProof.untried;
  }

  DateTime? lastReply(String model) => DateTime.tryParse(_all[model]?['replyAt'] ?? '');

  void replied(String model) => _write(model, {'replyAt': _now()}, clear: 'problem');
  void usedTool(String model) => _write(model, {'toolAt': _now()});
  void failed(String model, ModelProof why) => _write(model, {'problem': why.name, 'problemAt': _now()});

  /// Drops what the matching models proved, after their account changed:
  /// another account's replies and limits say nothing about this one.
  void forget(bool Function(String model) which) {
    final before = _all.length;
    _all.removeWhere((model, _) => which(model));
    if (_all.length != before) _store();
  }

  static String _now() => DateTime.now().toUtc().toIso8601String();

  void _write(String model, Map<String, String> change, {String? clear}) {
    final row = _all[model] ??= {};
    if (clear != null) row.remove(clear);
    row.addAll(change);
    _store();
  }

  void _store() {
    try {
      _file.parent.createSync(recursive: true);
      (File('${_file.path}.tmp')..writeAsStringSync(jsonEncode(_all), flush: true)).renameSync(_file.path);
    } on FileSystemException {
      // The record is a convenience. A reply must not fail because of it.
    }
  }
}
