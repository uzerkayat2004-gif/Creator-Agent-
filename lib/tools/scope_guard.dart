import 'dart:io';

import '../data/workspace.dart';
import 'browser_service.dart';
import 'creator_toolkit.dart';
import 'tool_caller.dart';

/// One answer, for every route, to "may this chat see or change this record?".
///
/// The caller comes from saved chats only ([ToolCaller]). The target is the
/// stored record, never the id, name or project a request claims for it.
class ScopeGuard {
  const ScopeGuard(this.workspace, {this.dataDir});
  final Workspace workspace;
  final String? dataDir;

  /// The project a stored record belongs to. Tasks use `project`, the rest
  /// `projectId`. Null means it belongs to Main Chat.
  static String? projectOf(Map record) {
    final id = record['projectId'] ?? record['project'];
    return id == null || '$id'.isEmpty ? null : '$id';
  }

  bool isArchived(String? projectId) => workspace.find(projectId)?['closed'] == true;

  /// Main Chat sees every record. A project role sees its own project's
  /// records only: a record without a project is Main Chat's, not everyone's.
  bool sees(ToolCaller who, String? projectId) => who.isManager || projectId != null && projectId == who.projectId;

  /// Seeing a record and its project being open. Archived stays read-only for
  /// its own roles and for Main Chat until the creator reopens it.
  bool changes(ToolCaller who, String? projectId) => sees(who, projectId) && !isArchived(projectId);

  bool seesRecord(ToolCaller who, Map record) => sees(who, projectOf(record));
  bool changesRecord(ToolCaller who, Map record) => changes(who, projectOf(record));

  /// The stored record with this id that [who] may see, or null. A record of
  /// another project and one that does not exist give the same answer.
  Data? visible(ToolCaller who, Iterable<Data> records, Object? id) {
    if (id == null) return null;
    final found = records.where((r) => r['id'] == id).firstOrNull;
    return found != null && seesRecord(who, found) ? found : null;
  }

  /// Where a record sits, for a reader that may compare projects.
  String marker(String? projectId) {
    if (projectId == null) return 'global';
    final p = workspace.find(projectId);
    if (p == null) return 'unassigned';
    return p['closed'] == true ? 'archived' : 'project';
  }

  /// The project a tool call names, by id first, then by name among the
  /// projects the caller may see. `(null, false)` when it names none.
  ({Data? project, bool named}) target(ToolCaller who, String tool, Map args) {
    final pathProject = _projectForPath(args);
    if (pathProject != null) return (project: pathProject, named: true);
    final id = args['projectId']?.toString().trim() ?? '';
    if (id.isNotEmpty) return (project: workspace.find(id), named: true);
    // ca_create_project's name is the new project's, not a target.
    final name = (args['projectName'] ?? (tool == 'ca_create_project' ? null : args['name']))
            ?.toString()
            .trim()
            .toLowerCase() ??
        '';
    if (who.projectId != null) return (project: workspace.find(who.projectId), named: false);
    if (name.isEmpty) return (project: null, named: false);
    final byName = workspace.projects.where((p) => '${p['name']}'.toLowerCase() == name).firstOrNull;
    return (project: byName, named: true);
  }

  Data? _projectForPath(Object? value) {
    final root = dataDir;
    if (root == null) return null;
    for (final path in _pathValues(value)) {
      try {
        final resolvedPath = _normalPath(File(path).resolveSymbolicLinksSync());
        for (final project in workspace.projects) {
          final id = project['id']?.toString();
          if (id == null) continue;
          final safe = id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
          final output = Directory(
            '$root${Platform.pathSeparator}Outputs${Platform.pathSeparator}$safe',
          );
          if (!output.existsSync()) continue;
          final outputPath = _normalPath(output.resolveSymbolicLinksSync());
          if (resolvedPath.startsWith('$outputPath${Platform.pathSeparator}')) {
            return project;
          }
        }
      } on FileSystemException {
        continue;
      }
    }
    return null;
  }

  Iterable<String> _pathValues(Object? value, [bool isPath = false]) sync* {
    if (value is Map) {
      for (final entry in value.entries) {
        final key = '${entry.key}'.toLowerCase();
        yield* _pathValues(
          entry.value,
          key == 'file' || key == 'path' || key.endsWith('path'),
        );
      }
    } else if (value is List) {
      for (final item in value) {
        yield* _pathValues(item, isPath);
      }
    } else if (isPath && value is String) {
      yield value;
    }
  }

  String _normalPath(String path) =>
      Platform.isWindows ? path.toLowerCase() : path;
}

/// Runs the toolkit for one tool call and asks again, once the wait is over,
/// whether the call is still allowed. A project archived, a role removed or a
/// chat that no longer exists turns the late result into a refusal, so nothing
/// is recorded from it.
class RecheckedToolkit {
  RecheckedToolkit(this._inner, this._refusalNow);
  final CreatorToolkit _inner;
  final Map<String, dynamic>? Function() _refusalNow;

  String get dataDir => _inner.dataDir;
  Directory outputDirFor(String? projectId) => _inner.outputDirFor(projectId);
  Future<Map<String, dynamic>> probeCapabilities({bool force = false}) => _inner.probeCapabilities(force: force);

  Future<Map<String, dynamic>> invoke(
    String command,
    Map<String, dynamic> args, {
    String? projectId,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    final result = await _inner.invoke(command, args, projectId: projectId, timeout: timeout);
    return _late(_refusalNow(), result);
  }
}

/// The same recheck for the agent browser.
class RecheckedBrowser {
  RecheckedBrowser(this._inner, this._refusalNow);
  final BrowserServiceClient _inner;
  final Map<String, dynamic>? Function() _refusalNow;

  Future<Map<String, dynamic>> call(
    Map<String, dynamic> payload, {
    bool allowLazyStart = true,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final result = await _inner.call(payload, allowLazyStart: allowLazyStart, timeout: timeout);
    return _late(_refusalNow(), result);
  }
}

Map<String, dynamic> _late(Map<String, dynamic>? refusal, Map<String, dynamic> result) => refusal == null
    ? result
    : {
        ...refusal,
        'ok': false,
        'stop': true,
        'lateResultDiscarded': true,
      };
