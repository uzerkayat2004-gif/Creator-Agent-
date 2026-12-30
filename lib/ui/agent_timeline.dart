import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'artwork_preview.dart';
import 'design.dart';
import '../data/workspace.dart';

/// Convert raw internal tool names (`ca_youtube_search`, `ca_add_source`, etc.)
/// into crisp Antigravity / Codex-style human verbs.
String humanizeToolName(String raw, {String status = 'done'}) {
  final t = raw
      .replaceFirst(RegExp(r'^(Running|Finished)\s+'), '')
      .replaceFirst(RegExp(r'\s+failed$'), '')
      .trim();
  final running = status == 'running';
  final failed = status == 'error';

  String pick(String ing, String ed, String base) =>
      failed ? '$base failed' : (running ? ing : ed);

  return switch (t) {
    'ca_state_goal' => pick('Checking your request', 'Checked your request', 'Request check'),
    'ai_reply' => pick('Replying', 'Replied', 'Reply'),
    'ca_youtube_search' => pick('Searching YouTube', 'Searched YouTube', 'YouTube search'),
    'ca_youtube_channel' => pick('Checking YouTube channel', 'Checked YouTube channel', 'Channel check'),
    'ca_youtube_transcript' => pick('Reading YouTube transcript', 'Read YouTube transcript', 'Transcript'),
    'ca_web_search' || 'web_search' => pick('Searching the web', 'Searched the web', 'Web search'),
    'ca_web_fetch' || 'web_fetch' => pick('Reading web page', 'Read web page', 'Web fetch'),
    'ca_computer_observe' => pick('Waiting for window review', 'Reviewed app controls', 'Window review'),
    'ca_computer_act' => pick('Waiting for your approval', 'Requested app action', 'App action'),
    'ca_browser_open' => pick('Opening page in browser', 'Opened page in browser', 'Browser open'),
    'ca_browser_snapshot' => pick('Capturing page snapshot', 'Captured page snapshot', 'Browser snapshot'),
    'ca_browser_act' => pick('Using agent browser', 'Used agent browser', 'Browser action'),
    'ca_browser_tabs' => pick('Checking browser tabs', 'Checked browser tabs', 'Browser tabs'),
    'ca_sign_in_request' => pick('Checking your sign-in', 'Checked your sign-in', 'Sign-in'),
    'ca_media_search' => pick('Searching public media', 'Searched public media', 'Media search'),
    'ca_download_asset' => pick('Downloading asset', 'Downloaded asset', 'Asset download'),
    'ca_x_search' => pick('Searching X posts', 'Searched X posts', 'X search'),
    'ca_reddit_search' => pick('Searching Reddit', 'Searched Reddit', 'Reddit search'),
    'ca_feed_fetch' => pick('Reading RSS feed', 'Read RSS feed', 'RSS feed'),
    'ca_github_activity' => pick('Checking GitHub activity', 'Checked GitHub activity', 'GitHub'),
    'ca_add_source' => pick('Saving project source', 'Saved project source', 'Save source'),
    'ca_get_shots' => pick('Loading shot list', 'Loaded shot list', 'Shot list'),
    'ca_set_shots' => pick('Updating shot list', 'Updated shot list', 'Shot list'),
    'ca_tts_generate' => pick('Generating voiceover', 'Generated voiceover', 'Voiceover'),
    'ca_transcribe_audio' => pick('Transcribing audio', 'Transcribed audio', 'Transcription'),
    'ca_video_edit' => pick('Editing video', 'Edited video', 'Video edit'),
    'ca_media_probe' => pick('Inspecting media', 'Inspected media', 'Media probe'),
    'ca_extract_frames' => pick('Extracting keyframes', 'Extracted keyframes', 'Frame extract'),
    'ca_generate_cover' => pick('Generating cover PNG', 'Generated cover PNG', 'Cover design'),
    'ca_render_hyperframes' => pick('Rendering MP4', 'Rendered MP4', 'HyperFrames render'),
    'ca_render_diagram' => pick('Rendering diagram PNG', 'Rendered diagram PNG', 'Diagram render'),
    'ca_scaffold_remotion' => pick('Scaffolding Remotion', 'Scaffolded Remotion', 'Remotion scaffold'),
    'ca_read_pdf' => pick('Reading PDF', 'Read PDF', 'PDF read'),
    'ca_list_shared_folder' => pick('Looking in shared folder', 'Looked in shared folder', 'Shared folder'),
    'ca_copy_shared_file' => pick('Copying shared file', 'Copied shared file', 'Shared file'),
    'ca_list_project_files' => pick('Listing project files', 'Listed project files', 'Project files'),
    'ca_read_project_file' => pick('Reading project file', 'Read project file', 'Read file'),
    'ca_write_project_file' => pick('Saving project file', 'Saved project file', 'Write file'),
    'ca_delegate_to_role' => pick('Delegating to specialist', 'Delegated to specialist', 'Delegation'),
    'ca_find_project' => pick('Inspecting project', 'Inspected project', 'Project lookup'),
    'ca_list_projects' => pick('Listing projects', 'Listed projects', 'Projects'),
    'ca_read_project_thread' => pick('Reading specialist thread', 'Read specialist thread', 'Read thread'),
    'ca_memory_search' || 'memory_search' => pick('Searching memory', 'Searched memory', 'Memory search'),
    'ca_memory_save' => pick('Saving to memory', 'Saved to memory', 'Memory save'),
    'ca_request_approval' => pick('Requesting approval', 'Queued approval', 'Approval'),
    'ca_record_draft' => pick('Saving draft pair', 'Saved draft pair', 'Draft pair'),
    'ca_revise_draft' => pick('Revising draft', 'Revised draft', 'Draft revision'),
    'ca_list_recent_drafts' => pick('Checking recent drafts', 'Checked recent drafts', 'Drafts'),
    'ca_get_metrics' => pick('Checking metrics', 'Checked metrics', 'Metrics'),
    'ca_get_brief' => pick('Building brief', 'Built brief', 'Daily brief'),
    'ca_add_milestone' => pick('Adding milestone', 'Added milestone', 'Milestone'),
    'ca_add_task' => pick('Adding task', 'Added task', 'Task'),
    'ca_reschedule_task' => pick('Moving task', 'Moved task', 'Task'),
    'ca_add_experiment' => pick('Logging experiment', 'Logged experiment', 'Experiment'),
    'ca_list_tools' => pick('Checking local tools', 'Checked local tools', 'Tool check'),
    _ => t.replaceFirst(RegExp(r'^ca_'), '').replaceAll('_', ' ').trim(),
  };
}

