import 'package:crypto/crypto.dart';

import '../../data/workspace.dart';
import '../../data/workspace_contracts.dart';
import '../../tools/creator_toolkit.dart';
import '../../tools/visual_tool.dart';
import '../capability_policy.dart';
import 'deliverables.dart';
import 'format_profiles.dart';
import 'plan_import.dart';
import 'timeline.dart';
import 'timeline_outputs.dart';
import 'timeline_store.dart';

part 'handoff_media.dart';

/// Host-only entry point for private review and creator-initiated chat turns.
/// Never accept file paths, grants, or approval decisions from model arguments.
final class PrivateHandoff {
  PrivateHandoff(this.ws, this.toolkit, {this.current, this.confirmedCues});
  // One-based, inclusive confirmation from this turn, not a saved grant.
  final (int, int)? confirmedCues;
  final Workspace ws;
  final CreatorToolkit toolkit;
  final bool Function()? current;
  late final _studio = Deliverables(ws, toolkit);

  void _checkScope(String project, String item, [String? tool]) {
    if (current?.call() == false ||
        !safeTimelineId(project) ||
        !safeTimelineId(item)) {
      throw StateError('Choose the current item again.');
    }
    if (project == 'general') return;
    final p = ws.find(project);
    final content = ws.contentItem(item);
    if (p == null ||
        p['closed'] == true ||
        content == null ||
        content.workspaceId != project ||
        content.archived ||
        !effectiveProjectRoles(ws, p).activeRoles.contains(0) ||
        tool != null &&
            !CapabilityGrant.forWorkspace(
              roleId: 'project-manager',
              policy: WorkspacePolicy.fromLegacyProject(p),
              item: content,
            ).tools.contains(tool)) {
      throw StateError('Choose an active item with the required permissions.');
    }
  }

  Future<Data> open({
    required String projectId,
    required String itemId,
    required String path,
  }) async {
    if (!safeTimelineId(projectId) ||
        !safeTimelineId(itemId) ||
        !path.startsWith('production/$itemId/packages/') ||
        !path.endsWith('.zip') ||
        current?.call() == false) {
      throw StateError('Choose a private package from this item.');
    }
    // A fresh profile has no project records. Reopening verifies the archive;
    // it never restores approvals, invokes project actions or imports grants.
    projectFile(toolkit.workspaceOutputDir(projectId), path);
    return _studio.open(projectId: projectId, itemId: itemId, path: path);
  }

