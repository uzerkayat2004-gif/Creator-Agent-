import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/secret_vault.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Android sign-ins are sealed, old plain files are replaced, and a lost key reads as signed out', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('studio.creator/keystore');
    var broken = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (broken) throw PlatformException(code: 'keystore');
      final a = call.arguments as Map;
      return call.method == 'protect'
          ? base64Encode((a['plain'] as String).codeUnits.reversed.toList())
          : String.fromCharCodes(base64Decode(a['cipher'] as String).reversed);
    });
    final root = Directory.systemTemp.createTempSync('vault-');
    addTearDown(() => root.deleteSync(recursive: true));
    final dir = '${root.path}/vault';
    String disk() => Directory(dir).listSync().whereType<File>().map((f) => f.readAsStringSync()).join('|');

    SecretVault(dir).write('gateway-url', 'https://phone.example');
    expect(disk(), contains('phone.example'), reason: 'the plain file an older version wrote');

    await SecretVault.unlock([dir], force: true);
    final vault = SecretVault(dir);
    expect(vault.read('gateway-url'), 'https://phone.example');
    expect(disk(), isNot(contains('phone.example')));

    vault.write('gateway-token', 'first');
    vault.write('gateway-token', 'second');
    await SecretVault.settled;
    expect(disk(), isNot(contains('second')));
    await SecretVault.unlock([dir], force: true);
    expect(SecretVault(dir).read('gateway-token'), 'second');

    SecretVault(dir).delete('gateway-token');
    await SecretVault.settled;
    broken = true;
    await SecretVault.unlock([dir], force: true);
    expect(SecretVault(dir).read('gateway-token'), isNull);
    expect(SecretVault(dir).read('gateway-url'), isNull);
    SecretVault(dir).write('gateway-token', 'third');
    await SecretVault.settled;
    expect(disk(), isNot(contains('third')), reason: 'never stored in the clear');
  }, skip: Platform.isWindows ? 'Windows seals with DPAPI instead' : null);
}
