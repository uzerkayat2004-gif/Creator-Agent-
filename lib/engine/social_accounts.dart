import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;

import '../data/workspace_contracts.dart';
import 'account_broker.dart';

/// Distinct identity boundaries enforced across Creator Agent.
/// Model subscriptions, public research provider tokens, social account
/// identities, destination/channel selections, and browser profiles must never
/// be conflated or silently converted into one another.
enum IdentityBoundary {
  aiSubscription,
  publicProviderToken,
  socialIdentity,
  destinationSelection,
  browserProfile,
}

enum SocialAccountStatus {
  connected,
  unverified,
  needsAttention,
  expired,
  revoked,
  disconnected;

  String toWire() => name;

  static SocialAccountStatus fromWire(Object? value) =>
      values.where((s) => s.name == value).firstOrNull ?? unverified;

  bool get isUsableForReads => this == connected;
}

enum DestinationType {
  channel,
  profile,
  companyPage,
  creatorAccount,
  page,
  community;

  String toWire() => name;

  static DestinationType fromWire(Object? value) =>
      values.where((t) => t.name == value).firstOrNull ?? profile;

  String get displayLabel => switch (this) {
    channel => 'Channel',
    profile => 'Profile',
    companyPage => 'Company page',
    creatorAccount => 'Creator account',
    page => 'Page',
    community => 'Community',
  };
}

enum DestructiveAccountAction {
  disconnectProject,
  logoutConnection,
  clearBrowserData,
  revokeEverywhere,
  removeProjectRecords,
}

enum AccountResolutionStatus {
  resolved,
  ambiguous,
  unbound,
  unverified,
  expired,
  revoked,
  disconnected,
  channelMismatch,
  denied,
}

const List<String> supportedSocialProviders = <String>[
  'youtube',
  'x',
  'linkedin',
  'instagram',
  'tiktok',
  'reddit',
  'facebook',
  'threads',
  'google',
];

const Map<String, String> socialProviderDisplayNames = <String, String>{
  'youtube': 'YouTube',
  'x': 'X',
  'linkedin': 'LinkedIn',
  'instagram': 'Instagram',
  'tiktok': 'TikTok',
  'reddit': 'Reddit',
  'facebook': 'Facebook',
  'threads': 'Threads',
  'google': 'Google',
};

String normalizeSocialProvider(String raw) {
  final lower = raw.trim().toLowerCase();
  if (lower == 'twitter') return 'x';
  return lower;
}

String socialProviderName(String provider) =>
    socialProviderDisplayNames[normalizeSocialProvider(provider)] ?? provider;

final RegExp _forbiddenMetadataKey = RegExp(
  r'(password|passwd|cookie|token|secret|apikey|api_key|sessionid|session_id|credential|passkey|otp|private_key)',
  caseSensitive: false,
);

final RegExp _forbiddenSecretValue = RegExp(
  r'(?:Bearer\s+[A-Za-z0-9._~+/=-]{8,}|monid_(?:live|test)_[A-Za-z0-9_-]+|sk[_-][A-Za-z0-9_-]{12,}|AIza[\w-]{16,}|gh[pousr]_[\w-]{20,})',
  caseSensitive: false,
);

void _assertNoCredentialsInJson(Map<String, dynamic> json) {
  for (final entry in json.entries) {
    if (_forbiddenMetadataKey.hasMatch(entry.key)) {
      throw ArgumentError(
        'Credentials or secret field "${entry.key}" must not be stored in account metadata.',
      );
    }
    final value = entry.value;
    if (value is String && _forbiddenSecretValue.hasMatch(value)) {
      throw ArgumentError(
        'Secret-shaped value must not be stored in account metadata field "${entry.key}".',
      );
    }
    if (value is Map<String, dynamic>) {
      _assertNoCredentialsInJson(value);
    } else if (value is Map) {
      _assertNoCredentialsInJson(Map<String, dynamic>.from(value));
    }
  }
}

void _assertNoSecretInText(String value, String fieldName) {
  if (_forbiddenSecretValue.hasMatch(value)) {
    throw ArgumentError('Secret-shaped value is not allowed in $fieldName.');
  }
}

String _requireNonBlank(String value, String name) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) {
    throw ArgumentError('$name must not be empty.');
  }
  return trimmed;
}

