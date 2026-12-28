import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/platform/phone_sync.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'W01: all kinds and a legacy phone project reopen with stable policy',
    () {
      final root = (Directory('build')..createSync()).createTempSync('w01-');
      var ws = Workspace.disk(root.path);
      addTearDown(() {
        ws.dispose();
        root.deleteSync(recursive: true);
      });
      final projectIds = [
        for (final (index, kind) in kinds.indexed)
          ws.create('Synthetic $kind', 'Goal', index)['id'] as String,
      ];
      final legacy = ws.create('Legacy PC', 'Earlier goal', 0);
      final legacyId = legacy['id'] as String;
      legacy.remove('policy');
      legacy['team'] = [0, 4];
      final historicalKey = ws.sessionKeyFor('$legacyId/4');
      final custom = ws.find(projectIds[1])!;
      custom['policy'] = WorkspacePolicy.fromLegacyProject(custom)
          .copyWith(
            optionalResearchEnabled: true,
            language: 'en',
            enabledRoutines: ['r1'],
          )
          .toJson();

      void syncLegacyProject(int revision) {
        PhoneSync(ws, {'on': true}, reader: true).apply({
          'epoch': 'fixture',
          'cursor': revision,
          'changes': {
            'project/old-phone': {
              'rev': revision,
              'data': {
                'kind': 0,
                'name': 'Phone import',
                'goal': 'Read only',
                'team': [0, 1, 4, 5, 6],
                'steps': [],
              },
            },
          },
        }, {});
      }

      syncLegacyProject(1);
      for (var cycle = 0; cycle < 3; cycle++) {
        for (final (index, projectId) in projectIds.indexed) {
          final project = ws.find(projectId)!;
          final policy = WorkspacePolicy.fromLegacyProject(project);
          expect(project['team'], [0]);
          expect(policy.workspaceId, projectId);
          expect(policy.kind, kinds[index]);
          expect(policy.managerRoleId, 0);
          expect(policy.visibleRoles, [0]);
          expect(
            policy.optionalResearchEnabled,
            index == 1 || [0, 2, 4, 5, 6, 7].contains(index),
          );
          if (index == 1) {
            expect(policy.language, 'en');
            expect(policy.enabledRoutines, ['r1']);
          }
        }
        final legacyPc = ws.find(legacyId)!;
        expect(legacyPc['team'], [0, 4]);
        expect(ws.threadKeyForSession(historicalKey), '$legacyId/4');
        expect(WorkspacePolicy.fromLegacyProject(legacyPc).visibleRoles, [0]);
        final phone = ws.find('old-phone')!;
        expect(phone['team'], [0, 1]);
        expect((phone['policy'] as Map)['visibleRoles'], [0]);
        expect((phone['policy'] as Map)['workspaceId'], 'old-phone');
        if (cycle == 2) break;
        ws.save();
        ws.dispose();
        ws = Workspace.disk(root.path);
        syncLegacyProject(cycle + 2);
      }
    },
  );
}
