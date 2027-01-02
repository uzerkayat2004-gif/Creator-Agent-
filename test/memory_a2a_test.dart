import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/project_memory.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/accounts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/capability_policy.dart';
import 'package:creator_agent/engine/engine.dart';
import 'package:creator_agent/engine/tool_routing.dart';
import 'package:creator_agent/engine/workspace_artifacts.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

const _gModel = 'antigravity-cli/gemini-helium-high';

class _ScriptedGoogleBackend extends AccountBackend {
  _ScriptedGoogleBackend(this.scriptPath, this.logPath, String profile)
      : super(testHome: profile);

  final String scriptPath;
  final String logPath;

  @override
  File? locate(Account account) => File('provider');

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
        environment: {'FAKE_LOG': logPath, ...extra},
      );
}

const _scriptedGooglePy = r'''
import json, os, sys, time

for stream in (sys.stdin, sys.stdout):
    stream.reconfigure(encoding='utf-8')

args = sys.argv[1:]
log = os.environ['FAKE_LOG']

def note(kind, **data):
    with open(log, 'a', encoding='utf8') as f:
        f.write(json.dumps({'kind': kind, 'cwd': os.getcwd(), **data}) + '\n')

def say(obj):
    print(json.dumps(obj), flush=True)

chat = args[args.index('--conversation') + 1] if '--conversation' in args else f'conv-{os.getpid()}-studio123'
note('start', args=args, conv=chat)
say({'event': 'init', 'conversation_id': chat})

for line in sys.stdin:
    msg = json.loads(line)['message']['content']
    note('prompt', text=msg, conv=chat)
    if 'timeout_after_step' in msg:
        say({'event': 'step_update', 'conversation_id': 'step-saved-9999', 'step_update': {'step_index': 1, 'text_delta': 'Working...'}})
        time.sleep(60)
    if 'crash_after_init' in msg:
        sys.exit(2)
    if 'error_after_step' in msg:
        say({'event': 'step_update', 'conversation_id': 'step-err-8888', 'step_update': {'step_index': 1, 'text_delta': 'Halfway...'}})
        time.sleep(0.05)
        say({'event': 'result', 'result': {'status': 'ERROR', 'error': 'boom failed'}})
        continue
    say({'event': 'result', 'result': {'conversation_id': chat, 'status': 'SUCCESS', 'response': f'ok:{chat}'}})
''';

