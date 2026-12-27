import 'package:material_ui/material_ui.dart';

import 'design.dart';
import '../data/operations.dart';
import '../data/workspace.dart';
import '../data/screenshot_numbers.dart';
import 'post_panel.dart';

/// Complete Channel Review, CSV Import, Audience Feedback & Experiments panel
/// (BRF-01..05, RES-01..05). Never invents channel metrics.
class ChannelReviewPanel extends StatefulWidget {
  const ChannelReviewPanel({
    super.key,
    required this.workspace,
    required this.onChanged,
    required this.onPostSummary,
    this.onDraftReply,
    this.onProblem,
    this.initialTab = 0,
    this.pickPicture,
    this.readPicture = ScreenshotNumbers.readText,
  });

  final int initialTab;
  final ValueChanged<Data>? onProblem;
  final Future<String?> Function()? pickPicture;
  final Future<String> Function(String path) readPicture;

  final Workspace workspace;
  final VoidCallback onChanged;
  final ValueChanged<String> onPostSummary;
  final ValueChanged<Data>? onDraftReply;

  @override
  State<ChannelReviewPanel> createState() => _ChannelReviewPanelState();
}

class _ChannelReviewPanelState extends State<ChannelReviewPanel> {
  Workspace get ws => widget.workspace;
  late int tab = widget.initialTab; // 0=Overview/Entry, 1=CSV Import, 2=Feedback, 3=Experiments
  DateTime selectedDate = DateTime.now().subtract(const Duration(days: 1));
  final Map<String, TextEditingController> _controllers = {};
  final _csvController = TextEditingController();
  String _csvStatus = '';
  String _feedbackStatus = '';
  bool _csvOk = true;
  String _manualStatus = '';
  bool _manualOk = true;
  String _csvChannel = 'YouTube';

  @override
  void initState() {
    super.initState();
    for (final ch in channels) {
      _controllers[ch] = TextEditingController();
    }
    _loadDate();
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    _csvController.dispose();
    super.dispose();
  }

  void _loadDate() {
    final rows = ws.rows('metrics');
    for (final ch in channels) {
      final hit = rows
          .where((m) => m['day'] == day(selectedDate) && m['channel'] == ch)
          .firstOrNull;
      _controllers[ch]!.text = hit?['count']?.toString() ?? '';
    }
  }

  void _saveManual() {
    final rows = ws.rows('metrics');
    for (final ch in channels) {
      final raw = _controllers[ch]!.text.trim();
      if (raw.isNotEmpty && (int.tryParse(raw) ?? -1) < 0) {
        setState(() {
          _manualOk = false;
          _manualStatus = 'Enter a non-negative whole number for $ch (or leave blank).';
        });
        return;
      }
    }
    rows.removeWhere((m) => m['day'] == day(selectedDate));
    var saved = 0;
    for (final ch in channels) {
      final raw = _controllers[ch]!.text.trim();
      if (raw.isNotEmpty) {
        rows.add({
          'day': day(selectedDate),
          'channel': ch,
          'count': int.parse(raw),
          'source': 'manual_entry',
        });
        saved++;
      }
    }
    ws.save();
    widget.onChanged();
    setState(() {
      _manualOk = true;
      _manualStatus = saved == 0
          ? 'Cleared entries for ${day(selectedDate)}.'
          : 'Saved $saved channel entr${saved == 1 ? "y" : "ies"} for ${day(selectedDate)}.';
    });
  }

  String _channelStateText(Map<String, dynamic> info) {
    final total = info['total'];
    final recorded = info['recordedDays'] as int;
    final last = info['lastRecordedDay'] as String?;
    if (total == null) return 'No data (7 days missing)';
    if (total == 0) return 'Observed 0 ${info["unit"]} ($recorded/7d)';
    final lastDt = last == null ? null : DateTime.tryParse(last);
    final stale = lastDt != null && DateTime.now().difference(lastDt).inDays > 2;
    return '$total ${info["unit"]} ($recorded/7d)'
        '${info["comparable"] == true ? " · vs ${info["priorWindowTotal"]}" : " · incomplete window"}'
        '${stale ? " · Stale" : ""}';
  }

