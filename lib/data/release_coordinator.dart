part of 'publishing.dart';

enum SimulatedDestinationOutcome { confirmed, unknown, failed }

class ReleaseCoordinator {
  ReleaseCoordinator(this.workspace, {this.onSimulatedDispatch});

  final Workspace workspace;
  final void Function(String effectKey)? onSimulatedDispatch;

  static const _review = 'private_review';
  static const _schedule = 'schedule_reminder';
  static const _export = 'manual_export';
  static const _manual = 'mark_manually_posted';
  static const _external = {'publish', 'upload'};

  ReleaseIntent proposeReleaseIntent({
    required String ownerId,
    required String workspaceId,
    required String itemId,
    required String variantId,
    required String revisionId,
    required int revisionVersion,
    required String destination,
    String operation = _review,
    String? connectionBindingId,
    String visibility = 'private',
    String disclosures = '',
    String? scheduledAt,
    String? timezone,
    String? expiresAt,
    DateTime? now,
  }) {
    if (ownerId.trim().isEmpty ||
        !{
          _review,
          _schedule,
          _export,
          _manual,
          ..._external,
        }.contains(operation)) {
      throw ArgumentError(
        'A creator and a supported release operation are required',
      );
    }
    if (operation == _schedule &&
        (DateTime.tryParse(scheduledAt ?? '') == null ||
            (timezone ?? '').trim().isEmpty)) {
      throw ArgumentError('A reminder needs a date and timezone');
    }
    final time = (now ?? DateTime.now()).toUtc();
    var intent = ReleaseIntent(
      id: id(),
      ownerId: ownerId,
      workspaceId: workspaceId,
      itemId: itemId,
      variantId: variantId,
      revisionId: revisionId,
      revisionVersion: revisionVersion,
      connectionBindingId: connectionBindingId,
      destination: destination,
      operation: operation,
      approvalFingerprint: '',
      effectKey: '',
      state: PublicationState.privateReview,
      visibility: visibility,
      disclosures: disclosures,
      scheduledAt: scheduledAt,
      timezone: timezone,
      expiresAt: expiresAt,
      createdAt: time.toIso8601String(),
      updatedAt: time.toIso8601String(),
    );
    final exact = _currentFingerprint(intent, time);
    if (exact == null ||
        !intent
            .copyWith(approvalFingerprint: exact)
            .isApprovalValid(exact, now: time)) {
      throw StateError(
        'The current revision, account, or expiry could not be verified',
      );
    }
    final effect = _currentFingerprint(intent, time, includeExpiry: false);
    if (effect == null) throw StateError('The files changed during the review');
    intent = intent.copyWith(
      effectKey: 'release-$effect',
      approvalFingerprint: exact,
    );
    final existing = workspace.releaseIntents
        .where(
          (candidate) =>
              candidate.effectKey == intent.effectKey &&
              (candidate.state == PublicationState.confirmed ||
                  candidate.state == PublicationState.unknown ||
                  (candidate.approvalFingerprint == exact &&
                      candidate.state == PublicationState.privateReview)),
        )
        .firstOrNull;
    if (existing != null) return existing;

    final revision = _currentRevision(intent)!;
    final preview =
        (revision.content['text'] ??
                revision.content['caption'] ??
                workspace.contentItem(itemId)!.title)
            .toString();
    workspace.approvals.insert(0, {
      'id': intent.id,
      'action': operation,
      'projectId': workspaceId,
      'itemId': itemId,
      'variantId': variantId,
      'revisionId': revisionId,
      'revisionVersion': revisionVersion,
      'destination': destination,
      'approvalFingerprint': exact,
      'contentVersion': revisionId,
      'contentHash': exact,
      'preview': preview,
      'status': 'pending',
      'requestedBy': 'release coordinator',
      'expiresAt': ?expiresAt,
      'createdAt': intent.createdAt,
    });
    _store(intent, time);
    return intent;
  }

  bool canApproveReleaseIntent(
    String intentId, {
    required String fingerprint,
    DateTime? now,
  }) {
    final intent = workspace.releaseIntent(intentId);
    final time = now ?? DateTime.now();
    return intent != null &&
        intent.state == PublicationState.privateReview &&
        _reviewFor(intentId)?['status'] == 'pending' &&
        intent.isApprovalValid(fingerprint, now: time) &&
        _matchesCurrent(intent, time);
  }

