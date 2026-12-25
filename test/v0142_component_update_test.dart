import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/component_update.dart';
import 'package:creator_agent/update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('creator-comp-');
  });
  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  const manifestJson = '''
{
  "version": "0.14.3",
  "build": 23,
  "app": {
    "file": "Creator-Agent-App-0.14.3.zip",
    "sha256": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    "size": 24000000,
    "runtimeHash": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  },
  "runtime": {
    "hash": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
    "shortHash": "bbbbbbbbbbbb",
    "file": "Creator-Agent-Runtime-bbbbbbbbbbbb.zip",
    "sha256": "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc",
    "size": 900000000
  },
  "installer": {
    "file": "Creator-Agent-Setup.exe",
    "sha256": "dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd",
    "size": 30000000
  }
}
''';

  test('parses the update manifest and rejects incomplete JSON', () {
    final manifest = UpdateManifest.parse(manifestJson);
    expect(manifest.version, '0.14.3');
    expect(manifest.build, 23);
    expect(manifest.app.file, 'Creator-Agent-App-0.14.3.zip');
    expect(manifest.app.size, 24000000);
    expect(manifest.requiredRuntimeHash, startsWith('bbbbbbbbbbbb'));
    expect(manifest.runtime.file, 'Creator-Agent-Runtime-bbbbbbbbbbbb.zip');
    expect(manifest.installer?.file, 'Creator-Agent-Setup.exe');
    expect(
      () => UpdateManifest.parse('{"version":"0.14.3"}'),
      throwsFormatException,
    );
    expect(() => UpdateManifest.parse('[]'), throwsFormatException);
  });

  test('selects the app zip only when the installed runtime hash matches', () {
    final manifest = UpdateManifest.parse(manifestJson);
    final same = selectUpdateComponents(
      manifest: manifest,
      installedRuntimeHash: manifest.requiredRuntimeHash,
    );
    expect(same.downloadApp, isTrue);
    expect(same.downloadRuntime, isFalse);
    expect(same.totalBytes, 24000000);

    final shortMatch = selectUpdateComponents(
      manifest: manifest,
      installedRuntimeHash: 'bbbbbbbbbbbb',
    );
    expect(shortMatch.downloadRuntime, isFalse);

    final changed = selectUpdateComponents(
      manifest: manifest,
      installedRuntimeHash: 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee',
    );
    expect(changed.downloadRuntime, isTrue);
    expect(changed.totalBytes, 24000000 + 900000000);

    final missing = selectUpdateComponents(
      manifest: manifest,
      installedRuntimeHash: '',
    );
    expect(missing.downloadRuntime, isTrue);
    expect(formatByteSize(24000000), '22.9 MB');
  });

  test('app swap leaves an unchanged runtime folder in place', () {
    final install = Directory('${dir.path}/install')..createSync();
    File('${install.path}/current.txt').writeAsStringSync('0.14.2');
    File('${install.path}/runtime.txt').writeAsStringSync(
      'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
    );
    final oldApp = Directory('${install.path}/app-0.14.2')..createSync();
    File('${oldApp.path}/Creator Agent.exe').writeAsStringSync('old');
    final runtime = Directory('${install.path}/runtime-bbbbbbbbbbbb')
      ..createSync();
    Directory('${runtime.path}/runtime').createSync();
    File('${runtime.path}/runtime/node.exe').writeAsStringSync('node-keep');
    File('${runtime.path}/marker.txt').writeAsStringSync('keep-me');

    final staged = Directory('${dir.path}/staged-app')..createSync();
    File('${staged.path}/Creator Agent.exe').writeAsStringSync('new');
    Directory('${staged.path}/data').createSync();
    File('${staged.path}/data/runtime-ref.json').writeAsStringSync(
      jsonEncode({'hash': 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'}),
    );

    final result = applyComponentSwap(
      installBase: install,
      newVersion: '0.14.3',
      stagedApp: staged,
      runtimeHash: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
    );
    expect(result.ok, isTrue);
    expect(File('${install.path}/current.txt').readAsStringSync(), '0.14.3');
    expect(File('${install.path}/app-0.14.3/Creator Agent.exe').readAsStringSync(), 'new');
    expect(Directory('${install.path}/app-0.14.2').existsSync(), isFalse);
    expect(File('${runtime.path}/marker.txt').readAsStringSync(), 'keep-me');
    expect(File('${runtime.path}/runtime/node.exe').readAsStringSync(), 'node-keep');
    expect(Directory('${install.path}/~new').existsSync(), isFalse);
    expect(Directory('${install.path}/~old').existsSync(), isFalse);
  });

  test('runtime swap installs a new hash and rolls back an incomplete app', () {
    final install = Directory('${dir.path}/install')..createSync();
    File('${install.path}/current.txt').writeAsStringSync('0.14.2');
    File('${install.path}/runtime.txt').writeAsStringSync('oldhasholdha');
    final oldApp = Directory('${install.path}/app-0.14.2')..createSync();
    File('${oldApp.path}/Creator Agent.exe').writeAsStringSync('old');
    final oldRuntime = Directory('${install.path}/runtime-oldhasholdha')
      ..createSync();
    Directory('${oldRuntime.path}/runtime').createSync();
    File('${oldRuntime.path}/runtime/node.exe').writeAsStringSync('old-node');

    final stagedApp = Directory('${dir.path}/staged-app')..createSync();
    File('${stagedApp.path}/Creator Agent.exe').writeAsStringSync('new');
    final stagedRuntime = Directory('${dir.path}/staged-runtime')..createSync();
    Directory('${stagedRuntime.path}/runtime').createSync();
    File('${stagedRuntime.path}/runtime/node.exe').writeAsStringSync('new-node');
    File('${stagedRuntime.path}/MANIFEST.json').writeAsStringSync('{}');

    final swapped = applyComponentSwap(
      installBase: install,
      newVersion: '0.14.3',
      stagedApp: stagedApp,
      stagedRuntime: stagedRuntime,
      runtimeHash: 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff',
    );
    expect(swapped.ok, isTrue);
    expect(
      File('${install.path}/runtime-ffffffffffff/runtime/node.exe').readAsStringSync(),
      'new-node',
    );
    expect(File('${oldRuntime.path}/runtime/node.exe').readAsStringSync(), 'old-node');

    final broken = Directory('${dir.path}/broken-app')..createSync();
    File('${broken.path}/readme.txt').writeAsStringSync('no exe');
    final failed = applyComponentSwap(
      installBase: install,
      newVersion: '0.14.4',
      stagedApp: broken,
      runtimeHash: 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff',
    );
    expect(failed.ok, isFalse);
    expect(failed.error, contains('Incomplete'));
    expect(File('${install.path}/current.txt').readAsStringSync(), '0.14.3');
    expect(File('${install.path}/app-0.14.3/Creator Agent.exe').readAsStringSync(), 'new');
  });

  test('component updates still refuse to install without a click', () async {
    final updates = UpdateService();
    updates.phase = UpdatePhase.ready;
    updates.downloadedPath = '${dir.path}/Creator-Agent-App-0.14.3.zip';
    updates.manifest = UpdateManifest.parse(manifestJson);
    final blocked = await updates.installAfterConfirm(userClicked: false);
    expect(blocked, UpdatePhase.ready);
    expect(updates.error, contains('click Install'));
  });
}
