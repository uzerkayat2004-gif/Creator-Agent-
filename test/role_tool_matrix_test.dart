// Every role, every tool and six kinds of target, each through the real
// dispatch with the real workspace. The expected answer is worked out here
// from the contract file and the scope rules, not read from the host.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/shared_folder.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/run_store.dart';
import 'package:creator_agent/tools/browser_service.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

class _Toolkit extends CreatorToolkit {
  _Toolkit(String dir) : super(dataDir: dir);
  final calls = <({String command, String? projectId})>[];
  Completer<void>? hold;

  @override
  Future<Map<String, dynamic>> invoke(
    String command,
    Map<String, dynamic> args, {
    String? projectId,
    Duration timeout = const Duration(seconds: 45),
  }) async {
    calls.add((command: command, projectId: projectId));
    await hold?.future;
    if (command == 'probe_capabilities') return {'ok': true};
    final out = File(
      '${outputDirFor(projectId).path}${Platform.pathSeparator}made-$command.bin',
    );
    out.parent.createSync(recursive: true);
    out.writeAsStringSync('verified tool output');
    return {
      'ok': true,
      'path': out.path,
      'srtPath': out.path,
      'projectDir': out.parent.path,
      'frames': [
        {'path': out.path},
      ],
    };
  }
}

class _Browser extends BrowserServiceClient {
  _Browser(String dir, CreatorToolkit kit) : super(dataDir: dir, toolkit: kit);
  final calls = <Map<String, dynamic>>[];
  Completer<void>? hold;

  @override
  Future<Map<String, dynamic>> call(
    Map<String, dynamic> payload, {
    bool allowLazyStart = true,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    calls.add(payload);
    await hold?.future;
    final outputDir = payload['outputDir']?.toString();
    if (outputDir == null) {
      return {'ok': true, 'signedIn': true, 'title': 'Page'};
    }
    final dir = Directory(outputDir)..createSync(recursive: true);
    final screenshot = File('${dir.path}/shot.png')..writeAsBytesSync([1]);
    return {
      'ok': true,
      'signedIn': true,
      'path': screenshot.path,
      'title': 'Page',
    };
  }
}

const _roleIds = [
  'project-manager',
  'researcher',
  'analyst',
  'social-manager',
  'producer',
  'editor',
  'designer',
];
const _agents = ['creator-manager', ..._roleIds];
const _kinds = ['own', 'foreign', 'global', 'missing', 'archived', 'revoked'];
const _monidTools = {
  'ca_social_search',
  'ca_social_post',
  'ca_social_comments',
  'ca_social_channel',
  'ca_social_channel_posts',
  'ca_social_transcript',
};

/// One project, or Main Chat's own records, with one of each kind of record.
class _Place {
  _Place(this.pid, this.mark);
  final String? pid;
  final String mark;
  late String task, milestone, post, media, pdf, note, shared;
  String? itemId;
}

class _World {
  _World(this.root) {
    final dir = Directory('${root.path}/data')..createSync();
    ws = Workspace(sqlite3.openInMemory());
    kit = _Toolkit(dir.path);
    browser = _Browser(dir.path, kit);
    host = CreatorBridgeServer(
      workspace: ws,
      toolkit: kit,
      browser: browser,
      dataDir: dir.path,
      allowDesktop: (_) => true,
      allowTools: (_) => toolsOn,
      runs: runs,
      onStatedGoal: (_, _) async => {'ok': true},
      onDelegate:
          ({
            required fromThread,
            required projectId,
            String? itemId,
            required roleIndex,
            required instruction,
            required waitForReply,
            String? revision,
            String? purpose,
            List<String>? constraints,
            String? requestId,
            int? deadlineSeconds,
          }) async {
            delegated.add(projectId);
            return {'ok': true};
          },
    );
    own = _seed('Own');
    foreign = _seed('Foreign');
    archived = _seed('Archived');
    ws.find(archived.pid)!['closed'] = true;
    global = _seed(null);
    missing = _Place('p-missing', 'MARK_MISSING')
      ..task = 'missing'
      ..milestone = 'missing'
      ..post = 'missing'
      ..media = '${dir.path}/absent.mp4'
      ..pdf = '${dir.path}/absent.pdf'
      ..note = 'absent.txt'
      ..shared = 'absent.txt';
  }