bool _isBeforeExpiry(String? expiresAt, DateTime now) {
  if (expiresAt == null || expiresAt.trim().isEmpty) return true;
  final parsed = DateTime.tryParse(expiresAt);
  if (parsed == null) return false;
  return now.toUtc().isBefore(parsed.toUtc());
}

/// Canonical, filesystem-safe, immutable storage key derived strictly from
/// trusted owner and account identity fields (never from display labels,
/// project IDs, or model-supplied strings).
String deriveAccountProfileStorageKey({
  required String ownerId,
  required String provider,
  required String connectionId,
  required String externalAccountId,
}) {
  final normalizedOwner = _requireNonBlank(ownerId, 'ownerId');
  final normalizedProvider = _requireNonBlank(
    normalizeSocialProvider(provider),
    'provider',
  );
  final normalizedConnection = _requireNonBlank(connectionId, 'connectionId');
  final normalizedAccount = _requireNonBlank(
    externalAccountId,
    'externalAccountId',
  );
  final payload = jsonEncode([
    'ca-social-profile-v1',
    normalizedOwner,
    normalizedProvider,
    normalizedConnection,
    normalizedAccount,
  ]);
  final digest = crypto.sha256.convert(utf8.encode(payload)).toString();
  final safeProvider = normalizedProvider.replaceAll(
    RegExp(r'[^a-z0-9]+'),
    '_',
  );
  return 'acct_${safeProvider}_${digest.substring(0, 24)}';
}

/// Non-secret evidence of how and when an account identity was verified.
final class VerificationEvidence {
  VerificationEvidence({
    required this.method,
    this.verifiedAt,
    this.summary = '',
    this.evidenceDigest,
    this.verified = false,
  }) {
    _requireNonBlank(method, 'method');
    _assertNoSecretInText(summary, 'verification.summary');
    if (evidenceDigest != null) {
      _assertNoSecretInText(evidenceDigest!, 'verification.evidenceDigest');
    }
  }

  factory VerificationEvidence.unverified({
    String method = 'unverified',
    String summary = 'Pending owner verification',
  }) => VerificationEvidence(method: method, summary: summary, verified: false);

  factory VerificationEvidence.fromJson(Map<String, dynamic> json) {
    _assertNoCredentialsInJson(json);
    return VerificationEvidence(
      method: json['method'] as String? ?? 'unverified',
      verifiedAt: json['verifiedAt'] as String?,
      summary: json['summary'] as String? ?? '',
      evidenceDigest: json['evidenceDigest'] as String?,
      verified: json['verified'] as bool? ?? false,
    );
  }

  final String method;
  final String? verifiedAt;
  final String summary;
  final String? evidenceDigest;
  final bool verified;

  Map<String, dynamic> toJson() => {
    'method': method,
    'verifiedAt': verifiedAt,
    'summary': summary,
    'evidenceDigest': evidenceDigest,
    'verified': verified,
  };

  VerificationEvidence copyWith({
    String? method,
    String? verifiedAt,
    String? summary,
    String? evidenceDigest,
    bool? verified,
  }) => VerificationEvidence(
    method: method ?? this.method,
    verifiedAt: verifiedAt ?? this.verifiedAt,
    summary: summary ?? this.summary,
    evidenceDigest: evidenceDigest ?? this.evidenceDigest,
    verified: verified ?? this.verified,
  );
}

/// A specific channel, page, or profile reachable under a [SocialAccountConnection].
/// One login (for example a Google/YouTube login or LinkedIn member login) may
/// manage multiple destinations (two YouTube channels, or personal profile +
/// company page).
final class SocialDestination {
  SocialDestination({
    required this.id,
    required this.destinationType,
    required this.label,
    this.handle = '',
    this.avatarUrl,
    List<String> supportedReads = const ['read'],
    this.verified = false,
    this.lastVerifiedAt,
  }) : supportedReads = List.unmodifiable(
         supportedReads.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet(),
       ) {
    _requireNonBlank(id, 'destination.id');
    _requireNonBlank(label, 'destination.label');
    _assertNoSecretInText(label, 'destination.label');
    _assertNoSecretInText(handle, 'destination.handle');
    if (avatarUrl != null) {
      _assertNoSecretInText(avatarUrl!, 'destination.avatarUrl');
    }
  }

