import 'dart:io';

import 'package:creator_agent/data/shared_folder.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

/// BOX-04, through the same tool gate the agents use.
void main() {
  late Directory dir, home, mine, other;
  late Workspace ws;
  late CreatorBridgeServer host;
  late SharedFolder shared;
  late Data a, b;
  final s = Platform.pathSeparator;

  setUp(() {
    // Not the temp folder: on Windows that is app data, which cannot be shared.
    dir = (Directory('build')..createSync()).createTempSync('shared-');
    home = Directory('${dir.path}${s}app')..createSync();
    mine = Directory('${dir.path}${s}Rome')..createSync();
    other = Directory('${dir.path}${s}Rome private')..createSync();
    File('${mine.path}${s}notes.md').writeAsStringSync('Original words');
    File('${mine.path}$s.env').writeAsStringSync('TOKEN=1');
    File('${other.path}${s}tax.md').writeAsStringSync('Not shared');
    ws = Workspace(sqlite3.openInMemory());
    a = ws.create('Alpha', 'Posts', 1);
    b = ws.create('Beta', 'Posts', 1);
    for (final p in [a, b]) {
      p['team'] = [for (var i = 0; i < roleAgentIds.length; i++) i];
    }
    host = CreatorBridgeServer(workspace: ws, dataDir: home.path, toolkit: CreatorToolkit(dataDir: home.path));
    shared = SharedFolder(ws, dataDir: home.path);
  });
  tearDown(() {
    ws.dispose();
    dir.deleteSync(recursive: true);
  });

  Future<Map> call(Data project, String tool, [Map<String, dynamic> args = const {}]) =>
      host.dispatch(tool, args, {'sessionKey': ws.sessionKeyFor('${project['id']}/0')});

  test('BOX-04 one folder is shared, a copy is edited, and stopping blocks the next read', () async {
    expect((await call(a, 'ca_list_shared_folder'))['needsUser'], isTrue);
    expect(shared.share(a, mine.path), isNull);

    final listed = await call(a, 'ca_list_shared_folder');
    expect([for (final f in listed['files']) f['file']], ['notes.md']);
    final copy = await call(a, 'ca_copy_shared_file', {'file': 'notes.md'});
    expect(copy['ok'], isTrue, reason: '$copy');
    expect(
      (await call(a, 'ca_write_project_file', {'relativePath': copy['relativePath'], 'content': 'Changed'}))['ok'],
      isTrue,
    );
    expect(File('${mine.path}${s}notes.md').readAsStringSync(), 'Original words');
    expect(File('${copy['path']}').readAsStringSync(), 'Changed');

    // A second copy never replaces work already done on the first.
    expect((await call(a, 'ca_copy_shared_file', {'file': 'notes.md'}))['relativePath'], 'shared/notes-2.md');
    expect(File('${copy['path']}').readAsStringSync(), 'Changed');

    shared.stop(a);
    for (final (tool, args) in [
      ('ca_list_shared_folder', <String, dynamic>{}),
      ('ca_copy_shared_file', {'file': 'notes.md'}),
    ]) {
      final refused = await call(a, tool, args);
      expect(refused['ok'], isFalse);
      expect(refused['error'], contains('needs permission'));
    }
  });

  test('BOX-04 other folders, private files and other projects stay out of reach', () async {
    shared.share(a, mine.path);
    for (final file in ['../Rome private/tax.md', '${other.absolute.path}${s}tax.md', '.env', 'notes.md:x']) {
      expect((await call(a, 'ca_copy_shared_file', {'file': file}))['ok'], isFalse, reason: file);
    }
    expect((await call(b, 'ca_list_shared_folder'))['needsUser'], isTrue);
    expect((await call(b, 'ca_list_shared_folder', {'projectId': a['id']}))['ok'], isFalse);
  });

  test('BOX-04 a link inside the folder does not lead out of it', () async {
    Link('${mine.path}${s}out').createSync(other.absolute.path);
    shared.share(a, mine.path);
    expect((await call(a, 'ca_list_shared_folder'))['folders'], isEmpty);
    expect((await call(a, 'ca_copy_shared_file', {'file': 'out/tax.md'}))['ok'], isFalse);
  }, skip: Platform.isWindows ? 'Links need extra rights on Windows' : null);

  test('BOX-04 a link to a private file does not hand it over', () async {
    Link('${mine.path}${s}public.md').createSync('${mine.absolute.path}$s.env');
    shared.share(a, mine.path);
    expect((await call(a, 'ca_copy_shared_file', {'file': 'public.md'}))['ok'], isFalse);
  }, skip: Platform.isWindows ? 'Links need extra rights on Windows' : null);

  test('BOX-04 a whole disk, user folder or the app data cannot be shared', () {
    final user = Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME']!;
    for (final path in [Platform.isWindows ? r'C:\' : '/', user, home.path, dir.path]) {
      expect(shared.share(a, path), isNotNull, reason: path);
    }
    expect(shared.of(a), isNull);
  });
}
