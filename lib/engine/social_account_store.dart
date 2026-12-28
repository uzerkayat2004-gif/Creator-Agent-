import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../data/publishing.dart';
import '../data/secret_vault.dart';
import '../data/workspace.dart';
import 'account_broker.dart';
import 'account_profile_storage.dart';
import 'social_accounts.dart';

/// Immutable, broker-checked grant for a single private account operation.
/// Cannot be forged, reused after revocation/channel-switch/reauth, or
/// converted from a browser session or AI subscription.
final class SocialAccountGrant {
  const SocialAccountGrant._({
    required this.store,
    required this.grantId,
    required this.connectionId,
    required this.externalAccountId,
    required this.provider,
    required this.destinationId,
    required this.workspaceId,
    required this.bindingId,
    required this.operation,
    required this.revocationGeneration,
    required this.channelEpoch,
    required this.bindingEpoch,
    required this.taskId,
    required this.issuedAt,
  });

  final SocialAccountStore store;
  final String grantId;
  final String connectionId;
  final String externalAccountId;
  final String provider;
  final String destinationId;
  final String workspaceId;
  final String bindingId;
  final AccountOperation operation;
  final int revocationGeneration;
  final int channelEpoch;
  final int bindingEpoch;
  final String? taskId;
  final DateTime issuedAt;
}

enum VerifiedReadStatus { ok, cancelled, stale, denied }

final class VerifiedReadOutcome<T> {
  const VerifiedReadOutcome({required this.status, this.value, this.reason});

  final VerifiedReadStatus status;
  final T? value;
  final String? reason;

  bool get isOk => status == VerifiedReadStatus.ok;
}

final class LegacyMigrationReport {
  const LegacyMigrationReport({
    required this.alreadyMigrated,
    required this.importedCount,
    required this.preservedLegacyPaths,
    required this.backupPath,
    required this.ambiguousConnectionIds,
  });

  final bool alreadyMigrated;
  final int importedCount;
  final List<String> preservedLegacyPaths;
  final String? backupPath;
  final List<String> ambiguousConnectionIds;
}

final class _InFlightWork {
  _InFlightWork({
    required this.workId,
    required this.connectionId,
    required this.workspaceId,
    required this.expectedChannelId,
    required this.revocationGeneration,
    required this.channelEpoch,
    this.onCancel,
  });

  final String workId;
  final String connectionId;
  final String workspaceId;
  final String expectedChannelId;
  final int revocationGeneration;
  final int channelEpoch;
  final void Function()? onCancel;
  bool cancelled = false;
  String? cancelReason;
}

/// Persistent owner-scoped registry for social account connections,
/// multi-channel destinations, project bindings, temporary task overrides,
/// verified read grants, in-flight work cancellation, and reversible legacy
/// migration.
///
/// Works with or without any project, never stores credentials in metadata,
/// and keeps AI subscriptions, public research tokens, social identities,
/// destination selections, and browser profiles strictly distinct.
final class SocialAccountStore {
  SocialAccountStore({
    required this.dataDir,
    required this.ownerId,
    required this.deviceId,
    this.vault,
    ProfileStorageCoordinator? coordinator,
    DateTime Function()? clock,
  }) : coordinator = coordinator ?? ProfileStorageCoordinator(),
       _now = clock ?? (() => DateTime.now().toUtc()),
       storageResolver = AccountProfileStorageResolver(ownerId: ownerId) {
    if (ownerId.trim().isEmpty || deviceId.trim().isEmpty) {
      throw ArgumentError('ownerId and deviceId must not be empty.');
    }
    _load();
  }

  static const int schemaVersion = 1;

  final String dataDir;
  final String ownerId;
  final String deviceId;
  final SecretVault? vault;
  final ProfileStorageCoordinator coordinator;
  final AccountProfileStorageResolver storageResolver;
  final DateTime Function() _now;

  final Map<String, SocialAccountConnection> _connections = {};
  final Map<String, ProjectDestinationBinding> _bindings = {};
  final Map<String, TaskAccountOverride> _overrides = {};
  final Map<String, int> _channelEpochs = {};
  final Map<String, int> _bindingEpochs = {};
  final Map<String, _InFlightWork> _inFlight = {};
  final Set<String> _suppressedWorkIds = {};
  Map<String, dynamic>? _legacyMigrationMeta;
  int _grantSeq = 0;
  int _readEpoch = 0;
  int get readEpoch => _readEpoch;
  int _idSeq = 0;

  File get _storeFile =>
      File('$dataDir${Platform.pathSeparator}social_accounts.json');

  File get _migrationBackupFile => File(
    '$dataDir${Platform.pathSeparator}social_accounts_pre_migration_backup.json',
  );

  List<SocialAccountConnection> get connections =>
      List.unmodifiable(_connections.values);

  List<ProjectDestinationBinding> get bindings =>
      List.unmodifiable(_bindings.values);

  List<TaskAccountOverride> get overrides =>
      List.unmodifiable(_overrides.values);

  bool get hasLegacyMigration => _legacyMigrationMeta != null;

  SocialAccountConnection? connectionById(String connectionId) =>
      _connections[connectionId];

  List<SocialAccountConnection> connectionsForProvider(String provider) {
    final normalized = normalizeSocialProvider(provider);
    return List.unmodifiable(
      _connections.values.where((c) => c.provider == normalized),
    );
  }

  List<ProjectDestinationBinding> bindingsForWorkspace(
    String workspaceId, {
    String? provider,
    bool activeOnly = true,
  }) {
    final normalized = provider == null
        ? null
        : normalizeSocialProvider(provider);
    return List.unmodifiable(
      _bindings.values.where(
        (b) =>
            b.workspaceId == workspaceId &&
            (normalized == null || b.provider == normalized) &&
            (!activeOnly || b.active),
      ),
    );
  }

  List<String> linkedWorkspacesForConnection(String connectionId) =>
      List.unmodifiable(
        _bindings.values
            .where((b) => b.connectionId == connectionId && b.active)
            .map((b) => b.workspaceId)
            .toSet(),
      );

