import 'package:material_ui/material_ui.dart';

import '../data/workspace.dart';
import '../engine/agent_controller.dart';
import 'design.dart';

/// Work started in Main Chat has no project page, so its state and controls
/// sit above the message box while it is open.
Widget homeWorkStrip(AgentController ctrl, {VoidCallback? openModels}) {
  final work = ctrl.work;
  final job = work.jobs
      .where((j) =>
          HomeWork.isHome(j['workspaceId']) &&
          j['status'] != 'cancelled' &&
          (work.canStop(j) || work.canContinue(j)))
      .firstOrNull;
  if (job == null) return const SizedBox.shrink();
  final failed = job['status'] == 'failed';
  return Padding(
    key: const ValueKey('home-work'),
    padding: const EdgeInsets.only(bottom: 6),
    child: pane(
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${job['title'] ?? 'Private work'}', style: label.copyWith(fontSize: 13.5), maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  job['gate'] == 'model' || job['gate'] == 'source_needed'
                      ? '${job['reason']}'
                      : work.statusLabel(job),
                  style: caption,
                  maxLines: job['gate'] == null ? 1 : 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (job['gate'] == 'model' && openModels != null)
            TextButton(onPressed: openModels, child: const Text('Open Models')),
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
                  if (ctrl.allPaused) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(said)));
                },
                child: Text(failed ? 'Retry' : 'Continue'),
              ),
            ),
          if (work.canStop(job) || failed) TextButton(onPressed: () => work.stop(job), child: const Text('Stop')),
        ],
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    ),
  );
}

Future<void> _addSource(BuildContext context, AgentController ctrl, Data job) async {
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
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, link), child: const Text('Add')),
      ],
    ),
  );
  if (url == null || url.isEmpty || !context.mounted) return;
  final said = ctrl.work.addSource(job, url) ?? 'Paste a public https link.';
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(said)));
}
