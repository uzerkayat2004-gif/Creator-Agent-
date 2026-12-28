import '../account_broker.dart';
import '../social_account_store.dart';
import 'research_contracts.dart';

final class ResearchAccountGrant implements ResearchGrant {
  const ResearchAccountGrant._(this._account, this.platform);

  static ResearchAccountGrant? fromAnalytics(SocialAccountGrant grant) {
    final platform = ResearchPlatform.tryParse(grant.provider);
    return grant.operation == AccountOperation.analytics && platform != null
        ? ResearchAccountGrant._(grant, platform)
        : null;
  }

  final SocialAccountGrant _account;

  String get bindingId => _account.bindingId;
  String? get taskId => _account.taskId;

  @override
  final ResearchPlatform platform;
  @override
  String get connectionId => _account.connectionId;
  @override
  String get externalAccountId => _account.externalAccountId;
  @override
  String get workspaceId => _account.workspaceId;
  @override
  String get destinationId => _account.destinationId;
  @override
  int get revocationGeneration => _account.revocationGeneration;
  @override
  int get channelEpoch => _account.channelEpoch;
  @override
  int get bindingEpoch => _account.bindingEpoch;

  bool isCurrentIn(SocialAccountStore store) => store.isGrantCurrent(_account);
}
