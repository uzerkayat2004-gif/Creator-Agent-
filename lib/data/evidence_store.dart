part of 'workspace.dart';

extension WorkspaceEvidence on Workspace {
  List<EvidenceRecord> evidenceRecords({
    required String workspaceId,
    String? itemId,
    String? revisionId,
    bool includeProjectLevel = true,
    bool includeAllItems = false,
  }) {
    final project = find(workspaceId);
    if (project == null || project['closed'] == true) return const [];
    final records = <Data>[];
    if (includeProjectLevel) {
      records.addAll(
        (project['sources'] as List? ?? const []).whereType<Map>().map(
          (row) => Map<String, dynamic>.from(row),
        ),
      );
    }
    if (itemId != null) {
      final item = contentItem(itemId);
      if (item == null || item.workspaceId != workspaceId || item.archived) {
        return const [];
      }
      bool onRevision(Data row) =>
          row['revisionId'] == null
              ? revisionId == null || item.currentRevisionId == revisionId
              : row['revisionId'] == (revisionId ?? item.currentRevisionId);
      records.addAll(
        item.sourceRefs
            .where(onRevision)
            .map(
              (row) => {
                ...Map<String, dynamic>.from(row),
                'workspaceId': workspaceId,
                'itemId': item.id,
                'revisionId': row['revisionId'] ?? item.currentRevisionId,
              },
            ),
      );
      records.addAll(
        item.evidence
            .where(onRevision)
            .map(
              (row) => {
                ...Map<String, dynamic>.from(row),
                'workspaceId': workspaceId,
                'itemId': item.id,
                'revisionId': row['revisionId'] ?? item.currentRevisionId,
              },
            ),
      );
    }
    for (final report in rows('researchRecords').where((row) {
        if (row['workspaceId'] != workspaceId) return false;
        if (itemId != null && row['itemId'] != itemId) return false;
        if (itemId == null && !includeAllItems && row['itemId'] != null) {
          return false;
        }
        if (revisionId != null && row['revisionId'] != revisionId) return false;
        return true;
      })) {
      final nested = (report['evidence'] as List? ?? const [])
          .whereType<Map>()
          .map((evidence) => {
            ...Map<String, dynamic>.from(evidence),
            'workspaceId': workspaceId,
            'itemId': report['itemId'],
            'revisionId': report['revisionId'],
            'reportId': report['id'],
            'status': 'unverified',
            'title': evidence['title'] ?? report['question'] ?? 'Research finding',
          });
      records.add({
        ...report,
        'title': report['question'] ?? 'Research report',
        'status': report['status'] ?? 'unverified',
        'expiresAt': report['freshUntil'],
        'excerpt': [
          ...(report['observations'] as List? ?? const []),
          ...(report['inferences'] as List? ?? const []),
        ].join('\n'),
        'supportedClaim': report['recommendation'],
        'confidenceLimits': report['uncertainty'],
        'createdAt': report['collectedAt'],
        'reportId': report['id'],
      });
      records.addAll(nested);
    }
    final seenContent = <String>{};
    final seenLineage = <String>{};
    final contentIndexes = <String, int>{};
    final result = <EvidenceRecord>[];
    for (final row in records) {
      if (carriesForgotten(row) ||
          row['private'] == true ||
          row['excluded'] == true) {
        continue;
      }
      final record = EvidenceRecord.fromJson(row, workspaceId: workspaceId);
      final canonical = record.canonicalUrl == null
          ? null
          : normalizePublicLink(record.canonicalUrl!)?.canonicalUrl;
      final contentKey = record.platformId == null
          ? canonical ?? record.canonicalUrl ?? record.id
          : '${record.platform}:${record.platformId}';
      final lineageKey =
          record.lineage['reusedFrom'] ?? record.lineage['sourceOf'];
      if (contentKey.isNotEmpty && !seenContent.add(contentKey)) {
        final index = contentIndexes[contentKey];
        if (index != null) {
          final existing = result[index];
          final conflicts = {
            ...existing.conflicts,
            ...record.conflicts,
          }.toList();
          if (record.status == 'reused' ||
              conflicts.length != existing.conflicts.length ||
              record.transcriptIncomplete && !existing.transcriptIncomplete) {
            result[index] = EvidenceRecord.fromJson(
              {
                ...existing.toJson(),
                'status': record.status == 'reused'
                    ? 'unverified'
                    : existing.status,
                'lineage': {
                  ...existing.lineage,
                  ...record.lineage,
                },
                'conflicts': conflicts,
                'transcriptIncomplete':
                    existing.transcriptIncomplete || record.transcriptIncomplete,
              },
              workspaceId: workspaceId,
            );
          }
        }
        continue;
      }
      if (lineageKey != null && !seenLineage.add(lineageKey.toString())) {
        continue;
      }
      if (contentKey.isNotEmpty) contentIndexes[contentKey] = result.length;
      result.add(record);
    }
    return result;
  }

  List<EvidenceRecord> projectEvidence(Data project) {
    final item = workingRecord(project);
    return evidenceRecords(
      workspaceId: project['id'].toString(),
      itemId: item?['id']?.toString(),
      revisionId: item?['currentRevisionId']?.toString(),
    );
  }
}
