import 'dart:io';

import 'package:creator_agent/data/publishing.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/platform/phone_sync.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  late Workspace ws;
  late String workspaceId;
  late ContentItem item;
  late ContentVariant x, linkedin;
  late ContentRevision x1, linked1;
  late ReleaseCoordinator releases;
  late List<String> sends;

  setUp(() {
    root = (Directory('build')..createSync()).createTempSync('w09-').absolute;
    ws = Workspace.disk(root.path);
    workspaceId =
        ws.create('Founder pair', 'Synthetic drafts', 1)['id'] as String;
    item = ws.createContentItem(workspaceId: workspaceId, title: 'Review me');
    x = ws.ensureVariant(item.id, 'X');
    linkedin = ws.ensureVariant(item.id, 'LinkedIn');
    x1 = ws.commitRevision(
      itemId: item.id,
      variantId: x.id,
      content: {'caption': 'Eight down to three.'},
    );
    linked1 = ws.commitRevision(
      itemId: item.id,
      variantId: linkedin.id,
      content: {'text': 'Three steps instead of eight: a founder decision.'},
    );
    sends = [];
    releases = ReleaseCoordinator(ws, onSimulatedDispatch: sends.add);
  });

  tearDown(() {
    ws.dispose();
    root.deleteSync(recursive: true);
  });

  void reopen() {
    ws.dispose();
    ws = Workspace.disk(root.path);
    releases = ReleaseCoordinator(ws, onSimulatedDispatch: sends.add);
  }

  ReleaseIntent propose({
    ContentRevision? revision,
    String operation = 'publish',
    String? binding,
    String? expiresAt,
  }) {
    final r = revision ?? x1;
    return releases.proposeReleaseIntent(
      ownerId: 'synthetic-owner',
      workspaceId: workspaceId,
      itemId: item.id,
      variantId: r.variantId,
      revisionId: r.id,
      revisionVersion: r.version,
      destination: r.destination,
      operation: operation,
      connectionBindingId: binding,
      expiresAt: expiresAt,
      scheduledAt: operation == 'schedule_reminder'
          ? '2031-04-12T09:00:00Z'
          : null,
      timezone: operation == 'schedule_reminder' ? 'UTC' : null,
    );
  }

  void approve(ReleaseIntent intent) => expect(
    releases.approveReleaseIntent(
      intent.id,
      fingerprint: intent.approvalFingerprint,
    ),
    isTrue,
  );

  ReleaseIntent dispatch(
    ReleaseIntent intent,
    SimulatedDestinationOutcome outcome,
  ) => releases.dispatchSimulatedRelease(intent.id, outcome: outcome)!;

  test('W09: private review, reminder, export, manual and simulated states persist', () {
    final review = propose(operation: 'private_review');
    final otherReview = propose(operation: 'private_review', revision: linked1);
    final reminder = propose(operation: 'schedule_reminder');
    final exported = propose(operation: 'manual_export');
    final manual = propose(operation: 'mark_manually_posted');
    final pending = propose(operation: 'upload');
    final confirmed = propose();
    final unknown = propose(revision: linked1);
    for (final intent in [
      otherReview,
      reminder,
      exported,
      manual,
      confirmed,
      unknown,
    ]) {
      approve(intent);
    }
    expect(ws.resolveApproval(pending.id, approve: true), isTrue);
    expect(
      releases.dispatchSimulatedRelease(
        otherReview.id,
        outcome: SimulatedDestinationOutcome.confirmed,
      ),
      isNull,
    );
    dispatch(confirmed, SimulatedDestinationOutcome.confirmed);
    dispatch(unknown, SimulatedDestinationOutcome.unknown);
    reopen();
    final expected = {
      review.id: PublicationState.privateReview,
      otherReview.id: PublicationState.approvedPrivate,
      reminder.id: PublicationState.scheduledReminder,
      exported.id: PublicationState.manualExport,
      manual.id: PublicationState.publishedManual,
      pending.id: PublicationState.pending,
      confirmed.id: PublicationState.confirmed,
      unknown.id: PublicationState.unknown,
    };
    expect({
      for (final intent in ws.releaseIntents) intent.id: intent.state,
    }, expected);
    expect(ws.releaseIntent(manual.id)!.receiptState, 'unverified');
    expect(ws.releaseIntent(manual.id)!.receiptId, isNull);
    expect(ws.releaseIntent(confirmed.id)!.receiptState, 'simulated');
    expect(ws.releaseIntent(unknown.id)!.receiptState, 'unknown');
    expect(sends, hasLength(2));
  });

  test('W09: legacy and stale phone decisions leave both review and intent unchanged', () {
    final intent = propose();
    final sync = PhoneSync(ws, {'on': true}, reader: false);
    final offered = sync.local()['approval/${intent.id}']!;
    expect(offered, containsPair('destination', 'X'));
    expect(offered, containsPair('variantId', x.id));
    expect(offered, containsPair('revisionVersion', x1.version));
    expect(offered, isNot(contains('ownerId')));
    expect(offered, isNot(contains('connectionBindingId')));
    void deliver(Data payload, int sequence, [String? id]) {
      sync.apply({
        'changes': {
          'decision/${id ?? intent.id}': {
            'rev': sequence,
            'data': {'approve': true, ...payload},
          },
        },
      }, {});
    }

    final legacy = {...offered}
      ..remove('itemId')
      ..remove('revisionId');
    deliver(legacy, 1);
    deliver({...offered, 'approvalFingerprint': 'old fingerprint'}, 2);
    deliver({...offered, 'variantId': linkedin.id}, 3);
    expect(ws.releaseIntent(intent.id)!.toJson(), intent.toJson());
    expect(
      ws.approvals.firstWhere((a) => a['id'] == intent.id)['status'],
      'pending',
    );
    int notices() => ws
        .messages('home')
        .where((m) => m['body'].toString().contains('Nothing was approved'))
        .length;
    expect(notices(), 3);
    deliver(legacy, 4);
    expect(notices(), 3);
    deliver(offered, 5);
    expect(ws.releaseIntent(intent.id)!.state, PublicationState.pending);
    expect(
      ws.approvals.firstWhere((a) => a['id'] == intent.id)['status'],
      'approved',
    );
    final current = propose(operation: 'upload');
    final priorPayload = sync.local()['approval/${current.id}']!;
    ws.commitRevision(
      itemId: item.id,
      variantId: x.id,
      baseRevisionId: x1.id,
      content: {'caption': 'Later edit'},
    );
    deliver(priorPayload, 6, current.id);
    expect(ws.releaseIntent(current.id)!.state, PublicationState.privateReview);
    expect(
      ws.approvals.firstWhere((a) => a['id'] == current.id)['status'],
      'pending',
    );
    expect(sends, isEmpty);
  });

  for (final field in [
    'account',
    'variant',
    'file',
    'caption',
    'cover',
    'visibility',
  ]) {
    test('W09: changed $field invalidates approval without dispatch', () {
      final outputRoot = '${root.path}/Outputs/$workspaceId';
      final file = ws.resolveItemOutputFile(outputRoot, item.id, 'cut.mp4')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('synthetic cut one');
      final hash = sha256.convert(file.readAsBytesSync()).toString();
      final r = ws.commitRevision(
        itemId: item.id,
        variantId: x.id,
        content: x1.content,
        assetChecksums: {'cover': 'cover-v1'},
        outputManifest: [
          {'path': file.path, 'sha256': hash},
        ],
      );
      final binding = ConnectionBinding(
        id: 'binding-x',
        ownerId: 'synthetic-owner',
        provider: 'x',
        externalAccountId: 'synthetic-account-one',
        channelId: 'channel-one',
        workspaceId: workspaceId,
        active: true,
        permittedOperations: ['publish'],
      );
      final project = ws.find(workspaceId)!;
      project['policy'] = WorkspacePolicy.fromLegacyProject(project)
          .copyWith(channelBindingIds: [binding.id])
          .toJson();
      ws.rows('connectionBindings').add(binding.toJson());
      final intent = propose(revision: r, binding: binding.id);
      approve(intent);
      final approved = ws.releaseIntent(intent.id)!;

      switch (field) {
        case 'account':
          ws.rows('connectionBindings')[0] = binding
              .copyWith(externalAccountId: 'synthetic-account-two')
              .toJson();
        case 'variant':
          ws.putReleaseIntent(approved.copyWith(variantId: linkedin.id));
        case 'file':
          file.writeAsStringSync('synthetic cut two');
        case 'caption':
          ws.commitRevision(
            itemId: item.id,
            variantId: x.id,
            baseRevisionId: r.id,
            content: {'caption': 'Different words'},
          );
        case 'cover':
          ws
              .rows('contentRevisions')
              .firstWhere((row) => row['id'] == r.id)['assetChecksums'] = {
            'cover': 'cover-v2',
          };
        case 'visibility':
          ws.putReleaseIntent(approved.copyWith(visibility: 'public'));
      }
      expect(
        dispatch(intent, SimulatedDestinationOutcome.confirmed).state,
        PublicationState.stale,
      );
      expect(ws.releaseIntent(intent.id)!.state, PublicationState.stale);
      expect(sends, isEmpty);
    });
  }

  test(
    'W09: duplicates and unknowns never send again, including after restart',
    () {
      final xIntent = propose();
      approve(xIntent);
      final duplicate = propose(expiresAt: '2032-01-01T00:00:00Z');
      approve(duplicate);
      expect(duplicate.effectKey, xIntent.effectKey);
      final xReceipt = dispatch(
        xIntent,
        SimulatedDestinationOutcome.confirmed,
      ).receiptId;
      final linkedIntent = propose(revision: linked1);
      expect(linkedIntent.effectKey, isNot(xIntent.effectKey));
      expect(
        dispatch(linkedIntent, SimulatedDestinationOutcome.confirmed).state,
        PublicationState.privateReview,
      );
      expect(sends, [xIntent.effectKey]);
      approve(linkedIntent);
      expect(
        dispatch(linkedIntent, SimulatedDestinationOutcome.unknown).state,
        PublicationState.unknown,
      );
      reopen();
      expect(
        dispatch(duplicate, SimulatedDestinationOutcome.failed).receiptId,
        xReceipt,
      );
      expect(
        dispatch(linkedIntent, SimulatedDestinationOutcome.confirmed).state,
        PublicationState.unknown,
      );
      expect(sends, [xIntent.effectKey, linkedIntent.effectKey]);
      expect(
        releases
            .reconcileReleaseIntent(linkedIntent.id, alreadyApplied: false)!
            .state,
        PublicationState.failed,
      );
      expect(
        dispatch(linkedIntent, SimulatedDestinationOutcome.confirmed).state,
        PublicationState.failed,
      );
      expect(ws.releaseIntent(xIntent.id)!.receiptId, xReceipt);
      expect(sends, [xIntent.effectKey, linkedIntent.effectKey]);

      final newIntent = propose(revision: linked1, operation: 'upload');
      approve(newIntent);
      dispatch(newIntent, SimulatedDestinationOutcome.unknown);
      expect(
        releases
            .reconcileReleaseIntent(
              newIntent.id,
              alreadyApplied: true,
              receiptId: 'synthetic-external-receipt',
            )!
            .state,
        PublicationState.confirmed,
      );
      expect(
        dispatch(newIntent, SimulatedDestinationOutcome.failed).receiptId,
        'synthetic-external-receipt',
      );
      final failure = propose(revision: linked1);
      approve(failure);
      expect(
        dispatch(failure, SimulatedDestinationOutcome.failed).state,
        PublicationState.failed,
      );
      expect(
        dispatch(xIntent, SimulatedDestinationOutcome.failed).receiptId,
        xReceipt,
      );
      expect(
        sends.where((effect) => effect == xIntent.effectKey),
        hasLength(1),
      );
    },
  );

  test('W09: wrong or expired local approvals are stale', () {
    final instant = DateTime.now();
    final intent = propose(
      expiresAt: instant.add(const Duration(minutes: 1)).toIso8601String(),
    );
    expect(
      releases.approveReleaseIntent(
        intent.id,
        fingerprint: intent.approvalFingerprint,
        now: instant.add(const Duration(minutes: 2)),
      ),
      isFalse,
    );
    expect(ws.releaseIntent(intent.id)!.state, PublicationState.stale);
    final retry = propose();
    expect(releases.approveReleaseIntent(retry.id, fingerprint: ''), isFalse);
    expect(ws.releaseIntent(retry.id)!.state, PublicationState.stale);
    expect(sends, isEmpty);
  });
}
