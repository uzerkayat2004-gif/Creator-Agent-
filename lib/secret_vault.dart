import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

final class _DataBlob extends Struct {
  @Uint32()
  external int cbData;
  external Pointer<Uint8> pbData;
}

typedef _CryptProtectNative = Int32 Function(
  Pointer<_DataBlob> dataIn,
  Pointer<Utf16> description,
  Pointer<_DataBlob> optionalEntropy,
  Pointer<Void> reserved,
  Pointer<Void> promptStruct,
  Uint32 flags,
  Pointer<_DataBlob> dataOut,
);
typedef _CryptProtectDart = int Function(
  Pointer<_DataBlob> dataIn,
  Pointer<Utf16> description,
  Pointer<_DataBlob> optionalEntropy,
  Pointer<Void> reserved,
  Pointer<Void> promptStruct,
  int flags,
  Pointer<_DataBlob> dataOut,
);

typedef _LocalFreeNative = Pointer<Void> Function(Pointer<Void> hMem);
typedef _LocalFreeDart = Pointer<Void> Function(Pointer<Void> hMem);

/// Secrets protected by the system: Windows DPAPI for the current user, and the
/// Android Keystore. Other platforms are used only by tests and store plain files.
class SecretVault {
  SecretVault(this.dir);

  final String dir;
  late final Map<String, String> _memory = _sealing ? _opened[dir] ??= {} : {};

  static const _keystore = MethodChannel('studio.creator/keystore');
  static final Map<String, Map<String, String>> _opened = {};
  static bool _sealing = Platform.isAndroid;
  static Future<void> _writes = Future.value();

  /// Completes when every change so far is on disk.
  static Future<void> get settled => _writes;

  /// Opens the Android vault folders before the app reads them, and seals any
  /// plain file an older version left. A secret that cannot be opened is left
  /// on disk and reads as missing, so the app asks to sign in again.
  static Future<void> unlock(Iterable<String> dirs, {bool force = false}) async {
    if (!Platform.isAndroid && !force) return;
    _sealing = true;
    for (final dir in dirs) {
      final values = _opened[dir] = {};
      final folder = Directory(dir);
      if (!folder.existsSync()) continue;
      for (final file in folder.listSync().whereType<File>()) {
        final name = file.uri.pathSegments.last;
        try {
          if (name.endsWith('.sealed')) {
            final plain = await _keystore.invokeMethod<String>('unprotect', {
              'cipher': file.readAsStringSync(),
            });
            if (plain != null && plain.isNotEmpty) {
              values[name.substring(0, name.length - 7)] = plain;
            }
          } else if (name.endsWith(_plainSuffix)) {
            final key = name.substring(0, name.length - _plainSuffix.length);
            if (File('$dir${Platform.pathSeparator}$key.sealed').existsSync()) {
              file.deleteSync();
              continue;
            }
            final plain = file.readAsStringSync().trim();
            if (plain.isEmpty) continue;
            values[key] = plain;
            await _seal(dir, key, plain);
            file.deleteSync();
          }
        } catch (_) {
          // Left as it is, see above.
        }
      }
    }
  }

  static Future<void> _seal(String dir, String name, String plain) async {
    final cipher = await _keystore.invokeMethod<String>('protect', {'plain': plain});
    if (cipher == null || cipher.isEmpty) throw StateError('Android credential protection failed.');
    Directory(dir).createSync(recursive: true);
    final target = File('$dir${Platform.pathSeparator}$name.sealed');
    final temp = File('${target.path}.tmp')..writeAsStringSync(cipher, flush: true);
    temp.renameSync(target.path);
  }

  /// Sealed changes run one after another, so the last one wins.
  static void _queue(Future<void> Function() change) =>
      _writes = _writes.then((_) => change()).catchError((_) {});

  static const int _uiForbidden = 0x1;

  static String generateToken([int bytes = 32]) {
    final rng = Random.secure();
    final raw = Uint8List.fromList(List<int>.generate(bytes, (_) => rng.nextInt(256)));
    return base64UrlEncode(raw).replaceAll('=', '');
  }

  static bool constantTimeEquals(String a, String b) {
    final ab = utf8.encode(a);
    final bb = utf8.encode(b);
    if (ab.length != bb.length) return false;
    var diff = 0;
    for (var i = 0; i < ab.length; i++) {
      diff |= ab[i] ^ bb[i];
    }
    return diff == 0;
  }

  File _fileFor(String name) {
    if (!RegExp(r'^[a-z0-9_-]{1,40}$').hasMatch(name)) {
      throw ArgumentError('Invalid secret key name.');
    }
    return File('$dir${Platform.pathSeparator}$name.dpapi');
  }

  static const _plainSuffix = '.secret';

  File _androidFile(String name) {
    if (!RegExp(r'^[a-z0-9_-]{1,40}$').hasMatch(name)) {
      throw ArgumentError('Invalid secret key name.');
    }
    return File('$dir${Platform.pathSeparator}$name$_plainSuffix');
  }

  /// Credentials that still have a use. Other files in an older folder, such as
  /// the retired gateway keys, are left behind.
  static final kept = [
    'gateway-url', 'gateway-install-id', 'gateway-install-token',
    for (final p in ['x', 'linkedin', 'youtube']) ...['$p-access-token', '$p-refresh-token'],
  ];

