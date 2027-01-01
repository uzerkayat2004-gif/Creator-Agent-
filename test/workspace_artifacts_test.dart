import 'dart:async';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/engine.dart';
import 'package:creator_agent/engine/role_capabilities.dart';
import 'package:creator_agent/engine/turn_policy.dart';
import 'package:creator_agent/engine/workspace_artifacts.dart';
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

void main() {
  group('WorkspaceSnapshot.capture and diffMedia', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('ca-artifacts-');
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    File writeBytes(String relPath, List<int> bytes, {DateTime? modified}) {
      final f = File('${root.path}${Platform.pathSeparator}${relPath.replaceAll('/', Platform.pathSeparator)}');
      f.parent.createSync(recursive: true);
      f.writeAsBytesSync(bytes, flush: true);
      if (modified != null) f.setLastModifiedSync(modified);
      return f;
    }

    test('skips ignored folders, dot/tilde dirs, dist/cache, and 0-byte files', () {
      for (final skip in [
        'node_modules/pkg/clip.mp4',
        '.git/objects/clip.mp4',
        '.agents/mcp_clip.mp4',
        '.remotion/cache.mp4',
        '__pycache__/tmp.mp4',
        '.cache/a.mp4',
        '.next/a.mp4',
        '.turbo/a.mp4',
        '.parcel-cache/a.mp4',
        '.venv/a.mp4',
        'venv/a.mp4',
        '.tmp/a.mp4',
        '.secret/a.mp4',
        '~scratch/a.mp4',
        'dist/cache/a.mp4',
      ]) {
        writeBytes(skip, [0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70]);
      }
      writeBytes('empty.mp4', const []);
      final real = writeBytes('render.mp4', [0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70]);

      final snap = WorkspaceSnapshot.capture(root.path);
      expect(snap.files.keys, [normalizeArtifactKey(real.path)]);

      // Also verify diffMedia skips new files in ignored dirs and 0-byte files.
      final emptyBefore = WorkspaceSnapshot.capture('${root.path}${Platform.pathSeparator}nonexistent');
      final found = diffMedia(emptyBefore, root.path);
      expect(found.map(normalizeArtifactKey), [normalizeArtifactKey(real.path)]);
    });

    test('detects new and modified media sorted video -> audio -> image -> captions (newest first)', () {
      final t0 = DateTime(2026, 1, 1, 10, 0, 0);
      final t1 = DateTime(2026, 1, 1, 10, 1, 0);
      final t2 = DateTime(2026, 1, 1, 10, 2, 0);

      final unchanged = writeBytes('old.mp4', [1, 2, 3, 4], modified: t0);
      final modified = writeBytes('updated.mp3', [1, 2, 3, 4], modified: t0);
      writeBytes('notes.txt', [65, 66, 67], modified: t0);

      final before = WorkspaceSnapshot.capture(root.path);
      expect(before.files.containsKey(normalizeArtifactKey(unchanged.path)), isTrue);

      // Update one file (size + mtime) and add new media across every category.
      writeBytes('updated.mp3', [1, 2, 3, 4, 5, 6], modified: t1);
      final newCap = writeBytes('captions.srt', [49, 10], modified: t2);
      final newImgOld = writeBytes('thumb_old.png', [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A], modified: t0);
      final newImgNew = writeBytes('thumb_new.jpg', [0xFF, 0xD8, 0xFF, 0xE0], modified: t2);
      final newAudioNew = writeBytes('vo.wav', [0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x41, 0x56, 0x45], modified: t2);
      final newVidOld = writeBytes('cut_a.webm', [0x1A, 0x45, 0xDF, 0xA3], modified: t0);
      final newVidNew = writeBytes('cut_b.mp4', [0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70], modified: t2);
      writeBytes('script.py', [112, 114, 105, 110, 116], modified: t2);

      final found = diffMedia(before, root.path);
      expect(found.map(normalizeArtifactKey).toList(), [
        normalizeArtifactKey(newVidNew.path),
        normalizeArtifactKey(newVidOld.path),
        normalizeArtifactKey(newAudioNew.path),
        normalizeArtifactKey(modified.path),
        normalizeArtifactKey(newImgNew.path),
        normalizeArtifactKey(newImgOld.path),
        normalizeArtifactKey(newCap.path),
      ]);

      expect(diffMedia(before, root.path, maxResults: 2), hasLength(2));
    });
  });

  group('verifyQuickMediaHeader', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('ca-hdr-');
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    String write(String name, List<int> bytes) {
      final f = File('${root.path}${Platform.pathSeparator}$name');
      f.writeAsBytesSync(bytes, flush: true);
      return f.path;
    }

    test('rejects text-renamed fakes, empty files, missing files, and captions', () {
      final fakeText = 'not real media content at all'.codeUnits;
      for (final name in [
        'fake.mp4',
        'fake.mov',
        'fake.webm',
        'fake.mkv',
        'fake.mp3',
        'fake.wav',
        'fake.aac',
        'fake.ogg',
        'fake.flac',
        'fake.png',
        'fake.jpg',
        'fake.webp',
        'fake.gif',
      ]) {
        expect(verifyQuickMediaHeader(write(name, fakeText)), isFalse, reason: name);
      }
      expect(verifyQuickMediaHeader(write('empty.mp4', const [])), isFalse);
      expect(verifyQuickMediaHeader('${root.path}${Platform.pathSeparator}missing.mp4'), isFalse);
      expect(verifyQuickMediaHeader(write('subs.srt', '1\n00:00:00,000 --> 00:00:01,000\nHi'.codeUnits)), isFalse);
      expect(mediaProofKindFor('subs.srt'), isNull);
      expect(mediaProofKindFor('subs.vtt'), isNull);
      expect(mediaProofKindFor('clip.mp4'), 'video');
      expect(mediaProofKindFor('vo.wav'), 'audio');
      expect(mediaProofKindFor('cover.png'), 'image');
    });

    test('accepts valid minimal container headers', () {
      expect(verifyQuickMediaHeader(write('a.mp4', [0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D])), isTrue);
      expect(verifyQuickMediaHeader(write('a.webm', [0x1A, 0x45, 0xDF, 0xA3, 0x01, 0x00])), isTrue);
      expect(verifyQuickMediaHeader(write('a.mp3', [0x49, 0x44, 0x33, 0x03, 0x00, 0x00])), isTrue);
      expect(verifyQuickMediaHeader(write('b.mp3', [0xFF, 0xFB, 0x90, 0x00])), isTrue);
      expect(verifyQuickMediaHeader(write('a.wav', 'RIFF0000WAVEfmt '.codeUnits)), isTrue);
      expect(verifyQuickMediaHeader(write('a.ogg', 'OggS\x00\x02'.codeUnits)), isTrue);
      expect(verifyQuickMediaHeader(write('a.flac', 'fLaC\x00\x00\x00\x22'.codeUnits)), isTrue);
      expect(verifyQuickMediaHeader(write('a.png', [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D])), isTrue);
      expect(verifyQuickMediaHeader(write('a.jpg', [0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10])), isTrue);
      expect(verifyQuickMediaHeader(write('a.webp', 'RIFF0000WEBPVP8 '.codeUnits)), isTrue);
      expect(verifyQuickMediaHeader(write('a.gif', 'GIF89a\x01\x00\x01\x00'.codeUnits)), isTrue);
    });
  });

  group('roleBriefing Studio scoping', () {
    test('project-manager gets Studio instructions only when fullStudio is true', () {
      const wsDir = r'C:\Users\Test\CreatorAgent\Outputs\proj1';
      final locked = roleBriefing('project-manager');
      final studio = roleBriefing(
        'project-manager',
        fullStudio: true,
        workspaceDir: wsDir,
      );

      expect(locked, contains('no shell, file or built-in browser access'));
      expect(locked, isNot(contains(wsDir)));
      expect(studio, contains(wsDir));
      expect(studio, contains('full Antigravity CLI capabilities'));
      expect(studio, contains('mcp(creator/*)'));
      expect(studio, contains('1080×1920'));
      expect(studio, contains('vault'));
      expect(studio, contains('shared-browser'));
      expect(studio, contains('E:'));
      expect(studio, contains('retired roles'));
    });

    test('non-PM roles stay byte-for-byte unchanged when fullStudio is true', () {
      for (final agentId in ['creator-manager', 'researcher', 'reviewer']) {
        expect(
          roleBriefing(agentId, fullStudio: true, workspaceDir: r'C:\proj'),
          roleBriefing(agentId),
          reason: agentId,
        );
      }
    });
  });

  group('Controller Studio gate, artifact harvesting, and turn_proof', () {
    late Directory tmp;
    late Workspace ws;
    late FakeLink link;
    late FakeEngine engine;
    late AgentController ctrl;

    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('ca-ctrl-studio-');
      link = FakeLink();
      ws = Workspace(sqlite3.openInMemory());
      ws.chatMode = chatModeDirect;
      ws.data['activeOpenClawModel'] = 'antigravity-cli/gemini-helium-high';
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
        for (var i = 0; ; i++) {
          try {
            tmp.deleteSync(recursive: true);
            break;
          } on FileSystemException {
            if (i >= 15) rethrow;
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        }
      }
    });

    Future<void> flush() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    test('passes studioConfig only for interactive unrestricted project-manager on Google model', () async {
      final project = ws.create('Shorts Studio', 'Weekly Shorts', 0);
      final pid = project['id'] as String;
      ws.setResearcherEnabled(project, true);

      // 1. Main Chat (home) -> null
      await ctrl.sendMessage(
        rawText: 'Explain why editing pacing matters',
        threadKey: 'home',
        forceAi: true,
      );
      expect(engine.chatStudioConfigs.last, isNull);
      link.push({
        'type': 'event',
        'event': 'chat',
        'payload': {'runId': 'run-1', 'sessionKey': CreatorEngine.homeSession, 'state': 'final', 'message': {'content': 'Done.'}},
      });
      await flush();

      // 2. Researcher ($pid/1) -> null
      await ctrl.sendMessage(
        rawText: 'Find public examples of good editing hooks',
        threadKey: '$pid/1',
        project: project,
        roleIdx: 1,
        forceAi: true,
      );
      expect(engine.chatStudioConfigs.last, isNull);
      link.push({
        'type': 'event',
        'event': 'chat',
        'payload': {'runId': 'run-2', 'sessionKey': ws.sessionKeyFor('$pid/1'), 'state': 'final', 'message': {'content': 'Done.'}},
      });
      await flush();

      // 3. Pair draft -> null
      await ctrl.sendMessage(
        rawText: 'I fixed a crash before launch.',
        threadKey: '$pid/0',
        project: project,
        roleIdx: 0,
        forceAi: true,
        isPairDraft: true,
      );
      expect(engine.chatStudioConfigs.last, isNull);
      link.push({
        'type': 'event',
        'event': 'chat',
        'payload': {'runId': 'run-3', 'sessionKey': ws.sessionKeyFor('$pid/0'), 'state': 'final', 'message': {'content': 'X\nFixed it.\n\nLinkedIn\nFixed a crash.'}},
      });
      await flush();

      // 4. Automated turn -> null
      await ctrl.sendMessage(
        rawText: 'Give a quick production check-in',
        threadKey: '$pid/0',
        project: project,
        roleIdx: 0,
        forceAi: true,
        automated: true,
      );
      expect(engine.chatStudioConfigs.last, isNull);
      link.push({
        'type': 'event',
        'event': 'chat',
        'payload': {'runId': 'run-4', 'sessionKey': ws.sessionKeyFor('$pid/0'), 'state': 'final', 'message': {'content': 'Checked.'}},
      });
      await flush();

      // 5. Restrictive TurnLimits (noWeb / readOnly / noDesktop) -> null
      for (final prompt in [
        'Plan this cut without searching the web',
        'Only read and summarize the project brief, do not edit anything',
        'Outline a 30 second video, do not touch my desktop',
      ]) {
        final limits = TurnLimits.parse(prompt);
        expect(
          limits.noWeb || limits.readOnly || limits.saveOnly || limits.noTools || limits.noDesktop,
          isTrue,
          reason: prompt,
        );
        final beforeCount = engine.chatStudioConfigs.length;
        final res = await ctrl.sendMessage(
          rawText: prompt,
          threadKey: '$pid/0',
          project: project,
          roleIdx: 0,
          forceAi: true,
        );
        if (res.outcome == SendOutcome.sentToAi && engine.chatStudioConfigs.length > beforeCount) {
          expect(engine.chatStudioConfigs.last, isNull, reason: prompt);
          final runId = 'run-${link.sent.length}';
          link.push({
            'type': 'event',
            'event': 'chat',
            'payload': {'runId': runId, 'sessionKey': ws.sessionKeyFor('$pid/0'), 'state': 'final', 'message': {'content': 'Done.'}},
          });
          await flush();
        }
      }

      // 6. Non-Google model -> null
      ws.data['activeOpenClawModel'] = 'openai/default';
      await ctrl.sendMessage(
        rawText: 'Outline a 30 second explainer video',
        threadKey: '$pid/0',
        project: project,
        roleIdx: 0,
        forceAi: true,
      );
      expect(engine.chatStudioConfigs.last, isNull);
      link.push({
        'type': 'event',
        'event': 'chat',
        'payload': {'runId': 'run-${link.sent.length}', 'sessionKey': ws.sessionKeyFor('$pid/0'), 'state': 'final', 'message': {'content': 'Done.'}},
      });
      await flush();

      // 7. Interactive PM on Google model with Studio enabled -> non-null!
      ws.data['activeOpenClawModel'] = 'antigravity-cli/gemini-helium-high';
      final before7 = engine.chatStudioConfigs.length;
      final res7 = await ctrl.sendMessage(
        rawText: 'Outline a 30 second explainer video',
        threadKey: '$pid/0',
        project: project,
        roleIdx: 0,
        forceAi: true,
      );
      expect(res7.outcome, SendOutcome.sentToAi, reason: 'Step 7 outcome=${res7.outcome} msg=${res7.message}');
      expect(engine.chatStudioConfigs.length, before7 + 1, reason: 'Step 7 did not reach engine.chatSend');
      final cfg = engine.chatStudioConfigs.last;
      expect(cfg, isNotNull);
      expect(cfg!.workspaceDir, ctrl.agyStudioWorkspaceFor(pid));
      expect(cfg.sandbox, isFalse);
      expect(cfg.allowMcp, isTrue);
      expect(cfg.allowCreatorTools, isTrue);
      link.push({
        'type': 'event',
        'event': 'chat',
        'payload': {'runId': 'run-${link.sent.length}', 'sessionKey': ws.sessionKeyFor('$pid/0'), 'state': 'final', 'message': {'content': 'Here is your outline.'}},
      });
      await flush();

      // 8. remembers() during follow-up sendMessage receives studioConfig so Studio chats resume (#54/#57/#60)
      // (Note: warmThread is gated on autoStart, kept false in tests so MonidKeyImporter never reads host keys.)
      await ctrl.sendMessage(
        rawText: 'Make the hook punchier',
        threadKey: '$pid/0',
        project: project,
        roleIdx: 0,
        forceAi: true,
      );
      expect(engine.remembersStudioConfigs.last, isNotNull);
      expect(engine.remembersStudioConfigs.last!.workspaceDir, ctrl.agyStudioWorkspaceFor(pid));
      expect(engine.chatStudioConfigs.last, isNotNull);
      link.push({
        'type': 'event',
        'event': 'chat',
        'payload': {'runId': 'run-${link.sent.length}', 'sessionKey': ws.sessionKeyFor('$pid/0'), 'state': 'final', 'message': {'content': 'Sharper hook ready.'}},
      });
      await flush();

      // 9. Studio disabled via setAgyStudio(enabled: false) -> null
      await ctrl.setAgyStudio(enabled: false);
      await ctrl.sendMessage(
        rawText: 'Refine the outline pacing',
        threadKey: '$pid/0',
        project: project,
        roleIdx: 0,
        forceAi: true,
      );
      expect(engine.chatStudioConfigs.last, isNull);
      expect(engine.remembersStudioConfigs.last, isNull);
      link.push({
        'type': 'event',
        'event': 'chat',
        'payload': {'runId': 'run-${link.sent.length}', 'sessionKey': ws.sessionKeyFor('$pid/0'), 'state': 'final', 'message': {'content': 'Refined.'}},
      });
      await flush();
    });
  });

  group('native tool events + turn_proof via raw EngineChatEvent stream', () {
    late Directory tmp;
    late Workspace ws;
    late _ToolFakeEngine engine;
    late AgentController ctrl;

    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('ca-native-proof-');
      ws = Workspace(sqlite3.openInMemory());
      ws.chatMode = chatModeDirect;
      ws.data['activeOpenClawModel'] = 'antigravity-cli/gemini-helium-high';
      engine = _ToolFakeEngine();
      ctrl = AgentController(
        workspace: ws,
        dataDir: tmp.path,
        engine: engine,
        autoStart: false,
        defaultAutoPrivateWork: false,
      );
      engine.setPhase(EnginePhase.ready);
    });

    tearDown(() async {
      ctrl.dispose();
      ws.dispose();
      if (tmp.existsSync()) {
        for (var i = 0; ; i++) {
          try {
            tmp.deleteSync(recursive: true);
            break;
          } on FileSystemException {
            if (i >= 15) rethrow;
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        }
      }
    });

    Future<void> flush() => Future<void>.delayed(const Duration(milliseconds: 25));

    test('usedNativeTools skips _correctReply retry, harvests valid mp4 proof, and flags unproven claims without valid media', () async {
      final project = ws.create('Native Proof', 'Shorts', 0);
      final pid = project['id'] as String;
      final threadKey = '$pid/0';
      final sessionKey = ws.sessionKeyFor(threadKey);
      final outDir = Directory(ctrl.agyStudioWorkspaceFor(pid))..createSync(recursive: true);

      // Case A: Native tool ran + fake text-renamed mp4 -> no retry loop, claim stays unproven!
      final res1 = await ctrl.sendMessage(
        rawText: 'Research current AI video tools today and render a Short video',
        threadKey: threadKey,
        project: project,
        roleIdx: 0,
        forceAi: true,
      );
      expect(res1.outcome, SendOutcome.sentToAi, reason: 'Case A outcome=${res1.outcome} msg=${res1.message}');
      expect(engine.sends, hasLength(1));
      final run1 = engine.lastRunId!;

      engine.emit(EngineChatEvent(
        runId: run1,
        sessionKey: sessionKey,
        seq: 1,
        state: 'tool',
        toolName: 'run_command',
        toolStatus: 'active',
        activityLabel: 'Rendering video…',
        isNativeTool: true,
      ));
      await flush();
      expect(ctrl.chatActivityFor(threadKey), 'Rendering video…');
      expect(ctrl.activeRunFor(threadKey)?.usedNativeTools, isTrue);

      engine.emit(EngineChatEvent(
        runId: run1,
        sessionKey: sessionKey,
        seq: 2,
        state: 'tool',
        toolName: 'run_command',
        toolStatus: 'done',
        activityLabel: 'Rendering video…',
        isNativeTool: true,
        durationMs: 1200,
      ));
      await flush();

      File('${outDir.path}${Platform.pathSeparator}fake.mp4').writeAsStringSync('plain text fake mp4');

      engine.emit(EngineChatEvent(
        runId: run1,
        sessionKey: sessionKey,
        seq: 3,
        state: 'final',
        messageText: 'I rendered the video for you.',
      ));
      await flush();

      // Must NOT trigger _correctReply second chatSend!
      expect(engine.sends, hasLength(1));
      final msg1 = ws.messages(threadKey).lastWhere((m) => m['me'] != true);
      expect(msg1['state'], 'complete');
      expect(msg1['steps'], isNotEmpty);
      expect((msg1['steps'] as List).first['status'], 'done');
      expect((msg1['steps'] as List).first['native'], isTrue);
      // Fake header must NOT satisfy proof:video.
      expect(msg1['unproven'], isNotEmpty);

      // Case B: Native tool ran + real valid MP4 header -> harvested into artifactPaths + satisfies proof:video!
      final res2 = await ctrl.sendMessage(
        rawText: 'Render the final Short video now',
        threadKey: threadKey,
        project: project,
        roleIdx: 0,
        forceAi: true,
      );
      expect(res2.outcome, SendOutcome.sentToAi);
      expect(engine.sends, hasLength(2));
      expect(engine.sends.last.studioConfig, isNotNull);
      final run2 = engine.lastRunId!;
      engine.emit(EngineChatEvent(
        runId: run2,
        sessionKey: sessionKey,
        seq: 1,
        state: 'tool',
        toolName: 'run_command',
        toolStatus: 'done',
        activityLabel: 'Rendering video…',
        isNativeTool: true,
      ));
      await flush();

      final realMp4 = File('${outDir.path}${Platform.pathSeparator}final_short.mp4')
        ..writeAsBytesSync([0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D], flush: true);

      engine.emit(EngineChatEvent(
        runId: run2,
        sessionKey: sessionKey,
        seq: 2,
        state: 'final',
        messageText: 'I rendered the video and saved it.',
      ));
      await flush();

      final msg2 = ws.messages(threadKey).lastWhere((m) => m['me'] != true);
      expect(msg2['state'], 'complete');
      expect(msg2['artifactPath'], realMp4.path);
      expect(msg2['artifactPaths'], contains(realMp4.path));
      expect(msg2['unproven'], isNull);
      expect(
        ws.artifacts.any((a) => a['projectId'] == pid && a['path'] == realMp4.path),
        isTrue,
      );
    });
  });
}

