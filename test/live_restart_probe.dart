// Explicit opt-in integration probe. Does not open a real user's workspace.
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:creator_agent/workspace.dart';
import 'package:creator_agent/agent_controller.dart';
import 'package:creator_agent/openclaw_runtime.dart';
import 'package:creator_agent/openclaw_secrets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Two independent gateway profiles share only the temporary app history', () async {
    if (!const bool.fromEnvironment('APPROVED_GOOGLE_TEST')) {
      fail('Explicit approval required.');
    }
    final root = Directory.systemTemp.createTempSync('ca-restart-live-');
    final marker = 'saffron${DateTime.now().microsecondsSinceEpoch % 100000}';
    try {
      for (var i = 0; i < 2; i++) {
        final dir = Directory('${root.path}/agent$i')..createSync();
        final gateway = OpenClawRuntime(
          dataDir: dir.path,
          vault: SecretVault('${dir.path}/openclaw'),
          port: 19673 + i,
        );
        final w = Workspace.disk(root.path);
        final ctrl = AgentController(
          workspace: w,
          dataDir: dir.path,
          runtime: gateway,
        );
        try {
          w.data['activeOpenClawModel'] = 'antigravity-cli/gemini-helium-low';
          await ctrl.start();
          expect(ctrl.isConnected, isTrue, reason: gateway.lastDiagnostic);
          final q = i == 0
              ? 'My fictional episode label is $marker. Reply only with noted. Do not use tools.'
              : 'What was the fictional episode label from our previous conversation? Reply only with the label. Do not use tools.';
          if (i == 1) {
            expect(ctrl.buildScopedPrompt(q, null, 0).contains(marker), isTrue);
          }
          final r = await ctrl.sendMessage(rawText: q, threadKey: 'home');
          expect(r.outcome, SendOutcome.sentToOpenClaw);
          for (var j = 0; j < 380 && ctrl.isBusy('home'); j++) {
            await Future<void>.delayed(const Duration(milliseconds: 500));
          }
          final msg = w.messages('home').last;
          expect(
            msg['state'],
            'complete',
            reason: SecretVault.redact(
              clip(msg['errorDetail']?.toString() ?? '', 160),
            ),
          );
          expect(
            msg['body'].toString().toLowerCase().contains(
              i == 0 ? 'noted' : marker,
            ),
            isTrue,
          );
          debugPrint('Live turn ${i + 1} passed.');
          w.save();
        } finally {
          await ctrl.stopOwnedGateway();
          ctrl.dispose();
          w.dispose();
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      }
    } finally {
      try {
        root.deleteSync(recursive: true);
      } on FileSystemException {
        debugPrint('Temporary profile still in use');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
