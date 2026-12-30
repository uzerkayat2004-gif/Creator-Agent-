import 'package:material_ui/material_ui.dart';

import '../engine/account_broker.dart';
import '../engine/research/research_account_grant.dart';
import '../engine/research/research_contracts.dart';
import '../engine/research/research_service.dart';
import '../data/workspace.dart' show day;
import '../data/workspace_contracts.dart' show WorkspacePolicy;
import '../engine/social_account_store.dart';
import '../engine/social_accounts.dart';
import 'design.dart';

IconData socialProviderIcon(String provider) =>
    switch (normalizeSocialProvider(provider)) {
      'youtube' => Icons.play_circle_outline_rounded,
      'x' => Icons.alternate_email_rounded,
      'linkedin' => Icons.work_outline_rounded,
      'instagram' => Icons.photo_camera_outlined,
      'tiktok' => Icons.music_note_outlined,
      'reddit' => Icons.forum_outlined,
      'facebook' => Icons.public_outlined,
      'threads' => Icons.chat_bubble_outline_rounded,
      'google' => Icons.account_circle_outlined,
      _ => Icons.link_rounded,
    };

(String label, Color color) _statusPresentation(
  SocialAccountConnection connection,
  DateTime now,
) {
  final effective = connection.effectiveStatus(now);
  if (effective == SocialAccountStatus.connected &&
      !connection.verification.verified) {
    return ('Unverified', amber);
  }
  return switch (effective) {
    SocialAccountStatus.connected => ('Connected', mint),
    SocialAccountStatus.unverified => ('Unverified', amber),
    SocialAccountStatus.needsAttention => ('Needs attention', amber),
    SocialAccountStatus.expired => ('Expired — reconnect', coral),
    SocialAccountStatus.revoked => ('Revoked', coral),
    SocialAccountStatus.disconnected => ('Signed out', muted),
  };
}

String _formatVerification(VerificationEvidence evidence) {
  if (!evidence.verified ||
      evidence.verifiedAt == null ||
      evidence.verifiedAt!.trim().isEmpty) {
    return 'Not verified yet';
  }
  final parsed = DateTime.tryParse(evidence.verifiedAt!);
  if (parsed == null) return 'Verified (${evidence.verifiedAt})';
  final utc = parsed.toUtc();
  final y = utc.year.toString().padLeft(4, '0');
  final m = utc.month.toString().padLeft(2, '0');
  final d = utc.day.toString().padLeft(2, '0');
  final hh = utc.hour.toString().padLeft(2, '0');
  final mm = utc.minute.toString().padLeft(2, '0');
  return 'Verified $y-$m-$d $hh:$mm UTC';
}

String _supportedReadsSummary(
  SocialAccountConnection connection,
  DateTime now,
) {
  if (!connection.isVerifiedAndUsable(now)) {
    return 'Private reads unavailable until verified';
  }
  if (connection.allowedOperations.isEmpty) {
    return 'No private reads authorized';
  }
  final labels = connection.allowedOperations.map(
    (op) => switch (op) {
      AccountOperation.read => 'Account read',
      AccountOperation.analytics => 'Authorized analytics summary',
      AccountOperation.upload => 'Upload',
      AccountOperation.publish => 'Publish',
      AccountOperation.reply => 'Reply',
      AccountOperation.edit => 'Edit',
      AccountOperation.contact => 'Contact',
      AccountOperation.delete => 'Delete',
    },
  );
  return labels.join(', ');
}

