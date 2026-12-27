import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'design.dart';
import '../platform/voice_call.dart';

/// The call, over the chat it belongs to. No camera is used.
class CallScreen extends StatefulWidget {
  const CallScreen({super.key, required this.call, required this.onApprovals});

  final CallSession call;
  final VoidCallback onApprovals;

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  CallSession get call => widget.call;

  @override
  void initState() {
    super.initState();
    call.addListener(_changed);
    unawaited(call.start());
  }

  void _changed() {
    if (!mounted) return;
    if (call.phase == CallPhase.ended) {
      Navigator.of(context).pop();
    } else {
      setState(() {});
    }
  }

  @override
  void dispose() {
    call.removeListener(_changed);
    call.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final phase = call.phase;
    final active = phase == CallPhase.listening || phase == CallPhase.speaking;
    final waiting = call.ctrl.workspace.pendingApprovals.length;
    return Dialog(
      backgroundColor: shade,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: BorderSide(color: line),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 320),
                width: 116,
                height: 116,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: (active ? iris : muted).withValues(
                    alpha: active ? .24 : .1,
                  ),
                  border: Border.all(
                    color: active ? iris : line,
                    width: active ? 3 : 1,
                  ),
                ),
                child: Icon(
                  switch (phase) {
                    CallPhase.speaking => Icons.graphic_eq_rounded,
                    CallPhase.thinking ||
                    CallPhase.connecting => Icons.more_horiz_rounded,
                    CallPhase.listening => Icons.mic_rounded,
                    _ => Icons.mic_off_rounded,
                  },
                  size: 42,
                  color: ink,
                ),
              ),
              gap,
              Text(switch (phase) {
                CallPhase.connecting => 'Connecting…',
                CallPhase.listening => 'Listening',
                CallPhase.thinking => 'Working on it',
                CallPhase.speaking => 'Speaking',
                CallPhase.muted => 'Muted',
                CallPhase.dropped => 'Call dropped',
                CallPhase.unavailable => 'No microphone',
                CallPhase.ended => 'Call ended',
              }, style: label.copyWith(fontSize: 18)),
              Text(call.voiceLabel, style: caption),
              if (call.heard.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  '“${call.heard}”',
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: small.copyWith(color: ink),
                ),
              ],
              if (call.note.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  call.note,
                  textAlign: TextAlign.center,
                  maxLines: 6,
                  overflow: TextOverflow.ellipsis,
                  style: small,
                ),
              ],
              if (waiting > 0)
                TextButton(
                  onPressed: widget.onApprovals,
                  child: Text(
                    waiting == 1
                        ? 'Open the waiting decision'
                        : 'Open $waiting waiting decisions',
                  ),
                ),
              gapLg,
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  if (phase == CallPhase.dropped ||
                      phase == CallPhase.unavailable)
                    FilledButton(
                      onPressed: () => unawaited(call.start()),
                      child: Text(
                        phase == CallPhase.dropped ? 'Reconnect' : 'Try again',
                      ),
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: phase == CallPhase.connecting
                          ? null
                          : () => unawaited(call.toggleMute()),
                      icon: Icon(
                        phase == CallPhase.muted
                            ? Icons.mic_rounded
                            : Icons.mic_off_rounded,
                        size: 18,
                      ),
                      label: Text(phase == CallPhase.muted ? 'Unmute' : 'Mute'),
                    ),
                  if (phase == CallPhase.speaking ||
                      phase == CallPhase.thinking)
                    OutlinedButton(
                      onPressed: () => unawaited(call.stopSpeaking()),
                      child: const Text('Stop'),
                    ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: coral),
                    onPressed: () => unawaited(call.end()),
                    icon: const Icon(Icons.call_end_rounded, size: 18),
                    label: const Text('End call'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
