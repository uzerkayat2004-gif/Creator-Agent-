import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;

import 'account_broker.dart';
import 'social_accounts.dart';

/// How a browser context's persistent or ephemeral storage is scoped.
///
/// Security boundary rule: storage identity is derived strictly from trusted
/// owner + verified connection identity, never from arbitrary project IDs or
/// model-supplied paths. Tab groups per workspace/role are UI metadata only.
enum BrowserStorageKind {
  /// Ephemeral, isolated context with zero saved cookies or owner sessions.
  /// Always used for agent-initiated browsing, Researcher role, and anonymous
  /// public research.
  anonymousEphemeral,

  /// Durable, owner-controlled profile directory dedicated to a single
  /// verified [SocialAccountConnection] (or owner manual sign-in for one).
  connectionDedicated,

  /// Legacy shared-browser directory kept in place for reversible migration
  /// until the owner assigns or replaces it. Never widened or copied.
  legacyShared,

  /// Legacy per-(project, role) directory when no dedicated account profile is
  /// selected and shared mode is off.
  legacyWorkspaceRole,
}

final RegExp _safeSegmentPattern = RegExp(r'^[a-zA-Z0-9_-]{1,64}$');

String _ownerHash(String ownerId) =>
    crypto.sha256.convert(utf8.encode(ownerId)).toString().substring(0, 16);

String _randomAnonKey() {
  final rng = Random.secure();
  final bytes = List<int>.generate(12, (_) => rng.nextInt(256));
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return 'anon_$hex';
}

/// Immutable profile-storage specification consumed by `BrowserServiceClient`
/// and `toolkit/browser_service.py`.
final class BrowserProfileStorageSpec {
  BrowserProfileStorageSpec({
    required this.kind,
    required this.storageKey,
    required this.ownerId,
    required this.relativeStoragePath,
    required this.isAnonymous,
    required this.persistSession,
    required this.allowCredentialEntry,
    this.connectionId,
    this.externalAccountId,
    this.provider,
    this.expectedChannelId,
    this.revocationGeneration,
    this.lockId,
    this.tabGroupWorkspaceId,
    this.tabGroupRole,
  }) {
    if (!_safeSegmentPattern.hasMatch(storageKey)) {
      throw ArgumentError('Invalid storageKey: $storageKey');
    }
    if (relativeStoragePath.contains('..') ||
        relativeStoragePath.startsWith('/') ||
        relativeStoragePath.startsWith('\\') ||
        RegExp(r'^[A-Za-z]:').hasMatch(relativeStoragePath)) {
      throw ArgumentError(
        'relativeStoragePath must be a safe relative path inside dataDir.',
      );
    }
    if (isAnonymous && (persistSession || connectionId != null)) {
      throw StateError(
        'Anonymous browser storage cannot persist sessions or bind a connection.',
      );
    }
  }

  final BrowserStorageKind kind;
  final String storageKey;
  final String ownerId;
  final String relativeStoragePath;
  final bool isAnonymous;
  final bool persistSession;
  final bool allowCredentialEntry;
  final String? connectionId;
  final String? externalAccountId;
  final String? provider;
  final String? expectedChannelId;
  final int? revocationGeneration;
  final String? lockId;

  /// UI tab-group metadata, strictly separate from the storage security
  /// boundary. Two workspaces sharing one authorized connection keep separate
  /// tab groups while coordinating access to the same [lockId].
  final String? tabGroupWorkspaceId;
  final String? tabGroupRole;

  bool get isLegacyShared => kind == BrowserStorageKind.legacyShared;
  bool get isDedicatedConnection =>
      kind == BrowserStorageKind.connectionDedicated;

  /// Resolves the absolute storage directory under [dataDir], enforcing path
  /// containment and blocking everyday OS browser profile locations.
  /// Returns `null` for [BrowserStorageKind.anonymousEphemeral].
  String? resolveDirectory(String dataDir) {
    if (isAnonymous || relativeStoragePath.isEmpty) return null;
    if (AccountProfileStorageResolver.isProductionBrowserPath(dataDir)) {
      throw StateError(
        'Refusing to resolve browser storage inside a production user browser directory.',
      );
    }
    final root = Directory(dataDir).absolute.path;
    final sep = Platform.pathSeparator;
    final normalizedRoot = root.endsWith(sep)
        ? root.substring(0, root.length - 1)
        : root;
    final parts = relativeStoragePath
        .split(RegExp(r'[/\\]+'))
        .where((p) => p.isNotEmpty)
        .toList();
    for (final part in parts) {
      if (part == '.' || part == '..' || !_safeSegmentPattern.hasMatch(part)) {
        throw ArgumentError('Unsafe storage path segment: $part');
      }
    }
    final full = '$normalizedRoot$sep${parts.join(sep)}';
    final canonicalFull = Directory(full).absolute.path;
    if (!canonicalFull.startsWith('$normalizedRoot$sep')) {
      throw StateError('Resolved browser profile escaped dataDir.');
    }
    if (AccountProfileStorageResolver.isProductionBrowserPath(canonicalFull)) {
      throw StateError(
        'Resolved browser profile points to a production user browser directory.',
      );
    }
    return canonicalFull;
  }

