import 'dart:convert';
import 'dart:io';

import 'secret_vault.dart';
import 'workspace.dart';

/// Export without secrets, erase with a warning, and local comment import.
class Operations {
  static Future<File> exportWorkspace(Workspace ws, String dataDir) async {
    final copy = jsonDecode(jsonEncode(ws.data)) as Map<String, dynamic>;
    copy.remove('sessionMap');
    copy.remove('forgotten');
    // Words the creator removed never leave in an export, wherever they sat.
    ws.scrubForgotten(copy);
    final profile = copy['profile'];
    if (profile is Map) profile.remove('private');
    final privateBits = <String>[
      if (ws.profile['private'] is String)
        ...(ws.profile['private'] as String)
            .split(',')
            .map((s) => s.trim().toLowerCase())
            .where((s) => s.length >= 3),
      for (final m in ws.memoryItems)
        if (m['private'] == true || m['excluded'] == true)
          m['text'].toString().toLowerCase(),
    ];
    bool leaks(String text) {
      final low = text.toLowerCase();
      return privateBits.any((bit) => bit.isNotEmpty && low.contains(bit));
    }
    final memory = copy['memory'];
    if (memory is List) {
      copy['memory'] = memory.where((m) {
        if (m is! Map) return false;
        return m['private'] != true && m['excluded'] != true;
      }).toList();
    }
    final audit = copy['audit'];
    if (audit is List) {
      for (final row in audit) {
        if (row is Map && leaks(row['detail']?.toString() ?? '')) {
          row['detail'] = '[private detail omitted]';
        }
      }
    }
    final threads = copy['threads'];
    if (threads is Map) {
      for (final entry in threads.entries) {
        if (entry.value is! List) continue;
        threads[entry.key] = (entry.value as List).where((m) {
          if (m is! Map) return true;
          // Private notes and exchanges the creator hid stay on this device.
          return m['noRecall'] != true && (m['state'] != 'local' || m['source'] != null);
        }).toList();
      }
    }
    final text = SecretVault.redact(
      const JsonEncoder.withIndent('  ').convert(copy),
    );
    final file = File(
      '$dataDir${Platform.pathSeparator}creator-agent-export-${day(DateTime.now())}.json',
    );
    await file.writeAsString(text);
    ws.recordAudit(
      actor: 'creator',
      action: 'workspace_exported',
      outcome: 'ok',
      detail: file.uri.pathSegments.last,
    );
    ws.save();
    return file;
  }

  static void eraseProject(Workspace ws, String projectId) {
    final p = ws.find(projectId);
    if (p == null) return;
    ws.projects.removeWhere((x) => x['id'] == projectId);
    final threads = ws.data['threads'] as Map;
    threads.removeWhere((key, _) => key.toString().startsWith('$projectId/'));
    ws.tasks.removeWhere((t) => t['project'] == projectId);
    // Drafts, memories, files and plans made for it go too.
    for (final rows in ws.data.values.whereType<List>()) {
      rows.removeWhere((row) => row is Map && row['projectId'] == projectId);
    }
    ws.recordAudit(
      actor: 'creator',
      projectId: projectId,
      action: 'project_erased',
      outcome: 'ok',
      detail: projectId,
    );
    ws.save();
  }

  static void eraseAll(Workspace ws) {
    final fresh = {
      'schema': 2,
      'projects': <Map<String, dynamic>>[],
      'threads': <String, dynamic>{},
      'tasks': <Map<String, dynamic>>[],
      'drafts': <String, dynamic>{},
      'profile': <String, dynamic>{},
      'metrics': <Map<String, dynamic>>[],
      'releases': <Map<String, dynamic>>[],
      'posts': <Map<String, dynamic>>[],
      'history': <Map<String, dynamic>>[],
      'memory': <Map<String, dynamic>>[],
      'approvals': <Map<String, dynamic>>[],
      'ideas': <Map<String, dynamic>>[],
      'accounts': <Map<String, dynamic>>[],
      'publications': <Map<String, dynamic>>[],
      'first': now(),
    };
    ws.data
      ..clear()
      ..addAll(fresh);
    ws.recordAudit(
      actor: 'creator',
      action: 'workspace_erased',
      outcome: 'ok',
      detail: 'Owner erased local workspace data.',
    );
    ws.save();
  }

  static int importComments(Workspace ws, String raw, {String channel = 'YouTube'}) {
    var added = 0;
    for (final line in raw.split(RegExp(r'\r?\n'))) {
      // An optional "@name:" keeps one viewer's repeats from looking like many.
      final named = RegExp(r'^\s*(@[^\s:]{1,60})\s*:\s*(.+)$').firstMatch(line);
      final viewer = named?.group(1)!.toLowerCase();
      final text = clean(named?.group(2) ?? line);
      if (text.length < 8) continue;
      final dup = ws.feedbackItems.any(
        (f) =>
            f['channel'] == channel &&
            f['viewer'] == viewer &&
            clean(f['text'].toString()).toLowerCase() == text.toLowerCase(),
      );
      if (dup) continue;
      ws.feedbackItems.insert(0, {
        'id': id(),
        'channel': channel,
        'kind': 'comment',
        'text': text,
        'viewer': ?viewer,
        'date': day(DateTime.now()),
        'status': 'open',
        'source': 'import',
        'at': now(),
      });
      added++;
    }
    if (added > 0) ws.save();
    return added;
  }
}
