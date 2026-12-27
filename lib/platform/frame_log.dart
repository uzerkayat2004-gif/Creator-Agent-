import 'dart:io';
import 'dart:ui';

import 'package:flutter/scheduler.dart';

/// Writes frame times to the file named by CREATOR_AGENT_FRAME_LOG, so smoothness
/// can be measured on a release build. Does nothing when it is unset.
void startFrameLog() {
  final path = Platform.environment['CREATOR_AGENT_FRAME_LOG'];
  if (path == null || path.isEmpty) return;
  final file = File(path);
  SchedulerBinding.instance.addTimingsCallback((List<FrameTiming> frames) {
    final lines = StringBuffer();
    for (final f in frames) {
      lines.writeln(
        '${f.timestampInMicroseconds(FramePhase.vsyncStart)},'
        '${f.buildDuration.inMicroseconds},${f.rasterDuration.inMicroseconds},'
        '${f.totalSpan.inMicroseconds}',
      );
    }
    file.writeAsStringSync('$lines', mode: FileMode.append);
  });
}

/// Notes the wall-clock time of a startup step beside the frame log.
void markStart(String step) {
  final path = Platform.environment['CREATOR_AGENT_FRAME_LOG'];
  if (path == null || path.isEmpty) return;
  File('$path.start').writeAsStringSync('${DateTime.now().millisecondsSinceEpoch} $step\n', mode: FileMode.append);
}
