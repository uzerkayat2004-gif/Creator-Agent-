import 'dart:io';

import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/run_store.dart';
import 'package:creator_agent/engine/upgrade_backup.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('erase-'));
  tearDown(() => dir.deleteSync(recursive: true));

  /// Data from before the upgrade, holding one note.
  void oldData(String note) {
    final db = sqlite3.open('${dir.path}/creator.sqlite');
    final ws = Workspace(db);
    ws.saveMemory(category: 'preference', text: note, source: 'creator');
    ws.save();
    db.execute('PRAGMA user_version=0');
    ws.dispose();
  }

  bool onDisk(String text) => dir
      .listSync(recursive: true)
      .whereType<File>()
      .any((f) => String.fromCharCodes(f.readAsBytesSync()).contains(text));

  test('Erasing removes the project or everything, including history and backups', () async {
    oldData('Zebra launch plan');
    final ws = Workspace.disk(dir.path);
    final ctrl = AgentController(workspace: ws, dataDir: dir.path, autoStart: false);
    final a = '${ws.create('Alpha', 'Posts', 1)['id']}', b = '${ws.create('Beta', 'Posts', 1)['id']}';
    for (final p in [a, b]) {
      ws.saveMemory(category: 'preference', text: 'Quokka note $p', source: 'creator', projectId: p);
      final run = ctrl.runs.accept(requestId: 'r$p', thread: '$p/1', role: 'creator-manager', source: 'chat');
      ctrl.runs.move(run.id, RunState.running);
      ctrl.runs.note(run.id, 'skills', 'Quokka step $p');
    }
    ws.save();

    await ctrl.erase(a);
    expect(ws.find(a), isNull);
    expect(ws.memoryItems.where((m) => m['projectId'] == a), isEmpty);
    expect(ws.memoryItems.where((m) => m['projectId'] == b), hasLength(1));
    expect(ws.db.select('SELECT thread FROM engine_runs').map((r) => r['thread']), ['$b/1']);
    expect(onDisk('Quokka step $a'), isFalse);
    expect(restorePoints(dir.path), hasLength(1));

    prepareRestore(dir.path, restorePoints(dir.path).single);
    await ctrl.erase();
    expect(restorePoints(dir.path), isEmpty);
    expect(onDisk('Quokka'), isFalse);
    expect(onDisk('Zebra'), isFalse);
    ctrl.dispose();
    ws.dispose();
    final reopened = Workspace.disk(dir.path);
    expect(reopened.memoryItems, isEmpty);
    reopened.dispose();
  });

  test('A restore chosen in the app takes effect at the next start', () {
    oldData('Old note');
    final ws = Workspace.disk(dir.path)..saveMemory(category: 'preference', text: 'New note', source: 'creator');
    ws.save();
    prepareRestore(dir.path, restorePoints(dir.path).single);
    expect(ws.memoryItems, hasLength(2), reason: 'the open workspace is not touched');
    ws.dispose();
    final after = Workspace.disk(dir.path);
    expect(after.memoryItems.single['text'], 'Old note');
    after.dispose();
    expect(onDisk('New note'), isTrue, reason: 'the replaced data is set aside');
  });

  testWidgets('Unreadable data offers the last backup', (t) async {
    oldData('Old note');
    Workspace.disk(dir.path).dispose();
    File('${dir.path}/creator.sqlite').writeAsStringSync('not a database');
    var restored = false;
    await t.pumpWidget(StorageProblem('Unreadable', dataDir: dir.path, onRestored: () => restored = true));
    await t.pumpAndSettle();
    await t.tap(find.byType(FilledButton));
    await t.pump();
    expect(restored, isTrue);
    final ws = Workspace.disk(dir.path);
    expect(ws.memoryItems.single['text'], 'Old note');
    ws.dispose();
  });
}
