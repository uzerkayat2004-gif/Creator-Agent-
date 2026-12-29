import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../data/workspace.dart';
import '../../data/workspace_contracts.dart';
import '../account_broker.dart';
import '../social_account_store.dart';
import '../social_accounts.dart';
import 'research_account_grant.dart';
import 'research_contracts.dart';
import 'research_dispatch.dart';

/// The existing "Allow local metrics" permission is for platform-wide totals,
/// never a signed-in account. Only the owning device's broker can validate it.
final class _LocalTotalsGrant implements ResearchGrant {
  _LocalTotalsGrant(
    this.access,
    this.binding,
    this.platform,
    this.channelEpoch,
  );

  final AccountGrant access;
  final ConnectionBinding binding;
  @override
  final ResearchPlatform platform;
  @override
  final int channelEpoch;
  @override
  int get bindingEpoch => 0;
  @override
  String get workspaceId => binding.workspaceId;
  @override
  String get connectionId => binding.id;
  @override
  String get externalAccountId => binding.externalAccountId;
  @override
  String get destinationId => binding.channelId;
  @override
  int get revocationGeneration => binding.revocationGeneration;
}

const _saved =
    'Saved on this device. No approved private dashboard route; '
    'these are not live or freshly authenticated metrics.';
const _importHint =
    'In project Accounts, open Saved stats to import date,count CSV.';

/// Owner-only writes. Nothing in the tool catalog can import or grant access.
final class OwnerRecords {
  OwnerRecords(this.workspace, this.store, this.broker, this.clock);

  final Workspace workspace;
  final SocialAccountStore store;
  final AccountBroker? broker;
  final DateTime Function() clock;

  bool hasBinding(String project, String provider) => store
      .bindingsForWorkspace(project, provider: provider, activeOnly: false)
      .isNotEmpty;

  ResearchGrant? authorize(String project, String provider, {String? taskId}) {
    final platform = ResearchPlatform.tryParse(provider);
    if (platform == null || platform == ResearchPlatform.web) return null;
    final account = store.authorizePrivateRead(
      identity: IdentityKind.platformConnection,
      actor: AccountActor.workspaceManager,
      requestDeviceId: store.deviceId,
      workspaceId: project,
      provider: provider,
      operation: AccountOperation.analytics,
      taskId: taskId,
    );
    final local = broker;
    if (account != null) return ResearchAccountGrant.fromAnalytics(account);
    if (local == null ||
        !local.localRecordsOnly ||
        hasBinding(project, provider)) {
      return null;
    }
    final access = local.authorize(
      identity: IdentityKind.platformConnection,
      actor: AccountActor.workspaceManager,
      requestDeviceId: local.deviceId,
      workspaceId: project,
      provider: provider,
      operation: AccountOperation.analytics,
    );
    final binding = access?.localAnalyticsBinding(local);
    return binding == null
        ? null
        : _LocalTotalsGrant(access!, binding, platform, store.readEpoch);
  }

  bool permits(ResearchGrant grant, ResearchRequest request) =>
      request.operation == ResearchOperation.accountMetrics &&
      request.origin != ResearchOrigin.scheduled &&
      (request.caller.isOwner ||
          request.caller.roleId == 'project-manager' &&
              request.caller.projectId == grant.workspaceId) &&
      (request.caller.projectId == null ||
          request.caller.projectId == grant.workspaceId) &&
      request.platform == grant.platform &&
      request.projectId == grant.workspaceId &&
      (request.destinationId == null ||
          request.destinationId == grant.destinationId) &&
      (grant is! ResearchAccountGrant || grant.taskId == request.itemId) &&
      current(grant);

  bool current(ResearchGrant grant) {
    final project = workspace.find(grant.workspaceId);
    if (project == null || project['closed'] == true) return false;
    if (grant is ResearchAccountGrant) {
      return grant.isCurrentIn(store) &&
          store.bindings.any(
            (b) =>
                b.id == grant.bindingId &&
                b.policyVersion ==
                    WorkspacePolicy.fromLegacyProject(project).policyVersion,
          );
    }
    final local = broker;
    return grant is _LocalTotalsGrant &&
        local != null &&
        grant.channelEpoch == store.readEpoch &&
        !hasBinding(grant.workspaceId, grant.platform.name) &&
        identical(grant.access.localAnalyticsBinding(local), grant.binding);
  }

