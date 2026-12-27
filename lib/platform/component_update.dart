import 'dart:convert';
import 'dart:io';

/// Shared Windows install layout for app and runtime components.
class ComponentLayout {
  ComponentLayout._();

  static const appZipPrefix = 'Creator-Agent-App-';
  static const runtimeZipPrefix = 'Creator-Agent-Runtime-';
  static const manifestAsset = 'Creator-Agent-Update.json';
  static const setupAsset = 'Creator-Agent-Setup.exe';
  static const sumsAsset = 'SHA256SUMS';
  static const runtimeHashLength = 12;

  static String shortHash(String hash) {
    final clean = hash.trim().toLowerCase().replaceAll(RegExp(r'[^0-9a-f]'), '');
    if (clean.length <= runtimeHashLength) return clean;
    return clean.substring(0, runtimeHashLength);
  }

  static String runtimeFolderName(String hash) => 'runtime-${shortHash(hash)}';

  static String appFolderName(String version) => 'app-$version';

  static String join(String a, String b) => '$a${Platform.pathSeparator}$b';

  static String? installBaseFromExe([String? executable]) {
    final exe = executable ?? Platform.resolvedExecutable;
    final dir = File(exe).parent;
    final name = dir.path.split(Platform.pathSeparator).last;
    if (name.startsWith('app-')) return dir.parent.path;
    return null;
  }

  static String? readInstalledRuntimeHash({String? installBase}) {
    final base = installBase ?? installBaseFromExe();
    if (base == null) return null;
    final file = File(join(base, 'runtime.txt'));
    if (!file.existsSync()) return null;
    final hash = file.readAsStringSync().trim().toLowerCase();
    return hash.isEmpty ? null : hash;
  }

  static String? sharedRuntimeDir({String? installBase, String? hash}) {
    final base = installBase ?? installBaseFromExe();
    if (base == null) return null;
    final resolved = hash ?? readInstalledRuntimeHash(installBase: base);
    if (resolved == null || resolved.isEmpty) {
      final ref = _runtimeRefHash();
      if (ref == null) return _singleRuntimeDir(base);
      return join(base, runtimeFolderName(ref));
    }
    return join(base, runtimeFolderName(resolved));
  }

  static String? _runtimeRefHash() {
    try {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      final ref = File(join(join(exeDir, 'data'), 'runtime-ref.json'));
      if (!ref.existsSync()) return null;
      final decoded = jsonDecode(ref.readAsStringSync());
      if (decoded is Map && decoded['hash'] != null) {
        return decoded['hash'].toString();
      }
    } catch (_) {}
    return null;
  }

  static String? _singleRuntimeDir(String base) {
    final dir = Directory(base);
    if (!dir.existsSync()) return null;
    final matches = dir
        .listSync()
        .whereType<Directory>()
        .where((d) => d.path.split(Platform.pathSeparator).last.startsWith('runtime-'))
        .toList();
    if (matches.length == 1) return matches.first.path;
    return null;
  }
}

class UpdateComponent {
  const UpdateComponent({
    required this.file,
    required this.sha256,
    this.size = 0,
    this.url,
    this.runtimeHash,
    this.hash,
    this.shortHash,
  });

  final String file;
  final String sha256;
  final int size;
  final String? url;
  final String? runtimeHash;
  final String? hash;
  final String? shortHash;

  factory UpdateComponent.fromJson(Map<String, dynamic> json) {
    return UpdateComponent(
      file: (json['file'] ?? '').toString(),
      sha256: (json['sha256'] ?? '').toString().toLowerCase(),
      size: _asInt(json['size']),
      url: json['url']?.toString(),
      runtimeHash: json['runtimeHash']?.toString(),
      hash: json['hash']?.toString(),
      shortHash: json['shortHash']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'file': file,
        'sha256': sha256,
        'size': size,
        if (url != null) 'url': url,
        if (runtimeHash != null) 'runtimeHash': runtimeHash,
        if (hash != null) 'hash': hash,
        if (shortHash != null) 'shortHash': shortHash,
      };
}

class UpdateManifest {
  const UpdateManifest({
    required this.version,
    required this.app,
    required this.runtime,
    this.build = 0,
    this.installer,
  });