  factory SocialDestination.fromJson(Map<String, dynamic> json) {
    _assertNoCredentialsInJson(json);
    return SocialDestination(
      id: json['id'] as String,
      destinationType: DestinationType.fromWire(json['destinationType']),
      label: json['label'] as String,
      handle: json['handle'] as String? ?? '',
      avatarUrl: json['avatarUrl'] as String?,
      supportedReads: List<String>.from(
        json['supportedReads'] as List? ?? const ['read'],
      ),
      verified: json['verified'] as bool? ?? false,
      lastVerifiedAt: json['lastVerifiedAt'] as String?,
    );
  }

  final String id;
  final DestinationType destinationType;
  final String label;
  final String handle;
  final String? avatarUrl;
  final List<String> supportedReads;
  final bool verified;
  final String? lastVerifiedAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'destinationType': destinationType.toWire(),
    'label': label,
    'handle': handle,
    'avatarUrl': avatarUrl,
    'supportedReads': supportedReads,
    'verified': verified,
    'lastVerifiedAt': lastVerifiedAt,
  };

  SocialDestination copyWith({
    String? id,
    DestinationType? destinationType,
    String? label,
    String? handle,
    String? avatarUrl,
    List<String>? supportedReads,
    bool? verified,
    String? lastVerifiedAt,
  }) => SocialDestination(
    id: id ?? this.id,
    destinationType: destinationType ?? this.destinationType,
    label: label ?? this.label,
    handle: handle ?? this.handle,
    avatarUrl: avatarUrl ?? this.avatarUrl,
    supportedReads: supportedReads ?? this.supportedReads,
    verified: verified ?? this.verified,
    lastVerifiedAt: lastVerifiedAt ?? this.lastVerifiedAt,
  );
}

/// An owner-managed social account login/connection on a platform.
/// Works independently of any project and stores zero credentials.
final class SocialAccountConnection {
  SocialAccountConnection({
    required this.id,
    required this.ownerId,
    required this.deviceId,
    required String provider,
    required this.externalAccountId,
    required this.displayLabel,
    this.avatarUrl,
    List<SocialDestination> destinations = const [],
    this.activeChannelId,
    this.status = SocialAccountStatus.unverified,
    List<String> scopes = const [],
    List<AccountOperation> allowedOperations = const [],
    VerificationEvidence? verification,
    this.expiresAt,
    this.revocationGeneration = 0,
    String? profileStorageKey,
    this.legacySource,
    this.createdAt = '',
    this.updatedAt = '',
  }) : provider = normalizeSocialProvider(provider),
       destinations = List.unmodifiable(destinations),
       scopes = List.unmodifiable(scopes),
       allowedOperations = List.unmodifiable(allowedOperations.toSet()),
       verification = verification ?? VerificationEvidence.unverified(),
       profileStorageKey =
           profileStorageKey ??
           deriveAccountProfileStorageKey(
             ownerId: ownerId,
             provider: provider,
             connectionId: id,
             externalAccountId: externalAccountId,
           ) {
    _requireNonBlank(id, 'connection.id');
    _requireNonBlank(ownerId, 'connection.ownerId');
    _requireNonBlank(deviceId, 'connection.deviceId');
    _requireNonBlank(this.provider, 'connection.provider');
    _requireNonBlank(externalAccountId, 'connection.externalAccountId');
    _requireNonBlank(displayLabel, 'connection.displayLabel');
    _assertNoSecretInText(displayLabel, 'connection.displayLabel');
    if (avatarUrl != null) {
      _assertNoSecretInText(avatarUrl!, 'connection.avatarUrl');
    }
    if (revocationGeneration < 0) {
      throw ArgumentError('revocationGeneration must be non-negative.');
    }
  }

