import 'dart:convert';
import 'dart:io';

import 'app_version.dart';
import 'component_update.dart';

/// GitHub Releases self-update. The app never installs without a user click.
class UpdateService {
  UpdateService({
    this.owner = 'uzerkayat2004-gif',
    this.repo = 'Creator-Agent-',
    HttpClient? client,
    this.installBase,
    this.installedRuntimeHash,
  }) : _client = client;

  final String owner;
  final String repo;
  final HttpClient? _client;
  final String? installBase;
  final String? installedRuntimeHash;

  static const setupAsset = ComponentLayout.setupAsset;
  static const sumsAsset = ComponentLayout.sumsAsset;
  static const manifestAsset = ComponentLayout.manifestAsset;

  UpdatePhase phase = UpdatePhase.idle;
  String? availableVersion;
  String? notes;
  String? setupUrl;
  String? expectedSha256;
  String? downloadedPath;
  String? runtimeDownloadedPath;
  String? error;
  DateTime? lastCheckedAt;
  UpdateManifest? manifest;
  ComponentSelection? selection;
  int downloadReceived = 0;
  int downloadTotal = 0;
  String downloadLabel = '';
  void Function()? onProgress;

  bool get updateAvailable =>
      availableVersion != null && isNewer(availableVersion!, creatorAgentVersion);

  bool get usesComponentUpdate => manifest != null;

  static bool isNewer(String candidate, String current) {
    List<int> parts(String v) => v
        .replaceFirst(RegExp(r'^v', caseSensitive: false), '')
        .split(RegExp(r'[^0-9]+'))
        .where((p) => p.isNotEmpty)
        .map(int.parse)
        .toList();
    final a = parts(candidate);
    final b = parts(current);
    final n = a.length > b.length ? a.length : b.length;
    for (var i = 0; i < n; i++) {
      final left = i < a.length ? a[i] : 0;
      final right = i < b.length ? b[i] : 0;
      if (left != right) return left > right;
    }
    return false;
  }

  static String sha256Hex(List<int> bytes) => Sha256.hash(bytes);

  static bool verifySha256(List<int> bytes, String expected) {
    final want = expected.trim().toLowerCase().replaceAll(RegExp(r'[^0-9a-f]'), '');
    if (want.length != 64) return false;
    return sha256Hex(bytes) == want;
  }

  static Future<bool> verifySha256File(File file, String expected) async {
    final want = expected.trim().toLowerCase().replaceAll(RegExp(r'[^0-9a-f]'), '');
    if (want.length != 64) return false;
    return (await sha256File(file)) == want;
  }

  static Future<String> sha256File(File file) async {
    final length = file.existsSync() ? file.lengthSync() : 0;
    if (length <= 64 * 1024 * 1024) {
      return sha256Hex(file.readAsBytesSync());
    }
    if (Platform.isWindows) {
      final result = await Process.run('powershell', [
        '-NoProfile',
        '-Command',
        "(Get-FileHash -LiteralPath '${file.path}' -Algorithm SHA256).Hash",
      ]);
      if (result.exitCode == 0) {
        return result.stdout.toString().trim().toLowerCase();
      }
    } else {
      final result = await Process.run('sha256sum', [file.path]);
      if (result.exitCode == 0) {
        return result.stdout.toString().trim().split(RegExp(r'\s+')).first.toLowerCase();
      }
    }
    return sha256Hex(file.readAsBytesSync());
  }

  static String? checksumFor(String sums, String fileName) {
    for (final line in sums.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      final parts = trimmed.split(RegExp(r'\s+'));
      if (parts.length < 2) continue;
      final name = parts.last.replaceAll('*', '');
      if (name == fileName || name.endsWith('/$fileName')) {
        return parts.first.toLowerCase();
      }
    }
    return null;
  }

  String currentRuntimeHash() {
    if (installedRuntimeHash != null) return installedRuntimeHash!;
    return ComponentLayout.readInstalledRuntimeHash(installBase: installBase) ?? '';
  }

