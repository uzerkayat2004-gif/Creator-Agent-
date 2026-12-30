import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/elevenlabs.dart';
import 'package:creator_agent/platform/eleven_call.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late Workspace ws;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('call-briefing-');
    ws = Workspace.disk(dir.path);
    ws.profile['name'] = 'Ari Nguyen';
    ws.data['offerDailyBrief'] = true;
    ws.data['dailyMinute'] = 540;
    ws.projects.addAll([
      {'id': 'alpha', 'name': 'Alpha studio', 'closed': false},
      {'id': 'beta', 'name': 'Beta studio', 'closed': false},
      {'id': 'archive', 'name': 'Archived studio', 'closed': true},
    ]);
    final alphaItem = ws.createContentItem(
      workspaceId: 'alpha',
      title: 'Roman roads draft',
    );
    ws.updateContentItem(alphaItem.copyWith(stage: 'final_review'));
    ws.createContentItem(workspaceId: 'beta', title: 'Other studio item');
    final today = day(DateTime.now());
    ws.tasks.addAll([
      {
        'id': 't1',
        'project': 'alpha',
        'text': 'Record the intro',
        'due': today,
        'done': false,
      },
      {
        'id': 't2',
        'project': 'beta',
        'text': 'Other workspace task',
        'due': today,
        'done': false,
      },
      {
        'id': 't3',
        'project': 'archive',
        'text': 'Archived workspace task',
        'due': today,
        'done': false,
      },
      {
        'id': 't4',
        'project': 'alpha',
        'text': 'https://private.example/path',
        'due': today,
        'done': false,
      },
    ]);
    ws.memoryItems.addAll([
      {
        'id': 'private-memory',
        'text': 'private-briefing-canary',
        'private': true,
        'status': 'active',
      },
      {
        'id': 'hidden-memory',
        'text': 'hidden-briefing-canary',
        'hidden': true,
        'status': 'active',
      },
      {
        'id': 'forgotten-memory',
        'text': 'forgotten-briefing-canary',
        'status': 'forgotten',
      },
    ]);
    ws.createApproval(
      action: 'review',
      destination: 'YouTube',
      contentVersion: 'v1',
      preview: 'approval-preview-canary',
      projectId: 'alpha',
    );
    ws.createApproval(
      action: 'review',
      destination: 'Archived platform',
      contentVersion: 'v1',
      preview: 'archived-approval-preview-canary',
      projectId: 'archive',
    );
  });

  tearDown(() {
    ws.dispose();
    dir.deleteSync(recursive: true);
  });

  test('briefing filters private content and scopes work to a workspace', () {
    final briefing = callBriefing(ws, projectId: 'alpha');
    expect(briefing.length, lessThanOrEqualTo(1500));
    expect(briefing, contains('Creator: Ari'));
    expect(briefing, contains('Record the intro'));
    expect(briefing, contains('Roman roads draft'));
    expect(briefing, contains('(final review)'));
    expect(briefing, contains('review · YouTube'));
    expect(briefing, contains('first Main Chat message of the day'));
    expect(briefing, isNot(contains('Other workspace')));
    expect(briefing, isNot(contains('Archived studio')));
    expect(briefing, isNot(contains('private-briefing-canary')));
    expect(briefing, isNot(contains('hidden-briefing-canary')));
    expect(briefing, isNot(contains('forgotten-briefing-canary')));
    expect(briefing, isNot(contains('approval-preview-canary')));
    expect(briefing, isNot(contains('Archived platform')));
    expect(briefing, isNot(contains('private.example')));
  });

  test('unscoped briefing excludes archived workspaces', () {
    final briefing = callBriefing(ws);
    expect(briefing, contains('Alpha studio'));
    expect(briefing, contains('Beta studio'));
    expect(briefing, isNot(contains('Archived studio')));
    expect(briefing, isNot(contains('Archived workspace task')));
    expect(briefing, isNot(contains('Archived platform')));
  });

  test('prompt carries the app briefing instruction verbatim', () {
    expect(
      ElevenLabs.prompt,
      contains(
        "At the start of the call, and after the manager does something, you receive a CALL BRIEFING from the app with the creator's current tasks, active projects, open items and waiting decisions. You may answer simple questions directly from the latest briefing, and only with what it says.",
      ),
    );
    expect(
      ElevenLabs.prompt,
      contains(
        'For anything not in the briefing, and for anything about project details, drafts, videos, channels, memory, accounts, results, or any request to do, change, research, create or check something, call ask_creator_manager with the creator\'s request in their own words. Do not answer those from your own knowledge.',
      ),
    );
    expect(
      ElevenLabs.prompt,
      contains(
        'Never ask the creator for permission to check or whether to ask the manager.',
      ),
    );
    expect(ElevenLabs.prompt, contains('One sec.'));
  });

  test('briefing stays within the maximum character budget', () {
    for (var i = 0; i < 10; i++) {
      ws.projects.add({
        'id': 'long-$i',
        'name': 'Workspace ${List<String>.filled(24, 'name').join(' ')}',
        'closed': false,
      });
      ws.createContentItem(
        workspaceId: 'long-$i',
        title: 'Item ${List<String>.filled(24, 'details').join(' ')}',
      );
      ws.tasks.add({
        'id': 'long-task-$i',
        'project': 'long-$i',
        'text': 'Task ${List<String>.filled(24, 'pending').join(' ')}',
        'due': day(DateTime.now()),
        'done': false,
      });
    }
    for (var i = 0; i < 5; i++) {
      ws.createApproval(
        action: 'Review ${List<String>.filled(8, 'pending').join(' ')}',
        destination: 'Platform ${List<String>.filled(16, 'channel').join(' ')}',
        contentVersion: 'v1',
        preview: 'Long approval preview',
      );
    }
    expect(callBriefing(ws).length, 1500);
  });
}