Widget _accountAvatar(SocialAccountConnection connection) {
  final initials = connection.displayLabel
      .trim()
      .split(RegExp(r'\s+'))
      .where((part) => part.isNotEmpty)
      .take(2)
      .map((part) => part[0].toUpperCase())
      .join();
  final authorizedAvatar =
      connection.verification.verified &&
      connection.avatarUrl != null &&
      connection.avatarUrl!.trim().isNotEmpty;
  return Container(
    width: 36,
    height: 36,
    decoration: BoxDecoration(
      color: studioCard,
      shape: BoxShape.circle,
      border: Border.all(color: studioLine),
    ),
    alignment: Alignment.center,
    child: authorizedAvatar
        ? ClipOval(
            child: Image.network(
              connection.avatarUrl!,
              width: 36,
              height: 36,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Text(
                initials.isEmpty ? '?' : initials,
                style: caption.copyWith(
                  fontWeight: FontWeight.w700,
                  color: ink,
                ),
              ),
            ),
          )
        : Text(
            initials.isEmpty ? '?' : initials,
            style: caption.copyWith(fontWeight: FontWeight.w700, color: ink),
          ),
  );
}

Future<bool> _confirmDestructiveAction(
  BuildContext context,
  DestructiveActionImpact impact,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: shade,
      title: Text(impact.title, style: label),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(impact.summary, style: small),
          const SizedBox(height: 10),
          Text(
            'Browser data cleared: ${impact.clearsBrowserProfileData ? "Yes" : "No"} · '
            'Project records removed: ${impact.removesProjectRecords ? "Yes" : "No"}',
            style: caption,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Confirm'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

/// Focused Accounts area showing all owner-managed social connections,
/// isolated browser profiles, channels, verification status, supported reads,
/// linked projects, and expired-session recovery. Works with or without any
/// project.
class SocialAccountsArea extends StatefulWidget {
  const SocialAccountsArea({
    super.key,
    required this.store,
    this.projectNames = const {},
    this.currentWorkspaceId,
    this.onOpenDedicatedSignIn,
    this.onChanged,
    this.clock,
  });

  final SocialAccountStore store;
  final Map<String, String> projectNames;
  final String? currentWorkspaceId;
  final void Function(SocialAccountConnection connection)?
  onOpenDedicatedSignIn;
  final VoidCallback? onChanged;
  final DateTime Function()? clock;

  @override
  State<SocialAccountsArea> createState() => _SocialAccountsAreaState();
}

class _SocialAccountsAreaState extends State<SocialAccountsArea> {
  String? _providerFilter;

  DateTime get _now => (widget.clock ?? (() => DateTime.now().toUtc()))();

  void _notify() {
    if (mounted) setState(() {});
    widget.onChanged?.call();
  }

  Future<void> _renameDialog(SocialAccountConnection connection) async {
    final controller = TextEditingController(text: connection.displayLabel);
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: shade,
        title: Text('Rename account label', style: label),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Display label',
            hintText: 'e.g. Company LinkedIn',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (next != null && next.isNotEmpty && next != connection.displayLabel) {
      widget.store.renameConnection(connection.id, next);
      _notify();
    }
  }

  Future<void> _runDestructive(
    DestructiveAccountAction action,
    SocialAccountConnection connection, {
    String? workspaceId,
  }) async {
    final impact = widget.store.describeDestructiveImpact(
      action,
      connectionId: connection.id,
      workspaceId: workspaceId,
    );
    final ok = await _confirmDestructiveAction(context, impact);
    if (!ok) return;
    switch (action) {
      case DestructiveAccountAction.disconnectProject:
        if (workspaceId != null) {
          widget.store.disconnectProject(
            workspaceId: workspaceId,
            connectionId: connection.id,
          );
        }
      case DestructiveAccountAction.logoutConnection:
        widget.store.logoutConnection(connection.id);
      case DestructiveAccountAction.clearBrowserData:
        widget.store.clearBrowserProfileData(connection.id);
      case DestructiveAccountAction.revokeEverywhere:
        widget.store.revokeEverywhere(connection.id);
      case DestructiveAccountAction.removeProjectRecords:
        if (workspaceId != null) {
          widget.store.removeProjectRecords(
            workspaceId,
            connectionId: connection.id,
          );
        }
    }
    _notify();
  }

  Widget _connectionCard(SocialAccountConnection connection) {
    final now = _now;
    final (badgeText, badgeColor) = _statusPresentation(connection, now);
    final effectiveStatus = connection.effectiveStatus(now);
    final linkedIds = widget.store.linkedWorkspacesForConnection(connection.id);
    final linkedLabels = linkedIds
        .map((id) => widget.projectNames[id] ?? id)
        .toList();
    final needsRecovery =
        effectiveStatus == SocialAccountStatus.expired ||
        effectiveStatus == SocialAccountStatus.disconnected ||
        effectiveStatus == SocialAccountStatus.needsAttention ||
        effectiveStatus == SocialAccountStatus.unverified;

    return Container(
      key: ValueKey('social-account-card-${connection.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: studioRaised,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: studioLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _accountAvatar(connection),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          socialProviderIcon(connection.provider),
                          size: 16,
                          color: muted,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            connection.displayLabel,
                            style: label,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${socialProviderName(connection.provider)} · ${_formatVerification(connection.verification)}',
                      style: caption,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              statusBadge(badgeText, color: badgeColor),
            ],
          ),
          const SizedBox(height: 10),
          if (connection.destinations.isNotEmpty) ...[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final dest in connection.destinations)
                  ChoiceChip(
                    key: ValueKey('dest-chip-${connection.id}-${dest.id}'),
                    label: Text(
                      '${dest.label} (${dest.destinationType.displayLabel})',
                      style: caption.copyWith(color: ink),
                    ),
                    selected: connection.activeChannelId == dest.id,
                    onSelected: connection.destinations.length > 1
                        ? (_) {
                            widget.store.switchActiveChannel(
                              connection.id,
                              dest.id,
                            );
                            _notify();
                          }
                        : null,
                  ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          Text(
            'Supported reads: ${_supportedReadsSummary(connection, now)}',
            style: small,
          ),
          const SizedBox(height: 4),
          Text(
            linkedLabels.isEmpty
                ? 'Linked projects: None (available globally)'
                : 'Linked projects (${linkedLabels.length}): ${linkedLabels.join(', ')}',
            style: caption,
          ),
          if (needsRecovery) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: badgeColor.withValues(alpha: 0.2)),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded, size: 16, color: badgeColor),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      effectiveStatus == SocialAccountStatus.expired
                          ? 'Session expired. Sign in again through this account’s dedicated browser profile to resume private reads.'
                          : 'Owner verification is required before private reads. Passwords, passkeys, and codes stay in your browser.',
                      style: caption.copyWith(color: ink),
                    ),
                  ),
                  if (widget.onOpenDedicatedSignIn != null) ...[
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () =>
                          widget.onOpenDedicatedSignIn!(connection),
                      child: Text(
                        effectiveStatus == SocialAccountStatus.expired
                            ? 'Reconnect'
                            : 'Sign in',
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              TextButton.icon(
                onPressed: () => _renameDialog(connection),
                icon: const Icon(Icons.edit_outlined, size: 15),
                label: const Text('Rename'),
              ),
              if (widget.onOpenDedicatedSignIn != null && !needsRecovery)
                TextButton.icon(
                  onPressed: () => widget.onOpenDedicatedSignIn!(connection),
                  icon: const Icon(Icons.open_in_browser_rounded, size: 15),
                  label: const Text('Dedicated profile'),
                ),
              if (widget.currentWorkspaceId != null &&
                  linkedIds.contains(widget.currentWorkspaceId))
                TextButton.icon(
                  onPressed: () => _runDestructive(
                    DestructiveAccountAction.disconnectProject,
                    connection,
                    workspaceId: widget.currentWorkspaceId,
                  ),
                  icon: const Icon(Icons.link_off_rounded, size: 15),
                  label: const Text('Disconnect project'),
                ),
              TextButton.icon(
                onPressed: () => _runDestructive(
                  DestructiveAccountAction.logoutConnection,
                  connection,
                ),
                icon: const Icon(Icons.logout_rounded, size: 15),
                label: const Text('Log out'),
              ),
              TextButton.icon(
                onPressed: () => _runDestructive(
                  DestructiveAccountAction.clearBrowserData,
                  connection,
                ),
                icon: const Icon(Icons.cleaning_services_outlined, size: 15),
                label: const Text('Clear browser data'),
              ),
              TextButton.icon(
                onPressed: () => _runDestructive(
                  DestructiveAccountAction.revokeEverywhere,
                  connection,
                ),
                icon: Icon(Icons.block_rounded, size: 15, color: coral),
                label: Text(
                  'Revoke everywhere',
                  style: TextStyle(color: coral),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.store.connections;
    final visible = _providerFilter == null
        ? all
        : all.where((c) => c.provider == _providerFilter).toList();
    final providersPresent = all.map((c) => c.provider).toSet().toList()
      ..sort();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Each social account keeps its own isolated browser profile. Passwords, passkeys, and one-time codes stay in your browser. Browser sign-in alone never grants API or publishing permissions, and public research works without signing in.',
          style: caption,
        ),
        if (providersPresent.length > 1) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ChoiceChip(
                label: const Text('All'),
                selected: _providerFilter == null,
                onSelected: (_) => setState(() => _providerFilter = null),
              ),
              for (final p in providersPresent)
                ChoiceChip(
                  label: Text(socialProviderName(p)),
                  selected: _providerFilter == p,
                  onSelected: (_) => setState(() => _providerFilter = p),
                ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        if (visible.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: studioCard,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: studioLine),
            ),
            child: Text(
              'No social accounts connected yet. Public research still works without signing in.',
              style: small,
            ),
          )
        else
          for (final connection in visible) _connectionCard(connection),
      ],
    );
  }
}