  Future<UpdatePhase> check({bool manual = false}) async {
    phase = UpdatePhase.checking;
    error = null;
    manifest = null;
    selection = null;
    try {
      final release = await _getJson(
        'https://api.github.com/repos/$owner/$repo/releases/latest',
      );
      lastCheckedAt = DateTime.now();
      final tag = (release['tag_name'] ?? release['name'] ?? '').toString();
      notes = (release['body'] ?? '').toString();
      availableVersion = tag.replaceFirst(RegExp(r'^v', caseSensitive: false), '');
      final assets = (release['assets'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      String? assetUrl(String name) => assets
          .where((a) => a['name'] == name)
          .map((a) => a['browser_download_url']?.toString())
          .firstOrNull;
      setupUrl = assetUrl(setupAsset);
      final sumsUrl = assetUrl(sumsAsset) ?? assetUrl('SHA256SUMS.txt');
      String? sums;
      if (sumsUrl != null) {
        sums = await _getText(sumsUrl);
        expectedSha256 = checksumFor(sums, setupAsset);
      }
      final manifestUrl = assetUrl(manifestAsset);
      if (manifestUrl != null) {
        manifest = UpdateManifest.parse(await _getText(manifestUrl));
        if (sums != null) {
          final appHash = checksumFor(sums, manifest!.app.file);
          final runtimeHash = checksumFor(sums, manifest!.runtime.file);
          if (appHash != null && appHash != manifest!.app.sha256) {
            throw StateError('Update manifest app hash does not match SHA256SUMS.');
          }
          if (runtimeHash != null && runtimeHash != manifest!.runtime.sha256) {
            throw StateError('Update manifest runtime hash does not match SHA256SUMS.');
          }
        }
        selection = selectUpdateComponents(
          manifest: manifest!,
          installedRuntimeHash: currentRuntimeHash(),
        );
        downloadTotal = selection!.totalBytes;
      }
      if (!updateAvailable) {
        phase = UpdatePhase.idle;
        return phase;
      }
      if (manifest != null) {
        if (assetUrl(manifest!.app.file) == null || manifest!.app.sha256.length != 64) {
          phase = UpdatePhase.failed;
          error = 'The latest release is missing ${manifest!.app.file} or its SHA-256.';
          return phase;
        }
        if (selection!.downloadRuntime &&
            (assetUrl(manifest!.runtime.file) == null ||
                manifest!.runtime.sha256.length != 64)) {
          phase = UpdatePhase.failed;
          error = 'The latest release is missing ${manifest!.runtime.file} or its SHA-256.';
          return phase;
        }
        phase = UpdatePhase.available;
        return phase;
      }
      if (setupUrl == null || expectedSha256 == null) {
        phase = UpdatePhase.failed;
        error = 'The latest release is missing $setupAsset or its SHA-256.';
        return phase;
      }
      phase = UpdatePhase.available;
      return phase;
    } catch (e) {
      phase = UpdatePhase.failed;
      error = manual
          ? 'Could not check GitHub Releases: $e'
          : 'Update check failed.';
      return phase;
    }
  }

  Future<UpdatePhase> download({Directory? directory}) async {
    if (manifest != null && selection != null) {
      return _downloadComponents(directory: directory);
    }
    if (setupUrl == null || expectedSha256 == null) {
      phase = UpdatePhase.failed;
      error = 'Check for updates before downloading.';
      return phase;
    }
    phase = UpdatePhase.downloading;
    downloadLabel = setupAsset;
    try {
      final dir = directory ?? Directory.systemTemp.createTempSync('creator-update-');
      final file = File('${dir.path}${Platform.pathSeparator}$setupAsset');
      await _downloadToFile(setupUrl!, file);
      if (!await verifySha256File(file, expectedSha256!)) {
        phase = UpdatePhase.failed;
        error = 'The downloaded installer did not match the published SHA-256.';
        if (file.existsSync()) file.deleteSync();
        return phase;
      }
      downloadedPath = file.path;
      phase = UpdatePhase.ready;
      return phase;
    } catch (e) {
      phase = UpdatePhase.failed;
      error = 'Download failed: $e';
      return phase;
    }
  }

  Future<UpdatePhase> _downloadComponents({Directory? directory}) async {
    final plan = selection!;
    final info = manifest!;
    phase = UpdatePhase.downloading;
    downloadReceived = 0;
    downloadTotal = plan.totalBytes;
    try {
      final dir = directory ?? Directory.systemTemp.createTempSync('creator-update-');
      final assets = await _releaseAssets();
      String urlFor(String name) {
        final match = assets
            .where((a) => a['name'] == name)
            .map((a) => a['browser_download_url']?.toString())
            .firstOrNull;
        if (match == null) throw StateError('Missing release asset $name');
        return match;
      }

      downloadLabel = info.app.file;
      onProgress?.call();
      final appFile = File('${dir.path}${Platform.pathSeparator}${info.app.file}');
      await _downloadToFile(urlFor(info.app.file), appFile, offset: 0);
      if (!await verifySha256File(appFile, info.app.sha256)) {
        phase = UpdatePhase.failed;
        error = 'The downloaded app update did not match the published SHA-256.';
        if (appFile.existsSync()) appFile.deleteSync();
        return phase;
      }
      downloadedPath = appFile.path;
      runtimeDownloadedPath = null;
      if (plan.downloadRuntime) {
        downloadLabel = info.runtime.file;
        onProgress?.call();
        final runtimeFile =
            File('${dir.path}${Platform.pathSeparator}${info.runtime.file}');
        await _downloadToFile(
          urlFor(info.runtime.file),
          runtimeFile,
          offset: appFile.lengthSync(),
        );
        if (!await verifySha256File(runtimeFile, info.runtime.sha256)) {
          phase = UpdatePhase.failed;
          error = 'The downloaded runtime did not match the published SHA-256.';
          if (runtimeFile.existsSync()) runtimeFile.deleteSync();
          return phase;
        }
        runtimeDownloadedPath = runtimeFile.path;
      }
      phase = UpdatePhase.ready;
      return phase;
    } catch (e) {
      phase = UpdatePhase.failed;
      error = 'Download failed: $e';
      return phase;
    }
  }

  /// Starts the verified installer only after the user confirms.
  Future<UpdatePhase> installAfterConfirm({required bool userClicked}) async {
    if (!userClicked) {
      error = 'Updates install only after you click Install.';
      return phase;
    }
    if (phase != UpdatePhase.ready || downloadedPath == null) {
      phase = UpdatePhase.failed;
      error = 'Download and verify the update first.';
      return phase;
    }
    if (!Platform.isWindows) {
      phase = UpdatePhase.failed;
      error = 'The Windows updater can run only on Windows.';
      return phase;
    }
    phase = UpdatePhase.installing;
    if (usesComponentUpdate) {
      final helper = _updateHelperPath();
      if (helper == null) {
        phase = UpdatePhase.failed;
        error = 'Update.exe is missing. Reinstall from Creator-Agent-Setup.exe.';
        return phase;
      }
      final args = <String>[
        '/appzip',
        downloadedPath!,
        '/version',
        availableVersion ?? manifest!.version,
        '/hash',
        manifest!.requiredRuntimeHash,
        '/relaunch',
      ];
      final root = installBase ?? ComponentLayout.installBaseFromExe();
      if (root != null) {
        args.addAll(['/root', root]);
      }
      if (runtimeDownloadedPath != null) {
        args.addAll(['/runtimezip', runtimeDownloadedPath!]);
      }
      await Process.start(helper, args, mode: ProcessStartMode.detached);
      return phase;
    }
    await Process.start(
      downloadedPath!,
      const ['/quiet', '/relaunch'],
      mode: ProcessStartMode.detached,
    );
    return phase;
  }

  String? _updateHelperPath() {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final helper = '$exeDir${Platform.pathSeparator}Update.exe';
    if (File(helper).existsSync()) return helper;
    final base = installBase ?? ComponentLayout.installBaseFromExe();
    if (base == null || availableVersion == null) return null;
    final current = File('$base${Platform.pathSeparator}current.txt');
    final version = current.existsSync() ? current.readAsStringSync().trim() : '';
    if (version.isEmpty) return null;
    final nested =
        '$base${Platform.pathSeparator}app-$version${Platform.pathSeparator}Update.exe';
    return File(nested).existsSync() ? nested : null;
  }

  Future<List<Map<String, dynamic>>> _releaseAssets() async {
    final release = await _getJson(
      'https://api.github.com/repos/$owner/$repo/releases/latest',
    );
    return (release['assets'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<Map<String, dynamic>> _getJson(String url) async {
    final text = await _getText(url);
    final decoded = jsonDecode(text);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    throw StateError('GitHub returned a non-object release.');
  }

  Future<String> _getText(String url) async => utf8.decode(await _getBytes(url));

  Future<List<int>> _getBytes(String url) async {
    final client = _client ?? HttpClient();
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set(HttpHeaders.userAgentHeader, 'CreatorAgent/$creatorAgentVersion');
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final res = await req.close().timeout(const Duration(seconds: 30));
      final bytes = await res.fold<List<int>>(<int>[], (p, e) => p..addAll(e));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw StateError('HTTP ${res.statusCode}');
      }
      return bytes;
    } finally {
      if (_client == null) client.close(force: true);
    }
  }

  Future<void> _downloadToFile(String url, File file, {int offset = 0}) async {
    final client = _client ?? HttpClient();
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set(HttpHeaders.userAgentHeader, 'CreatorAgent/$creatorAgentVersion');
      req.headers.set(HttpHeaders.acceptHeader, 'application/octet-stream');
      final res = await req.close().timeout(const Duration(minutes: 30));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw StateError('HTTP ${res.statusCode}');
      }
      if (res.contentLength > 0 && downloadTotal <= 0) {
        downloadTotal = res.contentLength;
      }
      final sink = file.openWrite();
      var received = 0;
      try {
        await for (final chunk in res) {
          sink.add(chunk);
          received += chunk.length;
          downloadReceived = offset + received;
          onProgress?.call();
        }
      } finally {
        await sink.close();
      }
    } finally {
      if (_client == null) client.close(force: true);
    }
  }
}

enum UpdatePhase { idle, checking, available, downloading, ready, installing, failed }

/// Compact SHA-256 so checksum tests do not need an extra package.
class Sha256 {
  static String hash(List<int> message) {
    final bytes = List<int>.from(message);
    final bitLen = bytes.length * 8;
    bytes.add(0x80);
    while ((bytes.length % 64) != 56) {
      bytes.add(0);
    }
    for (var i = 7; i >= 0; i--) {
      bytes.add((bitLen >> (8 * i)) & 0xff);
    }
    var h0 = 0x6a09e667;
    var h1 = 0xbb67ae85;
    var h2 = 0x3c6ef372;
    var h3 = 0xa54ff53a;
    var h4 = 0x510e527f;
    var h5 = 0x9b05688c;
    var h6 = 0x1f83d9ab;
    var h7 = 0x5be0cd19;
    const k = [
      0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
      0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
      0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
      0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
      0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
      0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
      0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
      0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ];
    int rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & 0xffffffff;
    for (var offset = 0; offset < bytes.length; offset += 64) {
      final w = List<int>.filled(64, 0);
      for (var i = 0; i < 16; i++) {
        final j = offset + i * 4;
        w[i] = (bytes[j] << 24) | (bytes[j + 1] << 16) | (bytes[j + 2] << 8) | bytes[j + 3];
      }
      for (var i = 16; i < 64; i++) {
        final s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
        final s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
      }
      var a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7;
      for (var i = 0; i < 64; i++) {
        final s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
        final ch = (e & f) ^ ((~e) & g);
        final temp1 = (h + s1 + ch + k[i] + w[i]) & 0xffffffff;
        final s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
        final maj = (a & b) ^ (a & c) ^ (b & c);
        final temp2 = (s0 + maj) & 0xffffffff;
        h = g;
        g = f;
        f = e;
        e = (d + temp1) & 0xffffffff;
        d = c;
        c = b;
        b = a;
        a = (temp1 + temp2) & 0xffffffff;
      }
      h0 = (h0 + a) & 0xffffffff;
      h1 = (h1 + b) & 0xffffffff;
      h2 = (h2 + c) & 0xffffffff;
      h3 = (h3 + d) & 0xffffffff;
      h4 = (h4 + e) & 0xffffffff;
      h5 = (h5 + f) & 0xffffffff;
      h6 = (h6 + g) & 0xffffffff;
      h7 = (h7 + h) & 0xffffffff;
    }
    String hex(int n) => n.toRadixString(16).padLeft(8, '0');
    return '${hex(h0)}${hex(h1)}${hex(h2)}${hex(h3)}${hex(h4)}${hex(h5)}${hex(h6)}${hex(h7)}';
  }
}
