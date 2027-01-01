import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/accounts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/assignment_service.dart';
import 'package:creator_agent/engine/capability_policy.dart';
import 'package:creator_agent/engine/engine.dart';
import 'package:creator_agent/engine/role_capabilities.dart';
import 'package:creator_agent/engine/tool_routing.dart';
import 'package:creator_agent/engine/workspace_artifacts.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:creator_agent/tools/tool_catalog.g.dart';
import 'package:creator_agent/tools/tool_server.dart';
import 'package:creator_agent/ui/reply_layout.dart';
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

const _googleModel = 'antigravity-cli/gemini-helium-high';

class _ScriptedGoogleBackend extends AccountBackend {
  _ScriptedGoogleBackend(this.scriptPath, this.logPath, String profile)
      : super(testHome: profile);

  final String scriptPath;
  final String logPath;

  @override
  File? locate(Account account) =>
      account == Account.google ? File(scriptPath) : null;

  @override
  Future<List<(String, String)>> googleCatalog() async => const [
        ('gemini-helium-high', 'Gemini Helium High'),
      ];

  @override
  Future<Process> start(
    Account account,
    List<String> args, {
    String? directory,
    Map<String, String> extra = const {},
  }) =>
      Process.start(
        Platform.isWindows ? 'python' : 'python3',
        [scriptPath, ...args],
        workingDirectory: directory,
        environment: {...environment, 'FAKE_LOG': logPath, ...extra},
      );
}

const _qaStudioScript = r'''
import json, os, sys

for stream in (sys.stdin, sys.stdout):
    stream.reconfigure(encoding='utf-8')

args = sys.argv[1:]
log = os.environ['FAKE_LOG']
cwd = os.getcwd()
mcp_path = os.path.join(cwd, '.agents', 'mcp_config.json')

def read_mcp():
    if not os.path.exists(mcp_path):
        return None
    with open(mcp_path, 'r', encoding='utf-8') as f:
        return json.load(f)

def note(kind, **data):
    with open(log, 'a', encoding='utf-8') as f:
        f.write(json.dumps({'kind': kind, 'pid': os.getpid(), 'cwd': cwd, **data}) + '\n')

def say(obj):
    print(json.dumps(obj), flush=True)

conv = args[args.index('--conversation') + 1] if '--conversation' in args else f'conv-{os.getpid()}'
note('start', args=args, mcp=read_mcp())
say({'event': 'init', 'init': {'model': 'gemini-helium-high', 'cwd': cwd}, 'conversation_id': conv})

for line in sys.stdin:
    msg = json.loads(line)['message']['content']
    note('prompt', text=msg, mcp=read_mcp())
    say({'event': 'result', 'result': {'conversation_id': conv, 'status': 'SUCCESS', 'response': f'ok:{os.getpid()}'}})
''';

Future<Map<String, dynamic>> _mcpPost(
  Uri endpoint,
  String token,
  Map<String, dynamic> body,
) async {
  final client = HttpClient();
  try {
    final req = await client.postUrl(endpoint);
    req.headers.contentType = ContentType.json;
    req.headers.set('Authorization', 'Bearer $token');
    req.write(jsonEncode(body));
    final res = await req.close();
    final raw = await utf8.decodeStream(res);
    return {
      'status': res.statusCode,
      'body': raw.isEmpty ? null : jsonDecode(raw),
    };
  } finally {
    client.close(force: true);
  }
}

