import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> onWire(Map<String, dynamic> fields) =>
    jsonDecode(jsonEncode(fields)) as Map<String, dynamic>;

void main() {
  final item = ContentItem(
    id: 'short-a',
    workspaceId: 'history',
    title: 'Roman roads',
    targetDurationSec: 30,
    ownerFacts: ['The opening map is ours'],
    sourceRefs: [
      {'url': 'https://example.test/source'},
    ],
    activeVariantIds: {'YouTube': 'youtube'},
    currentRevisionId: 'a1',
  );
  final revision = ContentRevision(
    id: 'a1',
    itemId: item.id,
    variantId: 'youtube',
    workspaceId: item.workspaceId,
    destination: 'YouTube',
    version: 1,
    inputRefs: ['source'],
    content: {
      'caption': 'Roman roads',
      'links': ['https://example.test'],
    },
    assetChecksums: {'cut.mp4': 'video-hash'},
    outputManifest: [
      {'name': 'cut.mp4', 'sha256': 'video-hash'},
    ],
  );
  final binding = ConnectionBinding(
    id: 'binding',
    ownerId: 'synthetic-owner',
    provider: 'youtube',
    workspaceId: item.workspaceId,
    externalAccountId: 'opaque-account',
    channelId: 'opaque-channel',
    permittedOperations: ['analytics'],
    expiresAt: '2030-01-01T00:00:00Z',
    active: true,
  );

  test('all publication states retain their identities on the wire', () {
    final wires = PublicationState.values
        .map((state) => state.toWire())
        .toSet();
    expect(wires, {
      'draft',
      'privateReview',
      'approvedPrivate',
      'scheduledReminder',
      'manualExport',
      'pending',
      'confirmed',
      'unknown',
      'publishedManual',
      'publishedVerified',
      'failed',
      'stale',
    });
    for (final state in PublicationState.values) {
      expect(PublicationState.fromWire(state.toWire()), state);
    }
    expect(
      PublicationState.fromWire('not-recognized'),
      PublicationState.unknown,
    );
    expect(PublicationState.fromWire(null), PublicationState.unknown);
  });

  test('legacy project keeps its workspace ID, not its active roster', () {
    final kinds = {
      'YouTube Short': true,
      'Founder story': false,
      'Channel review': true,
      'General': false,
      'Live stream': true,
      'Daily content': true,
    };
    for (final (index, kind) in kinds.keys.indexed) {
      final policy = WorkspacePolicy.fromLegacyProject({
        'id': 'legacy-project',
        'kind': index,
        'team': [0, 1, 4, 5, 6],
      });
      expect(policy.workspaceId, 'legacy-project');
      expect(policy.kind, kind);
      expect(policy.managerRoleId, 0);
      expect(policy.visibleRoles, [0]);
      expect(policy.retiredRoles, [2, 3, 4, 5, 6]);
      expect(
        policy.optionalResearchEnabled,
        kinds[kind],
      );
      final saved = policy.copyWith(
        optionalResearchEnabled: !kinds[kind]!,
        language: 'en',
        channelBindingIds: ['binding'],
        policyVersion: 2,
      );
      expect(
        WorkspacePolicy.fromLegacyProject({
          'id': 'legacy-project',
          'kind': index,
          'workspacePolicy': onWire(saved.toJson()),
        }).toJson(),
        saved.toJson(),
      );
      expect(
        WorkspacePolicy.fromJson(onWire(saved.toJson())).toJson(),
        saved.toJson(),
      );
    }
    expect(() => WorkspacePolicy.fromLegacyProject({}), throwsFormatException);
  });

  test(
    'item, variant, revision, binding, assets and observations round-trip',
    () {
      final variant = ContentVariant(
        id: 'youtube',
        itemId: item.id,
        workspaceId: item.workspaceId,
        destination: 'YouTube',
        revisionIds: [revision.id],
        currentRevisionId: revision.id,
      );
      final asset = WorkspaceAsset(
        id: 'logo',
        workspaceId: item.workspaceId,
        name: 'Logo',
        relativePath: 'assets/logo.png',
        sha256: 'image-hash',
        mimeType: 'image/png',
        linkedItemIds: [item.id],
      );
      final research = ResearchRecord(
        id: 'research',
        workspaceId: item.workspaceId,
        itemId: item.id,
        question: 'Where did the rain go?',
        permittedSources: ['public'],
        evidence: [
          {'url': 'https://example.test/source'},
        ],
      );
      final observation = PerformanceObservation(
        id: 'observation',
        workspaceId: item.workspaceId,
        itemId: item.id,
        channel: 'YouTube',
        metric: 'views',
        unit: 'views',
      );
      expect(
        ContentItem.fromJson(onWire(item.toJson())).toJson(),
        item.toJson(),
      );
      expect(
        ContentVariant.fromJson(onWire(variant.toJson())).toJson(),
        variant.toJson(),
      );
      expect(
        ContentRevision.fromJson(onWire(revision.toJson())).toJson(),
        revision.toJson(),
      );
      expect(
        ConnectionBinding.fromJson(onWire(binding.toJson())).toJson(),
        binding.toJson(),
      );
      expect(
        WorkspaceAsset.fromJson(onWire(asset.toJson())).toJson(),
        asset.toJson(),
      );
      expect(
        ResearchRecord.fromJson(onWire(research.toJson())).toJson(),
        research.toJson(),
      );
      expect(
        PerformanceObservation.fromJson(onWire(observation.toJson()))
            .metricValue,
        isNull,
      );
      expect(
        PerformanceObservation.fromJson(
          onWire(observation.copyWith(metricValue: 0).toJson()),
        ).metricValue,
        0,
      );
      expect(item.copyWith(currentRevisionId: null).currentRevisionId, isNull);
      expect(item.copyWith(title: '').currentRevisionId, revision.id);
      expect(item.copyWith(id: 'short-b').outputSubdir, 'items/short-b');
      expect(item.outputSubdir, 'items/short-a');
      expect(
        () => ContentItem.fromJson({
          ...item.toJson(),
          'outputSubdir': '../elsewhere',
        }),
        throwsFormatException,
      );
      expect(() => item.copyWith(privacy: 'unknown'), throwsFormatException);
      expect(() => item.copyWith(stopPoint: 'publish'), throwsFormatException);
    },
  );

  test(
    'revision is deeply immutable and approval binds its exact delivery',
    () {
      final links = ['https://example.test'];
      final original = revision.copyWith(
        content: {'caption': 'Roman roads', 'links': links},
      );
      final hash = original.computeApprovalFingerprint();
      expect(hash, matches(RegExp(r'^[0-9a-f]{64}$')));
      links.add('https://added.test');
      expect(original.computeApprovalFingerprint(), hash);
      expect(
        () => (original.content['links'] as List).clear(),
        throwsUnsupportedError,
      );
      expect(
        () => original.outputManifest.first.clear(),
        throwsUnsupportedError,
      );
      expect(
        revision
            .copyWith(
              content: {
                'links': ['https://example.test'],
                'caption': 'Roman roads',
              },
            )
            .computeApprovalFingerprint(),
        hash,
      );
      for (final changed in [
        revision.copyWith(id: 'a2'),
        revision.copyWith(itemId: 'short-b'),
        revision.copyWith(variantId: 'linkedin'),
        revision.copyWith(destination: 'LinkedIn'),
        revision.copyWith(workspaceId: 'other'),
        revision.copyWith(version: 2),
        revision.copyWith(parentRevisionId: 'base'),
        revision.copyWith(inputRefs: []),
        revision.copyWith(content: {'caption': 'Changed caption'}),
        revision.copyWith(
          content: {
            'caption': 'Roman roads',
            'links': ['https://other.test'],
          },
        ),
        revision.copyWith(assetChecksums: {'cut.mp4': 'changed'}),
        revision.copyWith(
          outputManifest: [
            {'name': 'cut.mp4', 'sha256': 'changed'},
          ],
        ),
      ]) {
        expect(changed.computeApprovalFingerprint(), isNot(hash));
      }
      for (final changed in [
        revision.computeApprovalFingerprint(accountRef: 'new-account'),
        revision.computeApprovalFingerprint(channelId: 'new-channel'),
        revision.computeApprovalFingerprint(ownerId: 'new-owner'),
        revision.computeApprovalFingerprint(operation: 'upload'),
        revision.computeApprovalFingerprint(coverHash: 'new-cover'),
        revision.computeApprovalFingerprint(visibility: 'private'),
        revision.computeApprovalFingerprint(disclosures: 'paid promotion'),
        revision.computeApprovalFingerprint(
          scheduledAt: '2029-05-01T00:00:00Z',
        ),
        revision.computeApprovalFingerprint(timezone: 'UTC'),
        revision.computeApprovalFingerprint(expiresAt: '2030-01-01T00:00:00Z'),
      ]) {
        expect(changed, isNot(hash));
      }
      expect(
        revision
            .copyWith(
              approvalState: PublicationState.approvedPrivate,
              approvalFingerprint: hash,
            )
            .computeApprovalFingerprint(),
        hash,
      );
    },
  );

  test(
    'grants and approval intents fail closed on stale or malformed expiry',
    () {
      final before = DateTime.utc(2029);
      final at = DateTime.utc(2030);
      expect(binding.allowsOperation('analytics', now: before), isTrue);
      expect(binding.allowsOperation('publish', now: before), isFalse);
      expect(binding.allowsOperation('analytics', now: at), isFalse);
      expect(
        binding
            .copyWith(active: false)
            .allowsOperation('analytics', now: before),
        isFalse,
      );
      final legacyBinding = binding.toJson()..remove('active');
      expect(
        ConnectionBinding.fromJson(legacyBinding)
            .allowsOperation('analytics', now: before),
        isFalse,
      );
      expect(
        binding
            .copyWith(expiresAt: '')
            .allowsOperation('analytics', now: before),
        isFalse,
      );
      expect(
        binding.copyWith(expiresAt: null).allowsOperation('analytics', now: at),
        isTrue,
      );
      final hash = revision.computeApprovalFingerprint(accountRef: binding.id);
      final intent = ReleaseIntent(
        id: 'intent',
        ownerId: binding.ownerId,
        workspaceId: item.workspaceId,
        itemId: item.id,
        variantId: revision.variantId,
        revisionId: revision.id,
        revisionVersion: revision.version,
        destination: revision.destination,
        operation: 'upload',
        approvalFingerprint: hash,
        effectKey: 'effect',
        connectionBindingId: binding.id,
        state: PublicationState.pending,
        expiresAt: binding.expiresAt,
      );
      expect(
        ReleaseIntent.fromJson(onWire(intent.toJson())).toJson(),
        intent.toJson(),
      );
      expect(intent.isApprovalValid(hash, now: before), isTrue);
      expect(intent.isApprovalValid('other', now: before), isFalse);
      expect(intent.isApprovalValid(hash, now: at), isFalse);
      expect(
        intent.copyWith(expiresAt: 'bad').isApprovalValid(hash, now: before),
        isFalse,
      );
      expect(
        intent
            .copyWith(approvalFingerprint: '')
            .isApprovalValid('', now: before),
        isFalse,
      );
    },
  );

  test(
    'item paths reject sibling items, traversal, aliases and link escapes',
    () {
      final build = Directory('build')..createSync();
      final root = build.createTempSync('item-path-').absolute;
      addTearDown(() => root.deleteSync(recursive: true));
      final base = WorkspaceContractCompat.itemOutputDir(root.path, 'a');
      bool allowed(String path) =>
          WorkspaceContractCompat.isCanonicalItemPath(root.path, 'a', path);
      final sep = Platform.pathSeparator;
      expect(base, '${root.path}${sep}items${sep}a');
      expect(allowed(base), isTrue);
      expect(allowed('$base${sep}new${sep}cut.mp4'), isTrue);
      for (final path in [
        '',
        '${base}b${sep}cut.mp4',
        '$base$sep..${sep}a${sep}cut.mp4',
        '$base/../a/cut.mp4',
        '$base\\..\\a\\cut.mp4',
        '$base/.. /cut.mp4',
        '$base/file.mp4:stream',
        '$base/AUX.txt',
      ]) {
        expect(allowed(path), isFalse, reason: path);
      }
      for (final id in ['', '..', 'CON', 'a/b', 'a\\b', 'short-id']) {
        final safe = WorkspaceContractCompat.safeSegment(id);
        expect(safe, matches(RegExp(r'^[a-zA-Z0-9_~-]+$')));
        expect(safe, WorkspaceContractCompat.safeSegment(id));
        if (id != 'short-id') expect(safe, isNot(id));
      }
      expect(
        WorkspaceContractCompat.safeSegment('a/b'),
        isNot(WorkspaceContractCompat.safeSegment('a\\b')),
      );
      if (!Platform.isWindows) {
        Directory(base).createSync(recursive: true);
        Link('$base/linked').createSync(root.path);
        expect(allowed('$base/linked/cut.mp4'), isFalse);
        expect(allowed('$base/linked'), isFalse);
        Directory('$base/nested').createSync();
        File('$base/nested/cut.mp4').createSync();
        expect(allowed('$base/nested/cut.mp4'), isTrue);
        expect(allowed('$base/nested/cut.mp4/child'), isFalse);
      }
    },
  );

  test(
    'phone compatibility never substitutes legacy hash for an item approval',
    () {
      final full = {
        'itemId': item.id,
        'revisionId': revision.id,
        'approvalFingerprint': 'hash',
      };
      final parsed = WorkspaceContractCompat.parseLegacyPhoneApproval(full);
      expect(parsed.isAmbiguous, isFalse);
      expect(parsed.itemId, item.id);
      expect(parsed.revisionId, revision.id);
      expect(parsed.approvalFingerprint, 'hash');
      for (final payload in <Map<String, dynamic>>[
        {},
        {'contentHash': 'hash', 'contentVersion': 1, 'projectId': 'history'},
        {...full, 'approvalFingerprint': ' '},
        {...full, 'itemId': 12},
        {...full}..remove('revisionId'),
      ]) {
        expect(
          WorkspaceContractCompat.parseLegacyPhoneApproval(payload).isAmbiguous,
          isTrue,
        );
      }
    },
  );
}
