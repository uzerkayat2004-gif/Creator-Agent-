import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../data/workspace.dart';
import '../engine/agent_controller.dart';
import 'design.dart';

/// Work started in Main Chat has no project page, so its state and controls
/// sit above the message box while it is open.
Widget homeWorkStrip(AgentController ctrl, {VoidCallback? openModels}) {
  final work = ctrl.work;
  final job = work.jobs
      .where(
        (j) =>
            HomeWork.isHome(j['workspaceId']) &&
            j['status'] != 'cancelled' &&
            (work.canStop(j) || work.canContinue(j)),
      )
      .firstOrNull;
  if (job == null) return const SizedBox.shrink();
  final failed = job['status'] == 'failed';
  return Padding(
    key: const ValueKey('home-work'),
    padding: const EdgeInsets.only(bottom: 6),
    child: pane(
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${job['title'] ?? 'Private work'}',
            style: label.copyWith(fontSize: 13.5),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          Text(
            job['reason'] != null && (job['status'] == 'needs_input' || failed)
                ? '${job['reason']}'
                : work.statusLabel(job),
            style: caption,
            maxLines: job['gate'] == null ? 1 : 3,
            overflow: TextOverflow.ellipsis,
          ),
          if (!ctrl.phoneLink.isReader)
            Wrap(
              children: [
                if ((job['gate'] == 'model' || failed) && openModels != null)
                  TextButton(
                    onPressed: openModels,
                    child: const Text('Open Models'),
                  ),
                if (job['gate'] == 'sources' || job['gate'] == 'cover')
                  Builder(
                    builder: (context) => TextButton(
                      onPressed: ctrl.allPaused
                          ? null
                          : () => _review(context, ctrl, job),
                      child: Text(
                        job['gate'] == 'cover'
                            ? 'Set cover title'
                            : 'Review sources',
                      ),
                    ),
                  ),
                if (job['gate'] == 'source_needed')
                  Builder(
                    builder: (context) => TextButton(
                      onPressed: () => _addSource(context, ctrl, job),
                      child: const Text('Add source'),
                    ),
                  ),
                if (work.canContinue(job))
                  Builder(
                    builder: (context) => TextButton(
                      onPressed: () {
                        final said = work.resume(job);
                        if (ctrl.allPaused)
                          ScaffoldMessenger.maybeOf(context)
                              ?.showSnackBar(SnackBar(content: Text(said)));
                      },
                      child: Text(failed ? 'Retry' : 'Continue'),
                    ),
                  ),
                if (work.canStop(job) || failed)
                  TextButton(
                    onPressed: () => work.stop(job),
                    child: const Text('Stop'),
                  ),
              ],
            ),
        ],
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    ),
  );
}

Future<void> _review(
  BuildContext context,
  AgentController ctrl,
  Data job,
) async {
  final cover = job['gate'] == 'cover';
  final refs = cover
      ? ctrl.workspace
                .contentItem('${job['itemId']}')
                ?.sourceRefs
                .where(
                  (s) =>
                      s['reviewedByOwner'] == true && s['status'] == 'verified',
                )
                .toList() ??
            <Data>[]
      : ctrl.work.unchecked(job);
  final snapshot = jsonEncode(refs);
  final unsupported = job['unsupported'] as List? ?? const [];
  var title = '';
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      backgroundColor: shade,
      title: Text(cover ? 'Set cover title' : 'Review sources'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (cover)
                TextField(
                  autofocus: true,
                  maxLength: 100,
                  decoration: const InputDecoration(
                    labelText: 'Short title from checked facts',
                  ),
                  onChanged: (v) => title = v,
                ),
              for (final s in refs)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: SelectableText(
                    [
                      s['title'],
                      s['url'],
                      s['excerpt'] ?? s['claim'],
                    ].whereType<String>().join('\n'),
                  ),
                ),
              if (!cover && unsupported.isNotEmpty)
                SelectableText(
                  'Unconfirmed claims\n${unsupported.join('\n')}\nResolve these in chat before continuing.',
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Cancel'),
        ),
        if (cover || refs.isNotEmpty && unsupported.isEmpty)
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(cover ? 'Use title' : 'I checked the sources'),
          ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  final message = cover
      ? ctrl.work.supplyCover(job, title)
      : ctrl.work.confirmCheckedSources(job, snapshot);
  ScaffoldMessenger.maybeOf(context)
      ?.showSnackBar(SnackBar(content: Text(message)));
}

Future<void> _addSource(
  BuildContext context,
  AgentController ctrl,
  Data job,
) async {
  var link = '';
  final url = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: shade,
      title: const Text('Add source'),
      content: TextField(
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Public https link'),
        onChanged: (v) => link = v.trim(),
        onSubmitted: (v) => Navigator.pop(context, v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, link),
          child: const Text('Add'),
        ),
      ],
    ),
  );
  if (url == null || url.isEmpty || !context.mounted) return;
  final said = ctrl.work.addSource(job, url) ?? 'Paste a public https link.';
  ScaffoldMessenger.maybeOf(context)
      ?.showSnackBar(SnackBar(content: Text(said)));
}