  bool _reading = false;
  String _shotStatus = '';

  Future<void> _fromScreenshot() async {
    final path = await widget.pickPicture!();
    if (path == null || !mounted) return;
    setState(() {
      _reading = true;
      _shotStatus = '';
    });
    List<FoundNumber> found = const [];
    String? problem;
    try {
      found = ScreenshotNumbers.find(await widget.readPicture(path));
      if (found.isEmpty) problem = 'No clear number was found. Type it on the Overview tab.';
    } catch (e) {
      problem = e is StateError ? e.message : 'This picture could not be read.';
    }
    if (!mounted) return;
    setState(() {
      _reading = false;
      _shotStatus = problem ?? '';
    });
    if (problem != null) return;

    String? ch;
    DateTime? on;
    FoundNumber? pick;
    final typed = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, u) => AlertDialog(
          backgroundColor: shade,
          title: const Text('Check the number'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Which number is the total for one day?', style: small),
                  const SizedBox(height: 6),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final f in found.take(14))
                      Tooltip(
                        message: f.line,
                        child: ChoiceChip(
                          label: Text(f.rounded ? 'about ${f.value}' : '${f.value}'),
                          selected: pick == f,
                          onSelected: (_) => u(() {
                            pick = f;
                            typed.text = '${f.value}';
                          }),
                        ),
                      ),
                  ]),
                  if (pick != null) Text('From: ${pick!.line}', style: caption),
                  if (pick?.rounded == true)
                    Text('The screenshot shows a rounded number. Correct it if you know the exact one.', style: caption),
                  gap,
                  TextField(
                    controller: typed,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Number to save'),
                    onChanged: (_) => u(() {}),
                  ),
                  gap,
                  Wrap(spacing: 6, children: [
                    for (final c in channels)
                      ChoiceChip(
                        label: Text('$c ${c == 'YouTube' ? 'views' : 'impressions'}'),
                        selected: ch == c,
                        onSelected: (_) => u(() => ch = c),
                      ),
                  ]),
                  gap,
                  OutlinedButton.icon(
                    icon: const Icon(Icons.calendar_today_outlined, size: 16),
                    label: Text(on == null ? 'Which day is it for?' : day(on!)),
                    onPressed: () async {
                      final d = await showDatePicker(
                        context: ctx,
                        firstDate: DateTime(2020),
                        lastDate: DateTime.now(),
                        initialDate: on ?? DateTime.now().subtract(const Duration(days: 1)),
                      );
                      if (d != null && ctx.mounted) u(() => on = d);
                    },
                  ),
                  if (ch != null && on != null)
                    for (final m in ws.rows('metrics').where((m) => m['day'] == day(on!) && m['channel'] == ch))
                      Text('This replaces ${m['count']}, already saved for that day.', style: small.copyWith(color: amber)),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: ch == null || on == null || (int.tryParse(typed.text.trim()) ?? -1) < 0
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: const Text('Save number'),
            ),
          ],
        ),
      ),
    );
    final count = int.tryParse(typed.text.trim());
    if (ok != true || !mounted || count == null) return;
    ws.recordMetric(
      channel: ch!,
      on: on!,
      count: count,
      source: 'screenshot',
      rounded: pick?.rounded == true && pick!.value == count,
    );
    widget.onChanged();
    setState(() => _shotStatus = 'Saved $count for $ch on ${day(on!)}.');
    _loadDate();
  }

  Future<void> _addFeedback() async {
    String ch = 'YouTube', kind = 'question', text = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, u) => AlertDialog(
          backgroundColor: shade,
          title: const Text('Log audience feedback'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 6,
                children: [
                  for (final c in channels)
                    ChoiceChip(label: Text(c), selected: ch == c, onSelected: (_) => u(() => ch = c)),
                ],
              ),
              gap,
              Wrap(
                spacing: 6,
                children: [
                  for (final k in ['question', 'complaint', 'request'])
                    ChoiceChip(label: Text(k), selected: kind == k, onSelected: (_) => u(() => kind = k)),
                ],
              ),
              gap,
              TextField(
                decoration: const InputDecoration(labelText: 'Audience quote / summary (anonymized)'),
                maxLines: 3,
                onChanged: (v) => u(() => text = v),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: text.trim().isEmpty ? null : () => Navigator.pop(ctx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && text.trim().isNotEmpty) {
      ws.addFeedback(channel: ch, kind: kind, text: text);
      ws.save();
      widget.onChanged();
      setState(() {});
    }
  }

  Future<void> _importComments() async {
    var ch = 'YouTube', raw = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, u) => AlertDialog(
          backgroundColor: shade,
          title: const Text('Paste comments'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 6,
                children: [
                  for (final c in channels)
                    ChoiceChip(label: Text(c), selected: ch == c, onSelected: (_) => u(() => ch = c)),
                ],
              ),
              gap,
              TextField(
                decoration: const InputDecoration(
                  labelText: 'One comment per line',
                  helperText: 'Start a line with @name: to tell viewers apart.',
                ),
                minLines: 4,
                maxLines: 8,
                onChanged: (v) => u(() => raw = v),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: raw.trim().isEmpty ? null : () => Navigator.pop(ctx, true),
              child: const Text('Import'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final n = Operations.importComments(ws, raw, channel: ch);
    widget.onChanged();
    if (mounted) setState(() => _feedbackStatus = n == 0 ? 'No new comments found.' : 'Imported $n comment${n == 1 ? "" : "s"}.');
  }

  void _findRequests() {
    final found = ws.clusterAudienceSignals();
    if (found != null) {
      ws.save();
      widget.onChanged();
    }
    setState(() {
      _feedbackStatus = found == null ? 'No request from more than one viewer yet.' : '';
      if (found != null) tab = 3;
    });
  }

  Future<void> _addExperiment() async {
    String ch = 'YouTube', obs = '', hyp = '', exp = '', sig = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, u) => AlertDialog(
          backgroundColor: shade,
          title: const Text('Log one experiment'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 6,
                  children: [
                    for (final c in channels)
                      ChoiceChip(label: Text(c), selected: ch == c, onSelected: (_) => u(() => ch = c)),
                  ],
                ),
                gap,
                TextField(decoration: const InputDecoration(labelText: 'Observation (verified facts only)'), onChanged: (v) => obs = v),
                gap,
                TextField(decoration: const InputDecoration(labelText: 'Hypothesis (clearly labeled)'), onChanged: (v) => hyp = v),
                gap,
                TextField(
                  decoration: const InputDecoration(labelText: 'Next experiment'),
                  onChanged: (v) => u(() => exp = v),
                ),
                gap,
                TextField(decoration: const InputDecoration(labelText: 'Success signal'), onChanged: (v) => sig = v),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: exp.trim().isEmpty ? null : () => Navigator.pop(ctx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && exp.trim().isNotEmpty) {
      ws.addExperiment(channel: ch, observation: obs, hypothesis: hyp, experiment: exp, successSignal: sig);
      ws.save();
      widget.onChanged();
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final rev = ws.channelReview(windowDays: 7);
    final report = rev['channels'] as Map<String, dynamic>;

    return Dialog(
      backgroundColor: shade,
      insetPadding: const EdgeInsets.all(14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: line),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 660, maxHeight: 780),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Channel review & feedback', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
                        Text('X, LinkedIn, and YouTube stay separate · missing ≠ zero', style: small),
                      ],
                    ),
                  ),
                  action(Icons.close, 'Close', () => Navigator.pop(context)),
                ],
              ),
              gap,
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ChoiceChip(label: const Text('Overview'), selected: tab == 0, onSelected: (_) => setState(() => tab = 0)),
                  ChoiceChip(label:Text(ws.dueChecks(DateTime.now()).isEmpty?'Posts':'Posts · ${ws.dueChecks(DateTime.now()).length} due'),selected:tab==4,onSelected:(_)=>setState(()=>tab=4)),
                  ChoiceChip(label: const Text('Import'), selected: tab == 1, onSelected: (_) => setState(() => tab = 1)),
                  ChoiceChip(label: Text('Feedback (${ws.feedbackItems.length})'), selected: tab == 2, onSelected: (_) => setState(() => tab = 2)),
                  ChoiceChip(label: Text('Experiments (${ws.experiments.length})'), selected: tab == 3, onSelected: (_) => setState(() => tab = 3)),
                ],
              ),
              gap,
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if(tab==4)PostPanel(ws:ws,onProblem:widget.onProblem,changed:(){widget.onChanged();setState((){});}),
                      if (tab == 0) ...[
                        for (final ch in channels)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: pane(
                              Row(
                                children: [
                                  SizedBox(width: 78, child: Text(ch, style: label.copyWith(fontSize: 14.5))),
                                  Expanded(child: Text(_channelStateText(report[ch] as Map<String, dynamic>), style: small)),
                                ],
                              ),
                              color: studioCard,
                              padding: const EdgeInsets.all(12),
                            ),
                          ),
                        gap,
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () {
                                Navigator.pop(context);
                                widget.onPostSummary(ws.periodicBrief(monthly: false));
                              },
                              icon: const Icon(Icons.date_range_outlined, size: 17),
                              label: const Text('Weekly review → Chat'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () {
                                Navigator.pop(context);
                                widget.onPostSummary(ws.periodicBrief(monthly: true));
                              },
                              icon: const Icon(Icons.calendar_month_outlined, size: 17),
                              label: const Text('Monthly review → Chat'),
                            ),
                          ],
                        ),
                        gap,
                        const Divider(),
                        tile(
                          day(selectedDate),
                          'Choose day for manual entry',
                          Icons.calendar_today_outlined,
                          () async {
                            final d = await showDatePicker(
                              context: context,
                              firstDate: DateTime(2020),
                              lastDate: DateTime.now(),
                              initialDate: selectedDate,
                            );
                            if (d != null && mounted) {
                              setState(() {
                                selectedDate = d;
                                _loadDate();
                              });
                            }
                          },
                        ),
                        for (final ch in channels)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: TextField(
                              controller: _controllers[ch],
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: '$ch ${ch == "YouTube" ? "views" : "impressions"} (blank = unknown)',
                              ),
                            ),
                          ),
                        if (_manualStatus.isNotEmpty) ...[
                          Text(_manualStatus, style: small.copyWith(color: _manualOk ? mint : coral)),
                          const SizedBox(height: 6),
                        ],
                        FilledButton(onPressed: _saveManual, child: const Text('Save day results')),
                      ] else if (tab == 1) ...[
                        if (widget.pickPicture != null) ...[
                          Text('From a screenshot', style: label),
                          const SizedBox(height: 4),
                          Text('Read on this PC. No AI is used, and nothing is saved until you check the number.', style: small),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: _reading ? null : _fromScreenshot,
                            icon: const Icon(Icons.image_search_outlined, size: 17),
                            label: Text(_reading ? 'Reading…' : 'Choose a screenshot'),
                          ),
                          if (_shotStatus.isNotEmpty) Text(_shotStatus, style: small),
                          gap,
                          const Divider(),
                          Text('From a spreadsheet', style: label),
                          const SizedBox(height: 4),
                        ],
                        Text(
                          'Paste CSV lines (`YYYY-MM-DD,channel,count` or `YYYY-MM-DD,count`). Existing entries for the same date and channel are replaced cleanly.',
                          style: small,
                        ),
                        gap,
                        Wrap(
                          spacing: 6,
                          children: [
                            for (final ch in channels)
                              ChoiceChip(
                                label: Text('Default: $ch'),
                                selected: _csvChannel == ch,
                                onSelected: (_) => setState(() => _csvChannel = ch),
                              ),
                          ],
                        ),
                        gap,
                        TextField(
                          controller: _csvController,
                          maxLines: 6,
                          decoration: const InputDecoration(
                            hintText: 'date,channel,count\n2026-12-22,X,1400\n2026-12-22,YouTube,320',
                          ),
                        ),
                        gap,
                        if (_csvStatus.isNotEmpty) Text(_csvStatus, style: small.copyWith(color: _csvOk ? mint : amber)),
                        FilledButton.icon(
                          onPressed: () {
                            final n = ws.importMetricsCsv(_csvController.text, defaultChannel: _csvChannel);
                            ws.save();
                            widget.onChanged();
                            setState(() {
                              _csvOk = n > 0;
                              _csvStatus = n == 0
                                  ? 'No valid CSV rows found. Use YYYY-MM-DD,channel,count.'
                                  : 'Imported $n valid row${n == 1 ? "" : "s"}.';
                            });
                          },
                          icon: const Icon(Icons.upload_file_outlined, size: 17),
                          label: const Text('Import CSV rows'),
                        ),
                      ] else if (tab == 2) ...[
                        Text('Duplicate comments are automatically collapsed to avoid double-counting.', style: caption),
                        gap,
                        if (ws.feedbackItems.isEmpty) Text('No audience feedback logged yet.', style: small),
                        for (final f in ws.feedbackItems)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: pane(
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      statusBadge('${f["channel"]} · ${f["kind"]}', color: iris),
                                      Text(f['date'].toString(), style: caption),
                                      TextButton(
                                        onPressed: () {
                                          f['status'] = f['status'] == 'open' ? 'addressed' : 'open';
                                          ws.save();
                                          setState(() {});
                                        },
                                        child: Text(f['status'] == 'open' ? 'Mark done' : 'Reopen'),
                                      ),
                                      if (widget.onDraftReply != null)
                                        TextButton(
                                          onPressed: () {
                                            Navigator.pop(context);
                                            widget.onDraftReply!(f);
                                          },
                                          child: const Text('Draft a reply'),
                                        ),
                                      if (ws.tasks.any((t) => t['id'] == f['taskId']))
                                        Text('In your tasks', style: caption)
                                      else
                                        TextButton(
                                          onPressed: () => setState(() => ws.taskFromFeedback(f)),
                                          child: const Text('Make a task'),
                                        ),
                                    ],
                                  ),
                                  Text(f['text'].toString(), style: small),
                                ],
                              ),
                              color: studioCard,
                              padding: const EdgeInsets.all(12),
                            ),
                          ),
                        gap,
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            FilledButton.icon(
                              onPressed: _addFeedback,
                              icon: const Icon(Icons.add, size: 17),
                              label: const Text('Add feedback'),
                            ),
                            OutlinedButton(onPressed: _importComments, child: const Text('Paste comments')),
                            OutlinedButton(onPressed: _findRequests, child: const Text('Find repeated requests')),
                          ],
                        ),
                        if (_feedbackStatus.isNotEmpty) Text(_feedbackStatus, style: small),
                      ] else if(tab==3) ...[
                        Text('Separate verified observation, hypothesis, and one testable experiment.', style: caption),
                        gap,
                        if (ws.experiments.isEmpty) Text('No experiments logged yet.', style: small),
                        for (final e in ws.experiments)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: pane(
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      statusBadge('${e["channel"]} · ${e["status"]}', color: mint),
                                      TextButton(
                                        onPressed: () {
                                          e['status'] = e['status'] == 'active' ? 'completed' : 'active';
                                          ws.save();
                                          setState(() {});
                                        },
                                        child: Text(e['status'] == 'active' ? 'Complete' : 'Start'),
                                      ),
                                    ],
                                  ),
                                  Text('Experiment: ${e["experiment"]}', style: label.copyWith(fontSize: 14)),
                                  if ((e['observation'] as String? ?? '').isNotEmpty)
                                    Text('Observed: ${e["observation"]}', style: small),
                                  if ((e['hypothesis'] as String? ?? '').isNotEmpty)
                                    Text('Hypothesis: ${e["hypothesis"]}', style: caption),
                                ],
                              ),
                              color: studioCard,
                              padding: const EdgeInsets.all(12),
                            ),
                          ),
                        gap,
                        FilledButton.icon(
                          onPressed: _addExperiment,
                          icon: const Icon(Icons.add, size: 17),
                          label: const Text('Log experiment'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