  final String version;
  final int build;
  final UpdateComponent app;
  final UpdateComponent runtime;
  final UpdateComponent? installer;

  String get requiredRuntimeHash =>
      (app.runtimeHash ?? runtime.hash ?? '').trim().toLowerCase();

  factory UpdateManifest.parse(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Update manifest must be a JSON object.');
    }
    return UpdateManifest.fromJson(Map<String, dynamic>.from(decoded));
  }

  factory UpdateManifest.fromJson(Map<String, dynamic> json) {
    final app = json['app'];
    final runtime = json['runtime'];
    if (app is! Map || runtime is! Map) {
      throw const FormatException('Update manifest is missing app or runtime.');
    }
    final installer = json['installer'];
    return UpdateManifest(
      version: (json['version'] ?? '').toString().replaceFirst(RegExp(r'^v'), ''),
      build: _asInt(json['build']),
      app: UpdateComponent.fromJson(Map<String, dynamic>.from(app)),
      runtime: UpdateComponent.fromJson(Map<String, dynamic>.from(runtime)),
      installer: installer is Map
          ? UpdateComponent.fromJson(Map<String, dynamic>.from(installer))
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'version': version,
        'build': build,
        'app': app.toJson(),
        'runtime': runtime.toJson(),
        if (installer != null) 'installer': installer!.toJson(),
      };
}

class ComponentSelection {
  const ComponentSelection({
    required this.downloadApp,
    required this.downloadRuntime,
    required this.requiredRuntimeHash,
    required this.appBytes,
    required this.runtimeBytes,
  });

  final bool downloadApp;
  final bool downloadRuntime;
  final String requiredRuntimeHash;
  final int appBytes;
  final int runtimeBytes;

  int get totalBytes =>
      (downloadApp ? appBytes : 0) + (downloadRuntime ? runtimeBytes : 0);
}

/// Chooses the app zip always, and the runtime zip only when the hash differs.
ComponentSelection selectUpdateComponents({
  required UpdateManifest manifest,
  required String installedRuntimeHash,
}) {
  final required = manifest.requiredRuntimeHash;
  final installed = installedRuntimeHash.trim().toLowerCase();
  final runtimeReady = required.isNotEmpty &&
      installed.isNotEmpty &&
      (installed == required ||
          ComponentLayout.shortHash(installed) ==
              ComponentLayout.shortHash(required));
  return ComponentSelection(
    downloadApp: true,
    downloadRuntime: !runtimeReady,
    requiredRuntimeHash: required,
    appBytes: manifest.app.size,
    runtimeBytes: manifest.runtime.size,
  );
}

String formatByteSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

class SwapResult {
  const SwapResult({
    required this.ok,
    required this.currentVersion,
    required this.runtimeHash,
    this.error,
  });