  bool approveReleaseIntent(
    String intentId, {
    required String fingerprint,
    DateTime? now,
    String? note,
  }) {
    final time = now ?? DateTime.now();
    final intent = workspace.releaseIntent(intentId);
    if (intent == null ||
        intent.state != PublicationState.privateReview ||
        _reviewFor(intentId)?['status'] != 'pending') {
      return false;
    }
    if (!intent.isApprovalValid(fingerprint, now: time) ||
        !_matchesCurrent(intent, time)) {
      _markStale(intent, time);
      return false;
    }
    final state = switch (intent.operation) {
      _review => PublicationState.approvedPrivate,
      _schedule => PublicationState.scheduledReminder,
      _export => PublicationState.manualExport,
      _manual => PublicationState.publishedManual,
      _ => PublicationState.pending,
    };
    _updateReview(intent.id, 'approved', time, note);
    _store(
      intent.copyWith(
        state: state,
        receiptState: state == PublicationState.publishedManual
            ? 'unverified'
            : null,
      ),
      time,
    );
    return true;
  }

  bool denyReleaseIntent(String intentId, {String? note}) {
    final intent = workspace.releaseIntent(intentId);
    if (intent == null ||
        intent.state != PublicationState.privateReview ||
        _reviewFor(intentId)?['status'] != 'pending') {
      return false;
    }
    final time = DateTime.now();
    _updateReview(intentId, 'denied', time, note);
    _store(intent.copyWith(state: PublicationState.failed), time);
    return true;
  }

  ReleaseIntent? dispatchSimulatedRelease(
    String intentId, {
    required SimulatedDestinationOutcome outcome,
    DateTime? now,
  }) {
    final intent = workspace.releaseIntent(intentId);
    if (intent == null || !_external.contains(intent.operation)) return null;
    final prior = workspace.releaseIntents
        .where(
          (other) =>
              other.effectKey == intent.effectKey &&
              (other.state == PublicationState.confirmed ||
                  other.state == PublicationState.unknown),
        )
        .firstOrNull;
    // Receiving an existing receipt or hold is not a destination dispatch.
    if (prior != null) return prior;
    if (intent.state != PublicationState.pending) return intent;
    final time = now ?? DateTime.now();
    final review = _reviewFor(intent.id);
    if (review?['status'] != 'approved' ||
        review?['approvalFingerprint'] != intent.approvalFingerprint ||
        !_matchesCurrent(intent, time)) {
      return _markStale(intent, time);
    }
    if (workspace.data['allPaused'] == true ||
        workspace.data['publishPaused'] == true ||
        workspace.data['quotaPaused'] == true ||
        workspace.publishBlocked(workspace.find(intent.workspaceId)!)) {
      return intent;
    }
    final held = _store(
      intent.copyWith(state: PublicationState.unknown, receiptState: 'unknown'),
      time,
    );
    try {
      onSimulatedDispatch?.call(intent.effectKey);
    } on Exception {
      return held;
    }
    return switch (outcome) {
      SimulatedDestinationOutcome.confirmed => _store(
        held.copyWith(
          state: PublicationState.confirmed,
          receiptState: 'simulated',
          receiptId: 'sim-${intent.effectKey}',
        ),
        time,
      ),
      SimulatedDestinationOutcome.unknown => held,
      SimulatedDestinationOutcome.failed => _store(
        held.copyWith(state: PublicationState.failed, receiptState: 'failed'),
        time,
      ),
    };
  }

  ReleaseIntent? reconcileReleaseIntent(
    String intentId, {
    required bool alreadyApplied,
    String? receiptId,
  }) {
    final intent = workspace.releaseIntent(intentId);
    if (intent == null || intent.state != PublicationState.unknown) {
      return intent;
    }
    if (alreadyApplied && (receiptId ?? '').trim().isEmpty) {
      throw ArgumentError('An applied outcome needs a receipt');
    }
    return _store(
      intent.copyWith(
        state: alreadyApplied
            ? PublicationState.confirmed
            : PublicationState.failed,
        receiptId: alreadyApplied ? receiptId : null,
        receiptState: alreadyApplied ? 'reconciled' : 'not_applied',
      ),
      DateTime.now(),
    );
  }

  ReleaseIntent _markStale(ReleaseIntent intent, DateTime time) {
    _updateReview(
      intent.id,
      'superseded',
      time,
      'The release preview changed or expired.',
    );
    return _store(intent.copyWith(state: PublicationState.stale), time);
  }

  Data? _reviewFor(String id) =>
      workspace.approvals.where((row) => row['id'] == id).firstOrNull;