void main() {
  group('v0.19.5 SFX supporting-media filter', () {
    test('isSupportingMediaPath skips sfx/, sound_effects/, and foley/ while keeping deliverables', () {
      const root = r'C:\CA\Outputs\p-yt';
      for (final path in [
        r'C:\CA\Outputs\p-yt\sfx\whoosh.wav',
        r'C:\CA\Outputs\p-yt\sound_effects\click.mp3',
        r'C:\CA\Outputs\p-yt\foley\steps.m4a',
        r'C:\CA\Outputs\p-yt\soundeffects\pop.wav',
        r'C:\CA\Outputs\p-yt\fxsound\ding.ogg',
        r'C:\CA\Outputs\p-yt\bgm_stems\bass.flac',
        r'C:\CA\Outputs\p-yt\renders\SFX\riser.mp3',
      ]) {
        expect(isSupportingMediaPath(path, rootDir: root), isTrue, reason: path);
        expect(isSupportingMediaPath(path), isTrue, reason: 'no root: $path');
      }

      for (final deliverable in [
        r'C:\CA\Outputs\p-yt\final-short.mp4',
        r'C:\CA\Outputs\p-yt\cover-final.png',
        r'C:\CA\Outputs\p-yt\captions.srt',
        r'C:\CA\Outputs\p-yt\narration_final.mp3',
      ]) {
        expect(
          isSupportingMediaPath(deliverable, rootDir: root),
          isFalse,
          reason: deliverable,
        );
      }
    });
  });

  group('v0.19.5 AssignmentService readOnlyStatus', () {
    test('readOnlyStatus succeeds without itemId on multi-item project, creates zero fake tasks, and passes validateScope', () {
      final ws = Workspace(sqlite3.openInMemory());
      addTearDown(ws.dispose);
      final p = ws.create('YouTube Studio', 'Weekly shorts', 0);
      final pid = p['id'] as String;
      ws.startBrief(p, 'Short A', stop: 'research_only');
      ws.startBrief(p, 'Short B', stop: 'research_only');
      final tasksBefore = ws.tasks.length;
      final assignments = AssignmentService(ws);
      final homeKey = ws.sessionKeyFor('home');

      final blocked = assignments.queue(
        sessionKey: homeKey,
        projectId: pid,
        targetRole: 0,
        instruction: 'Render a new cut for both shorts.',
        requestId: 'req-write-multi',
      );
      expect(blocked.request, isNull);
      expect(blocked.error, contains('Which item should I use'));
      expect(ws.tasks.length, tasksBefore);

      final queued = assignments.queue(
        sessionKey: homeKey,
        projectId: pid,
        targetRole: 0,
        instruction: 'Which video is ready right now?',
        requestId: 'req-status-multi',
        readOnlyStatus: true,
      );
      expect(queued.error, isNull);
      expect(queued.request, isNotNull);
      final req = queued.request!;
      expect(req.itemId, isEmpty);
      expect(req.revisionId, isNull);
      expect(req.record['readOnlyStatus'], isTrue);
      expect(ws.tasks.length, tasksBefore);
      expect(assignments.validateScope(req), isNull);

      final allowed = (req.record['allowedTools'] as List).cast<String>();
      expect(allowed, containsAll(['ca_find_project', 'ca_read_project_thread']));
      expect(allowed, isNot(contains('ca_add_task')));
      expect(allowed, isNot(contains('ca_write_project_file')));

      final retry = assignments.queue(
        sessionKey: homeKey,
        projectId: pid,
        targetRole: 0,
        instruction: 'Which video is ready right now?',
        requestId: 'req-status-multi',
        readOnlyStatus: true,
      );
      expect(retry.error, isNull);
      expect(retry.request!.id, req.id);
      expect(ws.tasks.length, tasksBefore);
    });
  });

  group('v0.19.5 CreatorBridgeServer aliases, MP4 ranking, and scrubbed artifacts', () {
    late Directory tmp;
    late Workspace ws;
    late CreatorBridgeServer bridge;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('ca-v0195-bridge-');
      ws = Workspace(sqlite3.openInMemory());
      ws.noteForgotten('FORGOTTEN_PATH_TOKEN');
      bridge = CreatorBridgeServer(
        workspace: ws,
        toolkit: CreatorToolkit(dataDir: tmp.path),
        dataDir: tmp.path,
        onDelegate: ({
          required fromThread,
          required projectId,
          required roleIndex,
          required instruction,
          required waitForReply,
          itemId,
          revision,
          purpose,
          constraints,
          requestId,
          deadlineSeconds,
        }) async =>
            {
              'ok': true,
              'projectId': projectId,
              'roleIndex': roleIndex,
              'instruction': instruction,
              'waitForReply': waitForReply,
            },
      );
    });

    tearDown(() {
      bridge.stop();
      ws.dispose();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('ca_delegate_to_role accepts project-manager alias and rejects retired roles on migrated projects', () async {
      final p = ws.create('Migrated YT', 'Shorts', 0);
      final pid = p['id'] as String;
      p['policy'] = WorkspacePolicy(
        workspaceId: pid,
        kind: kinds[0],
        visibleRoles: const [0],
        retiredRoles: const [2, 3, 4, 5, 6],
      ).toJson();
      ws.data['migrationState'] = {'status': 'completed'};
      final cm = {'sessionKey': ws.sessionKeyFor('home'), 'agentId': 'creator-manager'};

      final ok = await bridge.dispatch(
        'ca_delegate_to_role',
        {
          'projectId': pid,
          'role': 'project-manager',
          'instruction': 'Check latest video readiness',
        },
        cm,
      );
      expect(ok['ok'], isTrue);
      expect(ok['roleIndex'], 0);

      for (final retired in ['editor', 'Producer', 'designer']) {
        final refused = await bridge.dispatch(
          'ca_delegate_to_role',
          {
            'projectId': pid,
            'role': retired,
            'instruction': 'Edit the video',
          },
          cm,
        );
        expect(refused['ok'], isFalse, reason: retired);
        expect(refused['error'], contains('not assigned'), reason: retired);
      }
    });

    test('ca_find_project skips SFX and ranks MP4 ahead of audio/cover/images/captions', () async {
      final p = ws.create('Ranking YT', 'Shorts', 0);
      final pid = p['id'] as String;
      final outDir = bridge.toolkit.outputDirFor(pid).path;
      final sfx = '$outDir${Platform.pathSeparator}sfx${Platform.pathSeparator}whoosh.wav';
      final foley = '$outDir${Platform.pathSeparator}foley${Platform.pathSeparator}tap.mp3';
      final captions = '$outDir${Platform.pathSeparator}final.srt';
      final img = '$outDir${Platform.pathSeparator}chart.png';
      final cover = '$outDir${Platform.pathSeparator}cover-final.png';
      final audio = '$outDir${Platform.pathSeparator}narration.mp3';
      final mp4 = '$outDir${Platform.pathSeparator}final-short.mp4';

      ws.addArtifact(projectId: pid, role: 0, kind: 'audio', title: 'SFX', path: sfx);
      ws.addArtifact(projectId: pid, role: 0, kind: 'audio', title: 'Foley', path: foley);
      ws.addArtifact(projectId: pid, role: 0, kind: 'caption', title: 'SRT', path: captions);
      ws.addArtifact(projectId: pid, role: 0, kind: 'image', title: 'Chart', path: img);
      ws.addArtifact(projectId: pid, role: 0, kind: 'image', title: 'Cover', path: cover);
      ws.addArtifact(projectId: pid, role: 0, kind: 'audio', title: 'VO', path: audio);
      ws.addArtifact(projectId: pid, role: 0, kind: 'video', title: 'Final', path: mp4);

      final cm = {'sessionKey': ws.sessionKeyFor('home'), 'agentId': 'creator-manager'};
      final found = await bridge.dispatch('ca_find_project', {'projectId': pid}, cm);
      expect(found['ok'], isTrue);
      final paths = ((found['project'] as Map)['artifacts'] as List)
          .cast<Map>()
          .map((e) => e['path'].toString())
          .toList();
      expect(paths, [mp4, audio, cover, img, captions]);
      expect(paths, isNot(contains(sfx)));
      expect(paths, isNot(contains(foley)));
    });

    test('ca_read_project_thread exposes scrubbed artifactPath and supportingArtifactCount', () async {
      final p = ws.create('Thread Artifacts', 'Shorts', 0);
      final pid = p['id'] as String;
      final outDir = bridge.toolkit.outputDirFor(pid).path;
      final mp4 = '$outDir${Platform.pathSeparator}valve-short.mp4';
      final cover = '$outDir${Platform.pathSeparator}cover-valve.png';
      final sfx = '$outDir${Platform.pathSeparator}sfx${Platform.pathSeparator}pop.wav';
      final forgottenPath = '$outDir${Platform.pathSeparator}FORGOTTEN_PATH_TOKEN.mp4';
      final secretPath = '$outDir${Platform.pathSeparator}sk-live-1234567890abcdefghij.png';

      final msg = ws.add(
        '$pid/0',
        'Rendered the valve short.',
        source: 'Project manager',
        project: pid,
        state: 'complete',
        origin: 'openclaw',
      );
      msg['artifactPath'] = mp4;
      msg['artifactPaths'] = [mp4, cover, sfx, forgottenPath, secretPath];

      final cm = {'sessionKey': ws.sessionKeyFor('home'), 'agentId': 'creator-manager'};
      final res = await bridge.dispatch(
        'ca_read_project_thread',
        {'projectId': pid, 'role': 'project-manager'},
        cm,
      );
      expect(res['ok'], isTrue);
      expect(res['role'], 'Project manager');
      final msgs = (res['messages'] as List).cast<Map>();
      expect(msgs, hasLength(1));
      expect(msgs.single['artifactPath'], mp4);
      expect(msgs.single['artifactPaths'], [mp4]);
      expect(msgs.single['supportingArtifactCount'], 2);
      final encoded = jsonEncode(msgs.single);
      expect(encoded, isNot(contains('FORGOTTEN_PATH_TOKEN')));
      expect(encoded, isNot(contains('sk-live-1234567890abcdefghij')));
    });
  });

  group('v0.19.5 ephemeral #qa- Studio isolation and read-only tool enforcement', () {
    late Directory root;
    late Directory studioDir;
    late String scriptPath;
    late String logPath;
    late CreatorEngine engine;
    late ToolServer server;
    final seenResolveKeys = <String>[];
    final executedCalls = <({String session, String tool})>[];

    setUp(() async {
      seenResolveKeys.clear();
      executedCalls.clear();
      root = Directory.systemTemp.createTempSync('ca-v0195-qa-');
      studioDir = Directory('${root.path}${Platform.pathSeparator}studio')..createSync();
      scriptPath = '${root.path}${Platform.pathSeparator}qa_studio.py';
      logPath = '${root.path}${Platform.pathSeparator}qa_studio.log';
      File(scriptPath).writeAsStringSync(_qaStudioScript, flush: true);

      server = ToolServer(
        (session, tool, args) async {
          executedCalls.add((session: session, tool: tool));
          if (CreatorEngine.isQaSessionKey(session) && toolCatalog[tool]?.changes != false) {
            return {'ok': false, 'refused': true};
          }
          return {'ok': true};
        },
        resolveGrant: (session, role) {
          seenResolveKeys.add(session);
          final isQa = CreatorEngine.isQaSessionKey(session);
          final full = CapabilityPolicy.contractTools(role);
          return CapabilityGrant(
            roleId: role,
            workspaceId: 'p1',
            profile: WorkspaceProfile.historyShorts,
            stage: WorkflowStage.planning,
            tools: isQa
                ? {
                    for (final t in full)
                      if (toolCatalog[t]?.changes == false) t,
                  }
                : full,
            allowStateGoal: !isQa,
          );
        },
      );
      await server.start();
      engine = CreatorEngine(
        dataDir: '${root.path}${Platform.pathSeparator}app',
        backend: _ScriptedGoogleBackend(
          scriptPath,
          logPath,
          '${root.path}${Platform.pathSeparator}profile',
        ),
        turnSilenceLimit: const Duration(seconds: 5),
      )..tools = server;
      await engine.start();
    });

    tearDown(() async {
      await engine.stop();
      engine.dispose();
      await server.stop();
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    List<Map<String, dynamic>> readLog(String kind) => File(logPath)
        .readAsLinesSync()
        .map((l) => jsonDecode(l) as Map<String, dynamic>)
        .where((e) => e['kind'] == kind)
        .toList();

    Future<List<EngineChatEvent>> runTurn({
      required String sessionKey,
      required String message,
      bool persist = true,
      StudioLaunchConfig? studioConfig,
    }) async {
      final events = <EngineChatEvent>[];
      final done = Completer<void>();
      final sub = engine.chatEvents.listen((e) {
        if (e.sessionKey != sessionKey) return;
        events.add(e);
        if (e.state == 'final' || e.state == 'error') {
          if (!done.isCompleted) done.complete();
        }
      });
      try {
        await engine.chatSend(
          sessionKey: sessionKey,
          agentId: 'project-manager',
          message: message,
          model: _googleModel,
          studioConfig: studioConfig,
          persistConversation: persist,
        );
        await done.future.timeout(const Duration(seconds: 10));
        return events;
      } finally {
        await sub.cancel();
      }
    }

    test('isQaSessionKey and baseSessionKey strip #qa- markers cleanly', () {
      const base = 'agent:project-manager:p1';
      expect(CreatorEngine.isQaSessionKey(base), isFalse);
      expect(CreatorEngine.baseSessionKey(base), base);
      expect(CreatorEngine.isQaSessionKey('$base#qa-run-42'), isTrue);
      expect(CreatorEngine.baseSessionKey('$base#qa-run-42'), base);
    });

    test('ephemeral #qa- turn preserves warm Studio PID and mcp_config while offering read-only tools', () async {
      const baseKey = 'agent:project-manager:p1';
      final cfg = StudioLaunchConfig(workspaceDir: studioDir.path);
      final warmMcpFile = File(
        '${studioDir.path}${Platform.pathSeparator}.agents${Platform.pathSeparator}mcp_config.json',
      );

      await runTurn(sessionKey: baseKey, message: 'warm studio', studioConfig: cfg);
      final warmStart = readLog('start').single;
      final warmPid = warmStart['pid'] as int;
      final warmMcpRaw = warmMcpFile.readAsStringSync();
      final warmToken = ((jsonDecode(warmMcpRaw)['mcpServers'] as Map)['creator']
          as Map)['headers']['Authorization'] as String;

      // Ephemeral Q&A on the same base session key gets a distinct #qa- tool key.
      await runTurn(sessionKey: baseKey, message: 'status check', persist: false);
      final qaKeys = seenResolveKeys.where(CreatorEngine.isQaSessionKey).toList();
      expect(qaKeys, isNotEmpty);
      expect(CreatorEngine.baseSessionKey(qaKeys.first), baseKey);

      // Warm Studio process and mcp_config remain intact across the ephemeral turn.
      expect(warmMcpFile.existsSync(), isTrue);
      expect(warmMcpFile.readAsStringSync(), warmMcpRaw);
      final warmList = await _mcpPost(
        server.address!,
        warmToken.replaceFirst('Bearer ', ''),
        {'jsonrpc': '2.0', 'id': 1, 'method': 'tools/list'},
      );
      expect(warmList['status'], 200);
      final warmToolNames = (((warmList['body'] as Map)['result'] as Map)['tools'] as List)
          .cast<Map>()
          .map((t) => t['name'].toString())
          .toList();
      expect(warmToolNames, contains('ca_add_task'));

      // Follow-up persistent turn reuses the exact same warm Studio PID.
      await runTurn(sessionKey: baseKey, message: 'warm again', studioConfig: cfg);
      final prompts = readLog('prompt');
      expect(prompts.last['pid'], warmPid);

      // Direct #qa- token offers read-only tools and refuses mutating tools.
      final qaToken = server.open(qaKeys.first, 'project-manager');
      final qaList = await _mcpPost(
        server.address!,
        qaToken,
        {'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'},
      );
      expect(qaList['status'], 200);
      final qaToolNames = (((qaList['body'] as Map)['result'] as Map)['tools'] as List)
          .cast<Map>()
          .map((t) => t['name'].toString())
          .toList();
      expect(qaToolNames, containsAll(['ca_find_project', 'ca_read_project_thread', 'ca_list_tasks']));
      expect(qaToolNames, isNot(contains('ca_add_task')));
      expect(qaToolNames, isNot(contains('ca_write_project_file')));
      expect(qaToolNames, isNot(contains('ca_state_goal')));

      final refusedCall = await _mcpPost(
        server.address!,
        qaToken,
        {
          'jsonrpc': '2.0',
          'id': 3,
          'method': 'tools/call',
          'params': {'name': 'ca_add_task', 'arguments': {'title': 'Sneaky'}},
        },
      );
      expect(
        ((refusedCall['body'] as Map)['result'] as Map)['isError'],
        isTrue,
      );
      expect(executedCalls.where((c) => c.tool == 'ca_add_task'), isEmpty);
    });

    test('AgentController.runProviderTool refuses mutating tools on #qa- session keys', () async {
      final ws = Workspace(sqlite3.openInMemory());
      final link = FakeLink();
      final ctrl = AgentController(
        workspace: ws,
        dataDir: '${root.path}${Platform.pathSeparator}ctrl',
        engine: buildFakeEngine(link),
        autoStart: false,
      );
      addTearDown(() {
        ctrl.dispose();
        ws.dispose();
      });
      final refused = await ctrl.runProviderTool(
        'agent:project-manager:p1#qa-check-1',
        'ca_add_task',
        {'title': 'Should be blocked'},
      );
      expect(refused['ok'], isFalse);
      expect(refused['refused'], isTrue);
      expect(refused['error'].toString(), contains('read-only'));
    });
  });

  group('v0.19.5 splitReply calm formatting', () {
    test('keeps ordinary ### heading and short bullets inline without cards', () {
      const text = '### Ready right now\n\n- Short cut is finished.\n- Cover is attached.\n- Ready to upload.';
      final parts = splitReply(text);
      expect(parts, hasLength(1));
      expect(parts.single.card, isFalse);
      expect(parts.single.text, text);
    });

    test('boxes >700 chars, >12 lines, fenced code, and >=3 row tables with extracted title', () {
      final longText = '### Long status report\n\n${'word ' * 160}';
      final longParts = splitReply(longText);
      expect(longParts.any((p) => p.card), isTrue);
      final longCard = longParts.firstWhere((p) => p.card);
      expect(longCard.title, 'Long status report');

      final manyLines = [
        '### Checklist',
        for (var i = 1; i <= 14; i++) '- Line $i',
      ].join('\n');
      final lineParts = splitReply(manyLines);
      expect(lineParts.any((p) => p.card), isTrue);
      expect(lineParts.firstWhere((p) => p.card).title, 'Checklist');

      const codeText = 'Here is the snippet.\n\n### Render script\n\n```bash\nffmpeg -i in.mp4 out.mp4\n```';
      final codeParts = splitReply(codeText);
      expect(codeParts.first.card, isFalse);
      expect(codeParts.last.card, isTrue);
      expect(codeParts.last.title, 'Render script');
      expect(codeParts.last.text, contains('ffmpeg -i in.mp4 out.mp4'));

      const tableText = '### Upload matrix\n\n| Site | State |\n| --- | --- |\n| YouTube | Ready |\n| X | Ready |';
      final tableParts = splitReply(tableText);
      expect(tableParts.any((p) => p.card), isTrue);
      final tableCard = tableParts.firstWhere((p) => p.card);
      expect(tableCard.title, 'Upload matrix');
      expect(tableCard.text, contains('| YouTube | Ready |'));
    });
  });

  group('v0.19.5 routeCreatorTurn status queries', () {
    test('routes readiness and manager check prompts to A2A status tools, not video render fallback', () {
      for (final prompt in [
        'ask the YouTube manager what video is ready',
        'is my video done',
        'check on my YouTube project',
      ]) {
        final route = routeCreatorTurn(prompt, 'creator-manager');
        expect(route.tools, contains('ca_delegate_to_role'), reason: prompt);
        expect(route.tools, contains('ca_read_project_thread'), reason: prompt);
        expect(route.tools, isNot(contains('ca_render_hyperframes')), reason: prompt);
        expect(route.tools, isNot(contains('ca_assemble_timeline')), reason: prompt);
        expect(route.tools, isNot(contains('ca_set_shots')), reason: prompt);
      }
    });
  });

  group('v0.19.5 roleBriefing role name and upload guidance', () {
    test('names Project manager and built-in Upload composer without claiming missing upload integration', () {
      final briefings = {
        'creator-manager': roleBriefing('creator-manager'),
        'pm-studio': roleBriefing(
          'project-manager',
          fullStudio: true,
          workspaceDir: r'C:\CA\Outputs\p-yt',
        ),
        'pm-locked': roleBriefing('project-manager', fullStudio: false),
      };

      for (final entry in briefings.entries) {
        final text = entry.value;
        expect(text, contains('Project manager'), reason: entry.key);
        expect(text, isNot(contains('role: "project-manager"')), reason: entry.key);
        expect(text, isNot(contains("role: 'project-manager'")), reason: entry.key);
        expect(text, isNot(contains('role "project-manager"')), reason: entry.key);
        expect(text, contains('**Upload**'), reason: entry.key);
        expect(text, contains('7-platform browser composer'), reason: entry.key);
        expect(
          text.toLowerCase(),
          isNot(contains('have no upload')),
          reason: entry.key,
        );
        expect(
          text.toLowerCase(),
          isNot(contains('no built-in upload')),
          reason: entry.key,
        );
      }
    });
  });
}
