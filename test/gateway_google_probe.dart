// Explicit integration test. Only a separate --dart-define enables two synthetic real requests.
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:creator_agent/workspace.dart';
import 'package:creator_agent/agent_controller.dart';
import 'package:creator_agent/openclaw_runtime.dart';
import 'package:creator_agent/openclaw_secrets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('OpenClaw to Google CLI round trip and session continuity', () async {
    const live = bool.fromEnvironment('APPROVED_GOOGLE_TEST');
    final dir = Directory.systemTemp.createTempSync('ca-google-test-');
    final vault = SecretVault('${dir.path}/openclaw');
    final paths = OpenClawRuntime(dataDir: dir.path, vault: vault).locate()!;
    final plugin = Directory('${dir.path}/creator-plugin')..createSync();
    for (final file in [
      'package.json',
      'index.mjs',
      'openclaw.plugin.json',
      'antigravity.mjs',
    ]) {
      File('${paths.pluginDir}/$file').copySync('${plugin.path}/$file');
    }
    if (!live) {
      File('${plugin.path}/antigravity.mjs').writeAsStringSync(r"""
    const args=process.argv.slice(2);
    let prompt='';
    for await (const b of process.stdin) prompt+=b;
    const resumed=args.includes('--conversation') && args[args.indexOf('--conversation')+1]==='fixture-12345678';
    if(args[args.indexOf('--model')+1]!=='gemini-helium-low' || !prompt) process.exit(1);
    console.log(JSON.stringify({response:resumed?'violet42':'noted',session_id:'fixture-12345678'}));
    """);
    }
    final gateway = OpenClawRuntime(
      dataDir: dir.path,
      vault: vault,
      port: 19673,
      overridePaths: OpenClawPaths(
        nodeExe: paths.nodeExe,
        openclawMjs: paths.openclawMjs,
        pluginDir: plugin.path,
      ),
    );
    final w = Workspace.disk(dir.path);
    final c = AgentController(
      workspace: w,
      dataDir: dir.path,
      runtime: gateway,
    );
    final timer = Stopwatch()..start();
    try {
      await c.start();
      debugPrint('Startup: ${c.phase} ${timer.elapsed.inSeconds}s');
      if (!c.isConnected) fail(gateway.lastDiagnostic ?? 'connection failed');
      w.data['activeOpenClawModel'] = 'antigravity-cli/gemini-helium-low';
      for (final q in [
        'Remember the invented word violet42 in this conversation only. Reply with only noted.',
        'What was the invented word? Reply only with the word.',
      ]) {
        final r = await c.sendMessage(rawText: q, threadKey: 'home');
        debugPrint('Send: ${r.outcome} ${r.message ?? ""}');
        expect(r.outcome, SendOutcome.sentToOpenClaw);
        for (int i = 0; i < 360 && c.isBusy('home'); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        final last = w.messages('home').last;
        debugPrint('Reply state: ${last["state"]} ${timer.elapsed.inSeconds}s');
        if (last['state'] == 'error') {
          fail(SecretVault.redact(clip('${last["errorDetail"]}', 300)));
        }
        final answer = last['body'].toString().toLowerCase();
        final ok = answer.contains(
          q.startsWith('Remember') ? 'noted' : 'violet42',
        );
        if (!ok && !live) debugPrint(SecretVault.redact(clip(answer, 240)));
        expect(ok, true);
      }
      // Reset to the Gateway default without sending another message.
      await c.client.sessionsPatch(
        sessionKey: w.sessionKeyFor('home'),
        model: '',
      );
    } finally {
      await c.stopOwnedGateway();
      c.dispose();
      w.dispose();
      await Future<void>.delayed(const Duration(seconds: 1));
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        debugPrint('Temporary test files still in use.');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 9)));
}