  /// Wire fields merged into a `BrowserServiceClient` / `browser_service.py`
  /// request payload.
  Map<String, dynamic> toBrowserPayloadFields() => {
    'storageKind': kind.name,
    'storageKey': storageKey,
    'storagePath': relativeStoragePath,
    'anonymous': isAnonymous,
    'shared': isLegacyShared,
    'persistSession': persistSession,
    'allowCredentialEntry': allowCredentialEntry,
    if (connectionId != null) 'connectionId': connectionId,
    if (provider != null) 'provider': provider,
    if (expectedChannelId != null) 'expectedChannelId': expectedChannelId,
    if (revocationGeneration != null)
      'revocationGeneration': revocationGeneration,
    if (lockId != null) 'lockId': lockId,
    if (tabGroupWorkspaceId != null) 'tabGroupWorkspaceId': tabGroupWorkspaceId,
    if (tabGroupRole != null) 'tabGroupRole': tabGroupRole,
  };
}

/// Maps trusted owner + social account identity to isolated browser profile
/// storage. Consumed by Piece 3 (Browser surface & session service).
final class AccountProfileStorageResolver {
  const AccountProfileStorageResolver({required this.ownerId});

  final String ownerId;

  /// Guard against ever opening or reading the owner's everyday Chrome, Edge,
  /// Brave, Firefox, or Opera user data directory.
  static bool isProductionBrowserPath(String path) {
    final normalized = path.replaceAll('\\', '/').toLowerCase();
    const forbiddenFragments = <String>[
      '/google/chrome/user data',
      '/microsoft/edge/user data',
      '/bravesoftware/brave-browser/user data',
      '/chromium/user data',
      '/mozilla/firefox/profiles',
      '/opera software/opera',
      '/application support/google/chrome',
      '/application support/microsoft edge',
      '/.config/google-chrome',
      '/.config/chromium',
      '/.mozilla/firefox',
    ];
    for (final fragment in forbiddenFragments) {
      if (normalized.contains(fragment)) return true;
    }
    return false;
  }