  /// Adds a new social account connection (works even when no project exists).
  SocialAccountConnection addConnection({
    String? id,
    required String provider,
    required String externalAccountId,
    required String displayLabel,
    String? avatarUrl,
    List<SocialDestination> destinations = const [],
    String? activeChannelId,
    SocialAccountStatus status = SocialAccountStatus.connected,
    List<String> scopes = const [],
    List<AccountOperation> allowedOperations = const [AccountOperation.read],
    VerificationEvidence? verification,
    String? expiresAt,
    String? legacySource,
  }) {
    final nowIso = _now().toUtc().toIso8601String();
    final connId = id ?? 'conn_${++_idSeq}_${_now().microsecondsSinceEpoch}';
    if (_connections.containsKey(connId)) {
      throw StateError('Connection "$connId" already exists.');
    }
    final resolvedVerification =
        verification ??
        (status == SocialAccountStatus.connected
            ? VerificationEvidence(
                method: 'owner_verified',
                verifiedAt: nowIso,
                summary: 'Owner verified $displayLabel',
                verified: true,
              )
            : VerificationEvidence.unverified());
    final effectiveStatus =
        status == SocialAccountStatus.connected &&
            !resolvedVerification.verified
        ? SocialAccountStatus.unverified
        : status;
    final effectiveActiveChannel =
        activeChannelId ??
        (destinations.length == 1 ? destinations.single.id : null);
    final connection = SocialAccountConnection(
      id: connId,
      ownerId: ownerId,
      deviceId: deviceId,
      provider: provider,
      externalAccountId: externalAccountId,
      displayLabel: displayLabel,
      avatarUrl: avatarUrl,
      destinations: destinations,
      activeChannelId: effectiveActiveChannel,
      status: effectiveStatus,
      scopes: scopes,
      allowedOperations: effectiveStatus == SocialAccountStatus.unverified
          ? const []
          : allowedOperations,
      verification: resolvedVerification,
      expiresAt: expiresAt,
      revocationGeneration: 0,
      legacySource: legacySource,
      createdAt: nowIso,
      updatedAt: nowIso,
    );
    _connections[connection.id] = connection;
    _channelEpochs.putIfAbsent(connection.id, () => 0);
    _save();
    return connection;
  }

  /// Renaming a display label never alters immutable IDs, profile storage key,
  /// project bindings, or active grants.
  SocialAccountConnection renameConnection(
    String connectionId,
    String newDisplayLabel,
  ) {
    final current = _requireConnection(connectionId);
    final updated = current.copyWith(
      displayLabel: newDisplayLabel,
      updatedAt: _now().toUtc().toIso8601String(),
    );
    _connections[connectionId] = updated;
    _save();
    return updated;
  }

  /// Adds or updates a channel/page/profile under an existing connection.
  SocialAccountConnection addOrUpdateDestination(
    String connectionId,
    SocialDestination destination,
  ) {
    final current = _requireConnection(connectionId);
    final list = <SocialDestination>[
      for (final existing in current.destinations)
        if (existing.id != destination.id) existing,
      destination,
    ];
    final updated = current.copyWith(
      destinations: list,
      activeChannelId:
          current.activeChannelId ?? (list.length == 1 ? list.single.id : null),
      updatedAt: _now().toUtc().toIso8601String(),
    );
    _connections[connectionId] = updated;
    if (current.activeChannelId == destination.id) {
      _channelEpochs[connectionId] = (_channelEpochs[connectionId] ?? 0) + 1;
    }
    _save();
    return updated;
  }

  /// Explicitly links a verified connection + destination to a project.
  /// Permitted operations are capped to the connection's allowed operations
  /// (never widens access).
  ProjectDestinationBinding linkToProject({
    required String workspaceId,
    required String connectionId,
    required String destinationId,
    required String purpose,
    List<AccountOperation> permittedOperations = const [AccountOperation.read],
    bool setAsDefault = false,
    int policyVersion = 1,
    String? expiresAt,
  }) {
    final connection = _requireConnection(connectionId);
    final destination = connection.destinationById(destinationId);
    if (destination == null) {
      throw ArgumentError(
        'Destination "$destinationId" does not belong to connection "$connectionId".',
      );
    }
    // Cap permitted operations to the connection's allowed operations.
    final allowedSet = connection.allowedOperations.toSet();
    final effectiveOps = permittedOperations
        .where(allowedSet.contains)
        .toList();

    final existing = _bindings.values
        .where(
          (b) =>
              b.workspaceId == workspaceId &&
              b.connectionId == connectionId &&
              b.destinationId == destinationId,
        )
        .firstOrNull;
    if (existing != null && !existing.active) _bindings.remove(existing.id);
    final bindingId = existing != null && existing.active
        ? existing.id
        : 'bind_${id()}';
    if (existing != null) {
      _bindingEpochs[bindingId] = (_bindingEpochs[bindingId] ?? 0) + 1;
    }

    if (setAsDefault) {
      _clearProviderDefaults(workspaceId, connection.provider);
    } else {
      _invalidateSelection(workspaceId, connection.provider);
    }

    final binding = ProjectDestinationBinding(
      id: bindingId,
      workspaceId: workspaceId,
      provider: connection.provider,
      connectionId: connection.id,
      externalAccountId: connection.externalAccountId,
      destinationId: destination.id,
      destinationType: destination.destinationType,
      purpose: purpose,
      permittedOperations: effectiveOps,
      isDefaultForProvider: setAsDefault,
      policyVersion: policyVersion,
      revocationGeneration: connection.revocationGeneration,
      expiresAt: expiresAt,
      active: true,
      createdAt: existing != null && existing.active
          ? existing.createdAt
          : _now().toUtc().toIso8601String(),
    );
    _bindings[binding.id] = binding;
    _save();
    return binding;
  }

  /// Sets the explicit default account+destination for a project & platform.
  ProjectDestinationBinding setProjectDefault({
    required String workspaceId,
    required String provider,
    required String connectionId,
    required String destinationId,
  }) {
    final normalized = normalizeSocialProvider(provider);
    final target = _bindings.values
        .where(
          (b) =>
              b.workspaceId == workspaceId &&
              b.provider == normalized &&
              b.connectionId == connectionId &&
              b.destinationId == destinationId &&
              b.active,
        )
        .firstOrNull;
    if (target == null) {
      throw StateError(
        'No active binding for workspace "$workspaceId", connection "$connectionId", destination "$destinationId".',
      );
    }
    _clearProviderDefaults(workspaceId, normalized);
    final updated = target.copyWith(isDefaultForProvider: true);
    _bindings[updated.id] = updated;
    _save();
    return updated;
  }