  Future<Data> export(Data post, List<String> channels, {int? extract}) async {
    final labels = channels.map(FounderDrafts.draftLabel).toList();
    final cuts = <String, _Cut>{};
    final media = <String, Data>{};
    final checks = <String, CurrentGrant>{};
    final signatures = <String, String>{};

    Data read(String label) {
      if (post['discarded'] == true ||
          post['needsRecheck'] == true ||
          ws.draftReview(post, label) != 'approved') {
        throw StateError('Approve the current $label version privately first.');
      }
      final variant = _studio.current(post, label);
      final row = post['versions'][label] as Data;
      final project =
          post['projectId'] ??
          (post['workItemId'] != null ? HomeWork.id : 'general');
      final item = post['itemId'] ?? post['workItemId'] ?? post['id'];
      final design = variant['design'] != null;
      _checkScope(project, item, design ? 'ca_visuals' : null);
      final projectAccount = ws.find(project)?['accountRef'];
      final signature = timelineDigest([
        project,
        item,
        projectAccount,
        variant,
        ws.draftDigest(post, label),
      ]);
      if (signatures.putIfAbsent(label, () => signature) != signature) {
        throw StateError('The selected version changed. Review it again.');
      }
      variant.addAll({'projectId': project, 'itemId': item, 'channel': label});
      if (variant['accountRef'] == '') variant['accountRef'] = 'private-local';
      if (design || variant['bindingVersion'] != null) {
        checks[label] = VisualTool(
          ws,
          toolkit,
          post['projectId'],
          item,
          () => current?.call() ?? true,
        ).canExport;
      } else if (variant['accountRef'] != 'private-local' ||
          (variant['assets'] as List? ?? []).isNotEmpty) {
        throw StateError(
          'Confirm this destination’s account and media permissions first.',
        );
      }
      if (row['production'] == null) {
        final parts = (row['parts'] as List? ?? []).whereType<Map>();
        final text = [
          for (final p in parts)
            if (p['text'] is String && p['text'].trim().isNotEmpty)
              [if (p['label'] is String) p['label'], p['text']].join(': '),
        ];
        if (text.isNotEmpty) variant['thread'] = text;
        if (ws.draftFiles(post, label).isEmpty &&
            ws.draftNeeds(post, label).isNotEmpty) {
          throw StateError('Finish the requested $label media before export.');
        }
      }
      final files = ws.draftFiles(post, label);
      if (files.isNotEmpty) {
        if (files.length != 1 || files.single['role'] != 'cut') {
          throw StateError(
            'Link a checked cut or a rights-cleared design before export.',
          );
        }
        final file = files.single;
        final job = ws.goals
            .where(
              (j) =>
                  j['workspaceId'] == project &&
                  j['itemId'] == item &&
                  j['postId'] == post['id'] &&
                  (j['files'] as List?)?.firstOrNull == file['path'] &&
                  (j['channel'] == null || j['channel'] == label),
            )
            .singleOrNull;
        if (job == null) {
          throw StateError('Review the attached cut in this item first.');
        }
        final attached =
            variant['timelineJobId'] == job['id'] && job['id'] != null;
        if (attached &&
            !TimelineOutputs.current(
              ws,
              TimelineStore(toolkit.workspaceOutputDir(project)),
              post,
              label,
              variant,
            )) {
          throw StateError('Review the current cut and its permissions.');
        }
        if (job['timelineJob'] == true &&
            job['videoSha256'] != file['sha256']) {
          throw StateError('The attached cut changed. Review it again.');
        }
        final cut = cuts.putIfAbsent(
          label,
          () => _Cut(this, job, attached: attached),
        );
        if (!identical(job, cut.job)) {
          throw StateError('Check the current cut.');
        }
        cut.check();
        if (media[label] case final ready?) {
          if (ready['assets'].first['sha256'] != file['sha256'] &&
              extract == null) {
            throw StateError('The attached cut changed. Review it again.');
          }
          if (attached && extract == null) {
            // The reviewed draft may also contain artwork and a VTT preference.
            variant['shotNotes'] = [
              ...?variant['shotNotes'],
              ...ready['shotNotes'],
            ];
            variant['credits'] = [...?variant['credits'], ...ready['credits']];
          } else {
            variant.remove('timelineJobId');
            variant.remove('cover');
            variant.addAll(ready);
          }
        }
      }
      return variant;
    }

    for (final label in labels) {
      read(label);
    }
    if (extract != null && (cuts.length != 1 || labels.length != 1)) {
      throw StateError('Select one approved video for the extract.');
    }
    for (final entry in cuts.entries) {
      media[entry.key] = await entry.value.prepare(extract);
    }
    return _studio.export(
      post,
      labels,
      reviewedVariants: () => [for (final label in labels) read(label)],
      grantCurrent: (variant, asset) {
        final label = variant['channel'];
        if (asset != null && cuts[label]?.permits(asset) == true) return true;
        return checks[label]?.call(variant, asset) ?? asset == null;
      },
    );
  }

  Future<Data> exportCut(Data job, {int? extract}) async {
    final cut = _Cut(this, job);
    final media = await cut.prepare(extract);
    final label = job['variant'] as String? ?? 'editor';
    return _studio.export(
      job,
      [label],
      reviewedVariants: () {
        final revision = cut.check();
        return [
          {
            'projectId': cut.project,
            'itemId': cut.item,
            'timelineVariant': job['variant'],
            'destination': FormatProfile.forDestination(
              label,
              'video',
            ).destination,
            'accountRef': job['accountRef'] ?? 'private-local',
            'profileVersion': FormatProfile.version,
            'visibility': 'private',
            'text':
                revision.content['text'] ??
                'Private cut · version ${revision.version}',
            'revision': revision.version,
            'approval': 'approved',
            ...media,
          },
        ];
      },
      grantCurrent: (_, asset) => asset == null || cut.permits(asset),
    );
  }
}
