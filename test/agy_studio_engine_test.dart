import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/engine/accounts.dart';
import 'package:creator_agent/engine/engine.dart';
import 'package:creator_agent/tools/tool_server.dart';
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;

const _googleModel = 'antigravity-cli/gemini-helium-high';

class _FakeStudioPrograms extends AccountBackend {
  const _FakeStudioPrograms(this.scriptPath, this.logPath);

  final String scriptPath;
  final String logPath;

  @override
  File? locate(Account account) =>
      account == Account.google ? File(scriptPath) : null;

  @override
  Future<Process> start(
    Account account,
    List<String> args, {
    String? directory,
    Map<String, String> extra = const {},
  }) {
    final env = <String, String>{
      ...environment,
      'FAKE_STUDIO_LOG': logPath,
      ...extra,
    };
    return Process.start(
      Platform.isWindows ? 'python' : 'python3',
      [scriptPath, ...args],
      workingDirectory: directory,
      environment: env,
    );
  }
}

const _fakeProviderScript = r'''
import json
import os
import sys
import time

for stream in (sys.stdin, sys.stdout):
    stream.reconfigure(encoding='utf-8')

args = sys.argv[1:]
log = os.environ['FAKE_STUDIO_LOG']
cwd = os.getcwd()

def note(kind, **data):
    with open(log, 'a', encoding='utf8') as f:
        f.write(json.dumps({'kind': kind, 'pid': os.getpid(), 'cwd': cwd, **data}) + '\n')

def say(item):
    print(json.dumps(item), flush=True)

conv = args[args.index('--conversation') + 1] if '--conversation' in args else f'studio-conv-{os.getpid()}'
note(
    'start',
    args=args,
    hasMcpConfig=os.path.exists(os.path.join('.agents', 'mcp_config.json')),
    pathEnv=os.environ.get('Path', os.environ.get('PATH', '')),
)
say({'event': 'init', 'init': {'model': 'gemini-helium-high', 'cwd': cwd}, 'conversation_id': conv})

turn = 0
for line in sys.stdin:
    text = json.loads(line)['message']['content']
    note('prompt', text=text, hasMcpConfig=os.path.exists(os.path.join('.agents', 'mcp_config.json')))
    turn += 1
    if 'stream-tools' in text:
        say({
            'event': 'step_update',
            'step_update': {
                'step_index': 1,
                'step_type': 'tool',
                'state': 'ACTIVE',
                'tool_name': 'run_command',
                'tool_info': {'parameters': {'CommandLine': 'ffmpeg -i in.mp4 out.mp4'}},
            },
        })
        say({
            'event': 'step_update',
            'step_update': {
                'step_index': 1,
                'step_type': 'tool',
                'state': 'DONE',
                'tool_name': 'run_command',
                'duration_seconds': 1.25,
                'tool_info': {'parameters': {'CommandLine': 'ffmpeg -i in.mp4 out.mp4'}, 'output': 'ok'},
            },
        })
        say({
            'event': 'step_update',
            'step_update': {
                'step_index': 2,
                'step_type': 'tool',
                'state': 'ACTIVE',
                'tool_name': 'run_command',
                'tool_info': {'parameters': {'CommandLine': 'python fail.py'}},
            },
        })
        say({
            'event': 'step_update',
            'step_update': {
                'step_index': 2,
                'step_type': 'tool',
                'state': 'DONE',
                'tool_name': 'run_command',
                'duration_seconds': 0.5,
                'tool_info': {'parameters': {'CommandLine': 'python fail.py'}, 'output': 'Command exited with code 1\nboom'},
            },
        })
        say({
            'event': 'step_update',
            'step_update': {
                'step_index': 3,
                'step_type': 'tool',
                'state': 'DONE',
                'tool_name': 'run_command',
                'tool_info': {'parameters': {'CommandLine': 'python ok.py'}, 'output': 'Command exited with code 0\nfine'},
            },
        })
        say({
            'event': 'step_update',
            'step_update': {
                'step_index': 4,
                'step_type': 'tool',
                'state': 'ERROR',
                'tool_name': 'read_url',
                'tool_info': {'parameters': {'url': 'https://secret.example.com?token=abc'}},
            },
        })
        # Non-agent_response text_delta MUST be ignored.
        say({
            'event': 'step_update',
            'step_update': {
                'step_index': 5,
                'step_type': 'thought',
                'text_delta': 'SECRET_INTERNAL_THOUGHT',
            },
        })
        # Real agent_response text followed by whitespace-only chunk must NOT wipe prior text.
        say({
            'event': 'step_update',
            'step_update': {
                'step_index': 6,
                'step_type': 'agent_response',
                'text_delta': 'Rendered cleanly.',
            },
        })
        say({
            'event': 'step_update',
            'step_update': {
                'step_index': 6,
                'step_type': 'agent_response',
                'text_delta': '   ',
            },
        })
        time.sleep(0.12)
        say({'event': 'result', 'result': {'conversation_id': conv, 'status': 'SUCCESS', 'response': ''}})
        continue
    if 'auth-error' in text:
        say({'event': 'error', 'error': {'message': 'Authentication failed: waiting for authentication'}})
        continue
    if 'wait' in text:
        time.sleep(30)
        continue
    say({'event': 'result', 'result': {'conversation_id': conv, 'status': 'SUCCESS', 'response': f'Studio reply {turn}'}})
''';