  void _clearProviderDefaults(String workspaceId, String provider) {
    _invalidateSelection(workspaceId, provider);
    for (final entry in _bindings.entries.toList()) {
      final b = entry.value;
      if (b.workspaceId == workspaceId &&
          b.provider == provider &&
          b.isDefaultForProvider) {
        _bindings[entry.key] = b.copyWith(isDefaultForProvider: false);
      }
    }
  }

  // A switch away and back must not revive an outstanding read, including
  // when the old selection was implicit (the only linked account).
  void _invalidateSelection(String workspaceId, String provider) {
    for (final b in bindingsForWorkspace(workspaceId, provider: provider)) {
      _bindingEpochs[b.id] = (_bindingEpochs[b.id] ?? 0) + 1;
    }
  }

  void invalidatePendingReads() {
    _readEpoch++;
    for (final conn in _connections.keys) {
      _channelEpochs[conn] = (_channelEpochs[conn] ?? 0) + 1;
      _cancelInFlightFor(connectionId: conn, reason: 'Owner took control.');
    }
  }

  String _overrideKey(String workspaceId, String taskId, String provider) =>
      '$workspaceId::$taskId::${normalizeSocialProvider(provider)}';

  /// Sets a temporary per-task override without changing the project default.
  TaskAccountOverride setTaskOverride({
    required String workspaceId,
    required String taskId,
    required String provider,
    required String connectionId,
    required String destinationId,
    String? expiresAt,
  }) {
    final normalized = normalizeSocialProvider(provider);
    final binding = _bindings.values
        .where(
          (b) =>
              b.workspaceId == workspaceId &&
              b.provider == normalized &&
              b.connectionId == connectionId &&
              b.destinationId == destinationId &&
              b.active,
        )
        .firstOrNull;
    if (binding == null) {
      throw StateError(
        'Temporary override requires an active project binding for that account and destination.',
      );
    }
    final override = TaskAccountOverride(
      workspaceId: workspaceId,
      taskId: taskId,
      provider: normalized,
      connectionId: connectionId,
      destinationId: destinationId,
      expiresAt: expiresAt,
      createdAt: _now().toUtc().toIso8601String(),
    );
    _overrides[_overrideKey(workspaceId, taskId, normalized)] = override;
    _invalidateSelection(workspaceId, normalized);
    _save();
    return override;
  }

  void clearTaskOverride({
    required String workspaceId,
    required String taskId,
    required String provider,
  }) {
    final removed = _overrides.remove(
      _overrideKey(workspaceId, taskId, provider),
    );
    if (removed != null) {
      _invalidateSelection(workspaceId, provider);
      _save();
    }
  }

  /// Switches the active channel/page under one login.
  /// Immediately invalidates prior grants, leases, and in-flight work
  /// expecting the previous channel — even if switched back later.
  SocialAccountConnection switchActiveChannel(
    String connectionId,
    String newChannelId,
  ) {
    final current = _requireConnection(connectionId);
    if (current.destinationById(newChannelId) == null) {
      throw ArgumentError(
        'Channel "$newChannelId" is not registered under connection "$connectionId".',
      );
    }
    if (current.activeChannelId == newChannelId) return current;
    final nextEpoch = (_channelEpochs[connectionId] ?? 0) + 1;
    _channelEpochs[connectionId] = nextEpoch;
    final updated = current.copyWith(
      activeChannelId: newChannelId,
      updatedAt: _now().toUtc().toIso8601String(),
    );
    _connections[connectionId] = updated;
    _cancelInFlightFor(
      connectionId: connectionId,
      reason: 'Active channel switched to $newChannelId',
    );
    coordinator.invalidateConnection(
      connectionId,
      reason: 'Active channel switched to $newChannelId',
    );
    _save();
    return updated;
  }

  /// Verifies that the connection's active channel matches [expectedChannelId].
  bool verifyActiveChannel(String connectionId, String expectedChannelId) {
    final conn = _connections[connectionId];
    if (conn == null) return false;
    return conn.isVerifiedAndUsable(_now()) &&
        conn.activeChannelId == expectedChannelId &&
        conn.destinationById(expectedChannelId) != null;
  }