IconData _iconForTool(String raw) {
  final t = raw.toLowerCase();
  if (t.contains('youtube')) return Icons.play_circle_outline_rounded;
  if (t.contains('web_') || t.contains('feed') || t.contains('x_search') || t.contains('reddit')) {
    return Icons.public_rounded;
  }
  if (t.contains('browser') || t.contains('snapshot')) return Icons.web_outlined;
  if (t.contains('cover') || t.contains('diagram') || t.contains('media_search')) {
    return Icons.image_outlined;
  }
  if (t.contains('video') || t.contains('hyperframes') || t.contains('remotion') || t.contains('frame')) {
    return Icons.movie_outlined;
  }
  if (t.contains('tts') || t.contains('transcribe')) return Icons.graphic_eq_rounded;
  if (t.contains('file') || t.contains('pdf') || t.contains('source')) {
    return Icons.description_outlined;
  }
  if (t.contains('delegate')) return Icons.swap_horiz_rounded;
  if (t.contains('memory')) return Icons.auto_awesome_outlined;
  if (t.contains('approval')) return Icons.shield_outlined;
  return Icons.build_outlined;
}

/// Only the clock repaints for each elapsed second, not the activity card.
class AgentElapsedLabel extends StatefulWidget {
  const AgentElapsedLabel({super.key, required this.start, required this.style});
  final DateTime start;
  final TextStyle style;

  @override
  State<AgentElapsedLabel> createState() => _AgentElapsedLabelState();
}

class _AgentElapsedLabelState extends State<AgentElapsedLabel> {
  Timer? _tick;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (TickerMode.of(context)) {
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _tick?.cancel();
      _tick = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final seconds = DateTime.now().difference(widget.start).inSeconds.clamp(0, 36000);
    return Text(
      "${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}",
      style: widget.style,
    );
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }
}

/// Animated Antigravity / Codex-style "Thinking…" pulse row with live ticking
/// elapsed seconds and optional Stop action — shown while waiting for first token.
class WorkingPulseRow extends StatefulWidget {
  const WorkingPulseRow({
    super.key,
    required this.phase,
    this.effortLabel,
    this.startedAt,
    this.onStop,
  });