  void _updateReview(String id, String status, DateTime time, String? note) {
    final review = _reviewFor(id);
    if (review == null) return;
    review['status'] = status;
    review['resolvedAt'] = time.toIso8601String();
    if (note != null) review['note'] = note;
    workspace.recordAudit(
      actor: 'creator',
      projectId: review['projectId'] as String?,
      action: 'release_review',
      outcome: status,
    );
  }

  ReleaseIntent _store(ReleaseIntent intent, DateTime time) {
    final updated = intent.copyWith(updatedAt: time.toUtc().toIso8601String());
    workspace.putReleaseIntent(updated);
    workspace.save();
    return updated;
  }

  bool _matchesCurrent(ReleaseIntent intent, DateTime time) {
    final actual = _currentFingerprint(intent, time);
    return actual != null && intent.isApprovalValid(actual, now: time);
  }

  ContentRevision? _currentRevision(ReleaseIntent intent) {
    final project = workspace.find(intent.workspaceId);
    final item = workspace.contentItem(intent.itemId);
    final variant = workspace.contentVariant(intent.variantId);
    if (project == null ||
        project['closed'] == true ||
        item == null ||
        item.archived ||
        item.workspaceId != intent.workspaceId ||
        variant == null ||
        variant.itemId != item.id ||
        variant.workspaceId != intent.workspaceId ||
        variant.destination != intent.destination ||
        item.activeVariantIds[intent.destination] != variant.id ||
        variant.currentRevisionId != intent.revisionId) {
      return null;
    }
    return workspace
        .revisionsForVariant(variant.id)
        .where(
          (revision) =>
              revision.id == intent.revisionId &&
              revision.version == intent.revisionVersion &&
              revision.itemId == item.id &&
              revision.workspaceId == intent.workspaceId &&
              revision.destination == intent.destination &&
              !revision.stale,
        )
        .firstOrNull;
  }

  String? _currentFingerprint(
    ReleaseIntent intent,
    DateTime time, {
    bool includeExpiry = true,
  }) {
    final revision = _currentRevision(intent);
    if (revision == null || !_filesMatch(revision)) return null;
    String? account, channel;
    final bindingId = intent.connectionBindingId;
    if (bindingId != null) {
      final policy = WorkspacePolicy.fromLegacyProject(
        workspace.find(intent.workspaceId)!,
      );
      final row = workspace
          .rows('connectionBindings')
          .where((row) => row['id'] == bindingId)
          .firstOrNull;
      if (row == null || !policy.channelBindingIds.contains(bindingId)) {
        return null;
      }
      final binding = ConnectionBinding.fromJson(row);
      if (binding.ownerId != intent.ownerId ||
          binding.workspaceId != intent.workspaceId ||
          binding.provider.toLowerCase() != intent.destination.toLowerCase() ||
          !binding.allowsOperation(intent.operation, now: time)) {
        return null;
      }
      account = jsonEncode([
        binding.id,
        binding.externalAccountId,
        binding.provider,
        binding.policyVersion,
        binding.revocationGeneration,
      ]);
      channel = binding.channelId;
    }
    return revision.computeApprovalFingerprint(
      accountRef: account,
      channelId: channel,
      ownerId: intent.ownerId,
      operation: intent.operation,
      coverHash: revision.assetChecksums['cover'],
      visibility: intent.visibility,
      disclosures: intent.disclosures,
      scheduledAt: intent.scheduledAt,
      timezone: intent.timezone,
      expiresAt: includeExpiry ? intent.expiresAt : null,
    );
  }

  bool _filesMatch(ContentRevision revision) {
    final dataDir = workspace.dbPath == null
        ? null
        : File(workspace.dbPath!).absolute.parent;
    final sep = Platform.pathSeparator;
    for (final entry in revision.outputManifest) {
      final path = entry['path'];
      if (path == null) continue;
      if (path is! String || dataDir == null) return false;
      final root =
          '${dataDir.path}${sep}Outputs$sep${WorkspaceContractCompat.safeSegment(revision.workspaceId)}';
      final file = File(path).absolute;
      if (!WorkspaceContractCompat.isCanonicalItemPath(
        root,
        revision.itemId,
        file.path,
      )) {
        return false;
      }
      final expected =
          entry['sha256'] ??
          revision.checksumForAsset(path) ??
          revision.checksumForAsset(file.uri.pathSegments.last);
      if (expected is! String) return false;
      try {
        if (sha256.convert(file.readAsBytesSync()).toString() != expected) {
          return false;
        }
      } on FileSystemException {
        return false;
      }
    }
    return true;
  }
}