  String _scope(ResearchGrant grant) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            store.ownerId,
            store.deviceId,
            grant.workspaceId,
            grant.platform.name,
            grant.connectionId,
            grant.externalAccountId,
            grant.destinationId,
            grant.revocationGeneration,
            if (grant is ResearchAccountGrant) grant.bindingId,
            if (grant is _LocalTotalsGrant) grant.binding.createdAt,
          ]),
        ),
      )
      .toString();

  String unitFor(ResearchGrant grant) => switch (grant.platform) {
    ResearchPlatform.x || ResearchPlatform.linkedin => 'impressions',
    _ => 'views',
  };

  /// Import one daily observation per day. The grant, not the CSV, names the
  /// project and destination. Reject the whole paste on any malformed row.
  int importDaily(ResearchGrant grant, String csv) {
    if (!current(grant)) throw StateError('Select the account again.');
    if (csv.length > 64000) throw const FormatException('Paste up to 64 KB.');
    final today = workspace.creatorLocal(clock());
    final points = <String, int?>{};
    for (final line in const LineSplitter().convert(csv.trim())) {
      if (line.trim().isEmpty) continue;
      final fields = line.split(',').map((v) => v.trim()).toList();
      if (points.isEmpty && fields.join(',').toLowerCase() == 'date,count') {
        continue;
      }
      final date = DateTime.tryParse(fields.first);
      if (fields.length != 2 ||
          date == null ||
          day(date) != fields.first ||
          date.isAfter(today) ||
          points.containsKey(fields.first)) {
        throw const FormatException(
          'Use one YYYY-MM-DD,count per day, through today.',
        );
      }
      final value = int.tryParse(fields.last, radix: 10);
      if (fields.last.isNotEmpty && (value == null || value < 0)) {
        throw const FormatException(
          'Use a whole count or leave it blank if unknown.',
        );
      }
      points[fields.first] = value;
    }
    if (points.isEmpty) throw const FormatException('Paste at least one day.');
    final scope = _scope(grant);
    final rows = workspace.performance;
    if (!current(grant)) throw StateError('Select the account again.');
    rows.removeWhere(
      (r) =>
          r['accountRef'] == scope &&
          (r['source'] == 'owner_import' || r['source'] == 'saved_day') &&
          points.containsKey(r['itemId']),
    );
    for (final point in points.entries) {
      rows.add(
        PerformanceObservation(
          id: id(),
          ownerId: store.ownerId,
          workspaceId: grant.workspaceId,
          itemId: point.key,
          channel: socialProviderName(grant.platform.name),
          accountRef: scope,
          observedAt: DateTime.parse(point.key).toIso8601String(),
          source: 'owner_import',
          metric: unitFor(grant),
          unit: unitFor(grant),
          metricValue: point.value,
        ).toJson(),
      );
    }
    workspace.save();
    return points.length;
  }

  /// A channel-only legacy record has no account identity. The owner must
  /// select the exact observation; another save for that day cannot inherit it.
  List<Data> savedDays(ResearchGrant grant) {
    if (grant is! ResearchAccountGrant || !current(grant)) return [];
    return [
      for (final row in workspace.rows('metrics'))
        if (_usable(row, grant)) Map<String, dynamic>.from(row),
    ];
  }

  bool _usable(Data row, ResearchGrant grant) =>
      row['channel'] == socialProviderName(grant.platform.name) &&
      const {
        'manual',
        'manual_entry',
        'screenshot',
        'csv_import',
      }.contains(row['source']) &&
      row['day'] is String &&
      row['count'] is int &&
      (row['count'] as int) >= 0 &&
      !workspace.carriesForgotten(row);

  String _reference(Data row) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            row['channel'],
            row['day'],
            row['source'],
            row['count'],
            row['rounded'],
          ]),
        ),
      )
      .toString();

  void attachDay(ResearchGrant grant, Data selected) {
    final key = _reference(selected);
    if (!savedDays(grant).any((r) => _reference(r) == key)) {
      throw StateError('The record or account changed. Select it again.');
    }
    final scope = _scope(grant);
    workspace.performance.removeWhere(
      (r) => r['accountRef'] == scope && r['itemId'] == selected['day'],
    );
    workspace.performance.add({
      'accountRef': scope,
      'workspaceId': grant.workspaceId,
      'ownerId': store.ownerId,
      'itemId': selected['day'],
      'source': 'saved_day',
      'reference': key,
    });
    workspace.save();
  }

  Iterable<({String day, int? value, String source})> _read(
    ResearchGrant grant,
  ) sync* {
    final scope = _scope(grant);
    final selected = <String, String>{};
    final imported = <String>{};
    for (final row in workspace.performance) {
      if (row['accountRef'] != scope ||
          row['workspaceId'] != grant.workspaceId ||
          row['ownerId'] != store.ownerId ||
          workspace.carriesForgotten(row)) {
        continue;
      }
      final date = row['itemId'];
      if (date is! String) continue;
      if (row['source'] == 'saved_day' && row['reference'] is String) {
        selected[date] = row['reference'] as String;
      } else if (row['source'] == 'owner_import' &&
          row['channel'] == socialProviderName(grant.platform.name) &&
          row['metric'] == unitFor(grant) &&
          row['unit'] == unitFor(grant)) {
        final count = row['metricValue'];
        if (count != null && (count is! int || count < 0)) continue;
        imported.add(date);
        yield (day: date, value: count as int?, source: 'owner_import');
      }
    }
    for (final row in workspace.rows('metrics')) {
      if (!_usable(row, grant) || imported.contains(row['day'])) continue;
      final date = row['day'] as String;
      if (grant is! _LocalTotalsGrant && selected[date] != _reference(row)) {
        continue;
      }
      yield (
        day: date,
        value: row['count'] as int,
        source: row['source'] as String,
      );
    }
  }
}