  final String phase;
  final String? effortLabel;
  final DateTime? startedAt;
  final VoidCallback? onStop;

  @override
  State<WorkingPulseRow> createState() => _WorkingPulseRowState();
}

class _WorkingPulseRowState extends State<WorkingPulseRow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) || !TickerMode.of(context)) {
      _pulse.stop();
      _pulse.value = 1;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final elapsed = widget.startedAt == null
        ? 0
        : DateTime.now().difference(widget.startedAt!).inSeconds.clamp(0, 3600);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedBuilder(
            animation: _pulse,
            builder: (_, _) => Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: mint.withValues(alpha: 0.35 + _pulse.value * 0.65),
              ),
            ),
          ),
          const SizedBox(width: 9),
          Flexible(
            child: Text(
              widget.phase.isEmpty ? 'Thinking…' : '${widget.phase}…',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: muted,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (widget.effortLabel != null && widget.effortLabel!.isNotEmpty) ...[
            const SizedBox(width: 7),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
              decoration: BoxDecoration(
                color: studioHover,
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                widget.effortLabel!,
                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: muted),
              ),
            ),
          ],
          if (elapsed > 0) ...[
            const SizedBox(width: 8),
            Text(
              '${elapsed}s',
              style: caption.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
                color: dim,
              ),
            ),
          ],
          if (widget.onStop != null) ...[
            const SizedBox(width: 10),
            InkWell(
              onTap: widget.onStop,
              borderRadius: BorderRadius.circular(99),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: coral.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: coral.withValues(alpha: 0.25)),
                ),
                child: Text(
                  'Stop',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: coral),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Collapsible Antigravity / Codex-style execution timeline with a vertical
/// connecting rail, humanized tool verbs, live ticking elapsed timer, round
/// badge, and crisp light/dark-aware JSON inspector drawer.
class AgentStepTimeline extends StatefulWidget {
  const AgentStepTimeline({
    super.key,
    required this.steps,
    this.lightSurface = true,
    this.initiallyExpanded = false,
    this.phaseLabel,
    this.toolRound,
    this.startedAt,
  });

  final List<Data> steps;
  final bool lightSurface;
  final bool initiallyExpanded;
  final String? phaseLabel;
  final int? toolRound;
  final DateTime? startedAt;

  @override
  State<AgentStepTimeline> createState() => _AgentStepTimelineState();
}

