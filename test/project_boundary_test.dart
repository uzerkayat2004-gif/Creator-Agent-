import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

/// Issue 1: a project role acts only on its own project's records, however
/// the request names the target.
void main() {
  late Workspace ws;
  late Directory tmp;
  late CreatorBridgeServer host;
  late Data own, foreign, old;
  late Map<String, Data> tasks;

  Map<String, dynamic> as(Data? project, [int role = 0]) => {
    'sessionKey': ws.sessionKeyFor(project == null ? 'home' : "${project['id']}/$role"),
    'agentId': project == null ? 'creator-manager' : roleAgentIds[role],
  };

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ca_boundary_');
    ws = Workspace(sqlite3.openInMemory());
    own = ws.create('Own', 'Video', 0);
    foreign = ws.create('Foreign', 'Video', 0);
    old = ws.create('Old', 'Video', 0);
    tasks = {
      'global': ws.task('Global task')!,
      'own': ws.task('Own task', project: own['id'])!,
      'foreign': ws.task('Foreign task', project: foreign['id'])!,
      'archived': ws.task('Old task', project: old['id'])!,
      'unassigned': ws.task('Orphan task', project: 'p-gone')!,
    };
    ws.archiveProject(old, closed: true);
    host = CreatorBridgeServer(workspace: ws, dataDir: tmp.path);
  });
  tearDown(() {
    ws.dispose();
    tmp.deleteSync(recursive: true);
  });

  String snapshot() => jsonEncode([ws.tasks, ws.rows('posts'), ws.projects.map((p) => p['steps']).toList()]);

  group('Task matrix through dispatch', () {
    // target -> who may change it
    const allowed = {
      'global': {'manager'},
      'own': {'manager', 'own'},
      'foreign': {'manager'},
      'archived': <String>{},
      'unassigned': {'manager'},
      'missing': <String>{},
    };
    for (final target in allowed.keys) {
      for (final actor in ['manager', 'own', 'archivedPm']) {
        for (final tool in ['ca_complete_task', 'ca_reschedule_task']) {
          test('$actor $tool $target', () async {
            final id = target == 'missing' ? 't-none' : tasks[target]!['id'];
            final caller = as(switch (actor) { 'manager' => null, 'own' => own, _ => old });
            final before = snapshot();
            final r = await host.dispatch(tool, {
              'taskId': id,
              if (tool == 'ca_reschedule_task') 'due': '2028-05-13',
            }, caller);
            final ok = allowed[target]!.contains(actor);
            expect(r['ok'], ok, reason: '$r');
            if (!ok) expect(snapshot(), before, reason: 'A denial changes nothing.');
          });
        }
      }
    }

    test('a project role cannot tell a foreign task from a missing one', () async {
      final a = await host.dispatch('ca_complete_task', {'taskId': tasks['foreign']!['id']}, as(own));
      final b = await host.dispatch('ca_complete_task', {'taskId': 't-none'}, as(own));
      final c = await host.dispatch('ca_complete_task', {'taskId': tasks['global']!['id']}, as(own));
      expect(a, b);
      expect(c, b);
    });

    test('listing shows only what the caller may change or read', () async {
      Future<Set> ids(Map<String, dynamic> caller, [Map<String, dynamic> args = const {}]) async =>
          ((await host.dispatch('ca_list_tasks', {...args}, caller))['tasks'] as List).map((t) => t['id']).toSet();
      expect(await ids(as(own)), {tasks['own']!['id']});
      expect(await ids(as(null)), tasks.values.map((t) => t['id']).toSet());
      expect(await ids(as(null), {'projectId': foreign['id']}), {tasks['foreign']!['id']});
      final denied = await host.dispatch('ca_list_tasks', {'projectId': foreign['id']}, as(own));
      expect(denied['ok'], false);
      expect(denied.containsKey('tasks'), false);
    });
  });

  group('Other records', () {
    test('a role removed from the team, a forged role and a made-up chat get nothing', () async {
      final key = ws.sessionKeyFor("${own['id']}/2");
      (own['team'] as List).remove(2);
      for (final caller in [
        {'sessionKey': key, 'agentId': roleAgentIds[2]},
        {'sessionKey': ws.sessionKeyFor("${own['id']}/0"), 'agentId': 'creator-manager'},
        {'sessionKey': 'agent:project-manager:${foreign['id']}'},
        <String, dynamic>{},
      ]) {
        final before = snapshot();
        final r = await host.dispatch('ca_find_project', {'projectId': own['id']}, caller);
        expect(r['ok'], false);
        expect(r.containsKey('project'), false);
        expect(snapshot(), before);
      }
    });

    test('drafts, milestones, approvals and tasks of another project stay closed', () async {
      final post = ws.post('Foreign source', 'x text', 'li text', 'social-manager', "${foreign['id']}/3",
          projectId: foreign['id']);
      final step = ws.step(foreign, 'Foreign milestone')!;
      ws.createApproval(action: 'publish', destination: 'X', contentVersion: 'v1', preview: 'ForeignPreview',
          projectId: foreign['id'], actor: 'social-manager');
      (own['team'] as List).add(3);
      final before = snapshot();
      final social = as(own, 3), pm = as(own);
      final calls = <(String, Map<String, dynamic>, Map<String, dynamic>)>[
        ('ca_revise_draft', {'postId': post['id'], 'channel': 'X', 'text': 'changed', 'baseVersion': 1}, social),
        ('ca_list_recent_drafts', {'postId': post['id']}, social),
        ('ca_toggle_milestone', {'projectId': foreign['id'], 'milestoneId': step['id']}, pm),
        ('ca_toggle_milestone', {'projectName': 'Foreign', 'milestoneId': step['id']}, pm),
        ('ca_add_task', {'projectId': foreign['id'], 'text': 'planted'}, pm),
        ('ca_list_approvals', {'projectId': foreign['id']}, pm),
        ('ca_read_project_thread', {'projectName': 'Foreign', 'role': 'Researcher'}, pm),
      ];
      for (final (tool, args, caller) in calls) {
        final r = await host.dispatch(tool, args, caller);
        expect(r['ok'], false, reason: '$tool $r');
        expect(jsonEncode(r).contains('Foreign'), false, reason: '$tool leaks the other project');
      }
      expect(snapshot(), before);
      final mine = await host.dispatch('ca_list_approvals', {}, pm);
      expect(mine['approvals'], isEmpty);
      final drafts = await host.dispatch('ca_list_recent_drafts', {}, social);
      expect(drafts['drafts'], isEmpty);
    });

    test('an archived project can be read but not changed, by its own roles or Main Chat', () async {
      final step = ws.step(own, 'Step')!;
      ws.archiveProject(own, closed: true);
      final before = snapshot();
      for (final caller in [as(own), as(null)]) {
        expect((await host.dispatch('ca_find_project', {'projectId': own['id']}, caller))['ok'], true);
        for (final (tool, args) in [
          ('ca_add_task', {'projectId': own['id'], 'text': 'new'}),
          ('ca_add_milestone', {'projectId': own['id'], 'title': 'new'}),
          ('ca_toggle_milestone', {'projectId': own['id'], 'milestoneId': step['id']}),
          ('ca_complete_task', {'taskId': tasks['own']!['id']}),
        ]) {
          final r = await host.dispatch(tool, args, caller);
          expect(r['ok'], false, reason: '$tool');
          expect('${r['error']}', contains('archived'));
        }
      }
      expect(snapshot(), before);
      ws.archiveProject(own, closed: false);
      expect((await host.dispatch('ca_complete_task', {'taskId': tasks['own']!['id']}, as(own)))['ok'], true);
    });
  });
}