/// Compact project destination selector that shows which verified account and
/// channel each platform uses for [workspaceId], lets the owner switch project
/// defaults or set a temporary task override, and never displays fabricated
/// owner metrics or a connected badge for an unverified session.
class ProjectDestinationSelector extends StatefulWidget {
  const ProjectDestinationSelector({
    super.key,
    required this.store,
    required this.workspaceId,
    this.research,
    this.taskId,
    this.platforms = const ['youtube', 'x', 'linkedin', 'instagram'],
    this.onManageAccounts,
    this.onChanged,
    this.clock,
  });

  final SocialAccountStore store;
  final String workspaceId;
  final ResearchService? research;
  final String? taskId;
  final List<String> platforms;
  final VoidCallback? onManageAccounts;
  final VoidCallback? onChanged;
  final DateTime Function()? clock;

  @override
  State<ProjectDestinationSelector> createState() =>
      _ProjectDestinationSelectorState();
}

class _ProjectDestinationSelectorState
    extends State<ProjectDestinationSelector> {
  DateTime get _now => (widget.clock ?? (() => DateTime.now().toUtc()))();

  void _notify() {
    if (mounted) setState(() {});
    widget.onChanged?.call();
  }

  Future<void> _pickDestination(String provider) async {
    final available = widget.store.connectionsForProvider(provider);
    final selected = await showDialog<(String, String, bool)>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: shade,
        title: Text(
          'Select ${socialProviderName(provider)} destination',
          style: label,
        ),
        content: SizedBox(
          width: 380,
          child: available.isEmpty
              ? Text(
                  'No ${socialProviderName(provider)} accounts available yet. Add one in Accounts first.',
                  style: small,
                )
              : ListView(
                  shrinkWrap: true,
                  children: [
                    for (final conn in available)
                      for (final dest in conn.destinations)
                        ListTile(
                          leading: Icon(
                            socialProviderIcon(provider),
                            color: muted,
                          ),
                          title: Text('${conn.displayLabel} · ${dest.label}'),
                          subtitle: Text(
                            conn.isVerifiedAndUsable(_now)
                                ? dest.destinationType.displayLabel
                                : '${_statusPresentation(conn, _now).$1} — private reads unavailable',
                            style: caption,
                          ),
                          trailing: widget.taskId != null
                              ? TextButton(
                                  onPressed: () =>
                                      Navigator.of(ctx)
                                          .pop((conn.id, dest.id, true)),
                                  child: const Text('This task only'),
                                )
                              : null,
                          onTap: () =>
                              Navigator.of(ctx).pop((conn.id, dest.id, false)),
                        ),
                  ],
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    final (connId, destId, temporaryOverride) = selected;
    final conn = widget.store.connectionById(connId);
    if (conn == null) return;
    final existing = widget.store
        .bindingsForWorkspace(widget.workspaceId, provider: provider)
        .where((b) => b.connectionId == connId && b.destinationId == destId)
        .firstOrNull;
    if (existing == null) {
      final project = widget.research?.workspace.find(widget.workspaceId);
      widget.store.linkToProject(
        workspaceId: widget.workspaceId,
        connectionId: connId,
        destinationId: destId,
        purpose: 'Owner-selected project destination',
        permittedOperations: conn.allowedOperations,
        policyVersion: project == null
            ? 1
            : WorkspacePolicy.fromLegacyProject(project).policyVersion,
        setAsDefault: !temporaryOverride,
      );
    } else if (!temporaryOverride) {
      widget.store.setProjectDefault(
        workspaceId: widget.workspaceId,
        provider: provider,
        connectionId: connId,
        destinationId: destId,
      );
    }
    if (temporaryOverride && widget.taskId != null) {
      widget.store.setTaskOverride(
        workspaceId: widget.workspaceId,
        taskId: widget.taskId!,
        provider: provider,
        connectionId: connId,
        destinationId: destId,
      );
    }
    _notify();
  }

  Future<void> _stats(String provider) async {
    final service = widget.research!;
    final records = service.ownerRecords!;
    final project = widget.workspaceId;
    final grant = records.authorize(project, provider, taskId: widget.taskId);
    if (grant == null || !records.current(grant)) {
      final name = socialProviderName(provider);
      final local =
          !records.hasBinding(project, provider) &&
          const ['youtube', 'x', 'linkedin'].contains(provider);
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('$name saved stats'),
          content: Text(
            'No approved private dashboard route. '
            'Select a verified destination with analytics permission.'
            '${local ? ' Or say “Allow local metrics for $name” in the project chat to use saved channel totals without signing in, then return here to import.' : ''}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
          ],
        ),
      );
      return;
    }
    final result = await service.readAccount(
      grant,
      ResearchCaller(
        roleId: ResearchCaller.ownerRole,
        threadKey: 'accounts',
        projectId: project,
      ),
      days: 90,
      itemId: widget.taskId,
    );
    if (!mounted || widget.workspaceId != project || !records.current(grant)) {
      return;
    }
    final connection = widget.store.connectionById(grant.connectionId);
    final label = grant is ResearchAccountGrant
        ? '${connection!.displayLabel} · ${connection.destinationById(grant.destinationId)!.label}'
        : '${socialProviderName(provider)} · local totals only';
    final unit = records.unitFor(grant);
    final available = records.savedDays(grant);
    var csv = '', error = '';
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          void save(void Function() write) {
            try {
              write();
              Navigator.pop(ctx);
            } on FormatException catch (e) {
              update(() => error = e.message);
            } on StateError catch (e) {
              update(() => error = e.message);
            }
          }

          return AlertDialog(
            title: Text(label),
            content: SizedBox(
              width: 400,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(result.reason ?? 'No live dashboard access.'),
                    if (!result.status.answered || !records.current(grant))
                      const Text('Close and select the destination again.')
                    else ...[
                      const SizedBox(height: 12),
                      Text('Last 90 days · daily $unit'),
                      if (result.evidence.isEmpty)
                        const Text('No saved observations.'),
                      for (final e in result.evidence)
                        Text(
                          '${day(e.observedAt)} · ${e.metric(unit) ?? "unknown"} · ${e.provenance["source"]?.replaceAll("_", " ")}',
                        ),
                      const SizedBox(height: 12),
                      Text(
                        'Share daily $unit with this project manager only. A new entry replaces that day. Leave count blank for unknown.',
                      ),
                      TextField(
                        key: const ValueKey('owner-stats-csv'),
                        minLines: 2,
                        maxLines: 5,
                        decoration: const InputDecoration(
                          labelText: 'date,count',
                          hintText: 'YYYY-MM-DD,125',
                        ),
                        onChanged: (value) => csv = value,
                      ),
                      if (error.isNotEmpty)
                        Text(error, style: caption.copyWith(color: coral)),
                      FilledButton(
                        onPressed: () =>
                            save(() => records.importDaily(grant, csv)),
                        child: const Text('Import daily counts'),
                      ),
                      if (available.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        const Text(
                          'Channel totals are not linked to an account. Only attach a day if it belongs to this destination.',
                        ),
                        for (final row in available)
                          TextButton(
                            onPressed: () =>
                                save(() => records.attachDay(grant, row)),
                            child: Text(
                              'Attach ${row["day"]} · ${row["count"]} $unit',
                            ),
                          ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close'),
              ),
            ],
          );
        },
      ),
    );
    if (mounted) _notify();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      key: ValueKey('project-destination-selector-${widget.workspaceId}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: studioRaised,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: studioLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('Project destinations', style: label)),
              if (widget.onManageAccounts != null)
                TextButton(
                  onPressed: widget.onManageAccounts,
                  child: const Text('Manage accounts'),
                ),
            ],
          ),
          const SizedBox(height: 6),
          for (final provider in widget.platforms) _platformRow(provider),
        ],
      ),
    );
  }

  Widget _platformRow(String provider) {
    final resolution = widget.store.resolveForTask(
      workspaceId: widget.workspaceId,
      provider: provider,
      taskId: widget.taskId,
    );
    final subtitle = switch (resolution.status) {
      AccountResolutionStatus.resolved =>
        '${resolution.connection!.displayLabel} · ${resolution.destination!.label}'
            '${resolution.usedTemporaryOverride ? " (temporary override)" : ""}',
      AccountResolutionStatus.unbound => 'Not linked (public research only)',
      AccountResolutionStatus.ambiguous =>
        'Multiple linked — choose default (${resolution.candidates.length})',
      AccountResolutionStatus.unverified =>
        '${resolution.connection?.displayLabel ?? socialProviderName(provider)} · Unverified',
      AccountResolutionStatus.expired =>
        '${resolution.connection?.displayLabel ?? socialProviderName(provider)} · Session expired',
      AccountResolutionStatus.revoked =>
        '${resolution.connection?.displayLabel ?? socialProviderName(provider)} · Revoked',
      AccountResolutionStatus.disconnected =>
        '${resolution.connection?.displayLabel ?? socialProviderName(provider)} · Signed out',
      AccountResolutionStatus.channelMismatch =>
        '${resolution.connection?.displayLabel ?? socialProviderName(provider)} · Channel mismatch',
      AccountResolutionStatus.denied =>
        '${resolution.connection?.displayLabel ?? socialProviderName(provider)} · Read denied',
    };
    final color = switch (resolution.status) {
      AccountResolutionStatus.resolved => mint,
      AccountResolutionStatus.unbound => muted,
      AccountResolutionStatus.ambiguous ||
      AccountResolutionStatus.unverified ||
      AccountResolutionStatus.channelMismatch => amber,
      AccountResolutionStatus.expired ||
      AccountResolutionStatus.revoked ||
      AccountResolutionStatus.disconnected ||
      AccountResolutionStatus.denied => coral,
    };

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(socialProviderIcon(provider), size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  socialProviderName(provider),
                  style: small.copyWith(
                    color: ink,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  subtitle,
                  style: caption.copyWith(color: color),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (widget.research?.ownerRecords != null)
            TextButton(
              key: ValueKey('saved-stats-${widget.workspaceId}-$provider'),
              onPressed: () => _stats(provider),
              child: const Text('Saved stats'),
            ),
          OutlinedButton(
            key: ValueKey('select-dest-${widget.workspaceId}-$provider'),
            onPressed: () => _pickDestination(provider),
            child: Text(
              resolution.status == AccountResolutionStatus.unbound
                  ? 'Link'
                  : 'Switch',
            ),
          ),
        ],
      ),
    );
  }
}
