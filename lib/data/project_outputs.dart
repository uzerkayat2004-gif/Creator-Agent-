import 'dart:io';

import 'workspace.dart';
import 'workspace_contracts.dart';

typedef ProjectFileReader = Future<List<ProjectOutputFile>> Function(Directory);

class ProjectOutputFile {
  const ProjectOutputFile(this.path, this.size, this.modified);
  final String path;
  final int size;
  final DateTime modified;
}

Future<List<ProjectOutputFile>> readProjectFiles(Directory root) =>
    _readFiles(root);

Future<List<ProjectOutputFile>> readItemFiles(
  Directory workspaceOutputRoot,
  String itemId,
) async {
  final root = Directory(
    WorkspaceContractCompat.itemOutputDir(workspaceOutputRoot.path, itemId),
  );
  bool allowed(String path) => WorkspaceContractCompat.isCanonicalItemPath(
    workspaceOutputRoot.path,
    itemId,
    path,
  );
  return allowed(root.path) ? _readFiles(root, allowed: allowed) : const [];
}

Future<List<ProjectOutputFile>> _readFiles(
  Directory root, {
  bool Function(String)? allowed,
}) async {
  if (!await root.exists()) return const [];
  final files = <ProjectOutputFile>[];
  await for (final entry in root.list(recursive: true, followLinks: false)) {
    if (entry is! File || allowed?.call(entry.path) == false) continue;
    final stat = await entry.stat();
    if (stat.type == FileSystemEntityType.file) {
      files.add(ProjectOutputFile(entry.path, stat.size, stat.modified));
    }
  }
  files.sort((a, b) => b.modified.compareTo(a.modified));
  return files.take(35).toList(growable: false);
}

class ProjectVisualOutputs {
  const ProjectVisualOutputs(this.image, this.video);
  final Data? image;
  final Data? video;
}

final _images = RegExp(r'\.(png|jpg|jpeg|webp)$', caseSensitive: false);
final _videos = RegExp(r'\.(mp4|mov|webm|mkv)$', caseSensitive: false);

Future<ProjectVisualOutputs> findProjectVisualOutputs(
  List<Data> outputs,
) async {
  Data? image;
  Data? video;
  for (final output in outputs) {
    final path = output['path']?.toString();
    if (path == null) continue;
    if (image == null && _images.hasMatch(path) && await File(path).exists()) {
      image = output;
    } else if (video == null &&
        _videos.hasMatch(path) &&
        await File(path).exists()) {
      video = output;
    }
    if (image != null && video != null) break;
  }
  return ProjectVisualOutputs(image, video);
}