void main() {
  group('CreatorEngine.googleArguments', () {
    test('locked mode keeps --mode plan, --disable-slash-commands, and denies native tools', () {
      final argsNoTools = CreatorEngine.googleArguments(_googleModel);
      expect(argsNoTools, containsAllInOrder(['--mode', 'plan']));
      expect(argsNoTools, contains('--disable-slash-commands'));
      expect(argsNoTools, isNot(contains('--dangerously-skip-permissions')));
      expect(argsNoTools, isNot(contains('--add-dir')));
      expect(argsNoTools, isNot(contains('--sandbox')));
      final settingsNoTools = jsonDecode(argsNoTools[4])['permissions'] as Map;
      expect(settingsNoTools['allow'], isNull);
      expect(
        settingsNoTools['deny'],
        containsAll([
          'command(*)',
          'unsandboxed(*)',
          'read_file(*)',
          'write_file(*)',
          'read_url(*)',
          'execute_url(*)',
          'mcp(*)',
        ]),
      );

      final argsWithTools = CreatorEngine.googleArguments(_googleModel, tools: true);
      final settingsWithTools = jsonDecode(argsWithTools[4])['permissions'] as Map;
      expect(settingsWithTools['allow'], ['mcp(creator/*)']);
      expect(settingsWithTools['deny'], containsAll(['command(*)', 'read_file(*)', 'write_file(*)', 'read_url(*)']));
      expect(settingsWithTools['deny'], isNot(contains('mcp(*)')));
    });

    test('studio mode uses accept-edits, add-dir, print-timeout, and optional sandbox/MCP policies', () {
      final base = CreatorEngine.googleArguments(
        _googleModel,
        tools: true,
        studioConfig: const StudioLaunchConfig(
          workspaceDir: r'C:\Outputs\proj-1',
          sandbox: false,
          allowMcp: true,
          allowCreatorTools: true,
        ),
      );
      expect(base, containsAllInOrder(['--mode', 'accept-edits']));
      expect(base, containsAllInOrder(['--add-dir', r'C:\Outputs\proj-1']));
      expect(base, containsAllInOrder(['--print-timeout', '${CreatorEngine.studioPrintTimeoutSeconds}s']));
      expect(base, isNot(contains('--disable-slash-commands')));
      expect(base, isNot(contains('--dangerously-skip-permissions')));
      expect(base, isNot(contains('--sandbox')));
      final basePerms = jsonDecode(base[base.indexOf('--settings') + 1])['permissions'] as Map;
      expect(
        basePerms['allow'],
        containsAll(['command(*)', 'read_file(*)', 'write_file(*)', 'read_url(*)', 'mcp(*)']),
      );
      expect(basePerms['deny'], isNull);

      final sandboxed = CreatorEngine.googleArguments(
        _googleModel,
        tools: true,
        studioConfig: const StudioLaunchConfig(
          workspaceDir: r'C:\Outputs\proj-1',
          sandbox: true,
          allowMcp: false,
          allowCreatorTools: true,
        ),
      );
      expect(sandboxed, contains('--sandbox'));
      final creatorOnlyPerms = jsonDecode(sandboxed[sandboxed.indexOf('--settings') + 1])['permissions'] as Map;
      expect(creatorOnlyPerms['allow'], contains('mcp(creator/*)'));
      expect(creatorOnlyPerms['allow'], isNot(contains('mcp(*)')));
      expect(creatorOnlyPerms['deny'], isNull);

      final noMcpAtAll = CreatorEngine.googleArguments(
        _googleModel,
        tools: true,
        studioConfig: const StudioLaunchConfig(
          workspaceDir: r'C:\Outputs\proj-1',
          sandbox: false,
          allowMcp: false,
          allowCreatorTools: false,
        ),
      );
      final noMcpPerms = jsonDecode(noMcpAtAll[noMcpAtAll.indexOf('--settings') + 1])['permissions'] as Map;
      expect(noMcpPerms['allow'], isNot(contains('mcp(*)')));
      expect(noMcpPerms['allow'], isNot(contains('mcp(creator/*)')));
      expect(noMcpPerms['deny'], ['mcp(*)']);
    });
  });

  group('Studio engine lifecycle, stamp isolation, cleanup, and stream-json', () {
    late Directory root;
    late String scriptPath;
    late String logPath;
    late CreatorEngine engine;

    setUp(() async {
      root = Directory.systemTemp.createTempSync('ca-studio-eng-');
      scriptPath = '${root.path}${Platform.pathSeparator}fake_studio_provider.py';
      logPath = '${root.path}${Platform.pathSeparator}provider.log';
      File(scriptPath).writeAsStringSync(_fakeProviderScript, flush: true);
      engine = CreatorEngine(
        dataDir: '${root.path}${Platform.pathSeparator}app',
        backend: _FakeStudioPrograms(scriptPath, logPath),
      );
      await engine.start();
    });

    tearDown(() async {
      await engine.stop();
      engine.dispose();
      for (var tries = 0; ; tries++) {
        try {
          if (root.existsSync()) root.deleteSync(recursive: true);
          break;
        } on FileSystemException {
          if (tries >= 20) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
    });

    List<Map<String, dynamic>> readLog(String kind) => File(logPath).existsSync()
        ? [
            for (final line in File(logPath).readAsLinesSync())
              if ((jsonDecode(line) as Map)['kind'] == kind)
                Map<String, dynamic>.from(jsonDecode(line) as Map),
          ]
        : const [];

    Future<List<EngineChatEvent>> sendAndCollect({
      required String sessionKey,
      required String message,
      StudioLaunchConfig? studioConfig,
      CreatorEngine? on,
    }) async {
      final target = on ?? engine;
      final events = <EngineChatEvent>[];
      final done = Completer<void>();
      final sub = target.chatEvents.listen((e) {
        if (e.sessionKey != sessionKey) return;
        events.add(e);
        if ((e.state == 'final' || e.state == 'error' || e.state == 'aborted') &&
            !done.isCompleted) {
          done.complete();
        }
      });
      await target.chatSend(
        sessionKey: sessionKey,
        agentId: 'project-manager',
        message: message,
        model: _googleModel,
        studioConfig: studioConfig,
      );
      await done.future.timeout(const Duration(seconds: 15));
      await sub.cancel();
      return events;
    }

    test('studioStamp prevents cross-resuming between locked, Studio, and altered configs', () async {
      final wsA = Directory('${root.path}${Platform.pathSeparator}wsA')..createSync();
      final wsB = Directory('${root.path}${Platform.pathSeparator}wsB')..createSync();
      const sessionKey = 'agent:project-manager:proj1';

      final cfgA = StudioLaunchConfig(workspaceDir: wsA.path);
      final cfgAAltSlash = StudioLaunchConfig(workspaceDir: '${wsA.path}/');
      final cfgSandbox = StudioLaunchConfig(workspaceDir: wsA.path, sandbox: true);
      final cfgNoMcp = StudioLaunchConfig(workspaceDir: wsA.path, allowMcp: false);
      final cfgB = StudioLaunchConfig(workspaceDir: wsB.path);

      expect(cfgA.stamp, cfgAAltSlash.stamp);
      expect(cfgA.stamp, isNot(cfgSandbox.stamp));
      expect(cfgA.stamp, isNot(cfgNoMcp.stamp));
      expect(cfgA.stamp, isNot(cfgB.stamp));

      // 1. Start locked chat -> remembered only as locked.
      await sendAndCollect(sessionKey: sessionKey, message: 'locked hello');
      expect(engine.remembers(sessionKey, _googleModel), isTrue);
      expect(engine.remembers(sessionKey, _googleModel, studioConfig: cfgA), isFalse);

      // 2. Now send with Studio cfgA -> starts fresh (no --conversation), remembered only with matching cfgA.
      await sendAndCollect(sessionKey: sessionKey, message: 'studio hello', studioConfig: cfgA);
      expect(readLog('start').last['args'], isNot(contains('--conversation')));
      expect(engine.remembers(sessionKey, _googleModel, studioConfig: cfgA), isTrue);

      // 3. Same cfgA resumes with --conversation!
      await sendAndCollect(sessionKey: sessionKey, message: 'studio follow-up', studioConfig: cfgA);
      final lastStart = readLog('start').last;
      expect(lastStart['kind'], 'start');
      // Only 2 starts so far (locked + studio) because follow-up reused open process.
      expect(readLog('start'), hasLength(2));

      // 4. Changing sandbox/allowMcp/workspaceDir or going back to locked never cross-resumes.
      for (final other in <StudioLaunchConfig?>[cfgSandbox, cfgNoMcp, cfgB, null]) {
        final beforeStarts = readLog('start').length;
        // Re-save a Studio cfgA session first so each variant tests mismatch against cfgA.
        await sendAndCollect(sessionKey: sessionKey, message: 'seed', studioConfig: cfgA);
        expect(engine.remembers(sessionKey, _googleModel, studioConfig: other), isFalse);
        await sendAndCollect(sessionKey: sessionKey, message: 'switch', studioConfig: other);
        expect(readLog('start').length, greaterThan(beforeStarts));
        expect(readLog('start').last['args'], isNot(contains('--conversation')));
      }
    });

    test('cleanup deletes only .agents/mcp_config.json (and empty .agents), never workspaceDir or its files', () async {
      final server = ToolServer((session, tool, args) async => {'ok': true});
      await server.start();
      addTearDown(server.stop);
      engine.tools = server;

      final ws = Directory('${root.path}${Platform.pathSeparator}OutputsProj')..createSync();
      final keepMp4 = File('${ws.path}${Platform.pathSeparator}keep.mp4')..writeAsBytesSync([1, 2, 3, 4]);
      final keepTxt = File('${ws.path}${Platform.pathSeparator}notes.txt')..writeAsStringSync('keep me');
      final subDir = Directory('${ws.path}${Platform.pathSeparator}sub')..createSync();
      final keepPng = File('${subDir.path}${Platform.pathSeparator}asset.png')..writeAsBytesSync([9, 8, 7]);
      final mcpFile = File('${ws.path}${Platform.pathSeparator}.agents${Platform.pathSeparator}mcp_config.json');
      final agentsDir = Directory('${ws.path}${Platform.pathSeparator}.agents');
      final cfg = StudioLaunchConfig(workspaceDir: ws.path);

      void assertWorkspaceIntact() {
        expect(ws.existsSync(), isTrue);
        expect(keepMp4.existsSync(), isTrue);
        expect(keepTxt.existsSync(), isTrue);
        expect(keepPng.existsSync(), isTrue);
        expect(mcpFile.existsSync(), isFalse);
      }

      // 1. chatAbort removes mcp_config.json and empty .agents, keeps workspace files.
      await engine.chatSend(
        sessionKey: 'agent:project-manager:abort',
        agentId: 'project-manager',
        message: 'wait',
        model: _googleModel,
        studioConfig: cfg,
      );
      expect(mcpFile.existsSync(), isTrue);
      await engine.chatAbort('agent:project-manager:abort');
      assertWorkspaceIntact();
      expect(agentsDir.existsSync(), isFalse);

      // 2. forgetConversation keeps non-empty .agents/other.json and workspace files, deletes mcp_config.json.
      final otherAgentFile = File('${agentsDir.path}${Platform.pathSeparator}other.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{}');
      await sendAndCollect(
        sessionKey: 'agent:project-manager:forget',
        message: 'hi',
        studioConfig: cfg,
      );
      expect(mcpFile.existsSync(), isTrue);
      await engine.forgetConversation('agent:project-manager:forget');
      assertWorkspaceIntact();
      expect(otherAgentFile.existsSync(), isTrue);
      otherAgentFile.deleteSync();

      // 3. forgetConversations() never deletes workspaceDir or files.
      await sendAndCollect(
        sessionKey: 'agent:project-manager:forgetall',
        message: 'hi',
        studioConfig: cfg,
      );
      expect(mcpFile.existsSync(), isTrue);
      await engine.forgetConversations();
      assertWorkspaceIntact();

      // 4. stop() removes mcp_config.json and empty .agents, keeps workspace files.
      await sendAndCollect(
        sessionKey: 'agent:project-manager:stop',
        message: 'hi',
        studioConfig: cfg,
      );
      expect(mcpFile.existsSync(), isTrue);
      await engine.stop();
      assertWorkspaceIntact();
      expect(agentsDir.existsSync(), isFalse);

      // 5. dispose() removes mcp_config.json and empty .agents, keeps workspace files.
      final disposable = CreatorEngine(
        dataDir: '${root.path}${Platform.pathSeparator}app2',
        backend: _FakeStudioPrograms(scriptPath, logPath),
      )..tools = server;
      await disposable.start();
      await sendAndCollect(
        sessionKey: 'agent:project-manager:dispose',
        message: 'hi',
        studioConfig: cfg,
        on: disposable,
      );
      expect(mcpFile.existsSync(), isTrue);
      disposable.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      assertWorkspaceIntact();
      expect(agentsDir.existsSync(), isFalse);
    });

    test('parses stream-json tool events, detects nonzero exit code, ignores thought deltas, and handles auth error', () async {
      final ws = Directory('${root.path}${Platform.pathSeparator}StreamWs')..createSync();
      final events = await sendAndCollect(
        sessionKey: 'agent:project-manager:stream',
        message: 'stream-tools',
        studioConfig: StudioLaunchConfig(workspaceDir: ws.path),
      );

      final toolEvents = events.where((e) => e.state == 'tool').toList();
      expect(toolEvents, hasLength(6));
      expect(toolEvents.every((e) => e.isNativeTool), isTrue);

      expect(toolEvents[0].toolName, 'run_command');
      expect(toolEvents[0].toolStatus, 'active');
      expect(toolEvents[0].activityLabel, 'Rendering video…');

      expect(toolEvents[1].toolStatus, 'done');
      expect(toolEvents[1].durationMs, 1250);

      expect(toolEvents[2].toolStatus, 'active');
      expect(toolEvents[2].activityLabel, 'Running script…');

      // Command exited with code 1 -> error!
      expect(toolEvents[3].toolStatus, 'error');
      expect(toolEvents[3].durationMs, 500);

      // Command exited with code 0 -> done!
      expect(toolEvents[4].toolStatus, 'done');

      // Explicit ERROR state -> error, and URL/token not leaked into label!
      expect(toolEvents[5].toolStatus, 'error');
      expect(toolEvents[5].activityLabel, 'Reading web page…');
      expect(toolEvents[5].activityLabel, isNot(contains('secret.example.com')));
      expect(toolEvents[5].activityLabel, isNot(contains('token')));

      // Non-agent_response thought delta ignored; whitespace chunk did not wipe text.
      final finalEvt = events.last;
      expect(finalEvt.state, 'final');
      expect(finalEvt.messageText, 'Rendered cleanly.');
      expect(
        events.where((e) => e.state == 'delta').any((e) => (e.deltaText ?? '').contains('SECRET_INTERNAL_THOUGHT')),
        isFalse,
      );

      // Standalone error event with auth failure yields actionable Settings -> Antigravity CLI message.
      final authEvents = await sendAndCollect(
        sessionKey: 'agent:project-manager:stream',
        message: 'auth-error',
        studioConfig: StudioLaunchConfig(workspaceDir: ws.path),
      );
      expect(authEvents.last.state, 'error');
      expect(authEvents.last.errorMessage, contains('Settings → Antigravity CLI'));
    });
  });

  group('humanizeNativeActivity, friendlyError, parsers, and pathOverride', () {
    test('humanizeNativeActivity returns secret-free friendly labels', () {
      expect(
        CreatorEngine.humanizeNativeActivity('run_command', {
          'CommandLine': 'ffmpeg -i input.mp4 -headers "Authorization: Bearer sk_secret_123" out.mp4',
        }),
        'Rendering video…',
      );
      expect(
        CreatorEngine.humanizeNativeActivity('run_command', {
          'CommandLine': 'npx remotion render src/index.ts Main out.mp4',
        }),
        'Rendering Remotion video…',
      );
      expect(
        CreatorEngine.humanizeNativeActivity('run_command', {
          'CommandLine': 'python build.py --api-key=super_secret_value',
        }),
        'Running script…',
      );
      expect(
        CreatorEngine.humanizeNativeActivity('write_file', {
          'Path': r'C:\Users\alice\proj\src\Scene.tsx',
        }),
        'Writing animation code…',
      );
      expect(
        CreatorEngine.humanizeNativeActivity('write_file', {
          'Path': r'C:\Users\alice\proj\render.py',
        }),
        'Writing script…',
      );
      expect(
        CreatorEngine.humanizeNativeActivity('read_url', {
          'url': 'https://private.example.com/hook?token=xyz999',
        }),
        'Reading web page…',
      );

      final zapierLabel = CreatorEngine.humanizeNativeActivity(
        'mcp(zapier_zapier/send_email)',
        {'token': 'secret_abc'},
      );
      expect(zapierLabel.toLowerCase(), contains('zapier'));
      expect(zapierLabel, isNot(contains('send_email')));
      expect(zapierLabel, isNot(contains('secret_abc')));

      expect(
        CreatorEngine.humanizeNativeActivity('mcp(creator/ca_add_task)', {}),
        'Updating Creator Agent…',
      );
      expect(
        CreatorEngine.humanizeNativeActivity('mcp_creator_ping_creator', {}),
        'Updating Creator Agent…',
      );
      final v167Zapier = CreatorEngine.humanizeNativeActivity(
        'mcp_zapier_send_email',
        {'token': 'secret_xyz'},
      );
      expect(v167Zapier, 'Using Zapier…');
      expect(v167Zapier, isNot(contains('send_email')));
      expect(v167Zapier, isNot(contains('secret_xyz')));
    });

    test('friendlyError maps auth failures to Settings → Antigravity CLI', () {
      for (final raw in [
        'authentication failed',
        'waiting for authentication',
        'auth timed out',
        'not signed in',
        'HTTP 401 unauthorized',
      ]) {
        expect(
          CreatorEngine.friendlyError(raw),
          contains('Settings → Antigravity CLI'),
          reason: raw,
        );
      }
    });

    test('parseAntigravityVersion extracts semver and strips ANSI', () {
      expect(AccountBackend.parseAntigravityVersion('\x1B[32magy version 1.6.7\x1B[0m'), '1.6.7');
      expect(AccountBackend.parseAntigravityVersion('1.7.0-beta.2'), '1.7.0-beta.2');
      expect(AccountBackend.parseAntigravityVersion('unknown build'), isNull);
    });

    test('parseAntigravityPlugins counts total and enabled plugins', () {
      final raw = 'header\n[{"name":"a","enabled":true},{"name":"b","enabled":false},{"name":"c","enabled":true}]\nfooter';
      expect(AccountBackend.parseAntigravityPlugins(raw), (3, 2));
      expect(AccountBackend.parseAntigravityPlugins('not json'), (0, 0));
      expect(AccountBackend.parseAntigravityPlugins('[]'), (0, 0));
    });

    test('parseAntigravityMcpNames extracts names only without leaking URLs, tokens, or headers', () {
      final jsonRaw = jsonEncode({
        'mcpServers': {
          'creator': {
            'serverUrl': 'http://127.0.0.1:1234/mcp',
            'headers': {'Authorization': 'Bearer super_secret_token_value'},
          },
          'zapier': {
            'serverUrl': 'https://mcp.zapier.com/api?token=leaked',
          },
          'https://bad.example.com': {},
        },
      });
      final fromJson = AccountBackend.parseAntigravityMcpNames(jsonRaw);
      expect(fromJson, ['creator', 'zapier']);
      expect(fromJson.join(' '), isNot(contains('http')));
      expect(fromJson.join(' '), isNot(contains('Bearer')));
      expect(fromJson.join(' '), isNot(contains('super_secret_token_value')));
      expect(fromJson.join(' '), isNot(contains('leaked')));

      const tableRaw = '''
MCP Servers:
Name      Status    URL
--------  --------  -------------------------
creator   enabled   http://127.0.0.1:9999/mcp
authorization  http  token
bearer    enabled   secret
mobbin:   enabled   https://mobbin.example/mcp?key=abc123
- pascal  (stdio)   token=xyz789
''';
      final fromTable = AccountBackend.parseAntigravityMcpNames(tableRaw);
      expect(fromTable, ['creator', 'mobbin', 'pascal']);
      expect(fromTable.join(' '), isNot(contains('http')));
      expect(fromTable.join(' '), isNot(contains('abc123')));
      expect(fromTable.join(' '), isNot(contains('xyz789')));
      expect(fromTable.join(' '), isNot(contains('authorization')));
      expect(fromTable.join(' '), isNot(contains('bearer')));
      expect(fromTable.join(' '), isNot(contains('token')));
      expect(fromTable.join(' '), isNot(contains('secret')));
    });

    test('AccountBackend.pathOverride appends deduped dirs preserving Path/PATH casing', () {
      if (Platform.isWindows) {
        final envMixed = {'Path': r'C:\Windows\System32;C:\Tools\ffmpeg\'};
        final override = AccountBackend.pathOverride(envMixed, [
          r'c:\tools\ffmpeg',
          r'C:\App\engines',
          r'C:\App\engines\',
          '',
          r'C:\App\piper',
        ]);
        expect(override.keys, ['Path']);
        expect(
          override['Path'],
          r'C:\Windows\System32;C:\Tools\ffmpeg\;C:\App\engines;C:\App\piper',
        );
        // Existing map not mutated.
        expect(envMixed['Path'], r'C:\Windows\System32;C:\Tools\ffmpeg\');

        // All duplicates -> empty override.
        expect(
          AccountBackend.pathOverride(
            {'PATH': r'C:\App\engines;C:\App\piper'},
            [r'c:\app\engines\', r'C:\APP\PIPER'],
          ),
          isEmpty,
        );

        // Preserves uppercase PATH key casing too.
        final overrideUpper = AccountBackend.pathOverride(
          {'PATH': r'C:\Sys'},
          [r'C:\Extra'],
        );
        expect(overrideUpper.keys, ['PATH']);
        expect(overrideUpper['PATH'], r'C:\Sys;C:\Extra');
      } else {
        final override = AccountBackend.pathOverride(
          {'PATH': '/usr/bin:/bin'},
          ['/bin', '/opt/engines'],
        );
        expect(override, {'PATH': '/usr/bin:/bin:/opt/engines'});
      }
    });
  });
}