  /// Resolves the browser storage boundary for any browser request.
  ///
  /// - Agent-initiated requests (`fromAgent == true`), `researcher` role, or
  ///   explicitly anonymous requests ALWAYS receive an ephemeral anonymous
  ///   storage spec with no connection binding.
  /// - Verified owner-selected [SocialAccountConnection]s receive a dedicated
  ///   storage directory derived from `(ownerId, provider, connectionId,
  ///   externalAccountId)`.
  /// - Unverified, expired, or revoked connections are NEVER granted a live
  ///   persistent read profile; callers must use [resolveForOwnerSignIn] for
  ///   explicit manual recovery.
  BrowserProfileStorageSpec resolveForRequest({
    required bool fromAgent,
    required String role,
    bool anonymousRequested = false,
    String? workspaceId,
    SocialAccountConnection? connection,
    ProjectDestinationBinding? binding,
    bool legacySharedEnabled = false,
    DateTime? now,
  }) {
    final effectiveNow = now ?? DateTime.now().toUtc();
    final anonymous = AccountBroker.anonymousBrowser(
      fromAgent: fromAgent,
      role: role,
      requested: anonymousRequested,
    );
    if (anonymous) {
      return BrowserProfileStorageSpec(
        kind: BrowserStorageKind.anonymousEphemeral,
        storageKey: _randomAnonKey(),
        ownerId: ownerId,
        relativeStoragePath: '',
        isAnonymous: true,
        persistSession: false,
        allowCredentialEntry: false,
        tabGroupWorkspaceId: _safeOrNull(workspaceId),
        tabGroupRole: _safeOrNull(role),
      );
    }

    if (connection != null) {
      if (connection.ownerId != ownerId) {
        throw StateError('Connection does not belong to this owner.');
      }
      if (!connection.isVerifiedAndUsable(effectiveNow)) {
        throw StateError(
          'Connection ${connection.id} is ${connection.effectiveStatus(effectiveNow).name}; '
          'use explicit owner sign-in recovery instead of opening a read session.',
        );
      }
      if (binding != null) {
        if (binding.connectionId != connection.id ||
            binding.externalAccountId != connection.externalAccountId ||
            binding.revocationGeneration != connection.revocationGeneration) {
          throw StateError('Project binding does not match connection state.');
        }
      }
      final storageKey = deriveAccountProfileStorageKey(
        ownerId: ownerId,
        provider: connection.provider,
        connectionId: connection.id,
        externalAccountId: connection.externalAccountId,
      );
      final ownerSeg = _ownerHash(ownerId);
      final expectedChannel =
          binding?.destinationId ?? connection.activeChannelId;
      return BrowserProfileStorageSpec(
        kind: BrowserStorageKind.connectionDedicated,
        storageKey: storageKey,
        ownerId: ownerId,
        relativeStoragePath: 'account-profiles/$ownerSeg/$storageKey',
        isAnonymous: false,
        persistSession: true,
        allowCredentialEntry: true,
        connectionId: connection.id,
        externalAccountId: connection.externalAccountId,
        provider: connection.provider,
        expectedChannelId: expectedChannel,
        revocationGeneration: connection.revocationGeneration,
        lockId: 'lock_$storageKey',
        tabGroupWorkspaceId: _safeOrNull(workspaceId ?? binding?.workspaceId),
        tabGroupRole: _safeOrNull(role),
      );
    }

    if (legacySharedEnabled) {
      return BrowserProfileStorageSpec(
        kind: BrowserStorageKind.legacyShared,
        storageKey: 'legacy_shared',
        ownerId: ownerId,
        relativeStoragePath: 'shared-browser/site-data',
        isAnonymous: false,
        persistSession: true,
        allowCredentialEntry: true,
        lockId: 'lock_legacy_shared',
        tabGroupWorkspaceId: _safeOrNull(workspaceId),
        tabGroupRole: _safeOrNull(role),
      );
    }

    final safeWorkspace = _safeOrNull(workspaceId) ?? 'home';
    final safeRole = _safeOrNull(role) ?? 'creator-manager';
    final legacyKey =
        'legacy_${crypto.sha256.convert(utf8.encode('$safeWorkspace/$safeRole')).toString().substring(0, 16)}';
    return BrowserProfileStorageSpec(
      kind: BrowserStorageKind.legacyWorkspaceRole,
      storageKey: legacyKey,
      ownerId: ownerId,
      relativeStoragePath: 'browser-profiles/$safeWorkspace/$safeRole',
      isAnonymous: false,
      persistSession: true,
      allowCredentialEntry: true,
      lockId: 'lock_$legacyKey',
      tabGroupWorkspaceId: safeWorkspace,
      tabGroupRole: safeRole,
    );
  }

  /// Resolves a dedicated persistent profile for explicit owner manual sign-in
  /// or expired-session recovery (password, passkey, and OTP entry happen only
  /// in the owner's browser window).
  BrowserProfileStorageSpec resolveForOwnerSignIn({
    required String provider,
    required String connectionId,
    required String externalAccountId,
    int revocationGeneration = 0,
    String? expectedChannelId,
    String? workspaceId,
    String? role,
  }) {
    final normalizedProvider = normalizeSocialProvider(provider);
    final storageKey = deriveAccountProfileStorageKey(
      ownerId: ownerId,
      provider: normalizedProvider,
      connectionId: connectionId,
      externalAccountId: externalAccountId,
    );
    final ownerSeg = _ownerHash(ownerId);
    return BrowserProfileStorageSpec(
      kind: BrowserStorageKind.connectionDedicated,
      storageKey: storageKey,
      ownerId: ownerId,
      relativeStoragePath: 'account-profiles/$ownerSeg/$storageKey',
      isAnonymous: false,
      persistSession: true,
      allowCredentialEntry: true,
      connectionId: connectionId,
      externalAccountId: externalAccountId,
      provider: normalizedProvider,
      expectedChannelId: expectedChannelId,
      revocationGeneration: revocationGeneration,
      lockId: 'lock_$storageKey',
      tabGroupWorkspaceId: _safeOrNull(workspaceId),
      tabGroupRole: _safeOrNull(role),
    );
  }

  static String? _safeOrNull(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty || !_safeSegmentPattern.hasMatch(trimmed)) return null;
    return trimmed;
  }
}

/// Active lease over a persistent browser profile storage directory.
/// Coordinates concurrent users of one authorized account and invalidates
/// immediately on channel change or revocation.
final class ProfileStorageLease {
  ProfileStorageLease._({
    required this.leaseId,
    required this.lockId,
    required this.workspaceId,
    required this.connectionId,
    required this.expectedChannelId,
    required this.revocationGeneration,
    required this._onRelease,
  });

