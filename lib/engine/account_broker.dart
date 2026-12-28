import '../data/workspace_contracts.dart';

enum IdentityKind { aiSubscription, platformConnection, browserSession }

enum AccountOperation { read, analytics, upload, publish, reply, edit, contact, delete }

enum AccountActor { workspaceManager, researcher, worker, phone, delegated, mainChat }

typedef AccountMetrics = List<ResearchMetric> Function(
  ConnectionBinding binding,
  int days,
);

enum MetricFormat { shortVideo, longVideo, post, liveStream, channel }
enum MetricUnit { views, impressions, seconds, engagements }

final class ResearchMetric {
  const ResearchMetric({
    required this.itemId,
    required this.format,
    required this.unit,
    required this.publishedAt,
    required this.observedAt,
    required this.value,
  });

  final String itemId;
  final MetricFormat format;
  final MetricUnit unit;
  final DateTime publishedAt;
  final DateTime observedAt;
  final num? value;
}

final class AccountGrant {
  const AccountGrant._(this._broker, this._binding, this.operation);

  final AccountBroker _broker;
  final ConnectionBinding _binding;
  final AccountOperation operation;

  ConnectionBinding? localAnalyticsBinding(AccountBroker broker) =>
      operation == AccountOperation.analytics && broker.localRecordsOnly &&
      broker.isCurrent(this) ? _binding : null;
}

final class _Connection {
  _Connection(ConnectionBinding binding)
    : account = binding.externalAccountId,
      provider = binding.provider,
      generation = binding.revocationGeneration;
  final String account;
  final String provider;
  int generation;
  bool available = true;
}

/// This instance lives on the owning device. Bindings are owner-verified
/// metadata, not credentials; connector implementations keep credentials.
final class AccountBroker {
  AccountBroker({
    required this.ownerId,
    required this.deviceId,
    this.metrics,
    this.localRecordsOnly = false,
    this.localPermissionCurrent,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  final String ownerId;
  final String deviceId;
  final AccountMetrics? metrics;
  final bool localRecordsOnly;
  final bool Function(ConnectionBinding binding)? localPermissionCurrent;
  final DateTime Function() _now;
  final _connections = <String, _Connection>{};
  final _bindings = <(String, String, String), ConnectionBinding>{};
  final _channels = <String, String>{};
  final _selectedConnections = <String, String>{};

  void bind(ConnectionBinding binding) {
    if (binding.ownerId != ownerId ||
        [ownerId, deviceId, binding.id, binding.externalAccountId,
          binding.provider, binding.channelId, binding.workspaceId, binding.purpose]
            .any((value) => value.trim().isEmpty)) {
      throw ArgumentError('A verified owner, account, channel and purpose are required.');
    }
    final connection = _connections.putIfAbsent(binding.id, () => _Connection(binding));
    if (connection.account != binding.externalAccountId ||
        connection.provider != binding.provider ||
        connection.generation != binding.revocationGeneration) {
      throw StateError('The verified connection does not match.');
    }
    _bindings[(binding.id, binding.workspaceId, binding.channelId)] = binding.copyWith();
    _channels.putIfAbsent(binding.workspaceId, () => binding.channelId);
    _selectedConnections.putIfAbsent(binding.workspaceId, () => binding.id);
  }

  void disconnectWorkspace(String connectionId, String workspaceId) {
    _bindings.removeWhere((key, _) => key.$1 == connectionId && key.$2 == workspaceId);
    // A local connection is a per-workspace selection. After disconnect,
    // the same workspace can select a different provider without restarting.
    // Keep real connector identities and their revocation generations intact.
    if (localRecordsOnly && !_bindings.keys.any((key) => key.$1 == connectionId)) {
      _connections.remove(connectionId);
    }
    if (_selectedConnections[workspaceId] == connectionId) {
      _selectedConnections.remove(workspaceId);
      _channels.remove(workspaceId);
    }
  }

  void signOutConnection(String connectionId) => _invalidate(connectionId);

  void expireConnection(String connectionId) => _invalidate(connectionId);

  void _invalidate(String connectionId) {
    final connection = _connections[connectionId];
    if (connection == null) return;
    connection.available = false;
    connection.generation++;
    _bindings.updateAll((key, binding) => key.$1 == connectionId
        ? binding.copyWith(revocationGeneration: connection.generation)
        : binding);
  }

  /// Invoked only after the connector re-verifies the same external account.
  void reauthenticate(String connectionId) {
    _connections[connectionId]?.available = true;
  }

  /// A channel change never widens the set of bindings. Even if the owner
  /// switches back, new grants must be issued.
  void switchChannel(String workspaceId, String newChannelId) {
    if (_channels[workspaceId] == newChannelId) return;
    _channels[workspaceId] = newChannelId;
    _bindings.updateAll((key, binding) => key.$2 == workspaceId ? binding.copyWith() : binding);
  }

  AccountGrant? authorize({
    required IdentityKind identity,
    required AccountActor actor,
    required String requestDeviceId,
    required String workspaceId,
    required AccountOperation operation,
    String? provider,
    String? connectionId,
  }) {
    if (identity != IdentityKind.platformConnection ||
        actor != AccountActor.workspaceManager ||
        requestDeviceId != deviceId) {
      return null;
    }
    final candidates = _bindings.values.where((binding) =>
        binding.workspaceId == workspaceId &&
        (provider == null || binding.provider == provider) &&
        (connectionId == null || binding.id == connectionId) &&
        _permits(binding, operation));
    return candidates.length == 1 ? AccountGrant._(this, candidates.single, operation) : null;
  }

  bool _permits(ConnectionBinding binding, AccountOperation operation) {
    final connection = _connections[binding.id];
    return connection != null && connection.available &&
        connection.generation == binding.revocationGeneration &&
        _selectedConnections[binding.workspaceId] == binding.id &&
        _channels[binding.workspaceId] == binding.channelId &&
        binding.allowsOperation(operation.name, now: _now()) &&
        (localPermissionCurrent?.call(binding) ?? true);
  }

  bool isCurrent(AccountGrant grant) {
    final binding = grant._binding;
    return identical(grant._broker, this) &&
        identical(_bindings[(binding.id, binding.workspaceId, binding.channelId)], binding) &&
        _permits(binding, grant.operation);
  }

  List<Map<String, Object?>>? projectMetricsForResearch(
    AccountGrant grant, {
    int days = 7,
  }) {
    final read = metrics;
    if (grant.operation != AccountOperation.analytics || !isCurrent(grant) || read == null) return null;
    final rows = read(grant._binding, days);
    if (!isCurrent(grant)) return null;
    final pseudonyms = <String, int>{};
    final now = _now();
    return [
      for (final row in rows)
        {
          'item': 'item-${pseudonyms.putIfAbsent(row.itemId, () => pseudonyms.length + 1)}',
          'format': row.format.name,
          'ageDays': now.difference(row.publishedAt).inDays.clamp(0, 365000),
          'metric': row.value?.isFinite == true ? row.value : null,
          'units': row.unit.name,
          'observedAt': row.observedAt.toUtc().toIso8601String(),
          'missingData': row.value?.isFinite != true,
        },
    ];
  }

  static bool anonymousBrowser({
    required bool fromAgent,
    required String role,
    required bool requested,
  }) => fromAgent || role.toLowerCase() == 'researcher' || requested;
}
