import 'dart:io';

import 'package:creator_agent/data/project_outputs.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('W02: Shorts retain independent files and versions across late results and restart', () async {
    final root = (Directory(
      'build',
    )..createSync()).createTempSync('w02-').absolute;
    var ws = Workspace.disk(root.path);
    addTearDown(() {
      ws.dispose();
      root.deleteSync(recursive: true);
    });
    void reopen() {
      ws.dispose();
      ws = Workspace.disk(root.path);
    }

    final workspaceId =
        ws.create('History Shorts', 'Roman roads', 0)['id'] as String;
    final foreignId =
        ws.create('Other workspace', 'Separate', 0)['id'] as String;
    final out = Directory('${root.path}/outputs')..createSync();
    ContentItem item(String name) => ws.createContentItem(
      workspaceId: workspaceId,
      title: 'Short $name',
      targetDurationSec: 30,
    );
    final a = item('A');
    final b = item('B');
    for (final (entry, marker) in [(a, 'A'), (b, 'B')]) {
      ws.updateContentItem(
        entry.copyWith(
          sourceRefs: [
            {'source': marker},
          ],
          shots: [
            {'shot': '${marker}_opening'},
          ],
        ),
      );
    }
    final av = ws.ensureVariant(a.id, 'YouTube');
    final bv = ws.ensureVariant(b.id, 'YouTube');
    expect(ws.ensureVariant(a.id, 'YouTube').id, av.id);
    const names = ['opening.mp4', 'cover.png', 'captions.srt'];
    ContentRevision write(
      ContentItem item,
      ContentVariant variant,
      String label, {
      String? base,
    }) {
      final manifest = <Data>[];
      for (final filename in names) {
        final file = ws.resolveItemOutputFile(
          out.path,
          item.id,
          '$label/$filename',
        );
        file.parent.createSync(recursive: true);
        file.writeAsStringSync('$label/$filename');
        manifest.add({'path': file.path, 'kind': filename});
      }
      return ws.commitRevision(
        itemId: item.id,
        variantId: variant.id,
        baseRevisionId: base,
        content: {'timeline': label, 'preview': manifest.first['path']},
        outputManifest: manifest,
        approvalState: PublicationState.privateReview,
      );
    }

    final a1 = write(a, av, 'v1-A');
    final b1 = write(b, bv, 'v1-B');
    final a2 = write(a, av, 'v2-A', base: a1.id);
    final late = write(a, av, 'late-A', base: a1.id);
    expect(a2.parentRevisionId, a1.id);
    expect(late.parentRevisionId, a1.id);
    expect(late.stale, isTrue);
    expect(late.approvalState, PublicationState.stale);
    final edited = ws.updateContentItem(
      ws
          .contentItem(a.id)!
          .copyWith(
            title: 'Short A updated',
            activeVariantIds: {},
            currentRevisionId: a1.id,
          ),
    );
    expect(edited.currentRevisionId, a2.id);
    expect(edited.activeVariantIds, {'YouTube': av.id});

    final logo = File('${out.path}/logo.png')
      ..writeAsStringSync('synthetic logo');
    final asset = ws.addWorkspaceAsset(
      workspaceId: workspaceId,
      name: 'Logo',
      relativePath: 'logo.png',
      sha256: 'synthetic-checksum',
      mimeType: 'image/png',
    );
    ws.linkAssetToItem(asset.id, a.id);
    ws.linkAssetToItem(asset.id, b.id);
    ws.linkAssetToItem(asset.id, b.id);
    final other = ws.createContentItem(workspaceId: foreignId, title: 'Other');
    expect(() => ws.linkAssetToItem(asset.id, other.id), throwsArgumentError);
    expect(
      () => ws.commitRevision(itemId: a.id, variantId: bv.id, content: {}),
      throwsArgumentError,
    );
    expect(
      () => ws.commitRevision(
        itemId: a.id,
        variantId: av.id,
        content: {},
        baseRevisionId: b1.id,
      ),
      throwsArgumentError,
    );
    expect(await readItemFiles(out, 'absent'), isEmpty);
    for (final filename in [
      '',
      '../${b.id}/opening.mp4',
      'v1-A/../../opening.mp4',
      r'..\opening.mp4',
      a1.outputManifest.first['path'] as String,
    ]) {
      expect(
        () => ws.resolveItemOutputFile(out.path, a.id, filename),
        throwsArgumentError,
        reason: filename,
      );
    }
    for (final aFile in await readItemFiles(out, a.id)) {
      expect(File(aFile.path).readAsStringSync(), isNot(startsWith('v1-B')));
    }
    expect(await readItemFiles(out, a.id), hasLength(9));
    expect(await readItemFiles(out, b.id), hasLength(3));

    reopen();
    expect(ws.itemsForWorkspace(workspaceId).map((item) => item.id), [
      a.id,
      b.id,
    ]);
    for (final (entry, current, marker) in [(a, a2, 'A'), (b, b1, 'B')]) {
      final stored = ws.contentItem(entry.id)!;
      expect(stored.currentRevisionId, current.id);
      expect(stored.sourceRefs.single['source'], marker);
      expect(stored.shots.single['shot'], '${marker}_opening');
      expect(stored.reusableAssetRefs, [asset.id]);
      expect(
        ws.contentVariant(current.variantId)!.currentRevisionId,
        current.id,
      );
    }
    final records = ws.revisionsForVariant(av.id);
    expect(records.map((r) => r.version), [1, 2, 3]);
    expect(records.map((r) => r.stale), [false, false, true]);
    for (final (revision, marker) in [
      (records[0], 'v1-A'),
      (records[1], 'v2-A'),
      (ws.revisionsForVariant(bv.id).single, 'v1-B'),
    ]) {
      expect(revision.approvalState, PublicationState.privateReview);
      expect(revision.content['timeline'], marker);
      expect(
        revision.content['preview'],
        revision.outputManifest.first['path'],
      );
      for (final entry in revision.outputManifest) {
        expect(
          File(entry['path'] as String).readAsStringSync(),
          '$marker/${entry['kind']}',
        );
      }
    }

    ws.archiveContentItem(a.id);
    expect(ws.itemsForWorkspace(workspaceId).map((i) => i.id), [b.id]);
    expect(
      ws.itemsForWorkspace(workspaceId, includeArchived: true),
      hasLength(2),
    );
    expect(
      () => ws.commitRevision(itemId: a.id, variantId: av.id, content: {}),
      throwsArgumentError,
    );
    expect(ws.assetsForWorkspace(workspaceId).single.linkedItemIds, [b.id]);
    ws.deleteContentItem(a.id);
    reopen();
    expect(ws.contentItem(a.id), isNull);
    expect(ws.revisionsForVariant(av.id), isEmpty);
    expect(ws.contentItem(b.id)!.reusableAssetRefs, [asset.id]);
    expect(ws.assetsForWorkspace(workspaceId).single.linkedItemIds, [b.id]);
    expect(logo.readAsStringSync(), 'synthetic logo');
    expect(await readItemFiles(out, b.id), hasLength(3));
  });
}
