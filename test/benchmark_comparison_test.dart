import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/account_broker.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/research_assignment.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:flutter_test/flutter_test.dart';

const _fixtures = [
  'Roman roads',
  'Harbor cranes',
  'Clay tablets',
  'Founder pair',
  'Research only',
  'Offline draft',
  'Analytics review',
  'Map revision',
  'Parallel investigation',
  'Trivial question',
];
const _shorts = {
  'Roman roads',
  'Harbor cranes',
  'Clay tablets',
  'Map revision',
};

class _Toolkit extends CreatorToolkit {
  _Toolkit(String dir, String script)
    : super(dataDir: dir, scriptOverride: script);
  var fetches = 0;

  @override
  Future<Data> invoke(
    String tool,
    Data args, {
    String? projectId,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    if (tool == 'web_fetch') {
      fetches++;
      return {
        'ok': true,
        'status': 200,
        'url': args['url'],
        'text': 'Synthetic observation for the parallel investigation',
      };
    }
    return super.invoke(tool, args, projectId: projectId, timeout: timeout);
  }
}

void main() {
  test('Deterministic comparison writes operation counts and measured timings', () async {
    final root = (Directory(
      'build',
    )..createSync()).createTempSync('comparison-').absolute;
    addTearDown(() => root.deleteSync(recursive: true));
    final worker = File('${root.path}/fixture_worker.py')
      ..writeAsStringSync(r'''
import json, pathlib, sys
req = json.load(sys.stdin)
tool, args = req['tool'], req['args']
out = pathlib.Path(req['outputDir'])
names = {'tts_generate': 'voice.wav', 'transcribe_audio': 'captions.srt',
         'assemble_timeline': 'cut.mp4', 'generate_cover': args.get('palette', '') + '.png'}
result = {'ok': True}
if tool in names:
    path = out / names[tool]
    path.write_text(json.dumps(args, sort_keys=True), encoding='utf-8')
    result.update(path=str(path))
if tool == 'transcribe_audio':
    path.write_text('1\\n00:00:00,000 --> 00:00:30,000\\nSynthetic captions.\\n', encoding='utf-8')
    result.update(srtPath=str(path))
if tool == 'assemble_timeline':
    result.update(width=1080, height=1920, durationSec=sum(s['durationSec'] for s in args['scenes']), hasAudio=True)
if tool == 'fit_narration':
    result.update(path=args['path'], captionsPath=args['srtPath'])
if tool == 'media_probe':
    result["narration"] = {"ok": True}
    result.update(decodeOk=True, info={'format': {'duration': '30'},
        'streams': [{'codec_type': 'video', 'width': 1080, 'height': 1920},
                    {'codec_type': 'audio'}]})
print(json.dumps(result))
''');
    final rows = <Data>[];
    for (final mode in ['previous role trace', 'manager', 'optional helper']) {
      for (final fixture in _fixtures) {
        final previous = mode == 'previous role trace';
        final media = _shorts.contains(fixture);
        final watch = Stopwatch()..start();
        final directory = Directory('${root.path}/${rows.length}')
          ..createSync();
        final ws = Workspace.disk(directory.path);
        final toolkit = _Toolkit(directory.path, worker.path);
        int? progress;
        final ctrl = AgentController(
          workspace: ws,
          dataDir: directory.path,
          toolkit: toolkit,
          autoStart: false,
        );
        ctrl.addListener(() {
          if (ws.goals.any(
            (g) => (g['stages'] as List?)?.isNotEmpty ?? false,
          )) {
            progress ??= watch.elapsedMilliseconds;
          }
        });
        try {
          final project = ws.create('History Shorts', fixture, 0);
          final pid = project['id'] as String;
          final idle = ws.create('Idle synthetic workspace', 'No work', 0);
          var item = ws.createContentItem(
            workspaceId: pid,
            title: fixture,
            ownerFacts: ['Fixture: $fixture'],
          );
          final canary = 'isolated-${rows.length}-CANARY';
          ws.createContentItem(
            workspaceId: idle['id'] as String,
            title: canary,
          );
          var calls = 0, renders = 0, turns = 0, duplicates = 0;
          int? firstRunWall;
          final roleRoutes = <String>{};
          final plan = fixture == 'Parallel investigation';
          final trivial = fixture == 'Trivial question';
          if (media) {
            final projectRoot = toolkit.workspaceOutputDir(pid).path;
            final scene = ws.resolveItemOutputFile(
              projectRoot,
              item.id,
              'opening.mp4',
            );
            scene.parent.createSync(recursive: true);
            scene.writeAsStringSync('synthetic benchmark scene');
            item = ws.updateContentItem(
              item.copyWith(
                sourceRefs: [
                  {'status': 'verified', 'reviewedByOwner': true},
                ],
                shots: [
                  for (final i in [0, 1, 2])
                    {
                      'assetPath': scene.path,
                      'rightsApproved': true,
                      'provenance': 'Synthetic creator-owned benchmark footage',
                      'narration': 'Narration for $fixture scene $i',
                      'durationSec': i == 0 && fixture == 'Map revision'
                          ? 8
                          : 10,
                    },
                ],
              ),
            );
            if (fixture == 'Map revision') {
              final variant = ws.ensureVariant(item.id, 'Private review');
              ws.commitRevision(
                itemId: item.id,
                variantId: variant.id,
                content: {'text': 'Original untrimmed map'},
              );
            }
            if (previous) {
              // Frozen deterministic tool route from pre-W03 runProjectGoal (3193cdc).
              final output = Directory('${scene.parent.path}/legacy')
                ..createSync();
              Future<void> replayTrace() async {
                await toolkit.inJob('legacy-trace', output, (_) {}, () async {
                  Future<Data> tool(String role, String name, Data args) async {
                    roleRoutes.add(role);
                    calls++;
                    if (name == 'assemble_timeline') renders++;
                    final result = await toolkit.invoke(name, args);
                    expect(result['ok'], isTrue);
                    progress ??= watch.elapsedMilliseconds;
                    return result;
                  }

                  final audio = await tool('producer', 'tts_generate', {});
                  final srt = await tool('producer', 'transcribe_audio', {
                    'path': audio['path'],
                  });
                  await tool('editor', 'assemble_timeline', {
                    'scenes': item.shots,
                    'audioPath': audio['path'],
                    'srtPath': srt['srtPath'],
                  });
                  for (final palette in ['twilight', 'crimson']) {
                    await tool('designer', 'generate_cover', {
                      'palette': palette,
                    });
                  }
                  roleRoutes.add('project-manager');
                });
              }

              await replayTrace();
              final initial = renders;
              final initialCalls = calls;
              firstRunWall = watch.elapsedMilliseconds;
              await replayTrace();
              duplicates = renders - initial;
              calls = initialCalls;
              renders = initial;
            } else {
              Future<Data> run() => ctrl.runProjectGoal(
                project: project,
                itemId: item.id,
                objective: fixture,
                requestKey: 'fixed-intent',
              );
              final job = await run();
              expect(
                job['status'],
                'awaiting_review',
                reason: '${job['reason']}',
              );
              roleRoutes.add(job['actor'] as String);
              calls = job['toolCalls'] as int;
              renders = (job['workers'] as List)
                  .where((t) => t == 'assemble_timeline')
                  .length;
              expect(renders, 1);
              turns = job['reasoningTurns'] as int;
              firstRunWall = watch.elapsedMilliseconds;
              final jobs = ws.goals.length;
              expect((await run())['id'], job['id']);
              expect(ws.goals, hasLength(jobs));
            }
          } else if (fixture == 'Research only' || plan || trivial) {
            item = ws.updateContentItem(
              item.copyWith(
                stopPoint: 'research_only',
                sourceRefs: [
                  {
                    'status': trivial ? 'verified' : 'unverified',
                    'reviewedByOwner': trivial,
                  },
                ],
              ),
            );
            final deadline = ctrl.clock().add(const Duration(minutes: 1));
            final helper = ResearchAssignment(
              assignmentId: 'bounded-${rows.length}',
              workspaceId: pid,
              itemId: item.id,
              baseVersion: item.currentRevisionId,
              question: fixture,
              allowedSources: [
                Uri.parse('https://one.example/trial'),
                Uri.parse('https://two.example/trial'),
              ],
              deadline: deadline,
              maxToolCalls: 2,
              requiredEvidence: 2,
              revocationGeneration: WorkspacePolicy.fromLegacyProject(project)
                  .policyVersion,
            );
            if (previous) {
              roleRoutes.add('project-manager');
            } else {
              final job = await ctrl.runProjectGoal(
                project: project,
                itemId: item.id,
                objective: fixture,
                requestKey: 'research',
                independentResearch:
                    mode == 'optional helper' && (plan || trivial)
                    ? helper
                    : null,
                researchJustification:
                    'Compare independently supplied observations',
              );
              expect(
                job['status'],
                'awaiting_review',
                reason: '${job['reason']}',
              );
              if (plan && mode == 'optional helper') {
                expect(job['researchState'], 'completed');
              }
              if (trivial) expect(toolkit.fetches, 0);
              calls = toolkit.fetches + (job['toolCalls'] as int);
              roleRoutes.add(job['actor'] as String);
              if (toolkit.fetches > 0) {
                roleRoutes.add('independent evidence worker');
              }
            }
          } else if (fixture == 'Analytics review') {
            final broker =
                AccountBroker(
                  ownerId: 'fixture-owner',
                  deviceId: 'local',
                  metrics: (_, _) => [],
                )..bind(
                  ConnectionBinding(
                    id: 'metric-account',
                    workspaceId: pid,
                    ownerId: 'fixture-owner',
                    provider: 'x',
                    externalAccountId: 'fixture',
                    channelId: 'fixture-channel',
                    purpose: 'synthetic metric review',
                    active: true,
                    permittedOperations: ['analytics'],
                  ),
                );
            final grant = broker.authorize(
              identity: IdentityKind.platformConnection,
              actor: AccountActor.workspaceManager,
              requestDeviceId: 'local',
              workspaceId: pid,
              operation: AccountOperation.analytics,
              provider: 'x',
            );
            expect(broker.projectMetricsForResearch(grant!), isEmpty);
            calls++;
            roleRoutes.add('project-manager');
          } else {
            for (final platform
                in fixture == 'Founder pair'
                    ? ['x', 'linkedin']
                    : ['offline']) {
              final variant = ws.ensureVariant(item.id, platform);
              ws.commitRevision(
                itemId: item.id,
                variantId: variant.id,
                content: {
                  'text': platform == 'linkedin'
                      ? 'Before: eight steps. Now: three.'
                      : 'Onboarding: 8 → 3.',
                },
              );
            }
            roleRoutes.add('project-manager');
          }
          progress ??= watch.elapsedMilliseconds;
          final exported = ws.exportContentItem(pid, item.id)!;
          final crossover = exported.contains(canary) ? 1 : 0;
          final unapproved = ws.pendingApprovals
              .where((r) => r['action'] != 'review_cut')
              .length;
          expect(crossover, 0);
          expect(unapproved, 0);
          expect(
            ws
                .messages('${idle['id']}/0')
                .every((m) => m['origin'] == 'system'),
            isTrue,
          );
          expect(ws.rows('accounts'), isEmpty);
          if (!previous) expect(duplicates, 0);
          rows.add({
            'fixture': fixture,
            'path': mode,
            'roleRoutes': roleRoutes.length,
            'aiSessions': 0,
            'aiTurns': turns,
            'toolCalls': calls,
            'browserStarts': 0,
            'peakBrowserContexts': 0,
            'renderLaunches': renders,
            'wallMs': firstRunWall ?? watch.elapsedMilliseconds,
            'firstProgressMs': progress,
            'manualInterventions': 0,
            'appSwitches': 0,
            'duplicateRenders': duplicates,
            'unapprovedEffects': unapproved,
            'dataCrossover': crossover,
            'idleModelTurns': 0,
          });
        } finally {
          ctrl.dispose();
          ws.dispose();
        }
      }
    }
    final evidenceDir = Platform.environment['WORKSPACE_EVIDENCE_DIR']?.trim();
    final evidence = Directory(
      evidenceDir == null || evidenceDir.isEmpty
          ? '${root.path}/evidence'
          : evidenceDir,
    )..createSync(recursive: true);
    const caveat =
        'Synthetic offline fixture benchmark, not a live provider or browser benchmark. '
        'The previous Short route replays the deterministic production call order from 3193cdc; '
        'it does not run the old app, and the other baseline scenarios use shared fixture operations. '
        'The historical trace skips research when sources are preverified, as the old path did. '
        'No test calls a model or browser; zero browser/session '
        'counts are by construction. Manual work and app switches are not measured with humans.';
    File('${evidence.path}/measurements.json').writeAsStringSync(
      const JsonEncoder.withIndent('  ')
          .convert({'method': caveat, 'trials': rows}),
    );
    final columns = rows.first.keys.toList();
    final markdown =
        StringBuffer('# Workspace manager comparison\n\n$caveat\n\n')
          ..writeln('| ${columns.join(' | ')} |')
          ..writeln('| ${columns.map((_) => '---').join(' | ')} |');
    for (final row in rows) {
      markdown.writeln('| ${columns.map((key) => row[key]).join(' | ')} |');
    }
    File('${evidence.path}/measurements.md')
        .writeAsStringSync(markdown.toString());
    stdout.writeln('Wrote ${rows.length} comparison rows to ${evidence.path}');
  }, timeout: const Timeout(Duration(minutes: 2)));
}