  /// Copies kept credentials from an older folder once. The old files stay for
  /// rollback. A failed copy is tried again at the next start.
  void importFrom(SecretVault older) {
    final done = File('$dir${Platform.pathSeparator}imported');
    if (done.existsSync() || !Directory(older.dir).existsSync()) return;
    try {
      for (final name in kept) {
        final value = older.read(name);
        if (value == null || read(name) != null) continue;
        write(name, value);
        if (SecretVault(dir).read(name) != value) return delete(name);
      }
      Directory(dir).createSync(recursive: true);
      done.writeAsStringSync('');
    } catch (_) {
      // The older folder is unchanged, so nothing is lost.
    }
  }

  String readOrCreate(String name) {
    final existing = read(name);
    if (existing != null && existing.isNotEmpty) return existing;
    final fresh = generateToken();
    write(name, fresh);
    return fresh;
  }

  String? read(String name) {
    final cached = _memory[name];
    if (cached != null && cached.isNotEmpty) return cached;
    if (_sealing) return null;
    if (!Platform.isWindows) {
      final file = _androidFile(name);
      if (!file.existsSync()) return null;
      try {
        final value = utf8.decode(file.readAsBytesSync()).trim();
        if (value.isEmpty) return null;
        _memory[name] = value;
        return value;
      } catch (_) {
        return null;
      }
    }
    final file = _fileFor(name);
    if (!file.existsSync()) return null;
    try {
      final cipher = file.readAsBytesSync();
      final plain = _unprotect(cipher);
      final value = utf8.decode(plain).trim();
      if (value.isEmpty) return null;
      _memory[name] = value;
      return value;
    } catch (_) {
      return null;
    }
  }

  void delete(String name) {
    _memory.remove(name);
    if (_sealing) {
      _androidFile(name);
      _queue(() async {
        final file = File('$dir${Platform.pathSeparator}$name.sealed');
        if (file.existsSync()) file.deleteSync();
      });
      return;
    }
    if (!Platform.isWindows) {
      final file = _androidFile(name);
      if (file.existsSync()) file.deleteSync();
      return;
    }
    final target = _fileFor(name);
    if (target.existsSync()) target.deleteSync();
  }

  void write(String name, String secret) {
    final trimmed = secret.trim();
    if (trimmed.isEmpty) {
      delete(name);
      return;
    }
    if (_sealing) {
      _androidFile(name);
      _memory[name] = trimmed;
      return _queue(() => _seal(dir, name, trimmed));
    }
    _memory[name] = trimmed;
    if (!Platform.isWindows) {
      Directory(dir).createSync(recursive: true);
      _androidFile(name).writeAsBytesSync(utf8.encode(trimmed), flush: true);
      return;
    }
    Directory(dir).createSync(recursive: true);
    final cipher = _protect(Uint8List.fromList(utf8.encode(trimmed)));
    final target = _fileFor(name);
    final temp = File('${target.path}.tmp.${Random.secure().nextInt(1 << 24)}');
    temp.writeAsBytesSync(cipher, flush: true);
    if (target.existsSync()) target.deleteSync();
    temp.renameSync(target.path);
  }

  static Uint8List _protect(Uint8List bytes) => _transform(bytes, encrypt: true);
  static Uint8List _unprotect(Uint8List bytes) => _transform(bytes, encrypt: false);

  static Uint8List _transform(Uint8List input, {required bool encrypt}) {
    final crypt32 = DynamicLibrary.open('crypt32.dll');
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final fn = crypt32.lookupFunction<_CryptProtectNative, _CryptProtectDart>(
      encrypt ? 'CryptProtectData' : 'CryptUnprotectData',
    );
    final localFree = kernel32.lookupFunction<_LocalFreeNative, _LocalFreeDart>('LocalFree');
    final inBuf = malloc<Uint8>(input.length);
    final inBlob = malloc<_DataBlob>();
    final outBlob = malloc<_DataBlob>();
    try {
      inBuf.asTypedList(input.length).setAll(0, input);
      inBlob.ref
        ..cbData = input.length
        ..pbData = inBuf;
      final ok = fn(
        inBlob,
        nullptr,
        nullptr,
        nullptr,
        nullptr,
        _uiForbidden,
        outBlob,
      );
      if (ok == 0) {
        throw StateError('Windows credential protection failed.');
      }
      final len = outBlob.ref.cbData;
      final ptr = outBlob.ref.pbData;
      try {
        return Uint8List.fromList(ptr.asTypedList(len));
      } finally {
        if (ptr != nullptr) localFree(ptr.cast());
      }
    } finally {
      // Wipe plaintext bytes from temporary native memory before freeing.
      inBuf.asTypedList(input.length).fillRange(0, input.length, 0);
      malloc.free(inBuf);
      malloc.free(inBlob);
      malloc.free(outBlob);
    }
  }

  /// Redact common token/key shapes and emails from sanitized diagnostics.
  static String redact(String text) {
    var s = text;
    s = s.replaceAll(
      RegExp(r'(?:sk-[\w-]{12,}|AIza[\w-]{16,}|gh[pousr]_[\w-]{20,}|xox[baprs]-[\w-]{12,})'),
      '[REDACTED_KEY]',
    );
    s = s.replaceAll(
      RegExp(r'Bearer\s+[A-Za-z0-9._~+/=-]{8,}', caseSensitive: false),
      'Bearer [REDACTED]',
    );
    s = s.replaceAll(
      RegExp(r'([A-Za-z0-9._%+-])[A-Za-z0-9._%+-]*@([A-Za-z0-9.-]+\.[A-Za-z]{2,})'),
      r'$1***@$2',
    );
    return s;
  }
}