  /// Resolves the unambiguous account + destination binding for a workspace
  /// task. Never falls back to list order, display name, or another project.
  AccountResolutionResult resolveForTask({
    required String workspaceId,
    required String provider,
    String? taskId,
    String? explicitConnectionId,
    String? explicitDestinationId,
    AccountOperation operation = AccountOperation.read,
  }) {
    final now = _now();
    final normalized = normalizeSocialProvider(provider);
    final workspaceBindings = bindingsForWorkspace(
      workspaceId,
      provider: normalized,
      activeOnly: true,
    );

    ProjectDestinationBinding? chosen;
    var usedOverride = false;

    if (explicitConnectionId != null || explicitDestinationId != null) {
      final matches = workspaceBindings
          .where(
            (b) =>
                (explicitConnectionId == null ||
                    b.connectionId == explicitConnectionId) &&
                (explicitDestinationId == null ||
                    b.destinationId == explicitDestinationId),
          )
          .toList();
      if (matches.isEmpty) {
        return AccountResolutionResult(
          status: AccountResolutionStatus.unbound,
          reason:
              'Requested account or destination is not bound to workspace "$workspaceId".',
        );
      }
      if (matches.length > 1) {
        return AccountResolutionResult(
          status: AccountResolutionStatus.ambiguous,
          reason: 'Multiple bound destinations match this request; specify both account and channel.',
          candidates: matches,
        );
      }
      chosen = matches.single;
    } else if (taskId != null && taskId.trim().isNotEmpty) {
      final override =
          _overrides[_overrideKey(workspaceId, taskId, normalized)];
      if (override != null && override.isActiveAt(now)) {
        chosen = workspaceBindings
            .where(
              (b) =>
                  b.connectionId == override.connectionId &&
                  b.destinationId == override.destinationId,
            )
            .firstOrNull;
        if (chosen != null) {
          usedOverride = true;
        }
      }
    }

    if (chosen == null) {
      if (workspaceBindings.isEmpty) {
        return AccountResolutionResult(
          status: AccountResolutionStatus.unbound,
          reason:
              'No ${socialProviderName(normalized)} account is linked to this project.',
        );
      }
      final defaults = workspaceBindings
          .where((b) => b.isDefaultForProvider)
          .toList();
      if (defaults.length == 1) {
        chosen = defaults.single;
      } else if (workspaceBindings.length == 1) {
        chosen = workspaceBindings.single;
      } else {
        return AccountResolutionResult(
          status: AccountResolutionStatus.ambiguous,
          reason:
              'Multiple ${socialProviderName(normalized)} destinations are linked to this project with no default selected.',
          candidates: workspaceBindings,
        );
      }
    }

    final connection = _connections[chosen.connectionId];
    if (connection == null) {
      return AccountResolutionResult(
        status: AccountResolutionStatus.unbound,
        reason: 'Bound connection no longer exists.',
      );
    }
    if (connection.externalAccountId != chosen.externalAccountId ||
        connection.provider != normalized ||
        connection.ownerId != ownerId ||
        connection.deviceId != deviceId) {
      return AccountResolutionResult(
        status: AccountResolutionStatus.denied,
        reason:
            'Connection external account ID does not match project binding.',
        connection: connection,
        binding: chosen,
      );
    }

    final effectiveStatus = connection.effectiveStatus(now);
    if (effectiveStatus == SocialAccountStatus.revoked) {
      return AccountResolutionResult(
        status: AccountResolutionStatus.revoked,
        reason: 'Account connection "${connection.displayLabel}" was revoked.',
        connection: connection,
        binding: chosen,
      );
    }
    if (effectiveStatus == SocialAccountStatus.expired) {
      return AccountResolutionResult(
        status: AccountResolutionStatus.expired,
        reason:
            'Session for "${connection.displayLabel}" expired. Reconnect in your browser to continue.',
        connection: connection,
        binding: chosen,
      );
    }
    if (effectiveStatus == SocialAccountStatus.disconnected) {
      return AccountResolutionResult(
        status: AccountResolutionStatus.disconnected,
        reason:
            'Account "${connection.displayLabel}" is signed out. Reconnect to resume private reads.',
        connection: connection,
        binding: chosen,
      );
    }
    if (effectiveStatus != SocialAccountStatus.connected ||
        !connection.verification.verified) {
      return AccountResolutionResult(
        status: AccountResolutionStatus.unverified,
        reason:
            'Account "${connection.displayLabel}" is unverified and requires owner confirmation.',
        connection: connection,
        binding: chosen,
      );
    }
    if (connection.revocationGeneration != chosen.revocationGeneration) {
      return AccountResolutionResult(
        status: AccountResolutionStatus.revoked,
        reason: 'Project binding is stale after a sign-out or revocation.',
        connection: connection,
        binding: chosen,
      );
    }

    final destination = connection.destinationById(chosen.destinationId);
    if (destination == null) {
      return AccountResolutionResult(
        status: AccountResolutionStatus.unbound,
        reason: 'Bound destination is no longer present on this connection.',
        connection: connection,
        binding: chosen,
      );
    }
    if (connection.activeChannelId != chosen.destinationId) {
      return AccountResolutionResult(
        status: AccountResolutionStatus.channelMismatch,
        reason:
            'Active channel "${connection.activeChannelId ?? "none"}" does not match expected destination "${chosen.destinationId}".',
        connection: connection,
        destination: destination,
        binding: chosen,
      );
    }
    if (operation == AccountOperation.analytics && !destination.verified ||
        !connection.allowsOperation(operation, now) ||
        !chosen.allowsOperation(operation, now)) {
      return AccountResolutionResult(
        status: AccountResolutionStatus.denied,
        reason:
            'Operation "${operation.name}" is not permitted for "${connection.displayLabel}" in this project.',
        connection: connection,
        destination: destination,
        binding: chosen,
      );
    }

    return AccountResolutionResult(
      status: AccountResolutionStatus.resolved,
      reason: 'Resolved verified binding.',
      connection: connection,
      destination: destination,
      binding: chosen,
      usedTemporaryOverride: usedOverride,
    );
  }

  /// Issues a fresh [SocialAccountGrant] for a private read only when:
  /// - identity is [IdentityKind.platformConnection] (never browserSession or aiSubscription)
  /// - actor is [AccountActor.workspaceManager] (never researcher/worker/phone/delegated/mainChat)
  /// - requestDeviceId matches this owning device
  /// - binding is unambiguous, verified, active, non-expired, and active channel matches.
  SocialAccountGrant? authorizePrivateRead({
    required IdentityKind identity,
    required AccountActor actor,
    required String requestDeviceId,
    required String workspaceId,
    required String provider,
    required AccountOperation operation,
    String? taskId,
    String? explicitConnectionId,
    String? explicitDestinationId,
  }) {
    if (identity != IdentityKind.platformConnection ||
        actor != AccountActor.workspaceManager ||
        requestDeviceId != deviceId) {
      return null;
    }
    final resolved = resolveForTask(
      workspaceId: workspaceId,
      provider: provider,
      taskId: taskId,
      explicitConnectionId: explicitConnectionId,
      explicitDestinationId: explicitDestinationId,
      operation: operation,
    );
    if (!resolved.isResolved) return null;
    final connection = resolved.connection!;
    final binding = resolved.binding!;
    if (operation == AccountOperation.analytics &&
        (explicitConnectionId != null || explicitDestinationId != null) &&
        resolveForTask(
              workspaceId: workspaceId,
              provider: provider,
              taskId: taskId,
              operation: operation,
            ).binding?.id !=
            binding.id) {
      return null;
    }
    return SocialAccountGrant._(
      store: this,
      grantId: 'grant_${++_grantSeq}',
      connectionId: connection.id,
      externalAccountId: connection.externalAccountId,
      provider: connection.provider,
      destinationId: binding.destinationId,
      workspaceId: workspaceId,
      bindingId: binding.id,
      operation: operation,
      revocationGeneration: connection.revocationGeneration,
      channelEpoch: _channelEpochs[connection.id] ?? 0,
      bindingEpoch: _bindingEpochs[binding.id] ?? 0,
      taskId: taskId,
      issuedAt: _now(),
    );
  }

