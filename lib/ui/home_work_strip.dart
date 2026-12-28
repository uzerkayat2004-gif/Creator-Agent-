import 'package:material_ui/material_ui.dart';

import '../data/workspace.dart';
import '../engine/agent_controller.dart';
import 'design.dart';

/// Work started in Main Chat has no project page, so its state and controls
/// sit above the message box while it is open.
Widget homeWorkStrip(AgentController ctrl) {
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
                Text(work.statusLabel(job), style: caption, maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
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