  factory SocialAccountConnection.fromJson(Map<String, dynamic> json) {
    _assertNoCredentialsInJson(json);
    final rawOps = List<String>.from(
      json['allowedOperations'] as List? ?? const [],
    );
    final parsedOps = <AccountOperation>[
      for (final name in rawOps)
        ...AccountOperation.values.where((op) => op.name == name),
    ];
    return SocialAccountConnection(
      id: json['id'] as String,
      ownerId: json['ownerId'] as String,
      deviceId: json['deviceId'] as String,
      provider: json['provider'] as String,
      externalAccountId: json['externalAccountId'] as String,
      displayLabel: json['displayLabel'] as String,
      avatarUrl: json['avatarUrl'] as String?,
      destinations: (json['destinations'] as List? ?? const [])
          .map(
            (row) => SocialDestination.fromJson(
              Map<String, dynamic>.from(row as Map),
            ),
          )
          .toList(),
      activeChannelId: json['activeChannelId'] as String?,
      status: SocialAccountStatus.fromWire(json['status']),
      scopes: List<String>.from(json['scopes'] as List? ?? const []),
      allowedOperations: parsedOps,
      verification: json['verification'] is Map
          ? VerificationEvidence.fromJson(
              Map<String, dynamic>.from(json['verification'] as Map),
            )
          : VerificationEvidence.unverified(),
      expiresAt: json['expiresAt'] as String?,
      revocationGeneration: json['revocationGeneration'] as int? ?? 0,
      profileStorageKey: json['profileStorageKey'] as String?,
      legacySource: json['legacySource'] as String?,
      createdAt: json['createdAt'] as String? ?? '',
      updatedAt: json['updatedAt'] as String? ?? '',
    );
  }

  final String id;
  final String ownerId;
  final String deviceId;
  final String provider;
  final String externalAccountId;
  final String displayLabel;
  final String? avatarUrl;
  final List<SocialDestination> destinations;
  final String? activeChannelId;
  final SocialAccountStatus status;
  final List<String> scopes;
  final List<AccountOperation> allowedOperations;
  final VerificationEvidence verification;
  final String? expiresAt;
  final int revocationGeneration;
  final String profileStorageKey;
  final String? legacySource;
  final String createdAt;
  final String updatedAt;

  SocialDestination? destinationById(String destinationId) =>
      destinations.where((d) => d.id == destinationId).firstOrNull;

  bool isExpiredAt(DateTime now) => !_isBeforeExpiry(expiresAt, now);

  SocialAccountStatus effectiveStatus(DateTime now) {
    if (status == SocialAccountStatus.connected && isExpiredAt(now)) {
      return SocialAccountStatus.expired;
    }
    return status;
  }

  bool isVerifiedAndUsable(DateTime now) =>
      effectiveStatus(now) == SocialAccountStatus.connected &&
      verification.verified;

  bool allowsOperation(AccountOperation operation, DateTime now) =>
      isVerifiedAndUsable(now) && allowedOperations.contains(operation);

  Map<String, dynamic> toJson() => {
    'id': id,
    'ownerId': ownerId,
    'deviceId': deviceId,
    'provider': provider,
    'externalAccountId': externalAccountId,
    'displayLabel': displayLabel,
    'avatarUrl': avatarUrl,
    'destinations': [for (final d in destinations) d.toJson()],
    'activeChannelId': activeChannelId,
    'status': status.toWire(),
    'scopes': scopes,
    'allowedOperations': [for (final op in allowedOperations) op.name],
    'verification': verification.toJson(),
    'expiresAt': expiresAt,
    'revocationGeneration': revocationGeneration,
    'profileStorageKey': profileStorageKey,
    'legacySource': legacySource,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };

  SocialAccountConnection copyWith({
    String? displayLabel,
    String? avatarUrl,
    List<SocialDestination>? destinations,
    String? activeChannelId,
    bool clearActiveChannelId = false,
    SocialAccountStatus? status,
    List<String>? scopes,
    List<AccountOperation>? allowedOperations,
    VerificationEvidence? verification,
    String? expiresAt,
    bool clearExpiresAt = false,
    int? revocationGeneration,
    String? legacySource,
    String? updatedAt,
  }) => SocialAccountConnection(
    id: id,
    ownerId: ownerId,
    deviceId: deviceId,
    provider: provider,
    externalAccountId: externalAccountId,
    displayLabel: displayLabel ?? this.displayLabel,
    avatarUrl: avatarUrl ?? this.avatarUrl,
    destinations: destinations ?? this.destinations,
    activeChannelId: clearActiveChannelId
        ? null
        : (activeChannelId ?? this.activeChannelId),
    status: status ?? this.status,
    scopes: scopes ?? this.scopes,
    allowedOperations: allowedOperations ?? this.allowedOperations,
    verification: verification ?? this.verification,
    expiresAt: clearExpiresAt ? null : (expiresAt ?? this.expiresAt),
    revocationGeneration: revocationGeneration ?? this.revocationGeneration,
    profileStorageKey: profileStorageKey,
    legacySource: legacySource ?? this.legacySource,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

/// Explicit binding of a verified social connection + destination to a project
/// workspace. Multiple projects may bind the same connection; one project may
/// bind multiple destinations across or within platforms.
final class ProjectDestinationBinding {
  ProjectDestinationBinding({
    required this.id,
    required this.workspaceId,
    required String provider,
    required this.connectionId,
    required this.externalAccountId,
    required this.destinationId,
    required this.destinationType,
    required this.purpose,
    List<AccountOperation> permittedOperations = const [AccountOperation.read],
    this.isDefaultForProvider = false,
    this.policyVersion = 1,
    this.revocationGeneration = 0,
    this.expiresAt,
    this.active = true,
    this.createdAt = '',
  }) : provider = normalizeSocialProvider(provider),
       permittedOperations = List.unmodifiable(permittedOperations.toSet()) {
    _requireNonBlank(id, 'binding.id');
    _requireNonBlank(workspaceId, 'binding.workspaceId');
    _requireNonBlank(this.provider, 'binding.provider');
    _requireNonBlank(connectionId, 'binding.connectionId');
    _requireNonBlank(externalAccountId, 'binding.externalAccountId');
    _requireNonBlank(destinationId, 'binding.destinationId');
    _requireNonBlank(purpose, 'binding.purpose');
  }

  factory ProjectDestinationBinding.fromJson(Map<String, dynamic> json) {
    _assertNoCredentialsInJson(json);
    final rawOps = List<String>.from(
      json['permittedOperations'] as List? ?? const [],
    );
    final parsedOps = <AccountOperation>[
      for (final name in rawOps)
        ...AccountOperation.values.where((op) => op.name == name),
    ];
    return ProjectDestinationBinding(
      id: json['id'] as String,
      workspaceId: json['workspaceId'] as String,
      provider: json['provider'] as String,
      connectionId: json['connectionId'] as String,
      externalAccountId: json['externalAccountId'] as String,
      destinationId: json['destinationId'] as String,
      destinationType: DestinationType.fromWire(json['destinationType']),
      purpose: json['purpose'] as String,
      permittedOperations: parsedOps,
      isDefaultForProvider: json['isDefaultForProvider'] as bool? ?? false,
      policyVersion: json['policyVersion'] as int? ?? 1,
      revocationGeneration: json['revocationGeneration'] as int? ?? 0,
      expiresAt: json['expiresAt'] as String?,
      active: json['active'] as bool? ?? true,
      createdAt: json['createdAt'] as String? ?? '',
    );
  }

  final String id;
  final String workspaceId;
  final String provider;
  final String connectionId;
  final String externalAccountId;
  final String destinationId;
  final DestinationType destinationType;
  final String purpose;
  final List<AccountOperation> permittedOperations;
  final bool isDefaultForProvider;
  final int policyVersion;
  final int revocationGeneration;
  final String? expiresAt;
  final bool active;
  final String createdAt;

  bool allowsOperation(AccountOperation operation, DateTime now) =>
      active &&
      permittedOperations.contains(operation) &&
      _isBeforeExpiry(expiresAt, now);

  ConnectionBinding toConnectionBinding({
    required String ownerId,
    String accountLabel = '',
    String channelLabel = '',
  }) => ConnectionBinding(
    id: connectionId,
    ownerId: ownerId,
    provider: provider,
    accountLabel: accountLabel,
    externalAccountId: externalAccountId,
    channelLabel: channelLabel,
    channelId: destinationId,
    workspaceId: workspaceId,
    permittedOperations: [for (final op in permittedOperations) op.name],
    purpose: purpose,
    policyVersion: policyVersion,
    revocationGeneration: revocationGeneration,
    expiresAt: expiresAt,
    active: active,
    createdAt: createdAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'workspaceId': workspaceId,
    'provider': provider,
    'connectionId': connectionId,
    'externalAccountId': externalAccountId,
    'destinationId': destinationId,
    'destinationType': destinationType.toWire(),
    'purpose': purpose,
    'permittedOperations': [for (final op in permittedOperations) op.name],
    'isDefaultForProvider': isDefaultForProvider,
    'policyVersion': policyVersion,
    'revocationGeneration': revocationGeneration,
    'expiresAt': expiresAt,
    'active': active,
    'createdAt': createdAt,
  };

  ProjectDestinationBinding copyWith({
    String? purpose,
    List<AccountOperation>? permittedOperations,
    bool? isDefaultForProvider,
    int? policyVersion,
    int? revocationGeneration,
    String? expiresAt,
    bool clearExpiresAt = false,
    bool? active,
  }) => ProjectDestinationBinding(
    id: id,
    workspaceId: workspaceId,
    provider: provider,
    connectionId: connectionId,
    externalAccountId: externalAccountId,
    destinationId: destinationId,
    destinationType: destinationType,
    purpose: purpose ?? this.purpose,
    permittedOperations: permittedOperations ?? this.permittedOperations,
    isDefaultForProvider: isDefaultForProvider ?? this.isDefaultForProvider,
    policyVersion: policyVersion ?? this.policyVersion,
    revocationGeneration: revocationGeneration ?? this.revocationGeneration,
    expiresAt: clearExpiresAt ? null : (expiresAt ?? this.expiresAt),
    active: active ?? this.active,
    createdAt: createdAt,
  );
}

/// Temporary per-task/thread override that selects a specific linked destination
/// without mutating the project's default selection.
final class TaskAccountOverride {
  TaskAccountOverride({
    required this.workspaceId,
    required this.taskId,
    required String provider,
    required this.connectionId,
    required this.destinationId,
    this.expiresAt,
    this.createdAt = '',
  }) : provider = normalizeSocialProvider(provider) {
    _requireNonBlank(workspaceId, 'override.workspaceId');
    _requireNonBlank(taskId, 'override.taskId');
    _requireNonBlank(this.provider, 'override.provider');
    _requireNonBlank(connectionId, 'override.connectionId');
    _requireNonBlank(destinationId, 'override.destinationId');
  }

  factory TaskAccountOverride.fromJson(Map<String, dynamic> json) {
    _assertNoCredentialsInJson(json);
    return TaskAccountOverride(
      workspaceId: json['workspaceId'] as String,
      taskId: json['taskId'] as String,
      provider: json['provider'] as String,
      connectionId: json['connectionId'] as String,
      destinationId: json['destinationId'] as String,
      expiresAt: json['expiresAt'] as String?,
      createdAt: json['createdAt'] as String? ?? '',
    );
  }

  final String workspaceId;
  final String taskId;
  final String provider;
  final String connectionId;
  final String destinationId;
  final String? expiresAt;
  final String createdAt;

  bool isActiveAt(DateTime now) => _isBeforeExpiry(expiresAt, now);

  Map<String, dynamic> toJson() => {
    'workspaceId': workspaceId,
    'taskId': taskId,
    'provider': provider,
    'connectionId': connectionId,
    'destinationId': destinationId,
    'expiresAt': expiresAt,
    'createdAt': createdAt,
  };
}

/// Result of resolving which social account/destination should serve a request.
final class AccountResolutionResult {
  AccountResolutionResult({
    required this.status,
    required this.reason,
    this.connection,
    this.destination,
    this.binding,
    List<ProjectDestinationBinding> candidates = const [],
    this.usedTemporaryOverride = false,
  }) : candidates = List.unmodifiable(candidates);

  final AccountResolutionStatus status;
  final String reason;
  final SocialAccountConnection? connection;
  final SocialDestination? destination;
  final ProjectDestinationBinding? binding;
  final List<ProjectDestinationBinding> candidates;
  final bool usedTemporaryOverride;

  bool get isResolved =>
      status == AccountResolutionStatus.resolved &&
      connection != null &&
      destination != null &&
      binding != null;
}

/// Structured explanation shown to the owner before any destructive account
/// action so disconnect, logout, clearing browser data, revoking everywhere,
/// and removing project records stay clearly distinct.
final class DestructiveActionImpact {
  DestructiveActionImpact({
    required this.action,
    required this.title,
    required this.summary,
    required List<String> affectedWorkspaceIds,
    required this.clearsBrowserProfileData,
    required this.removesProjectRecords,
    required this.revokesGrantsEverywhere,
    required this.cancelsQueuedWork,
  }) : affectedWorkspaceIds = List.unmodifiable(affectedWorkspaceIds);

  final DestructiveAccountAction action;
  final String title;
  final String summary;
  final List<String> affectedWorkspaceIds;
  final bool clearsBrowserProfileData;
  final bool removesProjectRecords;
  final bool revokesGrantsEverywhere;
  final bool cancelsQueuedWork;
}