  /// Checks whether [grant] is still valid right now (same store, same
  /// generation, same channel epoch, binding still active, non-expired,
  /// active channel still matches).
  bool isGrantCurrent(SocialAccountGrant grant) {
    if (!identical(grant.store, this)) return false;
    final connection = _connections[grant.connectionId];
    final binding = _bindings[grant.bindingId];
    if (connection == null || binding == null) return false;
    if (grant.operation == AccountOperation.analytics) {
      final selected = resolveForTask(
        workspaceId: grant.workspaceId,
        provider: grant.provider,
        taskId: grant.taskId,
        operation: grant.operation,
      );
      if (!selected.isResolved || selected.binding?.id != grant.bindingId) {
        return false;
      }
    }
    final now = _now();
    return connection.externalAccountId == grant.externalAccountId &&
        binding.connectionId == grant.connectionId &&
        binding.externalAccountId == grant.externalAccountId &&
        binding.provider == grant.provider &&
        connection.provider == grant.provider &&
        connection.revocationGeneration == grant.revocationGeneration &&
        binding.revocationGeneration == grant.revocationGeneration &&
        (_channelEpochs[connection.id] ?? 0) == grant.channelEpoch &&
        (_bindingEpochs[binding.id] ?? 0) == grant.bindingEpoch &&
        connection.activeChannelId == grant.destinationId &&
        binding.workspaceId == grant.workspaceId &&
        binding.destinationId == grant.destinationId &&
        connection.allowsOperation(grant.operation, now) &&
        binding.allowsOperation(grant.operation, now);
  }

  /// Executes a private read guarded by [grant], verifying active channel and
  /// grant currency BOTH before dispatch AND before returning results.
  /// If a channel switch, disconnect, expiry, or revocation happens mid-read,
  /// [onCancel] fires and stale results are suppressed.
  Future<VerifiedReadOutcome<T>> executeVerifiedRead<T>({
    required SocialAccountGrant grant,
    required String workId,
    required Future<T> Function() run,
    void Function()? onCancel,
  }) async {
    if (!isGrantCurrent(grant)) {
      _suppressedWorkIds.add(workId);
      return const VerifiedReadOutcome(
        status: VerifiedReadStatus.denied,
        reason: 'Grant is no longer current before starting read.',
      );
    }
    final entry = _InFlightWork(
      workId: workId,
      connectionId: grant.connectionId,
      workspaceId: grant.workspaceId,
      expectedChannelId: grant.destinationId,
      revocationGeneration: grant.revocationGeneration,
      channelEpoch: grant.channelEpoch,
      onCancel: onCancel,
    );
    _inFlight[workId] = entry;
    try {
      final result = await run();
      if (entry.cancelled || _suppressedWorkIds.contains(workId)) {
        return VerifiedReadOutcome(
          status: VerifiedReadStatus.cancelled,
          reason: entry.cancelReason ?? 'Work was cancelled mid-request.',
        );
      }
      if (!isGrantCurrent(grant) ||
          !verifyActiveChannel(grant.connectionId, grant.destinationId)) {
        _suppressedWorkIds.add(workId);
        return const VerifiedReadOutcome(
          status: VerifiedReadStatus.stale,
          reason: 'Account state or active channel changed during read; stale result suppressed.',
        );
      }
      return VerifiedReadOutcome(status: VerifiedReadStatus.ok, value: result);
    } finally {
      _inFlight.remove(workId);
    }
  }

  bool isWorkSuppressed(String workId) => _suppressedWorkIds.contains(workId);

  /// Resolves browser profile storage for a request using the verified
  /// connection and binding.
  BrowserProfileStorageSpec resolveBrowserStorage({
    required bool fromAgent,
    required String role,
    bool anonymousRequested = false,
    String? workspaceId,
    String? connectionId,
    String? bindingId,
    bool legacySharedEnabled = false,
  }) {
    final connection = connectionId == null ? null : _connections[connectionId];
    final binding = bindingId == null ? null : _bindings[bindingId];
    return storageResolver.resolveForRequest(
      fromAgent: fromAgent,
      role: role,
      anonymousRequested: anonymousRequested,
      workspaceId: workspaceId,
      connection: connection,
      binding: binding,
      legacySharedEnabled: legacySharedEnabled,
      now: _now(),
    );
  }

  /// Resolves a dedicated persistent browser profile for explicit owner manual
  /// sign-in or expired-session recovery.
  BrowserProfileStorageSpec resolveSignInStorage(
    String connectionId, {
    String? workspaceId,
    String? role,
  }) {
    final connection = _requireConnection(connectionId);
    return storageResolver.resolveForOwnerSignIn(
      provider: connection.provider,
      connectionId: connection.id,
      externalAccountId: connection.externalAccountId,
      revocationGeneration: connection.revocationGeneration,
      expectedChannelId: connection.activeChannelId,
      workspaceId: workspaceId,
      role: role,
    );
  }

  /// Explains the exact impact of a destructive operation before the owner
  /// confirms it.
  DestructiveActionImpact describeDestructiveImpact(
    DestructiveAccountAction action, {
    required String connectionId,
    String? workspaceId,
  }) {
    final connection = _requireConnection(connectionId);
    final linked = linkedWorkspacesForConnection(connectionId);
    return switch (action) {
      DestructiveAccountAction.disconnectProject => DestructiveActionImpact(
        action: action,
        title: 'Disconnect ${connection.displayLabel} from this project?',
        summary:
            'Only this project loses access and its queued reads stop. Your login, browser profile, and ${linked.where((id) => id != workspaceId).length} other linked project(s) stay untouched.',
        affectedWorkspaceIds: workspaceId == null ? const [] : [workspaceId],
        clearsBrowserProfileData: false,
        removesProjectRecords: false,
        revokesGrantsEverywhere: false,
        cancelsQueuedWork: true,
      ),
      DestructiveAccountAction.logoutConnection => DestructiveActionImpact(
        action: action,
        title: 'Log out ${connection.displayLabel}?',
        summary:
            'Signs out this account across ${linked.length} linked project(s) and cancels queued reads. Saved browser profile files and project history stay on disk until cleared separately.',
        affectedWorkspaceIds: linked,
        clearsBrowserProfileData: false,
        removesProjectRecords: false,
        revokesGrantsEverywhere: true,
        cancelsQueuedWork: true,
      ),
      DestructiveAccountAction.clearBrowserData => DestructiveActionImpact(
        action: action,
        title: 'Clear browser data for ${connection.displayLabel}?',
        summary: 'Deletes only this account’s dedicated browser cookies and site storage on this device. Other accounts and all project records stay untouched.',
        affectedWorkspaceIds: const [],
        clearsBrowserProfileData: true,
        removesProjectRecords: false,
        revokesGrantsEverywhere: false,
        cancelsQueuedWork: true,
      ),
      DestructiveAccountAction.revokeEverywhere => DestructiveActionImpact(
        action: action,
        title: 'Revoke ${connection.displayLabel} everywhere?',
        summary:
            'Immediately revokes grants across all ${linked.length} linked project(s), cancels queued reads, and removes stored tokens. Project records remain intact for audit.',
        affectedWorkspaceIds: linked,
        clearsBrowserProfileData: false,
        removesProjectRecords: false,
        revokesGrantsEverywhere: true,
        cancelsQueuedWork: true,
      ),
      DestructiveAccountAction.removeProjectRecords => DestructiveActionImpact(
        action: action,
        title: 'Remove project account records?',
        summary: 'Deletes this project’s saved destination bindings and task overrides. Your account login, browser profile, and other projects stay untouched.',
        affectedWorkspaceIds: workspaceId == null ? const [] : [workspaceId],
        clearsBrowserProfileData: false,
        removesProjectRecords: true,
        revokesGrantsEverywhere: false,
        cancelsQueuedWork: true,
      ),
    };
  }