  final Directory root;
  late final Workspace ws;
  late final _Toolkit kit;
  late final _Browser browser;
  late final CreatorBridgeServer host;
  RunStore? runs;
  var toolsOn = true;
  final delegated = <String>[];
  late final _Place own, foreign, archived, global, missing;

  _Place _seed(String? name) {
    final mark = 'MARK_${(name ?? 'global').toUpperCase()}';
    final project = name == null ? null : ws.create(name, '$mark goal', 0);
    final pid = project?['id'] as String?;
    final place = _Place(pid, mark);
    if (project != null) {
      project.remove('policy');
      project['team'] = [0, 1, 2, 3, 4, 5, 6];
      ws.data['migrationState'] = {'status': 'legacy'};
      for (var i = 0; i < 7; i++) {
        ws.sessionKeyFor('$pid/$i');
      }
      place.milestone = ws.step(project, '$mark milestone')!['id'];
      place.itemId = ws
          .createContentItem(workspaceId: pid!, title: '$mark item')
          .id;
      ws.addProjectSource(
        project,
        title: '$mark source',
        url: 'https://example.test/$mark',
        claim: '$mark claim',
      );
      ws.replaceProjectShots(project, [
        {
          'id': 's1',
          'order': 1,
          'durationSec': 4,
          'visual': '$mark shot',
          'narration': '',
          'caption': '',
        },
      ]);
      ws.add('$pid/1', '$mark chat line', me: true);
      final folder = Directory(
        '${root.path}${Platform.pathSeparator}shared-$name',
      )..createSync();
      File('${folder.path}/brief.txt').writeAsStringSync('$mark shared file');
      expect(
        SharedFolder(ws, dataDir: kit.dataDir).share(project, folder.path),
        isNull,
      );
    } else {
      place.milestone = 'none';
    }
    place.task = ws.task('$mark task', project: pid)!['id'];
    place.post = ws.post(
      '$mark draft source',
      '$mark x text',
      '$mark linkedin text',
      'seed',
      pid == null ? 'home' : '$pid/0',
      projectId: pid,
    )['id'];
    ws.createApproval(
      action: 'publish',
      destination: 'X',
      contentVersion: 'v1',
      preview: '$mark preview',
      projectId: pid,
    );
    ws.saveMemory(
      category: 'decision',
      text: '$mark memory note',
      projectId: pid,
    );
    final out = kit.outputDirFor(pid).path;
    place.media = (File('$out/clip.mp4')..writeAsStringSync('v')).path;
    place.pdf = (File('$out/paper.pdf')..writeAsStringSync('p')).path;
    File('$out/notes.txt').writeAsStringSync('$mark file');
    place.note = 'notes.txt';
    place.shared = 'brief.txt';
    return place;
  }

  Map<String, dynamic> caller(String agent, String? pid) => {
    'sessionKey': ws.sessionKeyFor(
      agent == 'creator-manager' ? 'home' : '$pid/${_roleIds.indexOf(agent)}',
    ),
    'agentId': agent,
  };

  /// Everything saved except the activity log and the chat keys.
  String everything() => jsonEncode({
    for (final e in ws.data.entries)
      if (e.key != 'audit' && e.key != 'sessionMap') e.key: e.value,
    'files': _files(null, all: true),
  });

  /// Everything that belongs to one place.
  String partOf(String? pid) => jsonEncode({
    'project': ws.find(pid),
    'tasks': ws.tasks.where((t) => t['project'] == pid).toList(),
    'posts': ws.rows('posts').where((t) => t['projectId'] == pid).toList(),
    'approvals': ws.approvals.where((t) => t['projectId'] == pid).toList(),
    'artifacts': ws.artifacts.where((t) => t['projectId'] == pid).toList(),
    'memory': ws.memoryItems.where((t) => t['projectId'] == pid).toList(),
    'threads': {
      for (final e in (ws.data['threads'] as Map).entries)
        if (pid == null ? e.key == 'home' : '${e.key}'.startsWith('$pid/'))
          e.key: e.value,
    },
    'files': _files(pid),
  });