class _AgentStepTimelineState extends State<AgentStepTimeline> {
  late bool _expanded;
  bool get _isRunning => widget.steps.any((s) => s['status'] == 'running');

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded || _isRunning;
  }

  @override
  void didUpdateWidget(covariant AgentStepTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isRunning) _expanded = true;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.steps.isEmpty) return const SizedBox.shrink();
    final running = widget.steps.where((s) => s['status'] == 'running').length;
    final errors = widget.steps.where((s) => s['status'] == 'error').length;
    final totalMs = widget.steps.fold<int>(
      0,
      (sum, s) => sum + ((s['durationMs'] as num?)?.toInt() ?? 0),
    );
    final fg = ink;
    final sub = muted;
    // Crisp neutral surface matching Creator Agent's light Antigravity/Grok studio.
    final bg = studioCard;
    final border = line;
    final railColor = line;

    final summaryText = running > 0
        ? '${widget.phaseLabel?.isNotEmpty == true ? widget.phaseLabel! : "Working on ${widget.steps.length} step${widget.steps.length == 1 ? "" : "s"}"}…'
        : errors > 0
        ? '${widget.steps.length} step${widget.steps.length == 1 ? "" : "s"} · $errors error${errors == 1 ? "" : "s"}'
        : '${widget.steps.length} step${widget.steps.length == 1 ? "" : "s"} completed'
              '${totalMs > 0 ? " · ${(totalMs / 1000).toStringAsFixed(1)}s" : ""}';

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: running > 0 ? mint.withValues(alpha: 0.35) : border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              child: Row(
                children: [
                  if (running > 0)
                    SizedBox(
                      width: 13,
                      height: 13,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: mint,
                      ),
                    )
                  else
                    Icon(
                      errors > 0 ? Icons.warning_amber_rounded : Icons.check_circle_rounded,
                      size: 15,
                      color: errors > 0 ? amber : mint,
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      summaryText,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: fg,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (widget.toolRound != null && widget.toolRound! > 0) ...[
                    Container(
                      margin: const EdgeInsets.only(right: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: studioHover,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        'Step ${widget.toolRound}',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: sub,
                        ),
                      ),
                    ),
                  ],
                  if (running > 0 && widget.startedAt != null) ...[
                    AgentElapsedLabel(
                      start: widget.startedAt!,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: mint,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  Icon(
                    _expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                    size: 17,
                    color: sub,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            Divider(height: 1, color: border),
            Padding(
              padding: const EdgeInsets.fromLTRB(11, 8, 11, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (int i = 0; i < widget.steps.length; i++)
                    _StepRow(
                      step: widget.steps[i],
                      isLast: i == widget.steps.length - 1,
                      railColor: railColor,
                      border: border,
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StepRow extends StatefulWidget {
  const _StepRow({
    required this.step,
    required this.isLast,
    required this.railColor,
    required this.border,
  });

  final Data step;
  final bool isLast;
  final Color railColor;
  final Color border;

  @override
  State<_StepRow> createState() => _StepRowState();
}

class _StepRowState extends State<_StepRow> {
  bool _showRaw = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.step;
    final status = s['status']?.toString() ?? 'done';
    final toolRaw = s['tool']?.toString() ?? s['label']?.toString() ?? 'Step';
    final humanLabel = humanizeToolName(toolRaw, status: status);
    final ms = (s['durationMs'] as num?)?.toInt();
    final preview = s['preview']?.toString();
    final raw = s['raw']?.toString();
    final color = switch (status) {
      'running' => mint,
      'error' => coral,
      _ => muted,
    };
    final icon = status == 'running'
        ? Icons.sync_rounded
        : status == 'error'
        ? Icons.error_outline_rounded
        : _iconForTool(toolRaw);

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Left vertical connecting rail like Antigravity / Codex
          SizedBox(
            width: 20,
            child: Column(
              children: [
                const SizedBox(height: 2),
                Icon(icon, size: 14, color: color),
                if (!widget.isLast)
                  Expanded(
                    child: Container(
                      width: 1.5,
                      margin: const EdgeInsets.symmetric(vertical: 3),
                      color: widget.railColor,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: widget.isLast ? 2 : 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: raw == null || raw.isEmpty
                        ? null
                        : () => setState(() => _showRaw = !_showRaw),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            humanLabel,
                            style: TextStyle(
                              fontSize: 12.6,
                              fontWeight: FontWeight.w500,
                              color: ink,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (ms != null && ms > 0)
                          Text(
                            '${(ms / 1000).toStringAsFixed(1)}s',
                            style: TextStyle(
                              fontSize: 11,
                              color: dim,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        if (raw != null && raw.isNotEmpty) ...[
                          const SizedBox(width: 4),
                          Icon(
                            _showRaw ? Icons.unfold_less_rounded : Icons.code_rounded,
                            size: 13,
                            color: dim,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (preview != null && preview.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Text(
                        preview,
                        style: TextStyle(fontSize: 11.5, color: muted),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  if (_showRaw && raw != null && raw.isNotEmpty)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(top: 5),
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: shade,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: widget.border),
                      ),
                      child: SelectableText(
                        raw,
                        style: TextStyle(
                          fontSize: 11,
                          fontFamily: 'Consolas',
                          color: ink,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Expandable inline source/video strip returned by Researcher / YouTube / Web tools.
/// Shows 4 crisp cards up front with a clean "+N more sources" toggle when needed.
Widget richSourceStrip({
  required List<Data> cards,
  required ValueChanged<String> onOpenUrl,
  bool lightSurface = false,
}) {
  if (cards.isEmpty) return const SizedBox.shrink();
  return _ExpandableSourceStrip(
    cards: cards,
    onOpenUrl: onOpenUrl,
    lightSurface: lightSurface,
  );
}

class _ExpandableSourceStrip extends StatefulWidget {
  const _ExpandableSourceStrip({
    required this.cards,
    required this.onOpenUrl,
    required this.lightSurface,
  });

  final List<Data> cards;
  final ValueChanged<String> onOpenUrl;
  final bool lightSurface;

  @override
  State<_ExpandableSourceStrip> createState() => _ExpandableSourceStripState();
}

class _ExpandableSourceStripState extends State<_ExpandableSourceStrip> {
  bool _showAll = false;

  @override
  Widget build(BuildContext context) {
    final visible = _showAll ? widget.cards : widget.cards.take(4).toList();
    final remaining = widget.cards.length - 4;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 7,
            children: [
              for (final c in visible)
                Material(
                  color: widget.lightSurface ? glassStrong : studioCard,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    onTap: () {
                      final u = c['url']?.toString() ?? '';
                      if (u.startsWith('http')) widget.onOpenUrl(u);
                    },
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 165, maxWidth: 250),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: line,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                c['kind'] == 'youtube'
                                    ? Icons.play_circle_fill_rounded
                                    : c['kind'] == 'reddit'
                                    ? Icons.forum_outlined
                                    : Icons.public_rounded,
                                size: 13,
                                color: c['kind'] == 'youtube' ? coral : iris,
                              ),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  c['meta']?.toString() ?? c['kind']?.toString() ?? 'Source',
                                  style: TextStyle(
                                    fontSize: 10.8,
                                    color: muted,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            c['title']?.toString() ?? 'Link',
                            style: TextStyle(
                              fontSize: 12.2,
                              fontWeight: FontWeight.w600,
                              color: ink,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (remaining > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: InkWell(
                borderRadius: BorderRadius.circular(99),
                onTap: () => setState(() => _showAll = !_showAll),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  child: Text(
                    _showAll ? 'Show fewer sources' : '+$remaining more sources',
                    style: TextStyle(
                      fontSize: 11.8,
                      fontWeight: FontWeight.w600,
                      color: muted,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Inline media preview card (displays real Cover PNG / Keyframe JPG, or playable
/// MP4 / MP3 card with both Play and Show-in-folder actions).
Widget inlineMediaCard({
  required BuildContext context,
  required String filePath,
  required VoidCallback onPlay,
  required VoidCallback onReveal,
  bool lightSurface = false,
}) {
  final lower = filePath.toLowerCase();
  final exists = File(filePath).existsSync();
  final name = filePath.split(RegExp(r'[\\/]')).last;
  final isImage = RegExp(r'\.(png|jpg|jpeg|webp)$').hasMatch(lower);
  final isVideo = RegExp(r'\.(mp4|mov|m4v|webm|mkv)$').hasMatch(lower);
  final isAudio = RegExp(r'\.(mp3|wav|m4a)$').hasMatch(lower);
  final fg = ink;
  final sub = muted;

  return Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Container(
      constraints: const BoxConstraints(maxWidth: 320),
      decoration: BoxDecoration(
        color: lightSurface ? glassStrong : studioCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: line,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isImage && exists)
            GestureDetector(
              onTap: onPlay,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 210),
                child: Image(
                  image: artworkPreview(filePath),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox(
                    height: 80,
                    child: Center(child: Icon(Icons.broken_image_outlined)),
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(
                  isVideo
                      ? Icons.movie_rounded
                      : isAudio
                      ? Icons.graphic_eq_rounded
                      : isImage
                      ? Icons.image_rounded
                      : Icons.description_rounded,
                  size: 18,
                  color: isVideo ? iris : isAudio ? mint : amber,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w600, color: fg),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        exists
                            ? (isVideo ? 'Video · Ready to play' : isAudio ? 'Audio · Ready to play' : isImage ? 'Preview image' : 'Generated file')
                            : 'File missing',
                        style: TextStyle(fontSize: 11.2, color: sub),
                      ),
                    ],
                  ),
                ),
                if (exists) ...[
                  IconButton(
                    tooltip: isVideo || isAudio ? 'Play' : 'Open',
                    visualDensity: VisualDensity.compact,
                    onPressed: onPlay,
                    icon: Icon(isVideo || isAudio ? Icons.play_arrow_rounded : Icons.open_in_new_rounded, size: 19, color: fg),
                  ),
                  IconButton(
                    tooltip: 'Show in folder',
                    visualDensity: VisualDensity.compact,
                    onPressed: onReveal,
                    icon: Icon(Icons.folder_open_rounded, size: 17, color: sub),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// Extract compact clickable source cards from any tool result map.
List<Data> extractSourceCards(String tool, Map<String, dynamic> res) {
  final cards = <Data>[];
  if (tool == 'ca_youtube_search' || tool == 'ca_youtube_channel') {
    for (final v in ((res['videos'] as List?) ?? const []).take(4)) {
      if (v is! Map) continue;
      final views = v['viewCount'];
      final metaParts = [
        if ((v['channel']?.toString() ?? '').isNotEmpty) v['channel'].toString(),
        if (views is num) '${_compactNum(views)} views',
      ];
      cards.add({
        'kind': 'youtube',
        'title': v['title']?.toString() ?? 'YouTube Video',
        'url': v['url']?.toString() ?? '',
        'meta': metaParts.join(' · '),
      });
    }
  } else if (tool == 'ca_web_search' || tool == 'ca_x_search') {
    for (final r in ((res['results'] as List?) ?? const []).take(4)) {
      if (r is! Map) continue;
      cards.add({
        'kind': tool == 'ca_x_search' ? 'x' : 'web',
        'title': r['title']?.toString() ?? 'Web result',
        'url': r['url']?.toString() ?? '',
        'meta': [r['engine'], r['date']].where((e) => e != null && e.toString().isNotEmpty).join(' · '),
      });
    }
  } else if (tool == 'ca_reddit_search') {
    for (final r in ((res['posts'] as List?) ?? const []).take(4)) {
      if (r is! Map) continue;
      cards.add({
        'kind': 'reddit',
        'title': r['title']?.toString() ?? 'Reddit post',
        'url': r['url']?.toString() ?? '',
        'meta': r['subreddit']?.toString() ?? r['date']?.toString() ?? 'Reddit',
      });
    }
  }
  return cards;
}

String _compactNum(num n) {
  if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
  if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}K';
  return n.toString();
}

/// Format compact JSON preview for the expandable tool step drawer.
String compactToolJson(dynamic obj, {int maxLen = 700}) {
  try {
    final s = const JsonEncoder.withIndent('  ').convert(obj);
    return s.length <= maxLen ? s : '${s.substring(0, maxLen)}…';
  } catch (_) {
    return obj.toString();
  }
}

/// Goal Mode live card rendered inside the project details pane & chat.
Widget goalProgressCard({
  required Data goal,
  required VoidCallback? onRun,
  required VoidCallback? onOpen,
  String openLabel = 'Open',
  VoidCallback? onStop,
  VoidCallback? onContinue,
}) {
  final steps = ((goal['steps'] as List?) ?? const []).cast<Data>();
  final done = steps.where((s) => s['status'] == 'done').length;
  final pct = steps.isEmpty ? 0.0 : done / steps.length;
  return pane(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.flag_rounded, size: 16, color: mint),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                goal['title']?.toString() ?? 'Active Goal',
                style: label.copyWith(fontSize: 13.5),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              '$done/${steps.length}',
              style: caption.copyWith(color: mint, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: pct,
            minHeight: 4.5,
            color: mint,
            backgroundColor: tone(0x18000000, 0x24FFFFFF),
          ),
        ),
        const SizedBox(height: 6),
        for (final s in steps)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                Icon(
                  s['status'] == 'done'
                      ? Icons.check_circle_rounded
                      : s['status'] == 'running'
                      ? Icons.sync_rounded
                      : s['status'] == 'error'
                      ? Icons.error_outline_rounded
                      : Icons.radio_button_unchecked,
                  size: 13,
                  color: s['status'] == 'done'
                      ? mint
                      : s['status'] == 'running'
                      ? amber
                      : s['status'] == 'error'
                      ? coral
                      : dim,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${s["title"]}',
                    style: caption.copyWith(
                      color: s['status'] == 'done' ? ink : muted,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        if (goal['reason'] != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(goal['reason'], style: small.copyWith(color: amber)),
          ),
        if (onRun != null ||
            onOpen != null ||
            onStop != null ||
            onContinue != null) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            children: [
              if (onRun != null && goal['status'] != 'running')
                TextButton.icon(
                  onPressed: onRun,
                  icon: const Icon(Icons.play_arrow_rounded, size: 16),
                  label: const Text('Run goal'),
                ),
              if (onStop != null)
                TextButton.icon(
                  onPressed: onStop,
                  icon: const Icon(Icons.stop_rounded, size: 16),
                  label: const Text('Stop'),
                ),
              if (onContinue != null)
                TextButton.icon(
                  onPressed: onContinue,
                  icon: const Icon(Icons.play_arrow_rounded, size: 16),
                  label: Text(goal['status'] == 'failed' ? 'Retry' : 'Continue'),
                ),
              if (onOpen != null)
                TextButton(
                  onPressed: onOpen,
                  child: Text(openLabel),
                ),
            ],
          ),
        ],
      ],
    ),
    color: studioCard,
    borderColor: mint.withValues(alpha: 0.28),
    padding: const EdgeInsets.all(12),
  );
}
