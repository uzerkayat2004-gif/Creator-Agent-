typedef EvidenceMap = Map<String, dynamic>;

class EvidenceRecord {
  const EvidenceRecord({
    required this.id,
    required this.status,
    required this.title,
    required this.workspaceId,
    this.canonicalUrl,
    this.platform,
    this.platformId,
    this.excerpt,
    this.supportedClaim,
    this.provider,
    this.collectionMethod,
    this.queryDate,
    this.createdAt,
    this.attribution,
    this.confidenceLimits,
    this.sampleSize,
    this.missingFields = const [],
    this.itemId,
    this.revisionId,
    this.reportId,
    this.lineage = const {},
    this.legacyStatus,
    this.reviewedByOwner = false,
    this.conflicts = const [],
    this.transcriptIncomplete = false,
  });

  final String id;
  final String status;
  final String title;
  final String workspaceId;
  final String? canonicalUrl;
  final String? platform;
  final String? platformId;
  final String? excerpt;
  final String? supportedClaim;
  final String? provider;
  final String? collectionMethod;
  final DateTime? queryDate;
  final DateTime? createdAt;
  final String? attribution;
  final String? confidenceLimits;
  final int? sampleSize;
  final List<String> missingFields;
  final String? itemId;
  final String? revisionId;
  final String? reportId;
  final EvidenceMap lineage;
  final String? legacyStatus;
  final bool reviewedByOwner;
  final List<String> conflicts;
  final bool transcriptIncomplete;

  bool get isLinked => itemId != null && itemId!.isNotEmpty;
  bool get isOwnerChecked => status == 'checked' && reviewedByOwner;
  String get linkLabel => isLinked ? 'Linked to item' : 'Not linked to an item';

  factory EvidenceRecord.fromJson(
    EvidenceMap json, {
    required String workspaceId,
  }) {
    DateTime? date(Object? value) =>
        value is String ? DateTime.tryParse(value) : null;
    final rawStatus = (json['status'] ?? 'unverified').toString();
    final expiresAt = date(json['expiresAt'] ?? json['freshUntil']);
    final lineage = Map<String, dynamic>.from(
      json['lineage'] as Map? ?? const {},
    );
    final reused = lineage['reusedFrom'] != null ||
        lineage['sourceOf'] != null ||
        json['reused'] == true;
    final status = expiresAt != null && !expiresAt.isAfter(DateTime.now())
        ? 'expired'
        : reused && rawStatus == 'unverified'
        ? 'reused'
        : rawStatus == 'verified' && json['reviewedByOwner'] == true
        ? 'checked'
        : rawStatus;
    return EvidenceRecord(
      id: (json['id'] ?? json['assignmentId'] ?? json['url'] ?? '').toString(),
      status: status,
      legacyStatus: rawStatus == status ? null : rawStatus,
      title: (json['title'] ?? json['question'] ?? 'Untitled evidence').toString(),
      workspaceId: (json['workspaceId'] ?? workspaceId).toString(),
      canonicalUrl: (json['canonicalUrl'] ?? json['url'])?.toString(),
      platform: json['platform']?.toString(),
      platformId: json['platformId']?.toString(),
      excerpt:
          (json['excerpt'] ?? json['summary'] ?? json['note'] ?? json['text'])
              ?.toString(),
      supportedClaim:
          (json['supportedClaim'] ?? json['claim'] ?? json['recommendation'])
              ?.toString(),
      provider: json['provider']?.toString(),
      collectionMethod: json['collectionMethod']?.toString(),
      queryDate: date(json['queryDate'] ?? json['collectedAt']),
      createdAt: date(json['createdAt'] ?? json['at']),
      attribution: json['attribution']?.toString(),
      confidenceLimits: (json['confidenceLimits'] ??
              json['confidence'] ??
              json['uncertainty'])
          ?.toString(),
      sampleSize: json['sampleSize'] is int ? json['sampleSize'] as int : null,
      missingFields: (json['missingFields'] as List? ?? const [])
          .map((value) => value.toString())
          .toList(growable: false),
      itemId: json['itemId']?.toString(),
      revisionId: (json['revisionId'] ?? json['baseVersion'])?.toString(),
      reportId: (json['reportId'] ?? json['assignmentId'])?.toString(),
      lineage: lineage,
      reviewedByOwner: json['reviewedByOwner'] == true,
      conflicts: (json['conflicts'] as List? ?? const [])
          .map((value) => value.toString())
          .toList(growable: false),
      transcriptIncomplete: json['transcriptIncomplete'] == true,
    );
  }

  EvidenceMap toJson() => {
    'id': id,
    'status': status,
    'title': title,
    'canonicalUrl': canonicalUrl,
    'platform': platform,
    'platformId': platformId,
    'excerpt': excerpt,
    'supportedClaim': supportedClaim,
    'provider': provider,
    'collectionMethod': collectionMethod,
    'queryDate': queryDate?.toIso8601String(),
    'createdAt': createdAt?.toIso8601String(),
    'attribution': attribution,
    'confidenceLimits': confidenceLimits,
    'sampleSize': sampleSize,
    'missingFields': missingFields,
    'workspaceId': workspaceId,
    'itemId': itemId,
    'revisionId': revisionId,
    'reportId': reportId,
    'lineage': lineage,
    'reviewedByOwner': reviewedByOwner,
    'conflicts': conflicts,
    'transcriptIncomplete': transcriptIncomplete,
    if (legacyStatus != null) 'legacyStatus': legacyStatus,
  };
}
