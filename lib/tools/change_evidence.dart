import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../data/shared_folder.dart';
import '../data/workspace.dart';
import 'creator_toolkit.dart';

/// What a change is expected to leave on disk, worked out before it runs, or
/// null when nothing local can prove it.
Map<String, dynamic>? changeIntent(
  String tool,
  Map<String, dynamic> args, {
  required Workspace workspace,
  required CreatorToolkit toolkit,
  required String? scopedProjectId,
}) {
  String? projectId() {
    final requested = args['projectId']?.toString().trim();
    if (requested != null && workspace.find(requested) != null)
      return requested;
    return scopedProjectId;
  }

  if (tool == 'ca_write_project_file') {
    final relativePath = args['relativePath']?.toString() ?? '';
    final path = [
      toolkit.outputDirFor(projectId()).path,
      relativePath.replaceAll(RegExp(r'[/\\]'), Platform.pathSeparator),
    ].join(Platform.pathSeparator);
    final content = (args['content']?.toString() ?? '').replaceAll(
      '\r\n',
      '\n',
    );
    return {
      'path': path,
      'sha': sha256.convert(utf8.encode(content)).toString(),
    };
  }

  if (tool == 'ca_copy_shared_file') {
    final owner = args['projectId'] == null && scopedProjectId != null
        ? workspace.find(scopedProjectId)
        : workspace.find(args['projectId'] as String?);
    if (owner == null) return null;
    final source = SharedFolder(
      workspace,
      dataDir: toolkit.dataDir,
    ).sourceFile(owner, args['file']?.toString() ?? '');
    if (source == null) return null;
    final dir =
        '${toolkit.outputDirFor('${owner['id']}').path}${Platform.pathSeparator}shared';
    final folder = Directory(dir);
    final before = folder.existsSync()
        ? [
            for (final entry in folder.listSync(followLinks: false))
              if (entry is File) entry.path.split(RegExp(r'[\\/]')).last,
          ]
        : <String>[];
    return {
      'dir': dir,
      'sha': sha256.convert(File(source).readAsBytesSync()).toString(),
      'before': before,
    };
  }

  return null;
}

/// true = the change is on disk, false = it is not, null = cannot tell.
bool? changeEvidence(String tool, Map<String, dynamic> intent) {
  if (tool == 'ca_write_project_file') {
    final path = intent['path'];
    final sha = intent['sha'];
    if (path is! String || sha is! String) return null;
    try {
      final file = File(path);
      if (!file.existsSync()) return false;
      final content = file.readAsStringSync().replaceAll('\r\n', '\n');
      return sha256.convert(utf8.encode(content)).toString() == sha;
    } on FileSystemException {
      return false;
    } on FormatException {
      return false;
    }
  }

  if (tool == 'ca_copy_shared_file') {
    final path = intent['dir'];
    final sha = intent['sha'];
    final before = intent['before'];
    if (path is! String || sha is! String || before is! List) return null;
    try {
      final folder = Directory(path);
      if (!folder.existsSync()) return false;
      final prior = before.whereType<String>().toSet();
      var foundNew = false;
      for (final entry in folder.listSync(followLinks: false)) {
        if (entry is! File) continue;
        final name = entry.path.split(RegExp(r'[\\/]')).last;
        if (prior.contains(name)) continue;
        foundNew = true;
        if (sha256.convert(entry.readAsBytesSync()).toString() == sha)
          return true;
      }
      return foundNew ? null : false;
    } on FileSystemException {
      return null;
    }
  }

  return null;
}
