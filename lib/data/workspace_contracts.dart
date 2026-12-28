import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;

enum PublicationState {
  draft,
  privateReview,
  approvedPrivate,
  scheduledReminder,
  manualExport,
  pending,
  confirmed,
  unknown,
  publishedManual,
  publishedVerified,
  failed,
  stale;

  String toWire() => name;

  static PublicationState fromWire(Object? value) =>
      values.where((state) => state.name == value).firstOrNull ?? unknown;
}

enum _Copy { unchanged }

String? _nonBlank(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;

bool _beforeExpiry(String? expiry, DateTime? now) {
  if (expiry == null) return true;
  final expires = DateTime.tryParse(expiry);
  return expires != null && (now ?? DateTime.now()).isBefore(expires);
}

String _digest(String value) =>
    crypto.sha256.convert(utf8.encode(value)).toString();

Map<String, dynamic> _freezeMap(Map<String, dynamic> value) => Map.unmodifiable(
  value.map((key, entry) => MapEntry(key, _freezeJson(entry))),
);

Object? _freezeJson(Object? value) => switch (value) {
  Map() => _freezeMap(Map<String, dynamic>.from(value)),
  List() => List<Object?>.unmodifiable(value.map(_freezeJson)),
  _ => value,
};

Object? _sortJson(Object? value) => switch (value) {
  Map<String, dynamic>() => {
    for (final key in value.keys.toList()..sort()) key: _sortJson(value[key]),
  },
  List() => value.map(_sortJson).toList(),
  _ => value,
};

final class WorkspacePolicy {
  WorkspacePolicy({
    required this.workspaceId,
    required this.kind,
    this.managerRoleId = 0,
    bool? optionalResearchEnabled,
    List<int> visibleRoles = const [0],
    List<int> retiredRoles = const [2, 3, 4, 5, 6],
    List<String> channelBindingIds = const [],
    this.language = '',
    this.style = '',
    this.audience = '',
    Map<String, dynamic> defaults = const {},
    List<String> enabledRoutines = const [],
    List<String> reusableAssetIds = const [],
    this.policyVersion = 1,
  }) : optionalResearchEnabled =
           optionalResearchEnabled ?? defaultOptionalResearchForKind(kind),
       visibleRoles = List.unmodifiable(visibleRoles),
       retiredRoles = List.unmodifiable(retiredRoles),
       channelBindingIds = List.unmodifiable(channelBindingIds),
       defaults = _freezeMap(defaults),
       enabledRoutines = List.unmodifiable(enabledRoutines),
       reusableAssetIds = List.unmodifiable(reusableAssetIds);

  final String workspaceId;
  final String kind;
  final int managerRoleId;
  final bool optionalResearchEnabled;
  final List<int> visibleRoles;
  final List<int> retiredRoles;
  final List<String> channelBindingIds;
  final String language;
  final String style;
  final String audience;
  final Map<String, dynamic> defaults;
  final List<String> enabledRoutines;
  final List<String> reusableAssetIds;
  final int policyVersion;

  factory WorkspacePolicy.fromJson(
    Map<String, dynamic> json,
  ) => WorkspacePolicy(
    workspaceId: json['workspaceId'] as String,
    kind: json['kind'] as String,
    managerRoleId: json['managerRoleId'] as int? ?? 0,
    optionalResearchEnabled: json['optionalResearchEnabled'] as bool?,
    visibleRoles: List<int>.from(json['visibleRoles'] as List? ?? const [0]),
    retiredRoles: List<int>.from(
      json['retiredRoles'] as List? ?? const [2, 3, 4, 5, 6],
    ),
    channelBindingIds: List<String>.from(
      json['channelBindingIds'] as List? ?? const [],
    ),
    language: json['language'] as String? ?? '',
    style: json['style'] as String? ?? '',
    audience: json['audience'] as String? ?? '',
    defaults: Map<String, dynamic>.from(json['defaults'] as Map? ?? const {}),
    enabledRoutines: List<String>.from(
      json['enabledRoutines'] as List? ?? const [],
    ),
    reusableAssetIds: List<String>.from(
      json['reusableAssetIds'] as List? ?? const [],
    ),
    policyVersion: json['policyVersion'] as int? ?? 1,
  );

  Map<String, dynamic> toJson() => {
    'workspaceId': workspaceId,
    'kind': kind,
    'managerRoleId': managerRoleId,
    'optionalResearchEnabled': optionalResearchEnabled,
    'visibleRoles': visibleRoles,
    'retiredRoles': retiredRoles,
    'channelBindingIds': channelBindingIds,
    'language': language,
    'style': style,
    'audience': audience,
    'defaults': defaults,
    'enabledRoutines': enabledRoutines,
    'reusableAssetIds': reusableAssetIds,
    'policyVersion': policyVersion,
  };

  WorkspacePolicy copyWith({
    String? workspaceId,
    String? kind,
    int? managerRoleId,
    bool? optionalResearchEnabled,
    List<int>? visibleRoles,
    List<int>? retiredRoles,
    List<String>? channelBindingIds,
    String? language,
    String? style,
    String? audience,
    Map<String, dynamic>? defaults,
    List<String>? enabledRoutines,
    List<String>? reusableAssetIds,
    int? policyVersion,
  }) => WorkspacePolicy(
    workspaceId: workspaceId ?? this.workspaceId,
    kind: kind ?? this.kind,
    managerRoleId: managerRoleId ?? this.managerRoleId,
    optionalResearchEnabled:
        optionalResearchEnabled ?? this.optionalResearchEnabled,
    visibleRoles: visibleRoles ?? this.visibleRoles,
    retiredRoles: retiredRoles ?? this.retiredRoles,
    channelBindingIds: channelBindingIds ?? this.channelBindingIds,
    language: language ?? this.language,
    style: style ?? this.style,
    audience: audience ?? this.audience,
    defaults: defaults ?? this.defaults,
    enabledRoutines: enabledRoutines ?? this.enabledRoutines,
    reusableAssetIds: reusableAssetIds ?? this.reusableAssetIds,
    policyVersion: policyVersion ?? this.policyVersion,
  );

  static bool defaultOptionalResearchForKind(String kind) =>
      const {
        'YouTube Short',
        'Reels / TikTok',
        'Long video',
        'Channel review',
        'Daily content',
        'Live stream',
      }.contains(kind);

  factory WorkspacePolicy.fromLegacyProject(Map<String, dynamic> project) {
    final id = _nonBlank(project['id']);
    if (id == null) throw const FormatException('Legacy project has no ID');
    final policy = project['policy'] ?? project['workspacePolicy'];
    if (policy is Map) {
      final stored = WorkspacePolicy.fromJson(
        Map<String, dynamic>.from(policy),
      );
      if (stored.workspaceId != id) {
        throw const FormatException(
          'Workspace policy belongs to another project',
        );
      }
      return stored;
    }
    const kinds = [
      'YouTube Short',
      'Founder story',
      'Channel review',
      'General',
      'Live stream',
      'Daily content',
      'Reels / TikTok',
      'Long video',
    ];
    final kind = project['kind'];
    return WorkspacePolicy(
      workspaceId: id,
      kind: switch (kind) {
        int i when i >= 0 && i < kinds.length => kinds[i],
        String name when name.trim().isNotEmpty => name,
        _ => 'General',
      },
      language: _nonBlank(project['language']) ?? '',
      style: _nonBlank(project['style']) ?? '',
      audience: _nonBlank(project['audience']) ?? '',
    );
  }
}

final class ContentItem {
  ContentItem({
    required this.id,
    required this.workspaceId,
    required this.title,
    this.objective = '',
    List<String> ownerFacts = const [],
    this.scope = '',
    this.privacy = 'private',
    this.format = '',
    this.targetDurationSec,
    this.stopPoint = 'private_review',
    this.deadline,
    this.stage = 'draft',
    List<Map<String, dynamic>> sourceRefs = const [],
    List<Map<String, dynamic>> shots = const [],
    List<String> taskIds = const [],
    Map<String, String> activeVariantIds = const {},
    this.currentRevisionId,
    String? outputSubdir,
    List<Map<String, dynamic>> evidence = const [],
    List<String> reusableAssetRefs = const [],
    this.createdAt = '',
    this.updatedAt = '',
    this.archived = false,
  }) : ownerFacts = List.unmodifiable(ownerFacts),
       sourceRefs = List.unmodifiable(sourceRefs.map(_freezeMap)),
       shots = List.unmodifiable(shots.map(_freezeMap)),
       taskIds = List.unmodifiable(taskIds),
       activeVariantIds = Map.unmodifiable(activeVariantIds),
       outputSubdir =
           outputSubdir ?? 'items/${WorkspaceContractCompat.safeSegment(id)}',
       evidence = List.unmodifiable(evidence.map(_freezeMap)),
       reusableAssetRefs = List.unmodifiable(reusableAssetRefs) {
    if (this.outputSubdir !=
        'items/${WorkspaceContractCompat.safeSegment(id)}') {
      throw const FormatException('Noncanonical item output directory');
    }
    if (!const {'private', 'workspace', 'public'}.contains(privacy)) {
      throw const FormatException('Invalid item privacy');
    }
    if (!const {
      'research_only',
      'outline_only',
      'private_review',
      'manual_export',
      'release_ready',
    }.contains(stopPoint)) {
      throw const FormatException('Invalid item stop point');
    }
  }

  final String id;
  final String workspaceId;
  final String title;
  final String objective;
  final List<String> ownerFacts;
  final String scope;
  final String privacy;
  final String format;
  final int? targetDurationSec;
  final String stopPoint;
  final String? deadline;
  final String stage;
  final List<Map<String, dynamic>> sourceRefs;
  final List<Map<String, dynamic>> shots;
  final List<String> taskIds;
  final Map<String, String> activeVariantIds;
  final String? currentRevisionId;
  final String outputSubdir;
  final List<Map<String, dynamic>> evidence;
  final List<String> reusableAssetRefs;
  final String createdAt;
  final String updatedAt;
  final bool archived;

  factory ContentItem.fromJson(Map<String, dynamic> json) => ContentItem(
    id: json['id'] as String,
    workspaceId: json['workspaceId'] as String,
    title: json['title'] as String,
    objective: json['objective'] as String? ?? '',
    ownerFacts: List<String>.from(json['ownerFacts'] as List? ?? const []),
    scope: json['scope'] as String? ?? '',
    privacy: json['privacy'] as String? ?? 'private',
    format: json['format'] as String? ?? '',
    targetDurationSec: json['targetDurationSec'] as int?,
    stopPoint: json['stopPoint'] as String? ?? 'private_review',
    deadline: json['deadline'] as String?,
    stage: json['stage'] as String? ?? 'draft',
    sourceRefs: (json['sourceRefs'] as List? ?? const [])
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(),
    shots: (json['shots'] as List? ?? const [])
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(),
    taskIds: List<String>.from(json['taskIds'] as List? ?? const []),
    activeVariantIds: Map<String, String>.from(
      json['activeVariantIds'] as Map? ?? const {},
    ),
    currentRevisionId: json['currentRevisionId'] as String?,
    outputSubdir: json['outputSubdir'] as String?,
    evidence: (json['evidence'] as List? ?? const [])
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(),
    reusableAssetRefs: List<String>.from(
      json['reusableAssetRefs'] as List? ?? const [],
    ),
    createdAt: json['createdAt'] as String? ?? '',
    updatedAt: json['updatedAt'] as String? ?? '',
    archived: json['archived'] as bool? ?? false,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'workspaceId': workspaceId,
    'title': title,
    'objective': objective,
    'ownerFacts': ownerFacts,
    'scope': scope,
    'privacy': privacy,
    'format': format,
    'targetDurationSec': targetDurationSec,
    'stopPoint': stopPoint,
    'deadline': deadline,
    'stage': stage,
    'sourceRefs': sourceRefs,
    'shots': shots,
    'taskIds': taskIds,
    'activeVariantIds': activeVariantIds,
    'currentRevisionId': currentRevisionId,
    'outputSubdir': outputSubdir,
    'evidence': evidence,
    'reusableAssetRefs': reusableAssetRefs,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
    'archived': archived,
  };

  ContentItem copyWith({
    String? id,
    String? workspaceId,
    String? title,
    String? objective,
    List<String>? ownerFacts,
    String? scope,
    String? privacy,
    String? format,
    Object? targetDurationSec = _Copy.unchanged,
    String? stopPoint,
    Object? deadline = _Copy.unchanged,
    String? stage,
    List<Map<String, dynamic>>? sourceRefs,
    List<Map<String, dynamic>>? shots,
    List<String>? taskIds,
    Map<String, String>? activeVariantIds,
    Object? currentRevisionId = _Copy.unchanged,
    String? outputSubdir,
    List<Map<String, dynamic>>? evidence,
    List<String>? reusableAssetRefs,
    String? createdAt,
    String? updatedAt,
    bool? archived,
  }) => ContentItem(
    id: id ?? this.id,
    workspaceId: workspaceId ?? this.workspaceId,
    title: title ?? this.title,
    objective: objective ?? this.objective,
    ownerFacts: ownerFacts ?? this.ownerFacts,
    scope: scope ?? this.scope,
    privacy: privacy ?? this.privacy,
    format: format ?? this.format,
    targetDurationSec: targetDurationSec == _Copy.unchanged
        ? this.targetDurationSec
        : targetDurationSec as int?,
    stopPoint: stopPoint ?? this.stopPoint,
    deadline: deadline == _Copy.unchanged ? this.deadline : deadline as String?,
    stage: stage ?? this.stage,
    sourceRefs: sourceRefs ?? this.sourceRefs,
    shots: shots ?? this.shots,
    taskIds: taskIds ?? this.taskIds,
    activeVariantIds: activeVariantIds ?? this.activeVariantIds,
    currentRevisionId: currentRevisionId == _Copy.unchanged
        ? this.currentRevisionId
        : currentRevisionId as String?,
    outputSubdir: outputSubdir,
    evidence: evidence ?? this.evidence,
    reusableAssetRefs: reusableAssetRefs ?? this.reusableAssetRefs,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    archived: archived ?? this.archived,
  );
}

final class ContentVariant {
  ContentVariant({
    required this.id,
    required this.itemId,
    required this.workspaceId,
    required this.destination,
    this.currentRevisionId,
    List<String> revisionIds = const [],
    this.createdAt = '',
    this.updatedAt = '',
  }) : revisionIds = List.unmodifiable(revisionIds);

  final String id;
  final String itemId;
  final String workspaceId;
  final String destination;
  final String? currentRevisionId;
  final List<String> revisionIds;
  final String createdAt;
  final String updatedAt;

  factory ContentVariant.fromJson(Map<String, dynamic> json) => ContentVariant(
    id: json['id'] as String,
    itemId: json['itemId'] as String,
    workspaceId: json['workspaceId'] as String,
    destination: json['destination'] as String,
    currentRevisionId: json['currentRevisionId'] as String?,
    revisionIds: List<String>.from(json['revisionIds'] as List? ?? const []),
    createdAt: json['createdAt'] as String? ?? '',
    updatedAt: json['updatedAt'] as String? ?? '',
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'itemId': itemId,
    'workspaceId': workspaceId,
    'destination': destination,
    'currentRevisionId': currentRevisionId,
    'revisionIds': revisionIds,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };

  ContentVariant copyWith({
    String? id,
    String? itemId,
    String? workspaceId,
    String? destination,
    Object? currentRevisionId = _Copy.unchanged,
    List<String>? revisionIds,
    String? createdAt,
    String? updatedAt,
  }) => ContentVariant(
    id: id ?? this.id,
    itemId: itemId ?? this.itemId,
    workspaceId: workspaceId ?? this.workspaceId,
    destination: destination ?? this.destination,
    currentRevisionId: currentRevisionId == _Copy.unchanged
        ? this.currentRevisionId
        : currentRevisionId as String?,
    revisionIds: revisionIds ?? this.revisionIds,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

final class ContentRevision {
  ContentRevision({
    required this.id,
    required this.itemId,
    required this.variantId,
    required this.workspaceId,
    required this.destination,
    required this.version,
    this.parentRevisionId,
    List<String> inputRefs = const [],
    Map<String, dynamic> content = const {},
    Map<String, String> assetChecksums = const {},
    this.changeNotes = '',
    this.approvalState = PublicationState.draft,
    this.approvalFingerprint,
    List<Map<String, dynamic>> outputManifest = const [],
    Map<String, dynamic> verificationResults = const {},
    this.createdAt = '',
    this.stale = false,
  }) : inputRefs = List.unmodifiable(inputRefs),
       content = _freezeMap(content),
       assetChecksums = Map.unmodifiable(assetChecksums),
       outputManifest = List.unmodifiable(outputManifest.map(_freezeMap)),
       verificationResults = _freezeMap(verificationResults);

  final String id;
  final String itemId;
  final String variantId;
  final String workspaceId;
  final String destination;
  final int version;
  final String? parentRevisionId;
  final List<String> inputRefs;
  final Map<String, dynamic> content;
  final Map<String, String> assetChecksums;
  final String changeNotes;
  final PublicationState approvalState;
  final String? approvalFingerprint;
  final List<Map<String, dynamic>> outputManifest;
  final Map<String, dynamic> verificationResults;
  final String createdAt;
  final bool stale;

  String? checksumForAsset(String path) {
    final key = WorkspaceContractCompat.canonicalAssetPath(path);
    String? checksum;
    for (final entry in assetChecksums.entries) {
      if (WorkspaceContractCompat.canonicalAssetPath(entry.key) != key) {
        continue;
      }
      if (checksum != null && checksum != entry.value) return null;
      checksum = entry.value;
    }
    return checksum;
  }

  factory ContentRevision.fromJson(Map<String, dynamic> json) =>
      ContentRevision(
        id: json['id'] as String,
        itemId: json['itemId'] as String,
        variantId: json['variantId'] as String,
        workspaceId: json['workspaceId'] as String,
        destination: json['destination'] as String,
        version: json['version'] as int,
        parentRevisionId: json['parentRevisionId'] as String?,
        inputRefs: List<String>.from(json['inputRefs'] as List? ?? const []),
        content: Map<String, dynamic>.from(json['content'] as Map? ?? const {}),
        assetChecksums: Map<String, String>.from(
          json['assetChecksums'] as Map? ?? const {},
        ),
        changeNotes: json['changeNotes'] as String? ?? '',
        approvalState: PublicationState.fromWire(json['approvalState']),
        approvalFingerprint: json['approvalFingerprint'] as String?,
        outputManifest: (json['outputManifest'] as List? ?? const [])
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList(),
        verificationResults: Map<String, dynamic>.from(
          json['verificationResults'] as Map? ?? const {},
        ),
        createdAt: json['createdAt'] as String? ?? '',
        stale: json['stale'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'itemId': itemId,
    'variantId': variantId,
    'workspaceId': workspaceId,
    'destination': destination,
    'version': version,
    'parentRevisionId': parentRevisionId,
    'inputRefs': inputRefs,
    'content': content,
    'assetChecksums': assetChecksums,
    'changeNotes': changeNotes,
    'approvalState': approvalState.toWire(),
    'approvalFingerprint': approvalFingerprint,
    'outputManifest': outputManifest,
    'verificationResults': verificationResults,
    'createdAt': createdAt,
    'stale': stale,
  };

  ContentRevision copyWith({
    String? id,
    String? itemId,
    String? variantId,
    String? workspaceId,
    String? destination,
    int? version,
    Object? parentRevisionId = _Copy.unchanged,
    List<String>? inputRefs,
    Map<String, dynamic>? content,
    Map<String, String>? assetChecksums,
    String? changeNotes,
    PublicationState? approvalState,
    Object? approvalFingerprint = _Copy.unchanged,
    List<Map<String, dynamic>>? outputManifest,
    Map<String, dynamic>? verificationResults,
    String? createdAt,
    bool? stale,
  }) => ContentRevision(
    id: id ?? this.id,
    itemId: itemId ?? this.itemId,
    variantId: variantId ?? this.variantId,
    workspaceId: workspaceId ?? this.workspaceId,
    destination: destination ?? this.destination,
    version: version ?? this.version,
    parentRevisionId: parentRevisionId == _Copy.unchanged
        ? this.parentRevisionId
        : parentRevisionId as String?,
    inputRefs: inputRefs ?? this.inputRefs,
    content: content ?? this.content,
    assetChecksums: assetChecksums ?? this.assetChecksums,
    changeNotes: changeNotes ?? this.changeNotes,
    approvalState: approvalState ?? this.approvalState,
    approvalFingerprint: approvalFingerprint == _Copy.unchanged
        ? this.approvalFingerprint
        : approvalFingerprint as String?,
    outputManifest: outputManifest ?? this.outputManifest,
    verificationResults: verificationResults ?? this.verificationResults,
    createdAt: createdAt ?? this.createdAt,
    stale: stale ?? this.stale,
  );

  /// This identifies the exact delivery payload, not its mutable review status.
  String computeApprovalFingerprint({
    String? accountRef,
    String? channelId,
    String? ownerId,
    String? operation,
    String? coverHash,
    String? visibility,
    String? disclosures,
    String? scheduledAt,
    String? timezone,
    String? expiresAt,
  }) => _digest(
    jsonEncode(
      _sortJson({
        'schema': 1,
        'workspaceId': workspaceId,
        'itemId': itemId,
        'variantId': variantId,
        'revisionId': id,
        'destination': destination,
        'version': version,
        'parentRevisionId': parentRevisionId,
        'inputRefs': inputRefs,
        'content': content,
        'assetChecksums': assetChecksums,
        'outputManifest': outputManifest,
        'accountRef': accountRef,
        'channelId': channelId,
        'ownerId': ownerId,
        'operation': operation,
        'coverHash': coverHash,
        'visibility': visibility,
        'disclosures': disclosures,
        'scheduledAt': scheduledAt,
        'timezone': timezone,
        'expiresAt': expiresAt,
      }),
    ),
  );
}

final class WorkspaceAsset {
  WorkspaceAsset({
    required this.id,
    required this.workspaceId,
    required this.name,
    required this.relativePath,
    required this.sha256,
    this.mimeType = '',
    List<String> linkedItemIds = const [],
    this.createdAt = '',
  }) : linkedItemIds = List.unmodifiable(linkedItemIds);

  final String id;
  final String workspaceId;
  final String name;
  final String relativePath;
  final String sha256;
  final String mimeType;
  final List<String> linkedItemIds;
  final String createdAt;

  factory WorkspaceAsset.fromJson(Map<String, dynamic> json) => WorkspaceAsset(
    id: json['id'] as String,
    workspaceId: json['workspaceId'] as String,
    name: json['name'] as String,
    relativePath: json['relativePath'] as String,
    sha256: json['sha256'] as String,
    mimeType: json['mimeType'] as String? ?? '',
    linkedItemIds: List<String>.from(
      json['linkedItemIds'] as List? ?? const [],
    ),
    createdAt: json['createdAt'] as String? ?? '',
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'workspaceId': workspaceId,
    'name': name,
    'relativePath': relativePath,
    'sha256': sha256,
    'mimeType': mimeType,
    'linkedItemIds': linkedItemIds,
    'createdAt': createdAt,
  };

  WorkspaceAsset copyWith({
    String? id,
    String? workspaceId,
    String? name,
    String? relativePath,
    String? sha256,
    String? mimeType,
    List<String>? linkedItemIds,
    String? createdAt,
  }) => WorkspaceAsset(
    id: id ?? this.id,
    workspaceId: workspaceId ?? this.workspaceId,
    name: name ?? this.name,
    relativePath: relativePath ?? this.relativePath,
    sha256: sha256 ?? this.sha256,
    mimeType: mimeType ?? this.mimeType,
    linkedItemIds: linkedItemIds ?? this.linkedItemIds,
    createdAt: createdAt ?? this.createdAt,
  );
}

final class ConnectionBinding {
  ConnectionBinding({
    required this.id,
    required this.ownerId,
    required this.provider,
    this.accountLabel = '',
    required this.externalAccountId,
    this.channelLabel = '',
    required this.channelId,
    required this.workspaceId,
    List<String> permittedOperations = const [],
    this.purpose = '',
    this.policyVersion = 1,
    this.revocationGeneration = 0,
    this.expiresAt,
    this.active = false,
    this.createdAt = '',
  }) : permittedOperations = List.unmodifiable(permittedOperations);

  final String id;
  final String ownerId;
  final String provider;
  final String accountLabel;
  final String externalAccountId;
  final String channelLabel;
  final String channelId;
  final String workspaceId;
  final List<String> permittedOperations;
  final String purpose;
  final int policyVersion;
  final int revocationGeneration;
  final String? expiresAt;
  final bool active;
  final String createdAt;

  factory ConnectionBinding.fromJson(Map<String, dynamic> json) =>
      ConnectionBinding(
        id: json['id'] as String,
        ownerId: json['ownerId'] as String,
        provider: json['provider'] as String,
        accountLabel: json['accountLabel'] as String? ?? '',
        externalAccountId: json['externalAccountId'] as String,
        channelLabel: json['channelLabel'] as String? ?? '',
        channelId: json['channelId'] as String,
        workspaceId: json['workspaceId'] as String,
        permittedOperations: List<String>.from(
          json['permittedOperations'] as List? ?? const [],
        ),
        purpose: json['purpose'] as String? ?? '',
        policyVersion: json['policyVersion'] as int? ?? 1,
        revocationGeneration: json['revocationGeneration'] as int? ?? 0,
        expiresAt: json['expiresAt'] as String?,
        active: json['active'] as bool? ?? false,
        createdAt: json['createdAt'] as String? ?? '',
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'ownerId': ownerId,
    'provider': provider,
    'accountLabel': accountLabel,
    'externalAccountId': externalAccountId,
    'channelLabel': channelLabel,
    'channelId': channelId,
    'workspaceId': workspaceId,
    'permittedOperations': permittedOperations,
    'purpose': purpose,
    'policyVersion': policyVersion,
    'revocationGeneration': revocationGeneration,
    'expiresAt': expiresAt,
    'active': active,
    'createdAt': createdAt,
  };

  ConnectionBinding copyWith({
    String? id,
    String? ownerId,
    String? provider,
    String? accountLabel,
    String? externalAccountId,
    String? channelLabel,
    String? channelId,
    String? workspaceId,
    List<String>? permittedOperations,
    String? purpose,
    int? policyVersion,
    int? revocationGeneration,
    Object? expiresAt = _Copy.unchanged,
    bool? active,
    String? createdAt,
  }) => ConnectionBinding(
    id: id ?? this.id,
    ownerId: ownerId ?? this.ownerId,
    provider: provider ?? this.provider,
    accountLabel: accountLabel ?? this.accountLabel,
    externalAccountId: externalAccountId ?? this.externalAccountId,
    channelLabel: channelLabel ?? this.channelLabel,
    channelId: channelId ?? this.channelId,
    workspaceId: workspaceId ?? this.workspaceId,
    permittedOperations: permittedOperations ?? this.permittedOperations,
    purpose: purpose ?? this.purpose,
    policyVersion: policyVersion ?? this.policyVersion,
    revocationGeneration: revocationGeneration ?? this.revocationGeneration,
    expiresAt: expiresAt == _Copy.unchanged
        ? this.expiresAt
        : expiresAt as String?,
    active: active ?? this.active,
    createdAt: createdAt ?? this.createdAt,
  );

  /// Callers must also verify the current binding scope and revocation generation.
  bool allowsOperation(String op, {DateTime? now}) =>
      active &&
      permittedOperations.contains(op) &&
      _beforeExpiry(expiresAt, now);
}

final class ReleaseIntent {
  ReleaseIntent({
    required this.id,
    required this.ownerId,
    required this.workspaceId,
    required this.itemId,
    required this.variantId,
    required this.revisionId,
    required this.revisionVersion,
    this.connectionBindingId,
    required this.destination,
    required this.operation,
    required this.approvalFingerprint,
    required this.effectKey,
    this.state = PublicationState.draft,
    this.visibility = '',
    this.disclosures = '',
    this.scheduledAt,
    this.timezone,
    this.expiresAt,
    this.receiptId,
    this.receiptState,
    this.createdAt = '',
    this.updatedAt = '',
  });

  final String id;
  final String ownerId;
  final String workspaceId;
  final String itemId;
  final String variantId;
  final String revisionId;
  final int revisionVersion;
  final String? connectionBindingId;
  final String destination;
  final String operation;
  final String approvalFingerprint;
  final String effectKey;
  final PublicationState state;
  final String visibility;
  final String disclosures;
  final String? scheduledAt;
  final String? timezone;
  final String? expiresAt;
  final String? receiptId;
  final String? receiptState;
  final String createdAt;
  final String updatedAt;

  factory ReleaseIntent.fromJson(Map<String, dynamic> json) => ReleaseIntent(
    id: json['id'] as String,
    ownerId: json['ownerId'] as String,
    workspaceId: json['workspaceId'] as String,
    itemId: json['itemId'] as String,
    variantId: json['variantId'] as String,
    revisionId: json['revisionId'] as String,
    revisionVersion: json['revisionVersion'] as int,
    connectionBindingId: json['connectionBindingId'] as String?,
    destination: json['destination'] as String,
    operation: json['operation'] as String,
    approvalFingerprint: json['approvalFingerprint'] as String,
    effectKey: json['effectKey'] as String,
    state: PublicationState.fromWire(json['state']),
    visibility: json['visibility'] as String? ?? '',
    disclosures: json['disclosures'] as String? ?? '',
    scheduledAt: json['scheduledAt'] as String?,
    timezone: json['timezone'] as String?,
    expiresAt: json['expiresAt'] as String?,
    receiptId: json['receiptId'] as String?,
    receiptState: json['receiptState'] as String?,
    createdAt: json['createdAt'] as String? ?? '',
    updatedAt: json['updatedAt'] as String? ?? '',
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'ownerId': ownerId,
    'workspaceId': workspaceId,
    'itemId': itemId,
    'variantId': variantId,
    'revisionId': revisionId,
    'revisionVersion': revisionVersion,
    'connectionBindingId': connectionBindingId,
    'destination': destination,
    'operation': operation,
    'approvalFingerprint': approvalFingerprint,
    'effectKey': effectKey,
    'state': state.toWire(),
    'visibility': visibility,
    'disclosures': disclosures,
    'scheduledAt': scheduledAt,
    'timezone': timezone,
    'expiresAt': expiresAt,
    'receiptId': receiptId,
    'receiptState': receiptState,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };

  ReleaseIntent copyWith({
    String? id,
    String? ownerId,
    String? workspaceId,
    String? itemId,
    String? variantId,
    String? revisionId,
    int? revisionVersion,
    Object? connectionBindingId = _Copy.unchanged,
    String? destination,
    String? operation,
    String? approvalFingerprint,
    String? effectKey,
    PublicationState? state,
    String? visibility,
    String? disclosures,
    Object? scheduledAt = _Copy.unchanged,
    Object? timezone = _Copy.unchanged,
    Object? expiresAt = _Copy.unchanged,
    Object? receiptId = _Copy.unchanged,
    Object? receiptState = _Copy.unchanged,
    String? createdAt,
    String? updatedAt,
  }) => ReleaseIntent(
    id: id ?? this.id,
    ownerId: ownerId ?? this.ownerId,
    workspaceId: workspaceId ?? this.workspaceId,
    itemId: itemId ?? this.itemId,
    variantId: variantId ?? this.variantId,
    revisionId: revisionId ?? this.revisionId,
    revisionVersion: revisionVersion ?? this.revisionVersion,
    connectionBindingId: connectionBindingId == _Copy.unchanged
        ? this.connectionBindingId
        : connectionBindingId as String?,
    destination: destination ?? this.destination,
    operation: operation ?? this.operation,
    approvalFingerprint: approvalFingerprint ?? this.approvalFingerprint,
    effectKey: effectKey ?? this.effectKey,
    state: state ?? this.state,
    visibility: visibility ?? this.visibility,
    disclosures: disclosures ?? this.disclosures,
    scheduledAt: scheduledAt == _Copy.unchanged
        ? this.scheduledAt
        : scheduledAt as String?,
    timezone: timezone == _Copy.unchanged ? this.timezone : timezone as String?,
    expiresAt: expiresAt == _Copy.unchanged
        ? this.expiresAt
        : expiresAt as String?,
    receiptId: receiptId == _Copy.unchanged
        ? this.receiptId
        : receiptId as String?,
    receiptState: receiptState == _Copy.unchanged
        ? this.receiptState
        : receiptState as String?,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  /// This checks payload identity and expiry, not authority to execute an effect.
  bool isApprovalValid(String currentFingerprint, {DateTime? now}) =>
      approvalFingerprint.trim().isNotEmpty &&
      approvalFingerprint == currentFingerprint &&
      _beforeExpiry(expiresAt, now);
}

final class ResearchRecord {
  ResearchRecord({
    required this.id,
    this.ownerId = '',
    required this.workspaceId,
    this.itemId,
    this.revisionId,
    required this.question,
    List<String> permittedSources = const [],
    this.collectedAt = '',
    this.freshUntil,
    List<Map<String, dynamic>> evidence = const [],
    List<String> conflicts = const [],
    List<String> observations = const [],
    List<String> inferences = const [],
    this.uncertainty = '',
    this.recommendation = '',
    this.stopReason = '',
  }) : permittedSources = List.unmodifiable(permittedSources),
       evidence = List.unmodifiable(evidence.map(_freezeMap)),
       conflicts = List.unmodifiable(conflicts),
       observations = List.unmodifiable(observations),
       inferences = List.unmodifiable(inferences);

  final String id;
  final String ownerId;
  final String workspaceId;
  final String? itemId;
  final String? revisionId;
  final String question;
  final List<String> permittedSources;
  final String collectedAt;
  final String? freshUntil;
  final List<Map<String, dynamic>> evidence;
  final List<String> conflicts;
  final List<String> observations;
  final List<String> inferences;
  final String uncertainty;
  final String recommendation;
  final String stopReason;

  factory ResearchRecord.fromJson(Map<String, dynamic> json) => ResearchRecord(
    id: json['id'] as String,
    ownerId: json['ownerId'] as String? ?? '',
    workspaceId: json['workspaceId'] as String,
    itemId: json['itemId'] as String?,
    revisionId: json['revisionId'] as String?,
    question: json['question'] as String,
    permittedSources: List<String>.from(
      json['permittedSources'] as List? ?? const [],
    ),
    collectedAt: json['collectedAt'] as String? ?? '',
    freshUntil: json['freshUntil'] as String?,
    evidence: (json['evidence'] as List? ?? const [])
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(),
    conflicts: List<String>.from(json['conflicts'] as List? ?? const []),
    observations: List<String>.from(json['observations'] as List? ?? const []),
    inferences: List<String>.from(json['inferences'] as List? ?? const []),
    uncertainty: json['uncertainty'] as String? ?? '',
    recommendation: json['recommendation'] as String? ?? '',
    stopReason: json['stopReason'] as String? ?? '',
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'ownerId': ownerId,
    'workspaceId': workspaceId,
    'itemId': itemId,
    'revisionId': revisionId,
    'question': question,
    'permittedSources': permittedSources,
    'collectedAt': collectedAt,
    'freshUntil': freshUntil,
    'evidence': evidence,
    'conflicts': conflicts,
    'observations': observations,
    'inferences': inferences,
    'uncertainty': uncertainty,
    'recommendation': recommendation,
    'stopReason': stopReason,
  };

  ResearchRecord copyWith({
    String? id,
    String? ownerId,
    String? workspaceId,
    Object? itemId = _Copy.unchanged,
    Object? revisionId = _Copy.unchanged,
    String? question,
    List<String>? permittedSources,
    String? collectedAt,
    Object? freshUntil = _Copy.unchanged,
    List<Map<String, dynamic>>? evidence,
    List<String>? conflicts,
    List<String>? observations,
    List<String>? inferences,
    String? uncertainty,
    String? recommendation,
    String? stopReason,
  }) => ResearchRecord(
    id: id ?? this.id,
    ownerId: ownerId ?? this.ownerId,
    workspaceId: workspaceId ?? this.workspaceId,
    itemId: itemId == _Copy.unchanged ? this.itemId : itemId as String?,
    revisionId: revisionId == _Copy.unchanged
        ? this.revisionId
        : revisionId as String?,
    question: question ?? this.question,
    permittedSources: permittedSources ?? this.permittedSources,
    collectedAt: collectedAt ?? this.collectedAt,
    freshUntil: freshUntil == _Copy.unchanged
        ? this.freshUntil
        : freshUntil as String?,
    evidence: evidence ?? this.evidence,
    conflicts: conflicts ?? this.conflicts,
    observations: observations ?? this.observations,
    inferences: inferences ?? this.inferences,
    uncertainty: uncertainty ?? this.uncertainty,
    recommendation: recommendation ?? this.recommendation,
    stopReason: stopReason ?? this.stopReason,
  );
}

final class PerformanceObservation {
  PerformanceObservation({
    required this.id,
    this.ownerId = '',
    required this.workspaceId,
    required this.itemId,
    required this.channel,
    this.accountRef,
    this.publishedAt,
    this.publicationProvenance,
    this.observedAt = '',
    this.source = '',
    required this.metric,
    required this.unit,
    this.metricValue,
    this.observationAgeSec,
    this.uncertainty = '',
    this.nextExperiment = '',
  });

  final String id;
  final String ownerId;
  final String workspaceId;
  final String itemId;
  final String channel;
  final String? accountRef;
  final String? publishedAt;
  final String? publicationProvenance;
  final String observedAt;
  final String source;
  final String metric;
  final String unit;
  final num? metricValue;
  final int? observationAgeSec;
  final String uncertainty;
  final String nextExperiment;

  factory PerformanceObservation.fromJson(Map<String, dynamic> json) =>
      PerformanceObservation(
        id: json['id'] as String,
        ownerId: json['ownerId'] as String? ?? '',
        workspaceId: json['workspaceId'] as String,
        itemId: json['itemId'] as String,
        channel: json['channel'] as String,
        accountRef: json['accountRef'] as String?,
        publishedAt: json['publishedAt'] as String?,
        publicationProvenance: json['publicationProvenance'] as String?,
        observedAt: json['observedAt'] as String? ?? '',
        source: json['source'] as String? ?? '',
        metric: json['metric'] as String,
        unit: json['unit'] as String,
        metricValue: json['metricValue'] as num?,
        observationAgeSec: json['observationAgeSec'] as int?,
        uncertainty: json['uncertainty'] as String? ?? '',
        nextExperiment: json['nextExperiment'] as String? ?? '',
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'ownerId': ownerId,
    'workspaceId': workspaceId,
    'itemId': itemId,
    'channel': channel,
    'accountRef': accountRef,
    'publishedAt': publishedAt,
    'publicationProvenance': publicationProvenance,
    'observedAt': observedAt,
    'source': source,
    'metric': metric,
    'unit': unit,
    'metricValue': metricValue,
    'observationAgeSec': observationAgeSec,
    'uncertainty': uncertainty,
    'nextExperiment': nextExperiment,
  };

  PerformanceObservation copyWith({
    String? id,
    String? ownerId,
    String? workspaceId,
    String? itemId,
    String? channel,
    Object? accountRef = _Copy.unchanged,
    Object? publishedAt = _Copy.unchanged,
    Object? publicationProvenance = _Copy.unchanged,
    String? observedAt,
    String? source,
    String? metric,
    String? unit,
    Object? metricValue = _Copy.unchanged,
    Object? observationAgeSec = _Copy.unchanged,
    String? uncertainty,
    String? nextExperiment,
  }) => PerformanceObservation(
    id: id ?? this.id,
    ownerId: ownerId ?? this.ownerId,
    workspaceId: workspaceId ?? this.workspaceId,
    itemId: itemId ?? this.itemId,
    channel: channel ?? this.channel,
    accountRef: accountRef == _Copy.unchanged
        ? this.accountRef
        : accountRef as String?,
    publishedAt: publishedAt == _Copy.unchanged
        ? this.publishedAt
        : publishedAt as String?,
    publicationProvenance: publicationProvenance == _Copy.unchanged
        ? this.publicationProvenance
        : publicationProvenance as String?,
    observedAt: observedAt ?? this.observedAt,
    source: source ?? this.source,
    metric: metric ?? this.metric,
    unit: unit ?? this.unit,
    metricValue: metricValue == _Copy.unchanged
        ? this.metricValue
        : metricValue as num?,
    observationAgeSec: observationAgeSec == _Copy.unchanged
        ? this.observationAgeSec
        : observationAgeSec as int?,
    uncertainty: uncertainty ?? this.uncertainty,
    nextExperiment: nextExperiment ?? this.nextExperiment,
  );
}

typedef PhoneApprovalTarget = ({
  String? itemId,
  String? revisionId,
  String? approvalFingerprint,
  bool isAmbiguous,
});

abstract final class WorkspaceContractCompat {
  static final _plainSegment = RegExp(r'^[a-z0-9_-]{1,100}$');
  static final _reservedName = RegExp(
    r'^(con|prn|aux|nul|conin\$|conout\$|com[0-9¹²³]|lpt[0-9¹²³])(?:\.|$)',
    caseSensitive: false,
  );

  static String safeSegment(String raw) =>
      _plainSegment.firstMatch(raw)?.end == raw.length &&
          !_reservedName.hasMatch(raw)
      ? raw
      : '~${_digest(raw)}';

  static String itemOutputDir(String workspaceOutputRoot, String itemId) {
    final sep = Platform.pathSeparator;
    final root = _nativePath(workspaceOutputRoot);
    return '$root${root.endsWith(sep) ? '' : sep}items$sep${safeSegment(itemId)}';
  }

  static String _nativePath(String path) =>
      Platform.isWindows ? path.replaceAll('/', Platform.pathSeparator) : path;

  static String canonicalAssetPath(String path) {
    final normalized = path.replaceAll('\\', '/');
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }

  /// Paths below the trusted output root may not redirect through links.
  static bool isCanonicalItemPath(
    String workspaceOutputRoot,
    String itemId,
    String candidatePath,
  ) {
    if (workspaceOutputRoot.isEmpty ||
        candidatePath.isEmpty ||
        (!Platform.isWindows && candidatePath.contains('\\'))) {
      return false;
    }
    final sep = Platform.pathSeparator;
    final requested = _nativePath(candidatePath);
    final parts = requested.split(sep);
    if (parts.any((part) => part == '.' || part == '..')) return false;

    final root = _nativePath(Directory(workspaceOutputRoot).absolute.path);
    final base = itemOutputDir(root, itemId);
    final candidate = File(requested).absolute.path;
    String compare(String path) =>
        Platform.isWindows ? path.toLowerCase() : path;
    if (compare(candidate) != compare(base) &&
        !compare(candidate).startsWith('${compare(base)}$sep')) {
      return false;
    }
    final relative = candidate.substring(
      root.endsWith(sep) ? root.length : root.length + 1,
    );
    final suffix = relative.split(sep);
    if (suffix.any(
      (part) =>
          part.isEmpty ||
          part.endsWith('.') ||
          part.endsWith(' ') ||
          part.contains(RegExp(r'[<>:"|?*\x00-\x1f]')) ||
          _reservedName.hasMatch(part),
    )) {
      return false;
    }
    var current = root.endsWith(sep)
        ? root.substring(0, root.length - 1)
        : root;
    try {
      if (FileSystemEntity.typeSync(root) == FileSystemEntityType.file) {
        return false;
      }
      final realRoot = Directory(root).existsSync()
          ? Directory(root).resolveSymbolicLinksSync()
          : null;
      var expected = realRoot;
      for (final (index, part) in suffix.indexed) {
        current = '$current$sep$part';
        final type = FileSystemEntity.typeSync(current, followLinks: false);
        if (type == FileSystemEntityType.notFound) return true;
        if (type == FileSystemEntityType.link) return false;
        if (type != FileSystemEntityType.directory &&
            index != suffix.length - 1) {
          return false;
        }
        if (expected != null) {
          expected = expected.endsWith(sep)
              ? '$expected$part'
              : '$expected$sep$part';
          if (compare(File(current).resolveSymbolicLinksSync()) !=
              compare(expected)) {
            return false;
          }
        }
      }
      return true;
    } on FileSystemException {
      return false;
    }
  }

  static PhoneApprovalTarget parseLegacyPhoneApproval(
    Map<String, dynamic> payload,
  ) {
    final itemId = _nonBlank(payload['itemId']);
    final revisionId = _nonBlank(payload['revisionId']);
    final fingerprint = _nonBlank(payload['approvalFingerprint']);
    return (
      itemId: itemId,
      revisionId: revisionId,
      approvalFingerprint: fingerprint,
      isAmbiguous: itemId == null || revisionId == null || fingerprint == null,
    );
  }
}
