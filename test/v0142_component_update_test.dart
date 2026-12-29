import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/platform/app_version.dart';
import 'package:creator_agent/platform/component_update.dart';
import 'package:creator_agent/platform/runtime_paths.dart';
import 'package:creator_agent/platform/update_service.dart';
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
    Directory('${runtime.path}/python').createSync();
    File('${runtime.path}/python/python.exe').writeAsStringSync('node-keep');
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
    expect(File('${runtime.path}/python/python.exe').readAsStringSync(), 'node-keep');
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
    Directory('${oldRuntime.path}/python').createSync();
    File('${oldRuntime.path}/python/python.exe').writeAsStringSync('old-node');

    final stagedApp = Directory('${dir.path}/staged-app')..createSync();
    File('${stagedApp.path}/Creator Agent.exe').writeAsStringSync('new');
    final stagedRuntime = Directory('${dir.path}/staged-runtime')..createSync();
    Directory('${stagedRuntime.path}/python').createSync();
    File('${stagedRuntime.path}/python/python.exe').writeAsStringSync('new-node');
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
      File('${install.path}/runtime-ffffffffffff/python/python.exe').readAsStringSync(),
      'new-node',
    );
    expect(File('${oldRuntime.path}/python/python.exe').readAsStringSync(), 'old-node');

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

  test('release-windows never combines /win32res and /win32icon', () {
    final script = File('tool/release-windows.ps1').readAsStringSync();
    expect(script, contains("/win32res:"));
    expect(script, contains("/win32icon:"));
    expect(
      script,
      contains(
        "\$resourceFlags = @(if (\$res) { '/win32res:' + \$res } else { '/win32icon:windows\\runner\\resources\\app_icon.ico' })",
      ),
    );
    expect(
      script.contains("if (\$res) { \$flags = @('/win32res:' + \$res) + \$flags }"),
      isFalse,
    );
    expect(
      script.contains("if (\$res) { \$launcherArgs = @('/win32res:' + \$res) + \$launcherArgs }"),
      isFalse,
    );
    expect(
      script.contains("if (\$res) { \$updateArgs = @('/win32res:' + \$res) + \$updateArgs }"),
      isFalse,
    );
    for (final line in script.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.startsWith('#')) continue;
      if (!trimmed.contains('/win32res') || !trimmed.contains('/win32icon')) {
        continue;
      }
      expect(
        trimmed,
        contains('if (\$res)'),
        reason: ' /win32res and /win32icon may appear only in the exclusive fallback: $trimmed',
      );
      expect(trimmed, contains('else'));
    }
  });

  test('desktop and fallback resources match the displayed build', () {
    final label = '$creatorAgentVersion+$creatorAgentBuild';
    final fileVersion = '$creatorAgentVersion.$creatorAgentBuild';
    expect(creatorAgentVersionLabel, label);
    expect(RuntimePaths.engineEnvironment()['CREATOR_AGENT_VERSION'], label);
    expect(File('pubspec.yaml').readAsLinesSync(), contains('version: $label'));
    for (final name in ['WindowsHost', 'StableLauncher', 'WindowsSetup', 'WindowsUpdate']) {
      final source = File('tool/$name.cs').readAsStringSync();
      expect(source, contains('AssemblyFileVersion("$fileVersion")'), reason: name);
      expect(source, contains('AssemblyInformationalVersion("$label")'), reason: name);
    }
    final rc = File('tool/windows-version.rc').readAsStringSync();
    final bytes = File('tool/windows-version.res').readAsBytesSync();
    final resource = String.fromCharCodes(bytes.buffer.asUint16List());
    for (final version in [fileVersion, label]) {
      expect(rc, contains('"$version"'));
      expect(resource, contains('$version\u0000'));
    }
  });

  test('windows-version.rc and .res include the app icon and VERSIONINFO', () {
    final rc = File('tool/windows-version.rc').readAsStringSync();
    expect(rc, contains('app_icon.ico'));
    expect(File('windows/runner/resources/app_icon.ico').existsSync(), isTrue);

    final data = File('tool/windows-version.res').readAsBytesSync();
    final types = _resOrdinalTypes(data);
    expect(types, contains(3), reason: 'RT_ICON');
    expect(types, contains(14), reason: 'RT_GROUP_ICON');
    expect(types, contains(16), reason: 'RT_VERSION');
  });

  test('the app ships without a separate AI server', () {
    for (final entity in Directory('tool').listSync().whereType<File>()) {
      if (!RegExp(r'\.(ps1|cs)$').hasMatch(entity.path)) continue;
      final text = entity.readAsStringSync().toLowerCase();
      expect(text.contains('openclaw') || text.contains('node.exe'), isFalse, reason: entity.path);
    }
  });

  test('setup and update overwrite hidden current.txt', () {
    for (final path in ['tool/WindowsSetup.cs', 'tool/WindowsUpdate.cs']) {
      final source = File(path).readAsStringSync();
      expect(source, contains('WriteHiddenFile'));
      expect(source, contains('FileAttributes.Normal'));
      expect(source, contains('File.SetAttributes(path, FileAttributes.Hidden)'));
      expect(source.contains('File.WriteAllText(CurrentFile'), isFalse);
      expect(source.contains('File.WriteAllText(currentFile'), isFalse);
      expect(source.contains('File.WriteAllText(RuntimeFile'), isFalse);
      expect(source.contains('File.WriteAllText(runtimeFile'), isFalse);
    }
  });

  test('Models dialog cancels provider status timers on dispose', () {
    final panel = File('lib/ui/google_panel.dart').readAsStringSync();
    expect(panel, contains('widget.backend.cancelPending()'));
    final accounts = File('lib/engine/accounts.dart').readAsStringSync();
    expect(accounts, contains('void cancelPending()'));
    expect(accounts, contains('_exitWithin'));
    final dialogTest = File('test/local_engine_dialog_test.dart').readAsStringSync();
    expect(dialogTest, contains('class _QuietBackend'));
    expect(dialogTest, contains('await tester.pump();'));
  });

  test('WindowsUpdate refreshes DisplayVersion and copies Uninstall.exe.config', () {
    final source = File('tool/WindowsUpdate.cs').readAsStringSync();
    expect(source, contains('DisplayVersion'));
    expect(source, contains('EstimatedSize'));
    expect(
      source,
      contains(r'Software\Microsoft\Windows\CurrentVersion\Uninstall\CreatorAgent'),
    );
    expect(source, contains('Uninstall.exe.config'));
    expect(source, contains('RefreshInstallMetadata'));
    expect(source, contains('PruneOldRuntimes'));
    expect(source, contains('docs'));
  });
}

Set<int> _resOrdinalTypes(List<int> data) {
  final types = <int>{};
  var i = 0;
  while (i + 8 <= data.length) {
    final dataSize = data[i] | (data[i + 1] << 8) | (data[i + 2] << 16) | (data[i + 3] << 24);
    final headerSize = data[i + 4] | (data[i + 5] << 8) | (data[i + 6] << 16) | (data[i + 7] << 24);
    if (headerSize == 0) break;
    var p = i + 8;
    int readWord() {
      final value = data[p] | (data[p + 1] << 8);
      p += 2;
      return value;
    }

    int? readOrdinalOrSkip() {
      if (p + 4 <= data.length && data[p] == 0xff && data[p + 1] == 0xff) {
        p += 2;
        return readWord();
      }
      while (p + 2 <= data.length) {
        final c = readWord();
        if (c == 0) break;
      }
      return null;
    }

    final type = readOrdinalOrSkip();
    readOrdinalOrSkip();
    if (type != null && type != 0) types.add(type);
    i += headerSize + dataSize;
    if (i % 4 != 0) i += 4 - (i % 4);
  }
  return types;
}