void main() {
  group('ProjectMemorySync.syncFiles and buildDigest', () {
    late Directory projDir;

    setUp(() {
      projDir = Directory.systemTemp.createTempSync('ca-proj-mem-');
    });

    tearDown(() {
      if (projDir.existsSync()) projDir.deleteSync(recursive: true);
    });

    test('atomically writes PROJECT_MEMORY.md and PRODUCTION_LOG.md, skips unchanged writes, and excludes private/forgotten/secret entries', () async {
      final now = DateTime.now();
      final project = {
        'id': 'p-yt',
        'name': 'YouTube Explainer',
        'policy': {
          'kind': 'YouTube Short',
          'language': 'English',
          'audience': 'Devs',
          'style': 'Tight pacing',
        },
      };
      final memories = [
        {
          'id': 'm1',
          'projectId': 'p-yt',
          'confirmed': true,
          'kind': 'preference',
          'text': 'Always open with a 2-second visual hook.',
          'updatedAt': now.toIso8601String(),
        },
        {
          'id': 'm2',
          'projectId': '',
          'confirmed': true,
          'kind': 'rule',
          'text': 'Keep captions crisp and readable on mobile.',
          'updatedAt': now.toIso8601String(),
        },
        {
          'id': 'm3',
          'projectId': 'p-yt',
          'confirmed': false,
          'kind': 'lesson',
          'text': 'BT.709 color tags fixed washed-out blacks in export.',
          'updatedAt': now.toIso8601String(),
        },
        {
          'id': 'm4',
          'projectId': '',
          'confirmed': false,
          'kind': 'lesson',
          'text': 'GLOBAL_UNCONFIRMED_SHOULD_NOT_APPEAR',
          'updatedAt': now.toIso8601String(),
        },
        // Must ALL be excluded:
        {
          'id': 'm-priv',
          'projectId': 'p-yt',
          'confirmed': true,
          'private': true,
          'text': 'PRIVATE_SENTINEL_XYZ',
        },
        {
          'id': 'm-forg',
          'projectId': 'p-yt',
          'confirmed': true,
          'forgotten': true,
          'text': 'FORGOTTEN_SENTINEL_XYZ',
        },
        {
          'id': 'm-forg-status',
          'projectId': 'p-yt',
          'confirmed': true,
          'status': 'forgotten',
          'text': 'FORGOTTEN_STATUS_SENTINEL',
        },
        {
          'id': 'm-excl',
          'projectId': 'p-yt',
          'confirmed': true,
          'excluded': true,
          'text': 'EXCLUDED_SENTINEL_XYZ',
        },
        {
          'id': 'm-exp',
          'projectId': 'p-yt',
          'confirmed': true,
          'expiresAt': now.subtract(const Duration(days: 1)).toIso8601String(),
          'text': 'EXPIRED_SENTINEL_XYZ',
        },
        {
          'id': 'm-nick',
          'projectId': 'p-yt',
          'confirmed': true,
          'kind': 'nickname',
          'text': 'NICKNAME_SENTINEL_XYZ',
        },
        {
          'id': 'm-sec',
          'projectId': 'p-yt',
          'confirmed': true,
          'text': 'Use Bearer supersecret_token_99999 and api_key=sk-live-secret123456',
        },
      ];
      final artifacts = [
        {
          'id': 'a-vid',
          'projectId': 'p-yt',
          'itemId': 'item-1',
          'title': 'Automate the Edit v2',
          'kind': 'video',
          'path': '${projDir.path}${Platform.pathSeparator}automate-the-edit-animated-v2.mp4',
          'summary': 'Final Short export',
          'updatedAt': now.toIso8601String(),
        },
        {
          'id': 'a-cov',
          'projectId': 'p-yt',
          'itemId': 'item-1',
          'title': 'Cover v2',
          'kind': 'image',
          'path': '${projDir.path}${Platform.pathSeparator}cover-automate-the-edit-v2.png',
          'updatedAt': now.toIso8601String(),
        },
        {
          'id': 'a-still',
          'projectId': 'p-yt',
          'itemId': 'item-1',
          'title': 'Hook still',
          'kind': 'image',
          'path': '${projDir.path}${Platform.pathSeparator}stills${Platform.pathSeparator}02_hook_stamp.jpg',
          'updatedAt': now.toIso8601String(),
        },
        {
          'id': 'a-frame',
          'projectId': 'p-yt',
          'itemId': 'item-1',
          'title': 'Frame dump',
          'kind': 'image',
          'path': '${projDir.path}${Platform.pathSeparator}frame-automate-the-edit-animated-v2-1-1798800642.jpg',
          'updatedAt': now.toIso8601String(),
        },
        {
          'id': 'a-priv',
          'projectId': 'p-yt',
          'private': true,
          'path': '${projDir.path}${Platform.pathSeparator}PRIVATE_VIDEO.mp4',
          'updatedAt': now.toIso8601String(),
        },
      ];
      final items = [
        {
          'id': 'item-1',
          'workspaceId': 'p-yt',
          'title': 'Automate the Edit v2',
          'stage': 'review',
          'hook': 'Why spend 4 hours cutting silences?',
          'updatedAt': now.toIso8601String(),
        },
      ];
      final tasks = [
        {'projectId': 'p-yt', 'title': 'Upload thumbnail A/B', 'status': 'open'},
        {'projectId': 'p-yt', 'title': 'PRIVATE_TASK_XYZ', 'private': true, 'status': 'open'},
      ];

      await ProjectMemorySync.syncFiles(
        projectDir: projDir.path,
        project: project,
        memories: memories,
        artifacts: artifacts,
        contentItems: items,
        posts: const [],
        tasks: tasks,
        isSupportingPath: isSupportingMediaPath,
        ownerStyleNote: 'Direct, no fluff. api_key=abc123hidden',
      );

      final memFile = File('${projDir.path}${Platform.pathSeparator}${ProjectMemorySync.memoryFileName}');
      final logFile = File('${projDir.path}${Platform.pathSeparator}${ProjectMemorySync.logFileName}');
      expect(memFile.existsSync(), isTrue);
      expect(logFile.existsSync(), isTrue);
      expect(File('${memFile.path}.tmp').existsSync(), isFalse);
      expect(File('${logFile.path}.tmp').existsSync(), isFalse);

      final memMd = memFile.readAsStringSync();
      final logMd = logFile.readAsStringSync();

      // Confirmed preferences + unconfirmed project lessons section present.
      expect(memMd, contains('## Confirmed Preferences & Rules'));
      expect(memMd, contains('Always open with a 2-second visual hook.'));
      expect(memMd, contains('Keep captions crisp and readable on mobile.'));
      expect(memMd, contains('## Project Lessons (agent notes)'));
      expect(memMd, contains('[unconfirmed] [lesson] BT.709 color tags fixed washed-out blacks in export.'));

      // Excluded sentinels & secrets absent.
      for (final banned in [
        'GLOBAL_UNCONFIRMED_SHOULD_NOT_APPEAR',
        'PRIVATE_SENTINEL_XYZ',
        'FORGOTTEN_SENTINEL_XYZ',
        'FORGOTTEN_STATUS_SENTINEL',
        'EXCLUDED_SENTINEL_XYZ',
        'EXPIRED_SENTINEL_XYZ',
        'NICKNAME_SENTINEL_XYZ',
        'supersecret_token_99999',
        'sk-live-secret123456',
        'abc123hidden',
      ]) {
        expect(memMd, isNot(contains(banned)), reason: banned);
      }

      // Production log includes final deliverables, excludes supporting stills/frames & private items.
      expect(logMd, contains('automate-the-edit-animated-v2.mp4'));
      expect(logMd, contains('cover-automate-the-edit-v2.png'));
      expect(logMd, contains('Upload thumbnail A/B'));
      expect(logMd, isNot(contains('02_hook_stamp.jpg')));
      expect(logMd, isNot(contains('frame-automate-the-edit-animated-v2-1-1798800642.jpg')));
      expect(logMd, isNot(contains('PRIVATE_VIDEO.mp4')));
      expect(logMd, isNot(contains('PRIVATE_TASK_XYZ')));

      // Unchanged-skip: backdate mtime and re-sync identical inputs; mtime stays untouched.
      final oldTime = DateTime(2025, 1, 1);
      memFile.setLastModifiedSync(oldTime);
      logFile.setLastModifiedSync(oldTime);
      await ProjectMemorySync.syncFiles(
        projectDir: projDir.path,
        project: project,
        memories: memories,
        artifacts: artifacts,
        contentItems: items,
        posts: const [],
        tasks: tasks,
        isSupportingPath: isSupportingMediaPath,
        ownerStyleNote: 'Direct, no fluff. api_key=abc123hidden',
      );
      expect(memFile.lastModifiedSync(), oldTime);
      expect(logFile.lastModifiedSync(), oldTime);
    });

    test('buildDigest handles 16+ videos within 1,200 chars and omits supporting/secret/forgotten items', () {
      final project = {'id': 'p-yt', 'name': 'YouTube Long Catalog'};
      final items = [
        for (var i = 1; i <= 18; i++)
          {
            'id': 'item-$i',
            'workspaceId': 'p-yt',
            'title': 'Episode $i — Deep Dive Into Automated Editing Workflows',
            'stage': 'review',
            'updatedAt': DateTime(2026, 1, i).toIso8601String(),
          },
      ];
      final artifacts = [
        for (var i = 1; i <= 18; i++)
          {
            'id': 'art-$i',
            'projectId': 'p-yt',
            'itemId': 'item-$i',
            'path': r'E:\Proj\episode_' '$i.mp4',
            'updatedAt': DateTime(2026, 1, i).toIso8601String(),
          },
        {
          'id': 'art-still',
          'projectId': 'p-yt',
          'itemId': 'item-18',
          'path': r'E:\Proj\stills\02_hook_stamp.jpg',
          'updatedAt': DateTime(2026, 1, 19).toIso8601String(),
        },
      ];
      final memories = [
        {
          'projectId': 'p-yt',
          'confirmed': true,
          'text': 'Prefer bold serif titles and high contrast captions.',
        },
        {
          'projectId': 'p-yt',
          'confirmed': false,
          'kind': 'lesson',
          'text': 'Verify audio peaks before final muxing.',
        },
        {
          'projectId': 'p-yt',
          'forgotten': true,
          'confirmed': true,
          'text': 'DIGEST_FORGOTTEN_SECRET',
        },
        {
          'projectId': 'p-yt',
          'confirmed': true,
          'text': 'Token Bearer topsecretbearervalue999',
        },
      ];

      final digest = ProjectMemorySync.buildDigest(
        project: project,
        memories: memories,
        artifacts: artifacts,
        contentItems: items,
        isSupportingPath: isSupportingMediaPath,
      );
      expect(digest.length, lessThanOrEqualTo(ProjectMemorySync.maxDigestChars));
      expect(digest, contains('YouTube Long Catalog'));
      expect(digest, contains('episode_18.mp4'));
      expect(digest, isNot(contains('02_hook_stamp.jpg')));
      expect(digest, isNot(contains('DIGEST_FORGOTTEN_SECRET')));
      expect(digest, isNot(contains('topsecretbearervalue999')));
    });
  });

  group('Engine continuity and conversationStamp', () {
    late Directory dir;
    late Directory studioDir;
    late String logPath;
    late String scriptPath;
    late _ScriptedGoogleBackend backend;
    late CreatorEngine engine;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('ca-cont-');
      studioDir = Directory('${dir.path}${Platform.pathSeparator}studio')..createSync();
      logPath = '${dir.path}${Platform.pathSeparator}google.log';
      scriptPath = '${dir.path}${Platform.pathSeparator}scripted_google.py';
      File(scriptPath).writeAsStringSync(_scriptedGooglePy, flush: true);
      backend = _ScriptedGoogleBackend(scriptPath, logPath, '${dir.path}${Platform.pathSeparator}profile');
      engine = CreatorEngine(
        dataDir: dir.path,
        backend: backend,
        turnSilenceLimit: const Duration(milliseconds: 800),
      );
      await engine.start();
    });

    tearDown(() async {
      await engine.stop();
      engine.dispose();
      for (var i = 0; i < 20; i++) {
        try {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
          break;
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
    });

    List<Map<String, dynamic>> logEvents() => [
          if (File(logPath).existsSync())
            for (final line in File(logPath).readAsLinesSync())
              Map<String, dynamic>.from(jsonDecode(line) as Map),
        ];

    Future<EngineChatEvent> sendTurn(
      String session,
      String message, {
      StudioLaunchConfig? studioConfig,
      bool persistConversation = true,
      String role = 'project-manager',
    }) async {
      final done = Completer<EngineChatEvent>();
      final sub = engine.chatEvents.where((e) => e.sessionKey == session).listen((e) {
        if ((e.state == 'final' || e.state == 'error') && !done.isCompleted) {
          done.complete(e);
        }
      });
      try {
        await engine.chatSend(
          sessionKey: session,
          agentId: role,
          message: message,
          model: _gModel,
          studioConfig: studioConfig,
          persistConversation: persistConversation,
        );
        return await done.future.timeout(const Duration(seconds: 15));
      } finally {
        await sub.cancel();
      }
    }

    test('preserves saved Studio conversation_id across locked and persistConversation: false turns', () async {
      const session = 'agent:project-manager:p1';
      final studioCfg = StudioLaunchConfig(workspaceDir: studioDir.path);

      // 1. Seed a Studio conversation.
      final first = await sendTurn(session, 'hello studio', studioConfig: studioCfg);
      expect(first.state, 'final');
      final savedBefore = jsonDecode(File('${dir.path}${Platform.pathSeparator}engine${Platform.pathSeparator}sessions.json').readAsStringSync()) as Map;
      final savedConv = (savedBefore[session] as Map)['google'] as String;
      expect(savedConv, isNotEmpty);
      expect(engine.remembers(session, _gModel, studioConfig: studioCfg), isTrue);

      // 2. Run a locked turn (studioConfig: null) on the same sessionKey -> fresh turn, MUST NOT drop/overwrite Studio conv!
      final locked = await sendTurn(session, 'locked status check', studioConfig: null);
      expect(locked.state, 'final');
      expect(engine.remembers(session, _gModel, studioConfig: studioCfg), isTrue);
      final afterLocked = jsonDecode(File('${dir.path}${Platform.pathSeparator}engine${Platform.pathSeparator}sessions.json').readAsStringSync()) as Map;
      expect((afterLocked[session] as Map)['google'], savedConv);

      // 3. Run a non-persistent delegated turn (persistConversation: false) -> fresh turn, does NOT overwrite saved conv!
      final delegated = await sendTurn(
        session,
        'ephemeral qa check',
        studioConfig: null,
        persistConversation: false,
      );
      expect(delegated.state, 'final');
      expect(engine.remembers(session, _gModel, studioConfig: studioCfg), isTrue);
      final afterDelegated = jsonDecode(File('${dir.path}${Platform.pathSeparator}engine${Platform.pathSeparator}sessions.json').readAsStringSync()) as Map;
      expect((afterDelegated[session] as Map)['google'], savedConv);

      // 4. Subsequent Studio turn resumes the exact saved conversation_id!
      final resumed = await sendTurn(session, 'continue studio', studioConfig: studioCfg);
      expect(resumed.state, 'final');
      expect(resumed.messageText, 'ok:$savedConv');
      final starts = logEvents().where((e) => e['kind'] == 'start').toList();
      expect((starts.last['args'] as List).join(' '), contains('--conversation $savedConv'));
    });

    test('persists conversation_id immediately on init and step_update even when turn crashes or times out', () async {
      const crashSession = 'agent:project-manager:crash';
      final crashCfg = StudioLaunchConfig(workspaceDir: studioDir.path);
      final crashed = await sendTurn(crashSession, 'crash_after_init', studioConfig: crashCfg);
      expect(crashed.state, 'error');
      expect(engine.remembers(crashSession, _gModel, studioConfig: crashCfg), isTrue);

      const timeoutSession = 'agent:project-manager:timeout';
      final timedOut = await sendTurn(timeoutSession, 'timeout_after_step', studioConfig: crashCfg);
      expect(timedOut.state, 'error');
      expect(engine.remembers(timeoutSession, _gModel, studioConfig: crashCfg), isTrue);
      final sessions = jsonDecode(File('${dir.path}${Platform.pathSeparator}engine${Platform.pathSeparator}sessions.json').readAsStringSync()) as Map;
      expect((sessions[timeoutSession] as Map)['google'], 'step-saved-9999');

      const errSession = 'agent:project-manager:err';
      final errored = await sendTurn(errSession, 'error_after_step', studioConfig: crashCfg);
      expect(errored.state, 'error');
      final sessions2 = jsonDecode(File('${dir.path}${Platform.pathSeparator}engine${Platform.pathSeparator}sessions.json').readAsStringSync()) as Map;
      expect((sessions2[errSession] as Map)['google'], 'step-err-8888');
    });

    test('conversationStamp preserves across itemId/stage/revisionId and drops on workspaceId/roleId/archived/retiredRoles', () {
      final base = CapabilityGrant(
        workspaceId: 'ws-1',
        roleId: 'project-manager',
        profile: WorkspaceProfile.historyShorts,
        stage: WorkflowStage.planning,
        itemId: 'item-1',
        revisionId: 'rev-1',
      );
      final sameBoundary = CapabilityGrant(
        workspaceId: 'ws-1',
        roleId: 'project-manager',
        profile: WorkspaceProfile.reels,
        stage: WorkflowStage.production,
        itemId: 'item-2',
        revisionId: 'rev-9',
      );
      expect(sameBoundary.conversationStamp, base.conversationStamp);
      expect(sameBoundary.matchesConversationStamp(base.conversationStamp), isTrue);
      // Backward compatibility with pre-upgrade 8-element stamp.
      expect(sameBoundary.matchesConversationStamp(base.stamp), isTrue);

      final diffWs = CapabilityGrant(
        workspaceId: 'ws-2',
        roleId: 'project-manager',
        profile: WorkspaceProfile.historyShorts,
        stage: WorkflowStage.planning,
      );
      final diffRole = CapabilityGrant(
        workspaceId: 'ws-1',
        roleId: 'researcher',
        profile: WorkspaceProfile.historyShorts,
        stage: WorkflowStage.planning,
      );
      final archived = CapabilityGrant(
        workspaceId: 'ws-1',
        roleId: 'project-manager',
        profile: WorkspaceProfile.historyShorts,
        stage: WorkflowStage.archived,
      );
      final archivedFlag = CapabilityGrant(
        workspaceId: 'ws-1',
        roleId: 'project-manager',
        profile: WorkspaceProfile.historyShorts,
        stage: WorkflowStage.planning,
        archived: true,
      );
      final retired = CapabilityGrant(
        workspaceId: 'ws-1',
        roleId: 'project-manager',
        profile: WorkspaceProfile.historyShorts,
        stage: WorkflowStage.planning,
        retiredRoles: {'researcher'},
      );
      final retiredSelf = CapabilityGrant(
        workspaceId: 'ws-1',
        roleId: 'project-manager',
        profile: WorkspaceProfile.historyShorts,
        stage: WorkflowStage.planning,
        retiredRoles: {'project-manager'},
      );

      for (final bad in [diffWs, diffRole, archived, archivedFlag, retired, retiredSelf]) {
        expect(bad.matchesConversationStamp(base.conversationStamp), isFalse);
      }
      expect(retiredSelf.matchesConversationStamp(base.stamp), isFalse);
      expect(archived.matchesConversationStamp(base.stamp), isFalse);
      expect(diffWs.matchesConversationStamp(base.stamp), isFalse);
      expect(diffRole.matchesConversationStamp(base.stamp), isFalse);
    });
  });

  group('Main Chat <-> PM A2A, cold-start privacyStamp, and routing', () {
    late Directory tmp;
    late Workspace ws;
    late FakeLink link;
    late FakeEngine engine;
    late AgentController ctrl;

    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('ca-a2a-');
      link = FakeLink();
      ws = Workspace(sqlite3.openInMemory());
      ws.chatMode = chatModeDirect;
      ws.data['activeOpenClawModel'] = _gModel;
      ws.noteForgotten('BANANA_SECRET');
      engine = FakeEngine(link);
      ctrl = AgentController(
        workspace: ws,
        dataDir: tmp.path,
        engine: engine,
        autoStart: false,
        defaultAutoPrivateWork: false,
      );
      await engine.connect();
      link.onFrame = (frame) {
        if (frame['method'] == 'chat.send') {
          link.push({
            'type': 'res',
            'id': frame['id'],
            'ok': true,
            'payload': {'runId': 'run-${link.sent.length}', 'status': 'started'},
          });
        }
      };
    });

    tearDown(() async {
      ctrl.dispose();
      ws.dispose();
      if (tmp.existsSync()) {
        for (var i = 0; i < 15; i++) {
          try {
            tmp.deleteSync(recursive: true);
            break;
          } on FileSystemException {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        }
      }
    });

    Future<void> flush() => Future<void>.delayed(const Duration(milliseconds: 30));

    test('cold-start sets engine.privacyStamp equal to workspace.privacyStamp right after constructing AgentController', () {
      expect(ws.privacyStamp, isNotEmpty);
      expect(engine.privacyStamp, ws.privacyStamp);
    });

    test('tool_routing matches status/progress prompts for creator-manager and surfaces A2A tools', () {
      for (final prompt in [
        "what's the status on YouTube project?",
        "how's the render going?",
        'where are we on the Shorts project?',
        'give me an update on YouTube project',
      ]) {
        final route = routeCreatorTurn(prompt, 'creator-manager');
        expect(route.tools, contains('ca_delegate_to_role'), reason: prompt);
        expect(route.tools, contains('ca_read_project_thread'), reason: prompt);
        expect(route.tools, contains('ca_find_project'), reason: prompt);
      }
    });

    test('ca_find_project filters supporting stills and ca_read_project_thread exposes live streaming/error/delegated turns scrubbed', () async {
      final p = ws.create('YouTube Explainer', 'Weekly dev shorts', 0);
      final pid = p['id'] as String;
      final tk = '$pid/0';

      final finalMp4 = r'E:\Proj\automate-the-edit-animated-v2.mp4';
      final coverPng = r'E:\Proj\cover-automate-the-edit-v2.png';
      final stillJpg = r'E:\Proj\stills\02_hook_stamp.jpg';
      final frameJpg = r'E:\Proj\frame-automate-the-edit-animated-v2-1-1798800642.jpg';

      ws.addArtifact(projectId: pid, role: 0, kind: 'video', title: 'Final Video', path: finalMp4);
      ws.addArtifact(projectId: pid, role: 0, kind: 'image', title: 'Cover', path: coverPng);
      ws.addArtifact(projectId: pid, role: 0, kind: 'image', title: 'Still', path: stillJpg);
      ws.addArtifact(projectId: pid, role: 0, kind: 'image', title: 'Frame', path: frameJpg);

      ws.add(tk, 'Delegated status check', source: 'Delegation', project: pid, delegationId: 'del-1', origin: 'system');
      ws.add(tk, 'Currently rendering v2', source: 'Project manager', project: pid, state: 'streaming', origin: 'openclaw');
      final errMsg = ws.add(tk, 'Render hit a snag', source: 'Project manager', project: pid, state: 'error', origin: 'openclaw');
      errMsg['errorDetail'] = 'ffmpeg exit 1: missing codec';
      ws.add(tk, 'Forgotten BANANA_SECRET details', source: 'Project manager', project: pid, state: 'complete', origin: 'openclaw');
      ws.add(tk, 'API key is sk-live-1234567890abcdefghij', source: 'Project manager', project: pid, state: 'complete', origin: 'openclaw');
      final secretErr = ws.add(tk, 'Failed cleanly', source: 'Project manager', project: pid, state: 'error', origin: 'openclaw');
      secretErr['errorDetail'] = 'Authorization: Bearer supersecret999999999';

      final toolkit = CreatorToolkit(dataDir: tmp.path);
      final bridge = CreatorBridgeServer(
        workspace: ws,
        toolkit: toolkit,
        dataDir: tmp.path,
        projectActivity: ctrl.projectActivity,
      );
      addTearDown(bridge.stop);
      final cm = {'sessionKey': ws.sessionKeyFor('home'), 'agentId': 'creator-manager'};

      final found = await bridge.dispatch('ca_find_project', {'projectId': pid}, cm);
      expect(found['ok'], isTrue);
      final artPaths = ((found['project'] as Map)['artifacts'] as List)
          .cast<Map>()
          .map((a) => a['path'].toString())
          .toList();
      expect(artPaths, containsAll([finalMp4, coverPng]));
      expect(artPaths, isNot(contains(stillJpg)));
      expect(artPaths, isNot(contains(frameJpg)));
      expect((found['project'] as Map)['activity'], isA<Map>());

      final thread = await bridge.dispatch('ca_read_project_thread', {'projectId': pid, 'role': 'Project manager'}, cm);
      expect(thread['ok'], isTrue);
      final msgs = (thread['messages'] as List).cast<Map>();
      final joined = jsonEncode(msgs);
      expect(joined, contains('Delegated status check'));
      expect(joined, contains('Currently rendering v2'));
      expect(joined, contains('ffmpeg exit 1: missing codec'));
      expect(joined, isNot(contains('BANANA_SECRET')));
      expect(joined, isNot(contains('sk-live-1234567890abcdefghij')));
      expect(joined, isNot(contains('supersecret999999999')));
      expect(thread['activity'], isA<Map>());
    });

    test('projectActivity reports live stats and delegation returns busy when PM is busy and persistConversation: false when idle', () async {
      final p = ws.create('YouTube Explainer', 'Weekly dev shorts', 0);
      final pid = p['id'] as String;
      final pmThread = '$pid/0';
      final pmSession = ws.sessionKeyFor(pmThread);

      // Clean deliverable vs supporting still.
      ws.addArtifact(projectId: pid, role: 0, kind: 'video', title: 'Final Video', path: r'E:\Proj\final.mp4');
      ws.addArtifact(projectId: pid, role: 0, kind: 'image', title: 'Hook Still', path: r'E:\Proj\stills\02_hook_stamp.jpg');

      // Start a Main Chat turn so runProviderTool executes under an active caller run.
      final homeRes = await ctrl.sendMessage(
        rawText: "What's the status on YouTube Explainer?",
        threadKey: 'home',
        forceAi: true,
      );
      expect(homeRes.outcome, SendOutcome.sentToAi);
      await flush();

      // 1. Idle PM delegation passes persistConversation: false and completes cleanly!
      final idleDelegation = ctrl.runProviderTool(
        ws.sessionKeyFor('home'),
        'ca_delegate_to_role',
        {
          'projectId': pid,
          'role': 'Project manager',
          'instruction': 'What is the status of the latest render?',
          'waitForReply': true,
        },
      );
      await flush();
      expect(engine.chatPersistFlags, [true, false]);

      final pmIdleRunId = 'run-${link.sent.where((f) => f['method'] == 'chat.send').length}';
      link.push({
        'type': 'event',
        'event': 'chat',
        'payload': {
          'runId': pmIdleRunId,
          'sessionKey': pmSession,
          'seq': 1,
          'state': 'final',
          'message': {'content': 'Last render finished cleanly.'},
        },
      });
      final idleRes = await idleDelegation.timeout(const Duration(seconds: 5));
      expect(idleRes['ok'], isTrue);
      expect(idleRes['status'], 'complete');
      expect(idleRes['reply'], 'Last render finished cleanly.');

      // 2. Start a direct PM turn (busy Studio render), inspect live projectActivity,
      //    and verify Main Chat -> PM delegation returns status: 'busy' immediately.
      final pmBusyRes = await ctrl.sendMessage(
        rawText: 'Render v2 of the Short',
        threadKey: pmThread,
        project: p,
        roleIdx: 0,
        forceAi: true,
      );
      expect(pmBusyRes.outcome, SendOutcome.sentToAi);
      await flush();
      final pmBusyRunId = 'run-${link.sent.where((f) => f['method'] == 'chat.send').length}';
      link.push({
        'type': 'event',
        'event': 'chat',
        'payload': {
          'runId': pmBusyRunId,
          'sessionKey': pmSession,
          'seq': 1,
          'state': 'tool',
          'toolName': 'run_command',
          'toolStatus': 'active',
          'activityLabel': 'Rendering video…',
          'isNativeTool': true,
        },
      });
      await flush();

      final live = ctrl.projectActivity(pid);
      expect(live['isBusy'], isTrue);
      expect(live['chatActivity'], 'Rendering video…');
      expect(live['recentDeliverables'], [r'E:\Proj\final.mp4']);

      final busyReply = await ctrl.runProviderTool(
        ws.sessionKeyFor('home'),
        'ca_delegate_to_role',
        {
          'projectId': pid,
          'role': 'Project manager',
          'instruction': 'How is the render going?',
          'waitForReply': true,
        },
      ).timeout(const Duration(seconds: 5));
      expect(busyReply['ok'], isTrue);
      expect(busyReply['status'], 'busy');
      expect(busyReply['liveActivity'], isA<Map>());
      expect((busyReply['liveActivity'] as Map)['isBusy'], isTrue);

      // Cleanly finish both open runs.
      link.push({
        'type': 'event',
        'event': 'chat',
        'payload': {
          'runId': pmBusyRunId,
          'sessionKey': pmSession,
          'seq': 2,
          'state': 'final',
          'message': {'content': 'Render is done.'},
        },
      });
      link.push({
        'type': 'event',
        'event': 'chat',
        'payload': {
          'runId': 'run-1',
          'sessionKey': ws.sessionKeyFor('home'),
          'seq': 1,
          'state': 'final',
          'message': {'content': 'All set.'},
        },
      });
      await flush();
    });
  });
}