  /// 1. Disconnect from ONE project only. Keeps the connection, its browser
  /// profile, and all other projects' bindings intact.
  void disconnectProject({
    required String workspaceId,
    required String connectionId,
    String? destinationId,
  }) {
    _bindings.updateAll((id, b) {
      final matches =
          b.workspaceId == workspaceId &&
          b.connectionId == connectionId &&
          (destinationId == null || b.destinationId == destinationId);
      return matches
          ? b.copyWith(active: false, isDefaultForProvider: false)
          : b;
    });
    _overrides.removeWhere(
      (_, o) =>
          o.workspaceId == workspaceId &&
          o.connectionId == connectionId &&
          (destinationId == null || o.destinationId == destinationId),
    );
    _cancelInFlightFor(
      connectionId: connectionId,
      workspaceId: workspaceId,
      reason: 'Disconnected from project $workspaceId',
    );
    coordinator.invalidateConnection(
      connectionId,
      workspaceId: workspaceId,
      reason: 'Disconnected from project $workspaceId',
    );
    _save();
  }

  /// 2. Log out a connection. Bumps revocation generation, cancels queued
  /// work, and removes stored vault tokens, while keeping browser profile
  /// files and project records distinct.
  void logoutConnection(String connectionId) {
    _invalidateConnection(
      connectionId,
      newStatus: SocialAccountStatus.disconnected,
      reason: 'Account logged out',
      deleteVaultTokens: true,
    );
  }

  /// Marks a connection expired, bumping revocation generation and cancelling
  /// queued work until owner reauthenticates.
  void expireConnection(String connectionId) {
    _invalidateConnection(
      connectionId,
      newStatus: SocialAccountStatus.expired,
      reason: 'Account session expired',
      deleteVaultTokens: false,
    );
  }

  /// 3. Clears ONLY this connection's dedicated browser profile directory.
  /// Distinct from disconnect, logout, revoke, and removing project records.
  bool clearBrowserProfileData(String connectionId) {
    final connection = _requireConnection(connectionId);
    _channelEpochs[connectionId] = (_channelEpochs[connectionId] ?? 0) + 1;
    final spec = resolveSignInStorage(connectionId);
    final dirPath = spec.resolveDirectory(dataDir);
    _cancelInFlightFor(
      connectionId: connectionId,
      reason: 'Browser profile data cleared',
    );
    coordinator.invalidateConnection(
      connectionId,
      reason: 'Browser profile data cleared',
    );
    if (dirPath == null) return false;
    final dir = Directory(dirPath);
    if (!dir.existsSync()) return false;
    dir.deleteSync(recursive: true);
    _connections[connectionId] = connection.copyWith(
      updatedAt: _now().toUtc().toIso8601String(),
    );
    _save();
    return true;
  }

  /// 4. Revokes a connection across every project, cancels queued work, bumps
  /// revocation generation, and deletes stored vault tokens. Project records
  /// stay on disk (marked inactive) until explicitly removed.
  void revokeEverywhere(String connectionId) {
    _invalidateConnection(
      connectionId,
      newStatus: SocialAccountStatus.revoked,
      reason: 'Account revoked everywhere',
      deleteVaultTokens: true,
      deactivateAllBindings: true,
    );
  }

  /// 5. Removes project binding records and task overrides for a workspace
  /// without signing out the account or deleting its browser profile.
  int removeProjectRecords(String workspaceId, {String? connectionId}) {
    final before = _bindings.length;
    _bindings.removeWhere(
      (_, b) =>
          b.workspaceId == workspaceId &&
          (connectionId == null || b.connectionId == connectionId),
    );
    _overrides.removeWhere(
      (_, o) =>
          o.workspaceId == workspaceId &&
          (connectionId == null || o.connectionId == connectionId),
    );
    if (connectionId != null) {
      _cancelInFlightFor(
        connectionId: connectionId,
        workspaceId: workspaceId,
        reason: 'Project records removed',
      );
    } else {
      for (final conn in _connections.keys) {
        _cancelInFlightFor(
          connectionId: conn,
          workspaceId: workspaceId,
          reason: 'Project records removed',
        );
      }
    }
    final removed = before - _bindings.length;
    if (removed > 0) _save();
    return removed;
  }

  /// Reconnects an expired/disconnected/revoked connection ONLY after verifying
  /// the exact same immutable [externalAccountId]. Never silently switches to
  /// a different account. Always bumps revocationGeneration so prior grants
  /// stay dead and fresh grants must be issued.
  SocialAccountConnection reconnect(
    String connectionId, {
    required String externalAccountId,
    required VerificationEvidence verification,
    String? expiresAt,
    List<AccountOperation>? allowedOperations,
  }) {
    final current = _requireConnection(connectionId);
    if (current.externalAccountId != externalAccountId) {
      throw StateError(
        'Reauthentication returned external account "$externalAccountId", '
        'which does not match "${current.externalAccountId}". Refusing silent account switch.',
      );
    }
    if (!verification.verified) {
      throw ArgumentError('Reconnection requires verified evidence.');
    }
    final nextGen = current.revocationGeneration + 1;
    // Never widen allowed operations beyond what was explicitly requested or previously permitted.
    final nextOps = allowedOperations ?? current.allowedOperations;
    final updated = current.copyWith(
      status: SocialAccountStatus.connected,
      verification: verification,
      revocationGeneration: nextGen,
      allowedOperations: nextOps,
      expiresAt: expiresAt,
      clearExpiresAt: expiresAt == null,
      updatedAt: _now().toUtc().toIso8601String(),
    );
    _connections[connectionId] = updated;
    // Keep stricter existing binding operations; only refresh active bindings' generation.
    final allowedSet = nextOps.toSet();
    _bindings.updateAll((_, b) {
      if (b.connectionId != connectionId || !b.active) return b;
      return b.copyWith(
        revocationGeneration: nextGen,
        permittedOperations: b.permittedOperations
            .where(allowedSet.contains)
            .toList(),
      );
    });
    _save();
    return updated;
  }