  /// Files under one place's output folder, or under all of them.
  List<String> _files(String? pid, {bool all = false}) {
    final dir = all
        ? Directory('${kit.dataDir}/Outputs')
        : kit.outputDirFor(pid);
    if (!dir.existsSync()) return [];
    return [for (final f in dir.listSync(recursive: true)) f.path]..sort();
  }
}

/// Arguments that satisfy the contract and aim at [t].
Map<String, dynamic> _args(String tool, _Place t, {bool withProject = true}) {
  final pid = withProject && t.pid != null
      ? {'projectId': t.pid}
      : const <String, dynamic>{};
  return switch (tool) {
    'ca_list_tools' || 'ca_computer_observe' => {},
    'ca_list_projects' => {'includeArchived': true},
    'ca_find_project' ||
    'ca_list_tasks' ||
    'ca_list_approvals' ||
    'ca_get_shots' => {...pid},
    'ca_browser_tabs' ||
    'ca_list_project_files' ||
    'ca_scaffold_remotion' ||
    'ca_render_hyperframes' => {...pid},
    'ca_read_project_thread' => {...pid, 'role': 'Researcher'},
    'ca_create_project' => {'name': 'Fresh project'},
    'ca_state_goal' => {'goal': 'status', 'quote': 'how is it going'},
    'ca_add_milestone' => {...pid, 'title': 'New milestone'},
    'ca_toggle_milestone' => {...pid, 'milestoneId': t.milestone},
    'ca_add_task' => {...pid, 'text': 'New task'},
    'ca_complete_task' => {'taskId': t.task},
    'ca_reschedule_task' => {'taskId': t.task, 'due': '2031-03-04'},
    'ca_get_brief' || 'ca_get_metrics' => {},
    'ca_record_draft' => {
      ...pid,
      'source': 'Fresh idea about tides',
      'xText': 'Short',
      'linkedInText': 'Long',
    },
    'ca_revise_draft' => {
      'postId': t.post,
      'channel': 'X',
      'text': 'Rewritten',
      'baseVersion': 1,
    },
    'ca_list_recent_drafts' => {'postId': t.post},
    'ca_memory_search' => {...pid, 'query': 'memory'},
    'ca_memory_save' => {
      ...pid,
      'category': 'preference',
      'kind': 'platform_voice',
      'channel': 'YouTube',
      'account': 'Lantern Shorts',
      'text': 'Keep titles under sixty characters',
    },
    'ca_request_approval' => {
      ...pid,
      'action': 'publish',
      'destination': 'X',
      'contentVersion': 'v1',
      'preview': 'Short',
    },
    'ca_delegate_to_role' => {
      ...pid,
      'role': 'Researcher',
      'instruction': 'Check the numbers',
    },
    'ca_propose_sources' => {
      'sources': [
        {
          'title': 'Report',
          'url': 'https://example.test/report',
          'summary': 'Public report summary',
          'supportedClaim': 'Public claim',
          'provider': 'web',
          'confidence': 'medium',
          'limits': 'Not independently verified.',
        },
      ],
    },
    'ca_web_search' ||
    'ca_youtube_search' ||
    'ca_reddit_search' ||
    'ca_media_search' ||
    'ca_x_search' => {'query': 'tides'},
    'ca_web_fetch' || 'ca_feed_fetch' => {'url': 'https://example.test/page'},
    'ca_youtube_channel' => {'handle': '@example'},
    'ca_youtube_transcript' => {'url': 'https://example.test/watch'},
    'ca_add_source' => {...pid, 'title': 'New source'},
    'ca_set_shots' => {
      ...pid,
      'shots': [
        {'visual': 'Wide', 'durationSec': 3},
      ],
    },
    'ca_add_experiment' => {'channel': 'X', 'experiment': 'Post earlier'},
    'ca_tts_generate' => {...pid, 'text': 'Hello'},
    'ca_transcribe_audio' || 'ca_extract_frames' => {...pid, 'path': t.media},
    'ca_media_probe' => {'path': t.media},
    'ca_timeline' => {...pid, 'itemId': t.itemId ?? 'missing-item', 'action': 'read'},
    'ca_analyze_footage' => {
      ...pid,
      'itemId': t.itemId ?? 'missing-item',
      'assets': <Map<String, dynamic>>[],
    },
    'ca_visuals' => {...pid, 'action': 'profile', 'channel': 'YouTube', 'kind': 'cover'},
    'ca_generate_cover' => {...pid, 'title': 'Cover'},
    'ca_assemble_timeline' => {
      ...pid,
      'scenes': [
        {'path': t.media, 'durationSec': 2},
      ],
    },
    'ca_computer_act' => {'snapshot': 's', 'ref': 'r', 'action': 'press'},
    'ca_browser_open' => {...pid, 'url': 'https://example.test'},
    'ca_browser_snapshot' => {...pid},
    'ca_browser_act' => {...pid, 'action': 'click', 'ref': 'e1'},
    'ca_sign_in_request' => {'site': 'x'},
    'ca_download_asset' => {...pid, 'url': 'https://example.test/a.png'},
    'ca_list_shared_folder' => {...pid},
    'ca_copy_shared_file' => {...pid, 'file': t.shared},
    'ca_read_project_file' => {...pid, 'relativePath': t.note},
    'ca_write_project_file' => {
      ...pid,
      'relativePath': 'out.txt',
      'content': 'text',
    },
    'ca_read_pdf' => {'path': t.pdf},
    'ca_video_edit' => {...pid, 'operation': 'trim', 'path': t.media},
    'ca_render_diagram' => {
      ...pid,
      'title': 'Diagram',
      'items': [
        {'label': 'One'},
      ],
    },
    'ca_github_activity' => {'repo': 'example/repo'},
    'ca_social_search' => {'network': 'youtube', 'query': 'Roman bridges'},
    'ca_social_post' ||
    'ca_social_comments' ||
    'ca_social_transcript' => {'network': 'youtube', 'id': '12345678901'},
    'ca_social_channel' || 'ca_social_channel_posts' => {
      'network': 'youtube',
      'handle': 'UC1234567890123456789012',
    },
    _ => throw StateError('No sample arguments for $tool'),
  };
}

/// Tools that point at one stored record or file rather than at a project.
const _byRecord = {
  'ca_complete_task',
  'ca_reschedule_task',
  'ca_revise_draft',
  'ca_list_recent_drafts', //
  'ca_toggle_milestone',
  'ca_timeline',
  'ca_analyze_footage',
};
const _byPath = {
  'ca_transcribe_audio',
  'ca_extract_frames',
  'ca_media_probe',
  'ca_assemble_timeline',
  'ca_read_pdf',
  'ca_video_edit', //
};

/// Tools Main Chat cannot run without naming a project.
const _needsProject = {
  'ca_find_project',
  'ca_add_source',
  'ca_get_shots',
  'ca_set_shots',
  'ca_list_shared_folder',
  'ca_copy_shared_file',
  'ca_timeline',
  'ca_analyze_footage',
  'ca_render_hyperframes',
};
const _closedProjectReads = {
  'ca_list_tools',
  'ca_list_projects',
  'ca_find_project',
  'ca_list_tasks',
  'ca_read_project_thread',
  'ca_get_brief',
  'ca_list_recent_drafts',
  'ca_read_pdf',
};

/// Needs the Windows helper, which a Linux test machine does not have.
const _desktop = {'ca_computer_observe', 'ca_computer_act'};

void main() {
  final contract = {
    for (final t
        in ((jsonDecode(File('contracts/tools/tools.json').readAsStringSync())
                    as Map)['tools']
                as List)
            .cast<Map>())
      t['id'] as String: t,
  };
  bool listed(String agent, String tool) =>
      (contract[tool]!['roles'] as List).contains(agent);
  bool writes(String tool) {
    final effect = contract[tool]!['effect'];
    return const {'write', 'delegate', 'media'}.contains(effect) ||
        const {
          'ca_browser_act',
          'ca_computer_act',
          'ca_download_asset',
        }.contains(tool);
  }

  bool required(String tool, String field) =>
      ((contract[tool]!['input'] as Map)['required'] as List? ?? const [])
          .contains(field);

  late Directory root;
  setUp(
    () => root = (Directory(
      'build',
    )..createSync(recursive: true)).createTempSync('matrix-'),
  );
  tearDown(() => root.deleteSync(recursive: true));

  test(
    'The contract has 70 tools and 8 roles, and each has sample arguments',
    () {
      expect(contract.length, 70);
      final w = _World(root);
      for (final tool in contract.keys) {
        expect(() => _args(tool, w.own), returnsNormally, reason: tool);
      }
      expect({
        for (final t in contract.values) ...(t['roles'] as List),
      }, _agents.toSet());
      w.ws.dispose();
    },
  );

  for (final agent in _agents) {
    final manager = agent == 'creator-manager';
    test(
      '$agent: 70 tools x own, foreign, global, missing, archived and revoked targets',
      () async {
        var ran = 0, allowed = 0, refused = 0;
        final sameAnswer = <String, Map<String, String>>{};
        for (final tool in contract.keys) {
          for (final kind in _kinds) {
            final dir = Directory('${root.path}/$tool-$kind')..createSync();
            final w = _World(dir);
            final home = kind == 'archived' ? w.archived : w.own;
            final target = switch (kind) {
              'foreign' => w.foreign,
              'global' => w.global,
              'missing' => w.missing,
              'archived' => w.archived,
              _ => w.own,
            };
            final caller = w.caller(agent, home.pid);
            final args = _args(tool, target);
            if (kind == 'revoked') {
              // The role leaves the team. For Main Chat the creator turns tools off.
              if (manager) {
                w.toolsOn = false;
              } else {
                (w.ws.find(home.pid)!['team'] as List).remove(
                  _roleIds.indexOf(agent),
                );
              }
            }

            // The expected answer, from the rules alone.
            final pointsAtRecord =
                _byRecord.contains(tool) || _byPath.contains(tool);
            final names = args.containsKey('projectId');
            final bool expectOk;
            if (!listed(agent, tool) ||
                tool == 'ca_propose_sources' ||
                _monidTools.contains(tool) ||
                kind == 'revoked') {
              expectOk = false;
            } else if (required(tool, 'projectId') && !names) {
              expectOk = false;
            } else if (_desktop.contains(tool)) {
              expectOk = false;
            } else {
              expectOk = switch (kind) {
                'own' => true,
                'foreign' => manager || !(names || pointsAtRecord),
                'global' =>
                  manager ? !_needsProject.contains(tool) : !pointsAtRecord,
                'missing' => !(names || pointsAtRecord),
                'archived' =>
                  manager && !names && !pointsAtRecord
                      ? !(writes(tool) && !manager)
                      : _closedProjectReads.contains(tool) &&
                            contract[tool]!['effect'] == 'read' &&
                            (agent != 'researcher' || tool == 'ca_list_tools'),
                // A role in an archived project changes nothing. Main Chat is
                // refused when the call names the archived project or its record.
                _ => !(writes(tool) && (!manager || names || pointsAtRecord)),
              };
            }

            final before = w.everything();
            final others = {
              for (final p in [w.own, w.foreign, w.archived, w.global])
                if (p.pid != (expectOk && manager ? target.pid : home.pid) ||
                    !expectOk)
                  p: w.partOf(p.pid),
            };
            final res = await w.host.dispatch(tool, args, caller);
            final why = '$agent $tool $kind -> $res';
            ran++;
            expect(res['ok'] == true, expectOk, reason: why);
            if (agent == 'researcher' &&
                tool == 'ca_propose_sources' &&
                kind == 'own') {
              expect(
                res['error'],
                contains('active Researcher assignment'),
                reason: why,
              );
            }

            final said = jsonEncode(res);
            if (expectOk) {
              allowed++;
              // Only the place aimed at may change, and outside work runs for it.
              for (final MapEntry(key: place, value: was) in others.entries) {
                // The caller's own chat may gain the note about what it did.
                if (place.pid == (manager ? null : home.pid)) continue;
                expect(
                  w.partOf(place.pid),
                  was,
                  reason: '${place.mark} changed: $why',
                );
              }
              // Main Chat works in the project it names, otherwise in its own place.
              final scope = !manager ? home.pid : (names ? target.pid : null);
              for (final c in w.kit.calls) {
                if (c.command == 'probe_capabilities') continue;
                expect(
                  c.projectId,
                  anyOf(scope, manager ? isNull : scope),
                  reason: why,
                );
              }
              for (final c in w.browser.calls) {
                expect(c['projectId'], scope ?? 'home', reason: why);
              }
              expect(w.delegated.every((p) => p == scope), isTrue, reason: why);
            } else {
              refused++;
              expect(
                w.everything(),
                before,
                reason: 'A refused call changed something: $why',
              );
              expect(w.kit.calls, isEmpty, reason: why);
              expect(w.browser.calls, isEmpty, reason: why);
              expect(w.delegated, isEmpty, reason: why);
              if (kind == 'foreign' || kind == 'missing') {
                (sameAnswer[tool] ??= {})[kind] = '${res['error']}';
              }
            }
            if (!manager) {
              // A project role never reads another place's words, allowed or not.
              for (final place in [w.own, w.foreign, w.archived, w.global]) {
                if (place.pid == home.pid) continue;
                if (place.pid == null && tool == 'ca_memory_search' && expectOk) {
                  continue;
                }
                expect(said, isNot(contains(place.mark)), reason: why);
              }
              expect(said, isNot(contains(w.foreign.pid!)), reason: why);
            }
            w.ws.dispose();
          }
        }
        expect(ran, contract.length * 6);
        expect(allowed, greaterThan(0));
        expect(refused, greaterThan(0));
        if (!manager) {
          // Another project's record and one that does not exist look the same.
          for (final MapEntry(key: tool, value: answers)
              in sameAnswer.entries) {
            if (answers.length == 2) {
              expect(answers['foreign'], answers['missing'], reason: tool);
            }
          }
        }
      },
    );
  }

  group('Scope is checked again after a wait', () {
    // The outside work is held open, the creator changes something, and only
    // then does the result arrive.
    for (final change in [
      'archived',
      'role removed',
      'project deleted',
      'tools turned off',
    ]) {
      for (final tool in [
        'ca_tts_generate',
        'ca_write_project_file',
        'ca_download_asset',
        'ca_browser_snapshot',
      ]) {
        test(
          '$tool, then $change while it runs: nothing is recorded',
          () async {
            final w = _World(root);
            final agent = tool == 'ca_tts_generate' ? 'producer' : 'designer';
            final caller = w.caller(agent, w.own.pid);
            w.kit.hold = Completer<void>();
            w.browser.hold = w.kit.hold;
            final artifacts = w.ws.artifacts.length;
            final running = w.host.dispatch(tool, _args(tool, w.own), caller);
            await Future<void>.delayed(Duration.zero);
            expect(
              w.kit.calls.length + w.browser.calls.length,
              1,
              reason: 'the work had started',
            );
            final project = w.ws.find(w.own.pid)!;
            switch (change) {
              case 'archived':
                project['closed'] = true;
              case 'role removed':
                (project['team'] as List).remove(_roleIds.indexOf(agent));
              case 'project deleted':
                w.ws.projects.remove(project);
              default:
                w.toolsOn = false;
            }
            w.kit.hold!.complete();
            final res = await running;
            expect(res['ok'], isFalse, reason: '$res');
            expect(w.ws.artifacts.length, artifacts, reason: '$res');
            expect(jsonEncode(res), isNot(contains('made-')));
            w.ws.dispose();
          },
        );
      }
    }

    test('Positive control: the same held calls record their result when nothing changes', () async {
      for (final tool in [
        'ca_tts_generate',
        'ca_write_project_file',
        'ca_download_asset',
        'ca_browser_snapshot',
      ]) {
        final w = _World(Directory('${root.path}/$tool')..createSync());
        final agent = tool == 'ca_tts_generate' ? 'producer' : 'designer';
        w.kit.hold = Completer<void>();
        w.browser.hold = w.kit.hold;
        final artifacts = w.ws.artifacts.length;
        final running = w.host.dispatch(
          tool,
          _args(tool, w.own),
          w.caller(agent, w.own.pid),
        );
        await Future<void>.delayed(Duration.zero);
        w.kit.hold!.complete();
        expect((await running)['ok'], isTrue, reason: tool);
        expect(w.ws.artifacts.length, artifacts + 1, reason: tool);
        w.ws.dispose();
      }
    });
  });

  test('A file of another project inside a nested list is refused, the own file is used', () async {
    final w = _World(root);
    final caller = w.caller('editor', w.own.pid);
    Map<String, dynamic> scenes(String path) => {
      'projectId': w.own.pid,
      'scenes': [
        {'path': w.own.media, 'durationSec': 2},
        {'path': path, 'durationSec': 2},
      ],
    };
    for (final other in [
      w.foreign.media,
      w.global.media,
      w.archived.media,
      '${w.own.media}/../../${w.foreign.pid}/clip.mp4',
    ]) {
      final res = await w.host.dispatch(
        'ca_assemble_timeline',
        scenes(other),
        caller,
      );
      expect(res['ok'], isFalse, reason: other);
    }
    expect(w.kit.calls, isEmpty);
    expect(
      (await w.host.dispatch(
        'ca_assemble_timeline',
        scenes(w.own.media),
        caller,
      ))['ok'],
      isTrue,
    );
    w.ws.dispose();
  });

  test(
    'A run that is missing, or belongs to another chat, runs no tool',
    () async {
      final w = _World(root)..runs = null;
      final db = sqlite3.openInMemory();
      final store = RunStore(db);
      final host = CreatorBridgeServer(
        workspace: w.ws,
        toolkit: w.kit,
        browser: w.browser,
        dataDir: w.kit.dataDir,
        runs: store,
      );
      final mine = store.accept(
        thread: '${w.own.pid}/0',
        requestId: 'r-own',
        role: 'project-manager',
        source: 'test',
      );
      final theirs = store.accept(
        thread: '${w.foreign.pid}/0',
        requestId: 'r-foreign',
        role: 'project-manager',
        source: 'test',
      );
      store.move(mine.id, RunState.running);
      store.move(theirs.id, RunState.running);
      final caller = w.caller('project-manager', w.own.pid);
      final before = w.everything();
      for (final run in ['no-such-run', theirs.id]) {
        for (final tool in [
          'ca_add_task',
          'ca_add_milestone',
          'ca_web_search',
          'ca_list_tasks',
          'ca_browser_open',
        ]) {
          final res = await host.dispatch(tool, _args(tool, w.own), {
            ...caller,
            'run': run,
          });
          expect(res['ok'], isFalse, reason: '$tool $run');
          expect(res['stop'], isTrue, reason: '$tool $run');
        }
      }
      expect(w.everything(), before);
      expect(w.kit.calls, isEmpty);
      expect(w.browser.calls, isEmpty);
      // Positive control: the chat's own run does the work.
      final ok = await host.dispatch(
        'ca_add_task',
        _args('ca_add_task', w.own),
        {...caller, 'run': mine.id},
      );
      expect(ok['ok'], isTrue);
      expect(
        w.ws.tasks.where(
          (t) => t['text'] == 'New task' && t['project'] == w.own.pid,
        ),
        hasLength(1),
      );
      db.dispose();
      w.ws.dispose();
    },
  );
}
