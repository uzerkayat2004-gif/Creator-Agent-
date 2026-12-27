import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('vault key is injected only into the tts_generate process', () async {
    final dir = Directory.systemTemp.createTempSync('creator-key-scope-');
    final script = File('${dir.path}/probe.py')
      ..writeAsStringSync('''
import json, os, sys
payload = json.load(sys.stdin)
print(json.dumps({
    "ok": True,
    "tool": payload["tool"],
    "keyPresent": "CREATOR_AGENT_ELEVENLABS_KEY" in os.environ,
}))
''');
    final key = 'sk_${List<String>.filled(24, 'A').join()}';
    final toolkit = CreatorToolkit(
      dataDir: dir.path,
      scriptOverride: script.path,
    )..elevenLabsKey = () => key;
    try {
      final tts = await toolkit.invoke('tts_generate', const {});
      final other = await toolkit.invoke('probe_capabilities', const {});
      expect(tts['keyPresent'], isTrue);
      expect(other['keyPresent'], isFalse);
      expect(jsonEncode(tts), isNot(contains(key)));
      expect(jsonEncode(other), isNot(contains(key)));
    } finally {
      dir.deleteSync(recursive: true);
    }
  });
}
