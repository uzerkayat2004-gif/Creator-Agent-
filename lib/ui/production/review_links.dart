import 'package:material_ui/material_ui.dart';

import '../../data/workspace.dart';
import '../../engine/agent_controller.dart';
import '../design.dart';
import 'review.dart';
import 'review_page.dart';
import 'review_store.dart';

void openProductionReview(
  BuildContext context,
  AgentController ctrl,
  ReviewScope scope, {
  String? variant,
}) {
  final store = productionReviewStore(ctrl, scope);
  Navigator.of(context).push(
    PageRouteBuilder<void>(
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (context, _, _) =>
          ReviewPage(store: store, updates: ctrl, initialVariant: variant),
    ),
  );
}

Widget? artworkReviewLink(AgentController ctrl, Data post, String projectId) {
  final scope = artworkScope(ctrl.workspace, post);
  if (scope == null || scope.projectId != projectId) return null;
  return Builder(
    builder: (context) => TextButton.icon(
      onPressed: () => openProductionReview(context, ctrl, scope),
      icon: const Icon(Icons.collections_outlined),
      label: const Text('Review artwork'),
    ),
  );
}

/// The newest job for an item owns the decision. Never reopen a question
/// from an earlier attempt, or a project job in a different chat.
Iterable<ReviewScope> _items(AgentController ctrl, String projectId) sync* {
  final project = ctrl.workspace.find(projectId);
  if (project == null || project['closed'] == true) return;
  final seen = <String>{};
  for (final job in ctrl.work.jobs) {
    final itemId = job['itemId'];
    if (job['replaced'] == true || itemId is! String || !seen.add(itemId)) {
      continue;
    }
    final scope = reviewScope(job);
    if (scope == null || scope.projectId != projectId) {
      continue;
    }
    final item = ctrl.workspace.contentItem(scope.itemId);
    if (item == null || item.archived || item.workspaceId != projectId) {
      continue;
    }
    yield scope;
  }
}

Widget? productionLink(
  AgentController ctrl,
  String projectId,
  String itemId, {
  Data? approval,
}) {
  final scope = _items(
    ctrl,
    projectId,
  ).where((s) => s.itemId == itemId).firstOrNull;
  if (scope == null) return null;
  String? destination;
  if (approval != null) {
    if (approval['status'] != 'pending' || approval['action'] != 'review_cut') {
      return null;
    }
    final variantIds = ctrl.workspace
        .contentItem(itemId)!
        .activeVariantIds
        .values;
    destination = variantIds
        .where(
          (id) =>
              approval['revisionId'] != null &&
              ctrl.workspace.contentVariant(id)?.currentRevisionId ==
                  approval['revisionId'],
        )
        .firstOrNull;
    if (destination == null) return null;
  }
  return Builder(
    builder: (context) => TextButton.icon(
      icon: const Icon(Icons.slideshow_rounded),
      label: const Text('Open private review'),
      onPressed: () =>
          openProductionReview(context, ctrl, scope, variant: destination),
    ),
  );
}

Widget? productionStrip(AgentController ctrl, String projectId) {
  final allItems = _items(ctrl, projectId).toList();
  // Stopped items stay in history/activity without cluttering the composer
  // in either Main Chat or project chats.
  final items = allItems.where((scope) {
    final job = ctrl.work.jobs
        .where((j) => j['id'] == scope.jobId)
        .firstOrNull;
    return job != null && job['status'] != 'cancelled';
  }).toList();
  if (items.isEmpty) return null;
  // A completed review must not replace controls for active legacy work.
  if (HomeWork.isHome(projectId)) {
    final active = ctrl.work.jobs
        .where(
          (j) =>
              HomeWork.isHome(j['workspaceId']) &&
              j['status'] != 'cancelled' &&
              (ctrl.work.canStop(j) || ctrl.work.canContinue(j)),
        )
        .firstOrNull;
    if (active != null &&
        (reviewScope(active) == null ||
            (active['status'] == 'needs_input' &&
                const {
                  'model',
                  'sources',
                  'source_needed',
                  'cover',
                }.contains(active['gate'])) ||
            active['status'] == 'failed'))
      return null;
  }
  final working = ctrl.workspace.find(projectId)?['workingItemId'];
  final scope =
      items.where((i) => i.itemId == working).firstOrNull ?? items.first;
  final store = productionReviewStore(ctrl, scope);
  final status = store.status();
  return Builder(
    builder: (context) {
      Widget control(ReviewAction action, String title) => TextButton(
        onPressed: () async {
          try {
            final result = await store.apply(ReviewCommand(scope, action));
            if (!context.mounted || result.message.isEmpty || !ctrl.allPaused) {
              return;
            }
            ScaffoldMessenger.maybeOf(context)
                ?.showSnackBar(SnackBar(content: Text(result.message)));
          } catch (_) {
            if (!context.mounted) return;
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              const SnackBar(
                content: Text('Work changed. Open details to check it.'),
              ),
            );
          }
        },
        child: Text(title),
      );
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: pane(
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: () => openProductionReview(context, ctrl, scope),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        status.title,
                        style: label.copyWith(fontSize: 13.5),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        [
                          status.label,
                          if (status.progress case final p?)
                            '${(100 * p).round()}%',
                        ].join(' · '),
                        style: caption,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ),
              if (!status.cancelled && !ctrl.phoneLink.isReader) ...[
                if (status.controls.contains(ReviewAction.resume))
                  control(ReviewAction.resume, 'Continue'),
                if (status.controls.contains(ReviewAction.retry))
                  control(ReviewAction.retry, 'Retry'),
                if (status.controls.contains(ReviewAction.cancel))
                  control(ReviewAction.cancel, 'Stop'),
              ],
              if (items.length > 1)
                PopupMenuButton<ReviewScope>(
                  tooltip: 'Other items',
                  icon: const Icon(Icons.list_alt_rounded),
                  onSelected: (selected) =>
                      openProductionReview(context, ctrl, selected),
                  itemBuilder: (_) => [
                    for (final s in items)
                      PopupMenuItem(
                        value: s,
                        child: Text(
                          plain(
                            ctrl.workspace.contentItem(s.itemId)?.title,
                            'Project item',
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              TextButton(
                onPressed: () => openProductionReview(context, ctrl, scope),
                child: Text(
                  status.phase == ReviewPhase.preview ||
                          status.phase == ReviewPhase.ready
                      ? 'Review'
                      : 'Details',
                ),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        ),
      );
    },
  );
}