  /// Synchronizes verified active bindings into an [AccountBroker] instance
  /// for compatibility with existing bridge/metrics callers.
  void syncToAccountBroker(AccountBroker broker) {
    final now = _now();
    for (final binding in _bindings.values) {
      if (!binding.active) continue;
      final connection = _connections[binding.connectionId];
      if (connection == null || !connection.isVerifiedAndUsable(now)) continue;
      if (connection.revocationGeneration != binding.revocationGeneration) {
        continue;
      }
      final dest = connection.destinationById(binding.destinationId);
      broker.bind(
        binding.toConnectionBinding(
          ownerId: broker.ownerId,
          accountLabel: connection.displayLabel,
          channelLabel: dest?.label ?? '',
        ),
      );
    }
  }

  /// Reversible, idempotent migration for legacy shared profiles and legacy
  /// single-row `PublishingService` / `Workspace` account records.
  ///
  /// Guarantees:
  /// - Preserves existing `shared-browser/` and `browser-profiles/` files in place.
  /// - Never copies cookies or tokens across profiles.
  /// - Never performs a mass sign-out.
  /// - Ambiguous legacy records are imported as `unverified` with ZERO
  ///   `allowedOperations` (no widening!) pending explicit owner selection.
  /// - Running twice is a no-op with zero duplicates.
  LegacyMigrationReport migrateLegacy({
    Workspace? workspace,
    PublishingService? publishing,
  }) {
    if (_legacyMigrationMeta != null) {
      return LegacyMigrationReport(
        alreadyMigrated: true,
        importedCount: 0,
        preservedLegacyPaths: List<String>.from(
          _legacyMigrationMeta!['preservedLegacyPaths'] as List? ?? const [],
        ),
        backupPath: _migrationBackupFile.existsSync()
            ? _migrationBackupFile.path
            : null,
        ambiguousConnectionIds: List<String>.from(
          _legacyMigrationMeta!['ambiguousConnectionIds'] as List? ?? const [],
        ),
      );
    }

    // Snapshot pre-migration state so rollback restores exact original state.
    exportBackup(_migrationBackupFile.path);

    final preservedPaths = <String>[];
    final sharedDir = Directory(
      '$dataDir${Platform.pathSeparator}shared-browser',
    );
    if (sharedDir.existsSync()) {
      preservedPaths.add(sharedDir.path);
    }
    final legacyProfilesDir = Directory(
      '$dataDir${Platform.pathSeparator}browser-profiles',
    );
    if (legacyProfilesDir.existsSync()) {
      preservedPaths.add(legacyProfilesDir.path);
    }

    final ambiguousIds = <String>[];
    var imported = 0;

    // 1. Legacy workspace/publishing account rows.
    final legacyRows = <Data>[
      if (publishing != null) ...publishing.accounts,
      if (publishing == null && workspace != null)
        ...workspace.rows('accounts'),
    ];
    for (final row in legacyRows) {
      final rawProvider = row['provider']?.toString().trim() ?? '';
      if (rawProvider.isEmpty) continue;
      final provider = normalizeSocialProvider(rawProvider);
      final status = row['status']?.toString() ?? 'disconnected';
      final identity = row['identity']?.toString().trim() ?? '';
      if (status == 'disconnected' && identity.isEmpty) continue;

      final connId = 'legacy_${provider}_row';
      if (_connections.containsKey(connId)) continue;
      final externalId = identity.isNotEmpty
          ? 'legacy:$provider:$identity'
          : 'legacy:$provider:unverified';
      final label = identity.isNotEmpty
          ? '${socialProviderName(provider)} ($identity — legacy)'
          : '${socialProviderName(provider)} (legacy — select account)';
      addConnection(
        id: connId,
        provider: provider,
        externalAccountId: externalId,
        displayLabel: label,
        destinations: [
          SocialDestination(
            id: 'legacy-dest-$provider',
            destinationType: DestinationType.profile,
            label: identity.isNotEmpty ? identity : 'Unverified legacy account',
            supportedReads: const [],
            verified: false,
          ),
        ],
        status: SocialAccountStatus.unverified,
        allowedOperations: const [],
        verification: VerificationEvidence.unverified(
          method: 'legacy_import_unverified',
          summary: 'Imported from legacy account record; owner verification required before private reads.',
        ),
        legacySource: 'legacy_publishing_row',
      );
      ambiguousIds.add(connId);
      imported++;
    }

    // 2. Legacy shared-browser sign-in markers (`workspace.data['signIns']`).
    final signIns = workspace?.data['signIns'];
    if (signIns is Map) {
      for (final entry in signIns.entries) {
        if (entry.value != true) continue;
        final key = entry.key.toString();
        final parts = key.split(':');
        final site = parts.isNotEmpty ? parts.last.trim().toLowerCase() : '';
        if (!supportedSocialProviders.contains(site)) continue;
        final connId = 'legacy_browser_$site';
        if (_connections.containsKey(connId)) continue;
        addConnection(
          id: connId,
          provider: site,
          externalAccountId: 'legacy-shared-browser:$site',
          displayLabel: '${socialProviderName(site)} (legacy shared browser)',
          destinations: [
            SocialDestination(
              id: 'legacy-browser-dest-$site',
              destinationType: DestinationType.profile,
              label: 'Unverified shared browser session',
              supportedReads: const [],
              verified: false,
            ),
          ],
          status: SocialAccountStatus.unverified,
          allowedOperations: const [],
          verification: VerificationEvidence.unverified(
            method: 'legacy_shared_browser',
            summary: 'Legacy shared browser profile preserved in place; owner must verify or move to a dedicated profile.',
          ),
          legacySource: 'legacy_shared_browser',
        );
        ambiguousIds.add(connId);
        imported++;
      }
    }

    _legacyMigrationMeta = {
      'migratedAt': _now().toUtc().toIso8601String(),
      'preservedLegacyPaths': preservedPaths,
      'ambiguousConnectionIds': ambiguousIds,
      'importedCount': imported,
    };
    _save();

    return LegacyMigrationReport(
      alreadyMigrated: false,
      importedCount: imported,
      preservedLegacyPaths: preservedPaths,
      backupPath: _migrationBackupFile.path,
      ambiguousConnectionIds: ambiguousIds,
    );
  }

