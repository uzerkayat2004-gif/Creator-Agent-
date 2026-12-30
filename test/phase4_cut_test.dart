import 'dart:io';

import 'package:creator_agent/data/workspace.dart';

import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/production/timeline.dart';
import 'package:creator_agent/engine/production/timeline_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'private_work_support.dart';

void main() {
  late Directory root;
  late WorkProfile p;

  setUp(() {
    root = (Directory(
      'build',
    )..createSync()).createTempSync('handoff ').absolute;
    p = WorkProfile(root, media: true);
  });

  tearDown(() {
    p.close();
    root.deleteSync(recursive: true);
  });
  test('real phase 3 private cut through release review', () async {
    final project = p.ws.create('Camera', 'Workshop', 0);
    final pid = project['id'] as String;
    final item = p.ws.startBrief(project, 'Demo').id;
    final store = TimelineStore(p.toolkit.workspaceOutputDir(pid));
    final post = p.ws.saveDrafts(
      source: 'Demo recording',
      drafts: {'youtube': 'Workshop'},
      origin: 'Demo',
      key: '$pid/0',
      projectId: pid,
      itemId: item,
    );
    store.save(
      Timeline.fromJson({
        'schema': 'creator-timeline',
        'schemaVersion': 1,
        'projectId': pid,
        'itemId': item,
        'rate': '24/1',
        'version': 1,
        'sampleRate': 48000,
        'canvas': {'width': 640, 'height': 360},
        'assets': [],
        'tracks': [
          {'id': 'art', 'kind': 'video', 'role': 'graphics', 'order': 0},
          {'id': 'cc', 'kind': 'captions', 'role': 'captions', 'order': 1},
        ],
        'variants': {
          'YouTube': {
            'canvas': {'width': 640, 'height': 360},
          },
        },
        'clips': [
          {
            'id': 'card',
            'trackId': 'art',
            'start': 0,
            'end': 72,
            'generator': {
              'type': 'color',
              'props': {'color': '#ffab79'},
            },
          },
        ],
        'chapters': [
          {'id': 'opener', 'title': 'Opening', 'start': 0, 'end': 72},
        ],
        'captions': [
          {
            'id': 'a',
            'trackId': 'cc',
            'start': 12,
            'end': 36,
            'text': 'Take time',
            'verified': true,
            'startsThought': true,
          },
          {
            'id': 'b',
            'trackId': 'cc',
            'start': 42,
            'end': 60,
            'text': 'to listen.',
            'verified': true,
            'endsThought': true,
          },
          {
            'id': 'c',
            'trackId': 'cc',
            'start': 60,
            'end': 72,
            'text': 'Pause.',
          },
        ],
      }),
    );
    final result = await p.app.work.production.command('$pid/0', {
      'action': 'finish',
      'variant': 'YouTube',
      'projectId': pid,
      'itemId': item,
      'version': 1,
    }, requestId: 'finish-test');
    expect(result['ok'], true, reason: '$result');
    await p.settle();
    final job = p.job;
    expect(
      job['status'],
      'awaiting_review',
      reason: "${job['reason']} ${p.toolkit.errors}",
    );
    final r = p.ws
        .rows('contentRevisions')
        .singleWhere((row) => row['id'] == job['revisionId']);
    r['approvalState'] = PublicationState.approvedPrivate.toWire();
    p.ws.reviewDraft(post, 'YouTube', keep: true);
    p.ws.data['quietHoursStart'] = 0;
    p.ws.data['quietHoursEnd'] = 0;
    final o = p.app.releaseDesk;
    final j = o.prepare(
      post,
      'YouTube',
      account: 'Test Channel',
      at: o.clock,
      mode: 'manual',
    );
    o.decide(j, 'approve');
    await o.tick();
    expect(j['state'], 'ready', reason: j['reason']);
    final out = o.exportSelected(j, root);
    final folder = Platform.environment['PHASE4_EVIDENCE'];
    if (folder != null) {
      final saved = Directory('$folder/render')..createSync(recursive: true);
      for (final f in out.listSync().whereType<File>()) {
        f.copySync('${saved.path}/${f.uri.pathSegments.last}');
      }
    }
    expect(out.listSync().where((f) => f.path.endsWith('.mp4')), hasLength(1));
    expect(out.listSync().where((f) => f.path.endsWith('.zip')), isEmpty);
    final lab = o.prepare(
      post,
      'YouTube',
      account: 'Test Channel',
      at: o.clock,
    );
    o.decide(lab, 'approve');
    await o.tick();
    expect(lab['state'], 'rehearsed', reason: lab['reason']);
    r['approvalState'] = 'stale';
    expect(() => o.exportSelected(j, root), throwsStateError);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