  final bool ok;
  final String currentVersion;
  final String runtimeHash;
  final String? error;
}

/// Rollback-safe swap of an extracted app folder and optional runtime folder.
SwapResult applyComponentSwap({
  required Directory installBase,
  required String newVersion,
  required Directory stagedApp,
  required String runtimeHash,
  Directory? stagedRuntime,
}) {
  final currentFile = File(ComponentLayout.join(installBase.path, 'current.txt'));
  final runtimeFile = File(ComponentLayout.join(installBase.path, 'runtime.txt'));
  final previousVersion =
      currentFile.existsSync() ? currentFile.readAsStringSync().trim() : '';
  final previousRuntime =
      runtimeFile.existsSync() ? runtimeFile.readAsStringSync().trim() : '';
  final staging = Directory(ComponentLayout.join(installBase.path, '~new'));
  final rollback = Directory(ComponentLayout.join(installBase.path, '~old'));
  final runtimeStage = Directory(ComponentLayout.join(installBase.path, '~rt'));
  final targetApp =
      Directory(ComponentLayout.join(installBase.path, ComponentLayout.appFolderName(newVersion)));
  final runtimeDir = Directory(
    ComponentLayout.join(installBase.path, ComponentLayout.runtimeFolderName(runtimeHash)),
  );

  void restore() {
    try {
      if (rollback.existsSync() && previousVersion.isNotEmpty) {
        final previousApp = Directory(
          ComponentLayout.join(
            installBase.path,
            ComponentLayout.appFolderName(previousVersion),
          ),
        );
        if (previousApp.existsSync()) {
          previousApp.deleteSync(recursive: true);
        }
        rollback.renameSync(previousApp.path);
      }
      if (staging.existsSync()) staging.deleteSync(recursive: true);
      if (runtimeStage.existsSync()) runtimeStage.deleteSync(recursive: true);
      if (previousVersion.isNotEmpty) {
        currentFile.writeAsStringSync(previousVersion);
      }
      if (previousRuntime.isNotEmpty) {
        runtimeFile.writeAsStringSync(previousRuntime);
      }
    } catch (_) {}
  }

  try {
    if (!File(ComponentLayout.join(stagedApp.path, 'Creator Agent.exe')).existsSync()) {
      return SwapResult(
        ok: false,
        currentVersion: previousVersion,
        runtimeHash: previousRuntime,
        error: 'Incomplete application package.',
      );
    }
    if (staging.existsSync()) staging.deleteSync(recursive: true);
    _copyDir(stagedApp, staging);

    final runtimeReady = runtimeDir.existsSync() &&
        File(ComponentLayout.join(runtimeDir.path, 'python${Platform.pathSeparator}python.exe'))
            .existsSync();
    if (!runtimeReady) {
      if (stagedRuntime == null ||
          !File(ComponentLayout.join(
            stagedRuntime.path,
            'python${Platform.pathSeparator}python.exe',
          )).existsSync()) {
        restore();
        return SwapResult(
          ok: false,
          currentVersion: previousVersion,
          runtimeHash: previousRuntime,
          error: 'The required runtime component is missing.',
        );
      }
      if (runtimeStage.existsSync()) runtimeStage.deleteSync(recursive: true);
      _copyDir(stagedRuntime, runtimeStage);
      if (runtimeDir.existsSync()) runtimeDir.deleteSync(recursive: true);
      runtimeStage.renameSync(runtimeDir.path);
    }

    if (rollback.existsSync()) rollback.deleteSync(recursive: true);
    if (targetApp.existsSync()) {
      targetApp.renameSync(rollback.path);
    } else if (previousVersion.isNotEmpty) {
      final previousApp = Directory(
        ComponentLayout.join(
          installBase.path,
          ComponentLayout.appFolderName(previousVersion),
        ),
      );
      if (previousApp.existsSync() && previousApp.path != targetApp.path) {
        previousApp.renameSync(rollback.path);
      }
    }
    staging.renameSync(targetApp.path);
    currentFile.writeAsStringSync(newVersion);
    runtimeFile.writeAsStringSync(runtimeHash.trim().toLowerCase());
    if (rollback.existsSync()) rollback.deleteSync(recursive: true);
    return SwapResult(
      ok: true,
      currentVersion: newVersion,
      runtimeHash: runtimeHash.trim().toLowerCase(),
    );
  } catch (e) {
    restore();
    return SwapResult(
      ok: false,
      currentVersion: previousVersion,
      runtimeHash: previousRuntime,
      error: e.toString(),
    );
  }
}

Future<void> extractZip(File zip, Directory dest) async {
  dest.createSync(recursive: true);
  final result = Platform.isWindows
      ? await Process.run('powershell', [
          '-NoProfile',
          '-Command',
          "Expand-Archive -LiteralPath '${zip.path}' -DestinationPath '${dest.path}' -Force",
        ])
      : await Process.run('unzip', ['-o', zip.path, '-d', dest.path]);
  if (result.exitCode != 0) {
    throw StateError('Could not extract ${zip.path}: ${result.stderr}');
  }
}

void _copyDir(Directory src, Directory dst) {
  dst.createSync(recursive: true);
  for (final entity in src.listSync(recursive: true)) {
    final rel = entity.path.substring(src.path.length).replaceFirst(RegExp(r'^[\\/]'), '');
    final target = ComponentLayout.join(dst.path, rel);
    if (entity is Directory) {
      Directory(target).createSync(recursive: true);
    } else if (entity is File) {
      File(target).parent.createSync(recursive: true);
      entity.copySync(target);
    }
  }
}

int _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}