  /// Reverts [migrateLegacy] cleanly by restoring the pre-migration snapshot
  /// without touching any legacy browser profile files on disk.
  bool rollbackLegacyMigration() {
    if (!_migrationBackupFile.existsSync()) return false;
    restoreBackup(_migrationBackupFile.path);
    _legacyMigrationMeta = null;
    _save();
    return true;
  }

  /// Writes a full JSON backup snapshot (metadata only, zero credentials).
  void exportBackup(String backupPath) {
    final target = File(backupPath);
    target.parent.createSync(recursive: true);
    final tmp = File('${target.path}.tmp');
    tmp.writeAsStringSync(jsonEncode(_toSnapshotJson()), flush: true);
    if (target.existsSync()) target.deleteSync();
    tmp.renameSync(target.path);
  }

  /// Restores state from a backup snapshot, invalidating any in-memory grants
  /// and in-flight work.
  void restoreBackup(String backupPath) {
    final file = File(backupPath);
    if (!file.existsSync()) {
      throw StateError('Backup file does not exist: $backupPath');
    }
    final decoded = jsonDecode(file.readAsStringSync());
    if (decoded is! Map) {
      throw const FormatException('Invalid social accounts backup format.');
    }
    final map = Map<String, dynamic>.from(decoded);
    if (map['ownerId'] != ownerId) {
      throw StateError('Backup belongs to a different owner.');
    }
    for (final connId in _connections.keys.toList()) {
      _cancelInFlightFor(
        connectionId: connId,
        reason: 'Account store restored from backup',
      );
      coordinator.invalidateConnection(
        connId,
        reason: 'Account store restored from backup',
      );
    }
    _applySnapshotJson(map);
    // Advance channel epochs so any in-memory grants from before restore are dead.
    for (final connId in _connections.keys) {
      _channelEpochs[connId] = (_channelEpochs[connId] ?? 0) + 1;
    }
    _save();
  }

  SocialAccountConnection _requireConnection(String connectionId) {
    final connection = _connections[connectionId];
    if (connection == null) {
      throw StateError('Unknown social account connection: $connectionId');
    }
    return connection;
  }

  void _invalidateConnection(
    String connectionId, {
    required SocialAccountStatus newStatus,
    required String reason,
    required bool deleteVaultTokens,
    bool deactivateAllBindings = false,
  }) {
    final current = _requireConnection(connectionId);
    final nextGen = current.revocationGeneration + 1;
    final updated = current.copyWith(
      status: newStatus,
      revocationGeneration: nextGen,
      updatedAt: _now().toUtc().toIso8601String(),
    );
    _connections[connectionId] = updated;
    if (deactivateAllBindings) {
      _bindings.updateAll((_, b) {
        if (b.connectionId != connectionId) return b;
        return b.copyWith(
          active: false,
          isDefaultForProvider: false,
          revocationGeneration: nextGen,
        );
      });
      _overrides.removeWhere((_, o) => o.connectionId == connectionId);
    }
    if (deleteVaultTokens && vault != null) {
      final safeKey = connectionId.toLowerCase().replaceAll(
        RegExp(r'[^a-z0-9_-]+'),
        '_',
      );
      if (safeKey.length <= 26) {
        vault!.delete('sa_${safeKey}_acc');
        vault!.delete('sa_${safeKey}_ref');
      }
    }
    _cancelInFlightFor(connectionId: connectionId, reason: reason);
    coordinator.invalidateConnection(connectionId, reason: reason);
    _save();
  }

  void _cancelInFlightFor({
    required String connectionId,
    String? workspaceId,
    required String reason,
  }) {
    for (final work in _inFlight.values) {
      if (work.connectionId == connectionId &&
          (workspaceId == null || work.workspaceId == workspaceId)) {
        work.cancelled = true;
        work.cancelReason ??= reason;
        _suppressedWorkIds.add(work.workId);
        work.onCancel?.call();
      }
    }
  }

  Map<String, dynamic> _toSnapshotJson() => {
    'schemaVersion': schemaVersion,
    'ownerId': ownerId,
    'deviceId': deviceId,
    'connections': [for (final c in _connections.values) c.toJson()],
    'bindings': [for (final b in _bindings.values) b.toJson()],
    'overrides': [for (final o in _overrides.values) o.toJson()],
    if (_legacyMigrationMeta != null) 'legacyMigration': _legacyMigrationMeta,
  };

  void _applySnapshotJson(Map<String, dynamic> map) {
    _connections.clear();
    _bindings.clear();
    _overrides.clear();
    for (final row in map['connections'] as List? ?? const []) {
      final conn = SocialAccountConnection.fromJson(
        Map<String, dynamic>.from(row as Map),
      );
      if (conn.ownerId != ownerId) continue;
      _connections[conn.id] = conn;
      _channelEpochs.putIfAbsent(conn.id, () => 0);
    }
    for (final row in map['bindings'] as List? ?? const []) {
      final binding = ProjectDestinationBinding.fromJson(
        Map<String, dynamic>.from(row as Map),
      );
      _bindings[binding.id] = binding;
    }
    for (final row in map['overrides'] as List? ?? const []) {
      final override = TaskAccountOverride.fromJson(
        Map<String, dynamic>.from(row as Map),
      );
      _overrides[_overrideKey(
            override.workspaceId,
            override.taskId,
            override.provider,
          )] =
          override;
    }
    final mig = map['legacyMigration'];
    _legacyMigrationMeta = mig is Map ? Map<String, dynamic>.from(mig) : null;
  }

  void _load() {
    if (!_storeFile.existsSync()) return;
    try {
      final decoded = jsonDecode(_storeFile.readAsStringSync());
      if (decoded is! Map) return;
      final map = Map<String, dynamic>.from(decoded);
      if (map['ownerId'] != ownerId) return;
      _applySnapshotJson(map);
    } catch (_) {
      // Corrupted metadata never widens access; starts empty safely.
    }
  }

  void _save() {
    Directory(dataDir).createSync(recursive: true);
    final tmp = File('${_storeFile.path}.tmp');
    tmp.writeAsStringSync(jsonEncode(_toSnapshotJson()), flush: true);
    if (_storeFile.existsSync()) _storeFile.deleteSync();
    tmp.renameSync(_storeFile.path);
  }
}
