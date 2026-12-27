import 'package:material_ui/material_ui.dart';

import 'design.dart';
import '../data/workspace.dart';

class PostPanel extends StatefulWidget {
  const PostPanel({super.key, required this.ws, required this.changed, this.onProblem});
  final ValueChanged<Data>? onProblem;
  final Workspace ws;
  final VoidCallback changed;
  @override
  State<PostPanel> createState() => _PostPanelState();
}

class _PostPanelState extends State<PostPanel> {
  Workspace get ws => widget.ws;
  int shown = 6;
  String stamp(DateTime t) => t.toLocal().toString().substring(0, 16);
  void commit() {
    ws.save();
    setState(() {});
    widget.changed();
  }

  Future<void> edit([Data? r]) async {
    final isPost = r == null;
    var ch = r?['channel']?.toString() ?? 'YouTube';
    var format = 'Short';
    String account = 'Main',
        title = '',
        count = '',
        response = '',
        retention = '',
        lesson = '';
    String? error;
    DateTime date = DateTime.now();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (c, update) {
          Widget input(
            String label,
            ValueChanged<String> set, {
            String? initial,
            bool number = false,
          }) => Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextFormField(
              initialValue: initial,
              onChanged: set,
              keyboardType: number ? TextInputType.number : TextInputType.text,
              decoration: InputDecoration(labelText: label),
            ),
          );
          return AlertDialog(
            backgroundColor: shade,
            title: Text(isPost ? 'Track a published post' : 'Record results'),
            content: SizedBox(
              width: 410,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (isPost) ...[
                      Text(
                        'Private tracking only. No account connection or publishing.',
                        style: small,
                      ),
                      gap,
                      Wrap(
                        spacing: 5,
                        children: [
                          for (final channel in channels)
                            ChoiceChip(
                              label: Text(channel),
                              selected: ch == channel,
                              onSelected: (_) => update(() {
                                ch = channel;
                                format = ch == 'YouTube' ? 'Short' : 'Text';
                              }),
                            ),
                        ],
                      ),
                      gap,
                      input('Title or short description', (v) => title = v),
                      input(
                        'Account label',
                        (v) => account = v,
                        initial: account,
                      ),
                      Wrap(
                        spacing: 5,
                        children: [
                          for (final kind
                              in (ch == 'YouTube'
                                  ? ['Short', 'Long video', 'Live']
                                  : ['Text', 'Image', 'Video']))
                            ChoiceChip(
                              label: Text(kind),
                              selected: kind == format,
                              onSelected: (_) => update(() => format = kind),
                            ),
                        ],
                      ),
                    ] else ...[
                      Text(r['title'], style: label),
                      Text(
                        '$ch · ${r["format"]} · published ${stamp(ws.publishedAt(r))}',
                        style: small,
                      ),
                      gap,
                      input(
                        ws.metricLabel(r) == 'views' ? 'Views' : 'Impressions',
                        (v) => count = v,
                        number: true,
                      ),
                      input(
                        ch == 'X'
                            ? 'Replies (optional)'
                            : 'Comments (optional)',
                        (v) => response = v,
                        number: true,
                      ),
                      if (ch == 'YouTube')
                        input(
                          'Average viewed % (optional)',
                          (v) => retention = v,
                          number: true,
                        ),
                      input(
                        'What would you try next? (optional)',
                        (v) => lesson = v,
                      ),
                    ],
                    const SizedBox(height: 8),
                    Text(
                      isPost
                          ? 'Published · local time'
                          : 'Observed · local time',
                      style: small,
                    ),
                    Wrap(
                      spacing: 6,
                      children: [
                        TextButton.icon(
                          icon: const Icon(
                            Icons.calendar_today_outlined,
                            size: 16,
                          ),
                          label: Text(day(date)),
                          onPressed: () async {
                            final d = await showDatePicker(
                              context: c,
                              initialDate: date,
                              firstDate: DateTime(2000),
                              lastDate: DateTime.now(),
                            );
                            if (d != null && c.mounted) {
                              update(
                                () => date = DateTime(
                                  d.year,
                                  d.month,
                                  d.day,
                                  date.hour,
                                  date.minute,
                                ),
                              );
                            }
                          },
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.schedule, size: 17),
                          label: Text(stamp(date).substring(11)),
                          onPressed: () async {
                            final t = await showTimePicker(
                              context: c,
                              initialTime: TimeOfDay.fromDateTime(date),
                            );
                            if (t != null && c.mounted) {
                              update(
                                () => date = DateTime(
                                  date.year,
                                  date.month,
                                  date.day,
                                  t.hour,
                                  t.minute,
                                ),
                              );
                            }
                          },
                        ),
                      ],
                    ),
                    if (!isPost)
                      Text(
                        'Use the totals visible at this time. Another reading for the same minute replaces the previous one.',
                        style: caption,
                      ),
                    if (error != null)
                      Text(error!, style: small.copyWith(color: amber)),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  try {
                    final t = DateTime(
                      date.year,
                      date.month,
                      date.day,
                      date.hour,
                      date.minute,
                    );
                    if (isPost) {
                      ws.trackRelease(
                        title: title,
                        channel: ch,
                        account: account,
                        format: format,
                        published: t,
                      );
                    } else {
                      ws.observeRelease(
                        r,
                        observed: t,
                        count: int.parse(count.trim()),
                        responses: response.trim().isEmpty
                            ? null
                            : int.parse(response.trim()),
                        viewed: retention.trim().isEmpty
                            ? null
                            : double.parse(retention.trim()),
                        lesson: lesson,
                      );
                    }
                    Navigator.pop(c, true);
                  } on FormatException catch (e) {
                    update(
                      () => error = e.source == null
                          ? e.message
                          : 'Enter valid numbers for the results.',
                    );
                  }
                },
                child: Text(isPost ? 'Track post' : 'Save results'),
              ),
            ],
          );
        },
      ),
    );
    if (saved == true && mounted) commit();
  }

  @override
  Widget build(BuildContext context) {
    final current = DateTime.now();
    final due = ws.dueChecks(current);
    final list = [...due, ...ws.releases.where((r) => !due.contains(r))];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            Text(
              '${list.length} tracked · ${due.length} due for review',
              style: label,
            ),
            FilledButton.icon(
              icon: const Icon(Icons.add, size: 16),
              onPressed: () => edit(),
              label: const Text('Track a post'),
            ),
          ],
        ),
        gap,
        Text(
          'Check posts after 24 hours and 7 days. Comparisons use up to ten earlier posts on the same account, platform and format, at ages of 18–30 hours or 6–8 days. These manual snapshots stay separate from daily totals.',
          style: small,
        ),
        gap,
        if (list.isEmpty)
          Text(
            'Start with your latest post. Its next review will appear here and in your brief.',
            style: small,
          ),
        for (final r in list.take(shown)) ...[card(r, current), gap],
        if (shown < list.length)
          TextButton(
            onPressed: () => setState(() => shown += 6),
            child: const Text('Show more posts'),
          ),
      ],
    );
  }

  Widget card(Data r, DateTime t) {
    final next = ws.nextCheck(r, t);
    final checks = ws.checks(r);
    final p = checks.firstOrNull;
    return pane(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                '${r["channel"]} · ${r["account"]} · ${r["format"]}',
                style: caption,
              ),
              statusBadge(
                next.due
                    ? '${next.label} due'
                    : next.at == null
                    ? next.label
                    : '${next.label} · ${stamp(next.at!)}',
                color: next.due ? amber : iris,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(r['title'], style: label),
          Text('Published ${stamp(ws.publishedAt(r))}', style: caption),
          if (p != null) ...[
            gap,
            Text(ws.summaryOfPost(r, p), style: small.copyWith(color: ink)),
            Text(ws.comparePost(r, p), style: small),
            if (p['lesson'] != '')
              Text(
                'Next test · ${p["lesson"]}',
                style: small.copyWith(color: mint),
              ),
            if (checks.length > 1)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(
                  'Earlier results (${checks.length - 1})',
                  style: small,
                ),
                children: [
                  for (final old in checks.skip(1))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(ws.summaryOfPost(r, old), style: small),
                      subtitle: Text(
                        '${ws.comparePost(r, old)} ${old["lesson"]}',
                        style: caption,
                      ),
                    ),
                ],
              ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: () => edit(r),
                child: const Text('Record results'),
              ),
              if (widget.onProblem != null)
                TextButton(
                  onPressed: () => widget.onProblem!(r),
                  child: Text(
                    ws.openIncidents.any((i) => i['releaseId'] == r['id']) ? 'See the problem' : 'Report a problem',
                  ),
                ),
              if (p != null && p['lesson'] != '')
                TextButton(
                  onPressed:
                      ws.experiments.any(
                        (x) => x['checkId'] == '${r["id"]}|${p["at"]}',
                      )
                      ? null
                      : () {
                          final exp = ws.addExperiment(
                            channel: r['channel'],
                            observation:
                                '${r["title"]} · ${ws.summaryOfPost(r, p)}',
                            hypothesis:
                                'Test on another ${r["format"]} before drawing a conclusion.',
                            experiment: p['lesson'],
                            successSignal:
                                'Compare ${ws.metricLabel(r)} at the same age.',
                          );
                          exp['checkId'] = '${r["id"]}|${p["at"]}';
                          commit();
                        },
                  child: const Text('Save as experiment'),
                ),
            ],
          ),
        ],
      ),
      color: studioCard,
      padding: const EdgeInsets.all(14),
    );
  }
}