/// A read-only adapter. No browser, HTTP client or provider fallback.
final class OwnerRecordsSource implements ResearchSource {
  OwnerRecordsSource(this.records);
  final OwnerRecords records;

  @override
  ResearchProvider get provider => ResearchProvider.ownerRecords;

  @override
  Future<ResearchResponse> fetch(ResearchRequest request) async {
    final grant = request.grant;
    if (grant == null || !records.permits(grant, request)) {
      return ResearchResponse(
        operationId: request.operationId,
        platform: request.platform,
        operation: request.operation,
        provider: provider,
        status: ResearchStatus.denied,
        reason: 'Choose a verified account for this project.',
      );
    }
    final now = records.workspace.creatorLocal(records.clock());
    final since = request.need.filters.publishedAfter;
    final unit = records.unitFor(grant);
    final evidence = <ResearchEvidence>[];
    for (final row in records._read(grant)) {
      final at = DateTime.tryParse(row.day);
      if (at == null ||
          day(at) != row.day ||
          at.isAfter(now) ||
          since != null && at.isBefore(since)) {
        continue;
      }
      evidence.add(
        ResearchEvidence(
          provider: provider,
          platform: request.platform,
          kind: ContentKind.account,
          canonicalId: 'daily-${row.day}',
          observedAt: at,
          metrics: [EvidenceMetric(unit, row.value)],
          missing: [if (row.value == null) unit],
          provenance: {'source': row.source, 'access': 'saved_only'},
        ),
      );
    }
    evidence.sort((a, b) => b.observedAt.compareTo(a.observedAt));
    final truncated = evidence.length > request.need.filters.limit;
    return ResearchResponse(
      operationId: request.operationId,
      platform: request.platform,
      operation: request.operation,
      provider: provider,
      status: evidence.isEmpty
          ? ResearchStatus.empty
          : truncated
          ? ResearchStatus.partial
          : ResearchStatus.ok,
      evidence: evidence.take(request.need.filters.limit).toList(),
      reason: _saved,
      nextAction: _importHint,
      retrievedAt: evidence.firstOrNull?.observedAt,
    );
  }
}
