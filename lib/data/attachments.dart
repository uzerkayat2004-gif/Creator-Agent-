import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../platform/runtime_paths.dart';
import '../tools/creator_toolkit.dart';
import 'workspace.dart';

/// Composer attachments. Files stay on this device. PDF text is extracted
/// locally when the toolkit can read it.
class AttachmentService {
  AttachmentService({required this.dataDir, this.toolkit});

  final String dataDir;
  final CreatorToolkit? toolkit;

  Future<String?> pickPath() async {
    if (Platform.isWindows) {
      final script = r'''
Add-Type -AssemblyName System.Windows.Forms
$d = New-Object System.Windows.Forms.OpenFileDialog
$d.Filter = "Notes and media|*.txt;*.md;*.pdf;*.png;*.jpg;*.jpeg;*.webp;*.mp4;*.wav;*.mp3|All files|*.*"
if ($d.ShowDialog() -eq "OK") { $d.FileName }
''';
      final res = await Process.run(
        RuntimePaths.windowsPowerShell,
        ['-NoProfile', '-STA', '-Command', script],
      );
      final path = res.stdout.toString().trim();
      return path.isEmpty ? null : path;
    }
    if (Platform.isAndroid) {
      try {
        return await const MethodChannel('studio.creator/files')
            .invokeMethod<String>('pick');
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  Future<String?> pickFolder() async {
    if (!Platform.isWindows) return null;
    const script = r'''
Add-Type -AssemblyName System.Windows.Forms
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$d = New-Object System.Windows.Forms.FolderBrowserDialog
$d.Description = "Choose the folder to share with this project"
$d.ShowNewFolderButton = $false
if ($d.ShowDialog() -eq "OK") { $d.SelectedPath }
''';
    final res = await Process.run(
      RuntimePaths.windowsPowerShell,
      ['-NoProfile', '-STA', '-Command', script],
      stdoutEncoding: utf8,
    );
    final path = '${res.stdout}'.trim();
    return path.isEmpty ? null : path;
  }

  Future<Data> ingest(String path, {String? projectId}) async {
    final file = File(path);
    if (!file.existsSync()) {
      return {'ok': false, 'error': 'Attachment not found.'};
    }
    final name = file.uri.pathSegments.isEmpty
        ? file.path
        : file.uri.pathSegments.last;
    final scope = (projectId == null || projectId.isEmpty) ? 'home' : projectId;
    final destDir = Directory(
      '$dataDir${Platform.pathSeparator}Attachments${Platform.pathSeparator}$scope',
    )..createSync(recursive: true);
    final dest = File(
      '${destDir.path}${Platform.pathSeparator}${DateTime.now().millisecondsSinceEpoch}-$name',
    );
    await file.copy(dest.path);
    var extracted = '';
    final lower = name.toLowerCase();
    if (lower.endsWith('.txt') ||
        lower.endsWith('.md') ||
        lower.endsWith('.csv') ||
        lower.endsWith('.srt')) {
      extracted = await dest.readAsString();
    } else if (lower.endsWith('.pdf') && toolkit != null) {
      final res = await toolkit!.invoke(
        'read_pdf',
        {'path': dest.path},
        projectId: projectId,
      );
      extracted = res['text']?.toString() ?? '';
    } else if (RegExp(r'\.(png|jpe?g|webp|gif)$').hasMatch(lower)) {
      extracted = '[Image attached: $name. Describe only what you can verify.]';
    }
    return {
      'ok': true,
      'name': name,
      'path': dest.path,
      'projectId': projectId,
      'bytes': dest.lengthSync(),
      'text': extracted.length > 8000 ? extracted.substring(0, 8000) : extracted,
    };
  }

  List<File> browse({String? projectId}) {
    final scope = (projectId == null || projectId.isEmpty) ? 'home' : projectId;
    final dir = Directory(
      '$dataDir${Platform.pathSeparator}Attachments${Platform.pathSeparator}$scope',
    );
    if (!dir.existsSync()) return [];
    return dir.listSync().whereType<File>().toList();
  }

  static String composePrompt(String draft, Data attachment) {
    final text = attachment['text']?.toString().trim() ?? '';
    final name = attachment['name'] ?? 'file';
    if (text.isEmpty) {
      return '$draft\n\nAttached file: $name (${attachment["path"]}).';
    }
    return '$draft\n\nAttached file: $name\n$text';
  }

}