  final String leaseId;
  final String lockId;
  final String workspaceId;
  final String? connectionId;
  final String? expectedChannelId;
  final int? revocationGeneration;
  final void Function(ProfileStorageLease) _onRelease;

  bool _released = false;
  bool _invalidated = false;
  String? _invalidationReason;

  bool get isValid => !_released && !_invalidated;
  bool get isInvalidated => _invalidated;
  String? get invalidationReason => _invalidationReason;

  void _invalidate(String reason) {
    _invalidated = true;
    _invalidationReason ??= reason;
  }

  void release() {
    if (_released) return;
    _released = true;
    _onRelease(this);
  }
}

final class _PendingLease {
  _PendingLease(this.completer, this.workspaceId, this.connectionId);
  final Completer<ProfileStorageLease> completer;
  final String workspaceId;
  final String? connectionId;
}

/// Serializes concurrent access to a shared persistent browser profile
/// directory (for example two projects sharing one authorized YouTube
/// connection) so Chromium never faces unsynchronized multi-writer access.
final class ProfileStorageCoordinator {
  final Map<String, ProfileStorageLease> _active = {};
  final Map<String, List<_PendingLease>> _waiters = {};
  int _counter = 0;

  bool isLocked(String lockId) => _active.containsKey(lockId);

  ProfileStorageLease? activeLease(String lockId) => _active[lockId];

  Future<ProfileStorageLease> acquire(
    BrowserProfileStorageSpec spec, {
    required String workspaceId,
  }) async {
    final lockId = spec.lockId;
    if (lockId == null || spec.isAnonymous) {
      return ProfileStorageLease._(
        leaseId: 'ephemeral-${++_counter}',
        lockId: 'anonymous',
        workspaceId: workspaceId,
        connectionId: null,
        expectedChannelId: null,
        revocationGeneration: null,
        onRelease: (_) {},
      );
    }

    if (!_active.containsKey(lockId)) {
      return _grant(spec, lockId, workspaceId);
    }

    final completer = Completer<ProfileStorageLease>();
    (_waiters[lockId] ??= []).add(
      _PendingLease(completer, workspaceId, spec.connectionId),
    );
    return completer.future;
  }

  ProfileStorageLease _grant(
    BrowserProfileStorageSpec spec,
    String lockId,
    String workspaceId,
  ) {
    late final ProfileStorageLease lease;
    lease = ProfileStorageLease._(
      leaseId: 'lease-${++_counter}',
      lockId: lockId,
      workspaceId: workspaceId,
      connectionId: spec.connectionId,
      expectedChannelId: spec.expectedChannelId,
      revocationGeneration: spec.revocationGeneration,
      onRelease: (released) {
        if (identical(_active[lockId], released)) {
          _active.remove(lockId);
          _pumpNext(lockId, spec);
        }
      },
    );
    _active[lockId] = lease;
    return lease;
  }

  void _pumpNext(String lockId, BrowserProfileStorageSpec prevSpec) {
    final queue = _waiters[lockId];
    if (queue == null || queue.isEmpty) {
      _waiters.remove(lockId);
      return;
    }
    while (queue.isNotEmpty) {
      final next = queue.removeAt(0);
      if (next.completer.isCompleted) continue;
      final lease = _grant(prevSpec, lockId, next.workspaceId);
      next.completer.complete(lease);
      return;
    }
    _waiters.remove(lockId);
  }

  /// Invalidates active leases and cancels queued waiters when a connection is
  /// revoked, logged out, expired, disconnected from a workspace, or switched
  /// to a different channel.
  int invalidateConnection(
    String connectionId, {
    required String reason,
    String? workspaceId,
  }) {
    var affected = 0;
    for (final lease in _active.values.toList()) {
      if (lease.connectionId == connectionId &&
          (workspaceId == null || lease.workspaceId == workspaceId)) {
        lease._invalidate(reason);
        affected++;
      }
    }
    for (final entry in _waiters.entries.toList()) {
      final remaining = <_PendingLease>[];
      for (final pending in entry.value) {
        if (pending.connectionId == connectionId &&
            (workspaceId == null || pending.workspaceId == workspaceId)) {
          if (!pending.completer.isCompleted) {
            pending.completer.completeError(StateError(reason));
          }
          affected++;
        } else {
          remaining.add(pending);
        }
      }
      if (remaining.isEmpty) {
        _waiters.remove(entry.key);
      } else {
        _waiters[entry.key] = remaining;
      }
    }
    return affected;
  }
}