class _ToolFakeEngine extends CreatorEngine {
  _ToolFakeEngine() : super(dataDir: '');

  final _ctrl = StreamController<EngineChatEvent>.broadcast();
  final sends = <({String sessionKey, String agentId, StudioLaunchConfig? studioConfig})>[];
  int _seq = 0;
  String? lastRunId;

  @override
  Stream<EngineChatEvent> get chatEvents => _ctrl.stream;

  void emit(EngineChatEvent event) => _ctrl.add(event);

  @override
  bool remembers(String sessionKey, String model, {StudioLaunchConfig? studioConfig}) => false;

  @override
  Future<void> warm({
    required String sessionKey,
    required String agentId,
    required String model,
    StudioLaunchConfig? studioConfig,
  }) async {}

  @override
  Future<ChatSendAck> chatSend({
    required String sessionKey,
    required String agentId,
    required String message,
    required String model,
    String? effort,
    StudioLaunchConfig? studioConfig,
    bool persistConversation = true,
  }) async {
    final runId = 'tool-run-${++_seq}';
    lastRunId = runId;
    sends.add((sessionKey: sessionKey, agentId: agentId, studioConfig: studioConfig));
    return ChatSendAck(runId: runId, status: 'started');
  }

  @override
  void dispose() {
    _ctrl.close();
    super.dispose();
  }
}
