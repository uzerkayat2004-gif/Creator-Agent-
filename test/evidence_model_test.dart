import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory root;
  late Workspace workspace;
  late Data project;
  late ContentItem itemA;
  late ContentItem itemB;

  setUp(() {
    root = Directory('build').createTempSync('evidence-model-');
    workspace = Workspace(sqlite3.open('${root.path}/evidence.db'));
    project = workspace.create('History Shorts', 'Private', 0);
    project['sources'] = [
      {
        'id': 'legacy-source',
        'title': 'Old project source',
        'url': 'https://example.com/history',
        'status': 'disputed',
      },
      {
        'id': 'legacy-verified-source',
        'title': 'Previously marked verified',
        'url': 'https://example.com/legacy-verified',
        'status': 'verified',
      },
    ];
    itemA = workspace.startBrief(project, 'Roman bridges');
    itemB = workspace.startBrief(project, 'Aqueducts');
    itemA = workspace.updateContentItem(
      itemA.copyWith(
        sourceRefs: [
          {
            'id': 'source-a',
            'title': 'Item A source',
            'url': 'https://example.com/bridges',
            'status': 'unverified',
          },
          {
            'id': 'source-a-old-revision',
            'title': 'Old revision source',
            'url': 'https://example.com/old-bridges',
            'status': 'unverified',
            'revisionId': 'old-revision',
          },
        ],
      ),
    );
    workspace.rows('researchRecords').add({
      'id': 'report-a',
      'workspaceId': project['id'],
      'itemId': itemA.id,
      'revisionId': itemA.currentRevisionId,
      'question': 'Bridge finding',
      'evidence': [
        {
          'id': 'finding-a',
          'url': 'https://example.com/finding',
          'text': 'A specific finding',
        },
      ],
    });
    workspace.rows('researchRecords').add({
      'id': 'expired-report',
      'workspaceId': project['id'],
      'itemId': itemA.id,
      'revisionId': itemA.currentRevisionId,
      'question': 'Expired comparison',
      'freshUntil': '2000-01-01T00:00:00Z',
      'conflicts': ['Two sources report different figures.'],
      'transcriptIncomplete': true,
    });
    workspace.save();
  });

  tearDown(() {
    workspace.dispose();
    root.deleteSync(recursive: true);
  });

  test('legacy sources stay unlinked with their original review state', () {
    final records = workspace.evidenceRecords(
      workspaceId: project['id'],
      itemId: itemA.id,
      revisionId: itemA.currentRevisionId,
    );
    final legacy = records.singleWhere(
      (record) => record.id == 'legacy-source',
    );

    expect(legacy.status, 'disputed');
    expect(legacy.isLinked, isFalse);
    expect(legacy.linkLabel, 'Not linked to an item');
    final previouslyVerified = records.singleWhere(
      (record) => record.id == 'legacy-verified-source',
    );
    expect(previouslyVerified.status, 'verified');
    expect(previouslyVerified.isOwnerChecked, isFalse);
  });

  test('item and report evidence is isolated by item and revision', () {
    final evidenceA = workspace.evidenceRecords(
      workspaceId: project['id'],
      itemId: itemA.id,
      revisionId: itemA.currentRevisionId,
    );
    final evidenceB = workspace.evidenceRecords(
      workspaceId: project['id'],
      itemId: itemB.id,
      revisionId: itemB.currentRevisionId,
    );

    expect(evidenceA.map((record) => record.id), contains('report-a'));
    expect(evidenceA.map((record) => record.id), contains('source-a'));
    expect(
      evidenceA.map((record) => record.id),
      isNot(contains('source-a-old-revision')),
    );
    final expired = evidenceA.singleWhere(
      (record) => record.id == 'expired-report',
    );
    expect(expired.status, 'expired');
    expect(expired.conflicts, ['Two sources report different figures.']);
    expect(expired.transcriptIncomplete, isTrue);
    expect(evidenceB.map((record) => record.id), isNot(contains('report-a')));
    expect(evidenceB.map((record) => record.id), isNot(contains('source-a')));
  });

  test('revision queries keep historical sources on their saved revision', () {
    final oldRevision = workspace.evidenceRecords(
      workspaceId: project['id'],
      itemId: itemA.id,
      revisionId: 'old-revision',
      includeProjectLevel: false,
    );

    expect(
      oldRevision.map((record) => record.id),
      contains('source-a-old-revision'),
    );
    expect(oldRevision.map((record) => record.id), isNot(contains('source-a')));
    expect(oldRevision.map((record) => record.id), isNot(contains('report-a')));
  });

  test('the same evidence view is available after reopening the database', () {
    final id = project['id'] as String;
    final itemId = itemA.id;
    final revisionId = itemA.currentRevisionId;
    workspace.dispose();
    workspace = Workspace(sqlite3.open('${root.path}/evidence.db'));

    final records = workspace.evidenceRecords(
      workspaceId: id,
      itemId: itemId,
      revisionId: revisionId,
    );

    expect(records.map((record) => record.id), contains('finding-a'));
  });

  test('canonical content IDs and lineage are deduplicated', () {
    final item = workspace.contentItem(itemA.id)!;
    workspace.updateContentItem(
      item.copyWith(
        sourceRefs: [
          ...item.sourceRefs,
          {
            'id': 'youtube-tracking-duplicate',
            'url': 'https://youtu.be/dQw4w9WgXcQ?si=share',
            'canonicalUrl':
                'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
            'platform': 'YouTube',
            'platformId': 'dQw4w9WgXcQ',
            'status': 'unverified',
          },
          {
            'id': 'youtube-canonical-duplicate',
            'url': 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
            'platform': 'YouTube',
            'platformId': 'dQw4w9WgXcQ',
            'status': 'unverified',
            'lineage': {'reusedFrom': 'older-youtube-reference'},
          },
        ],
      ),
    );

    final records = workspace.evidenceRecords(
      workspaceId: project['id'],
      itemId: itemA.id,
      revisionId: itemA.currentRevisionId,
      includeProjectLevel: false,
    );

    expect(
      records.where((record) => record.platformId == 'dQw4w9WgXcQ'),
      hasLength(1),
    );
    expect(
      records.singleWhere((record) => record.platformId == 'dQw4w9WgXcQ').status,
      'reused',
    );
  });
}
