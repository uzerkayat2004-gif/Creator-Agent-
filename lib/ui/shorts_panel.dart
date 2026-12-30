import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'design.dart';
import '../platform/desktop_shell.dart';
import '../data/workspace.dart';

/// Dedicated YouTube History Short production workspace (VID-01..04, ROL-04..05):
/// - Deliverable mode (research / outline / shot_list / full_cut)
/// - Sources with verified/disputed/unverified status
/// - Ordered scene/shot list editor with total duration & missing creator inputs
/// - Cover alternatives (changing selected cover invalidates pending approvals)
/// - One-click handoff to Producer or local FFmpeg assembly
class ShortsProductionPanel extends StatefulWidget {
  const ShortsProductionPanel({
    super.key,
    this.onOpenUrl,
    required this.workspace,
    required this.project,
    required this.onChanged,
    required this.onAssembleVideo,
    required this.onAskProducer,
    this.onRenderHyperframes,
    this.onGenerateVoiceover,
    this.onGenerateCover,
    this.initialTab = 0,
  });

  final ValueChanged<String>? onOpenUrl;
  final Workspace workspace;
  final Data project;
  final VoidCallback onChanged;
  final VoidCallback onAssembleVideo;
  final VoidCallback onAskProducer;
  final VoidCallback? onRenderHyperframes;
  final VoidCallback? onGenerateVoiceover;
  final VoidCallback? onGenerateCover;
  final int initialTab;

  @override
  State<ShortsProductionPanel> createState() => _ShortsProductionPanelState();
}

class _ShortsProductionPanelState extends State<ShortsProductionPanel> {
  Workspace get ws => widget.workspace;
  Data get p => widget.project;

  late int tab; // 0=Shots, 1=Sources, 2=Covers

  @override
  void initState() {
    super.initState();
    tab = widget.initialTab.clamp(0, 2);
  }

  void _openExternal(String raw) {
    if (!Platform.isWindows || raw.trim().isEmpty) return;
    final uri = Uri.tryParse(raw.trim());
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      widget.onOpenUrl?.call(uri.toString());
    } else if (File(raw).existsSync()) {
      unawaited(DesktopShell.openExternal(raw));
    }
  }

  void _commit() {
    ws.save();
    widget.onChanged();
    if (mounted) setState(() {});
  }

  Future<void> _addSource() async {
    String title = '', url = '', claim = '', status = 'unverified';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, u) => AlertDialog(
          backgroundColor: shade,
          title: const Text('Add source'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  decoration: const InputDecoration(labelText: 'Source title'),
                  onChanged: (v) => u(() => title = v),
                ),
                gap,
                TextField(
                  decoration: const InputDecoration(labelText: 'URL (optional)'),
                  onChanged: (v) => url = v,
                ),
                gap,
                TextField(
                  decoration: const InputDecoration(labelText: 'Fact / claim checked'),
                  maxLines: 2,
                  onChanged: (v) => claim = v,
                ),
                gap,
                Wrap(
                  spacing: 6,
                  children: [
                    for (final s in ['verified', 'disputed', 'unverified'])
                      ChoiceChip(
                        label: Text(s=='verified'?'I checked this':s),
                        selected: status == s,
                        onSelected: (_) => u(() => status = s),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: title.trim().isEmpty ? null : () => Navigator.pop(ctx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && title.trim().isNotEmpty) {
      final item=ws.addProjectSource(p, title: title, url: url, claim: claim, status: status);
      item['reviewedByOwner']=status=='verified';
      _commit();
    }
  }

  Future<void> _replaceSource(Data source) async {
    String title = source['title']?.toString() ?? '';
    String url = source['url']?.toString() ?? '';
    String claim = source['claim']?.toString() ?? '';
    String status = source['status']?.toString() ?? 'unverified';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, u) => AlertDialog(
          backgroundColor: shade,
          title: const Text('Replace source'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  decoration: const InputDecoration(labelText: 'Source title'),
                  controller: TextEditingController(text: title),
                  onChanged: (v) => title = v,
                ),
                gap,
                TextField(
                  decoration: const InputDecoration(labelText: 'URL (optional)'),
                  controller: TextEditingController(text: url),
                  onChanged: (v) => url = v,
                ),
                gap,
                TextField(
                  decoration: const InputDecoration(labelText: 'Fact / claim checked'),
                  controller: TextEditingController(text: claim),
                  maxLines: 2,
                  onChanged: (v) => claim = v,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Replace and flag script'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && title.trim().isNotEmpty) {
      ws.replaceProjectSource(
        p,
        source['id'].toString(),
        title: title,
        url: url,
        claim: claim,
        status: status,
      );
      _commit();
    }
  }

  Future<void> _addShot() async {
    String visual = '', narration = '', captionText = '', assetStatus = 'needed';
    num? durationSec = 6;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, u) => AlertDialog(
          backgroundColor: shade,
          title: const Text('Add scene / shot'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  decoration: const InputDecoration(labelText: 'Visual framing / B-roll'),
                  maxLines: 2,
                  onChanged: (v) => visual = v,
                ),
                gap,
                TextField(
                  decoration: const InputDecoration(labelText: 'Narration line'),
                  maxLines: 2,
                  onChanged: (v) => narration = v,
                ),
                gap,
                TextField(
                  decoration: const InputDecoration(labelText: 'On-screen caption'),
                  onChanged: (v) => captionText = v,
                ),
                gap,
                TextFormField(
                  initialValue: '6',
                  decoration: InputDecoration(
                    labelText: 'Duration (seconds)',
                    errorText: durationSec == null ? 'Use one frame to one hour.' : null,
                  ),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (v) => u(() {
                    final seconds = num.tryParse(v);
                    durationSec = seconds != null && seconds >= 1 / 30 && seconds <= 3600
                        ? seconds : null;
                  }),
                ),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final s in ['needed', 'ready', 'optional'])
                      ChoiceChip(
                        label: Text(s),
                        selected: assetStatus == s,
                        onSelected: (_) => u(() => assetStatus = s),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: durationSec == null ? null : () => Navigator.pop(ctx, true),
              child: const Text('Add scene'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      final shots = ws.projectShots(p).toList();
      shots.add({
        'id': id(),
        'order': shots.length + 1,
        'durationSec': durationSec,
        'visual': clean(visual.isEmpty ? 'Visual to record' : visual),
        'narration': clean(narration),
        'caption': clean(captionText),
        'assetStatus': assetStatus,
      });
      ws.replaceProjectShots(p, shots);
      _commit();
    }
  }

  Future<void> _addCover() async {
    String title = '', hook = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, u) => AlertDialog(
          backgroundColor: shade,
          title: const Text('Add cover / title option'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                decoration: const InputDecoration(labelText: 'Short title'),
                onChanged: (v) => u(() => title = v),
              ),
              gap,
              TextField(
                decoration: const InputDecoration(labelText: 'Cover text / visual concept'),
                maxLines: 2,
                onChanged: (v) => hook = v,
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: title.trim().isEmpty ? null : () => Navigator.pop(ctx, true),
              child: const Text('Save option'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && title.trim().isNotEmpty) {
      ws.addProjectCover(p, title: title, hook: hook);
      _commit();
    }
  }

  @override
  Widget build(BuildContext context) {
    final mode = (p['deliverableMode'] as String?) ?? 'shot_list';
    final sources = ws.projectSources(p);
    final shots = ws.projectShots(p);
    final covers = ws.projectCovers(p);
    final totalSec = shots.fold<num>(
      0,
      (sum, s) => sum + (s['durationSec'] as num? ?? 0),
    ).round();
    final neededCount = shots.where((s) => s['assetStatus'] == 'needed').length;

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
                        Text('${p["name"]} · Production', style: label.copyWith(fontSize: 19)),
                        Text(
                          '${shots.length} scenes (~${totalSec}s) · ${sources.length} sources · $neededCount shots needed',
                          style: small,
                        ),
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
                  for (final m in const [
                    ('research', 'Research only'),
                    ('outline', 'Outline'),
                    ('shot_list', 'Shot list'),
                    ('full_cut', 'Full cut'),
                  ])
                    ChoiceChip(
                      label: Text(m.$2),
                      selected: mode == m.$1,
                      onSelected: (_) {
                        p['deliverableMode'] = m.$1;
                        _commit();
                      },
                    ),
                ],
              ),
              gap,
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(label: Text('Scenes (${shots.length})'), selected: tab == 0, onSelected: (_) => setState(() => tab = 0)),
                  ChoiceChip(label: Text('Sources (${sources.length})'), selected: tab == 1, onSelected: (_) => setState(() => tab = 1)),
                  ChoiceChip(label: Text('Covers (${covers.length})'), selected: tab == 2, onSelected: (_) => setState(() => tab = 2)),
                ],
              ),
              gap,
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (tab == 0) ...[
                        if (shots.isEmpty)
                          Text('No scenes planned yet. Add one manually or ask the Producer.', style: small),
                        for (int i = 0; i < shots.length; i++)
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
                                      Text('Scene ${i + 1} · ${shots[i]["durationSec"]}s', style: label.copyWith(fontSize: 14)),
                                      statusBadge(
                                        shots[i]['assetStatus'].toString(),
                                        color: shots[i]['assetStatus'] == 'ready'
                                            ? mint
                                            : shots[i]['assetStatus'] == 'needed'
                                            ? amber
                                            : muted,
                                      ),
                                      IconButton(
                                        tooltip: 'Toggle ready',
                                        visualDensity: VisualDensity.compact,
                                        icon: const Icon(Icons.check_circle_outline, size: 18),
                                        onPressed: () {
                                          shots[i]['assetStatus'] = shots[i]['assetStatus'] == 'ready' ? 'needed' : 'ready';
                                          ws.replaceProjectShots(p, shots);
                                          _commit();
                                        },
                                      ),
                                      for (final by in const [-1, 1])
                                        IconButton(
                                          tooltip: by < 0 ? 'One second shorter' : 'One second longer',
                                          visualDensity: VisualDensity.compact,
                                          icon: Icon(by < 0 ? Icons.remove : Icons.add, size: 18),
                                          onPressed: () {
                                            final now = shots[i]['durationSec'] as num? ?? 4;
                                            final next = now + by;
                                            if (next < 1 / 30 || next > 3600) return;
                                            shots[i]['durationSec'] = next;
                                            ws.replaceProjectShots(p, shots);
                                            _commit();
                                          },
                                        ),
                                      IconButton(
                                        tooltip: 'Remove scene',
                                        visualDensity: VisualDensity.compact,
                                        icon: Icon(Icons.delete_outline, size: 18, color: coral),
                                        onPressed: () {
                                          shots.removeAt(i);
                                          ws.replaceProjectShots(p, shots);
                                          _commit();
                                        },
                                      ),
                                    ],
                                  ),
                                  Text('Visual: ${shots[i]["visual"]}', style: small),
                                  if ((shots[i]['narration'] as String? ?? '').isNotEmpty)
                                    Text('Narration: ${shots[i]["narration"]}', style: small),
                                  if ((shots[i]['caption'] as String? ?? '').isNotEmpty)
                                    Text('Caption: ${shots[i]["caption"]}', style: caption),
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
                              onPressed: _addShot,
                              icon: const Icon(Icons.add, size: 17),
                              label: const Text('Add scene'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () {
                                Navigator.pop(context);
                                widget.onAskProducer();
                              },
                              icon: const Icon(Icons.auto_awesome, size: 17),
                              label: const Text('Ask Producer for 5-shot plan'),
                            ),
                            if (widget.onRenderHyperframes != null)
                              FilledButton.icon(
                                onPressed: () {
                                  Navigator.pop(context);
                                  widget.onRenderHyperframes!();
                                },
                                icon: const Icon(Icons.play_circle_outline, size: 17),
                                label: const Text('Render HyperFrames MP4'),
                              ),
                            if (widget.onGenerateVoiceover != null)
                              OutlinedButton.icon(
                                onPressed: () {
                                  Navigator.pop(context);
                                  widget.onGenerateVoiceover!();
                                },
                                icon: const Icon(Icons.graphic_eq_rounded, size: 17),
                                label: const Text('Generate voiceover'),
                              ),
                            OutlinedButton.icon(
                              onPressed: () {
                                Navigator.pop(context);
                                widget.onAssembleVideo();
                              },
                              icon: const Icon(Icons.movie_creation_outlined, size: 17),
                              label: const Text('Assemble clips (FFmpeg)'),
                            ),
                          ],
                        ),
                      ] else if (tab == 1) ...[
                        if (sources.isEmpty)
                          Text('No sources logged yet. Track verified vs disputed historical claims here.', style: small),
                        for (int i = 0; i < sources.length; i++)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: pane(
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(child: Text(sources[i]['title'].toString(), style: label.copyWith(fontSize: 14))),
                                      statusBadge(
                                        sources[i]['status']=='verified'&&sources[i]['reviewedByOwner']!=true?'Check again':sources[i]['status'].toString(),
                                        color: sources[i]['status'] == 'verified'&&sources[i]['reviewedByOwner']==true
                                            ? mint
                                            : sources[i]['status'] == 'disputed'
                                            ? coral
                                            : amber,
                                      ),
                                    ],
                                  ),
                                  if ((sources[i]['claim'] as String? ?? '').isNotEmpty)
                                    Text(sources[i]['claim'].toString(), style: small),
                                  if ((sources[i]['url'] as String? ?? '').isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 3),
                                      child: InkWell(
                                        onTap: () => _openExternal(sources[i]['url'].toString()),
                                        child: Text(
                                          sources[i]['url'].toString(),
                                          style: caption.copyWith(
                                            color: tone(0xFF1D4ED8, 0xFF8AB4FF),
                                            decoration: TextDecoration.underline,
                                          ),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ),
                                  const SizedBox(height: 6),
                                  Wrap(spacing:5,crossAxisAlignment:WrapCrossAlignment.center,children:[
                                    for(final status in ['verified','unverified','disputed'])
                                      ChoiceChip(label:Text(status=='verified'?'I checked this':status),selected:sources[i]['status']==status&&(status!='verified'||sources[i]['reviewedByOwner']==true),onSelected:(_){
                                        sources[i]['status']=status;
                                        sources[i]['reviewedByOwner']=status=='verified';
                                        sources[i]['checkedAt']=now();
                                        _commit();
                                      }),
                                    TextButton(
                                      onPressed: () => _replaceSource(sources[i]),
                                      child: const Text('Replace'),
                                    ),
                                    IconButton(
                                      tooltip: 'Remove source',
                                      visualDensity: VisualDensity.compact,
                                      icon: Icon(Icons.delete_outline, size: 17, color: coral),
                                      onPressed: () {
                                        sources.removeAt(i);
                                        _commit();
                                      },
                                    ),
                                  ]),
                                ],
                              ),
                              color: studioCard,
                              padding: const EdgeInsets.all(12),
                            ),
                          ),
                        gap,
                        FilledButton.icon(
                          onPressed: _addSource,
                          icon: const Icon(Icons.add, size: 17),
                          label: const Text('Add source'),
                        ),
                      ] else ...[
                        Text(
                          'Selecting a different cover automatically marks any pending approval for this project as superseded.',
                          style: caption,
                        ),
                        gap,
                        if (covers.isEmpty)
                          Text('No cover or title alternatives saved yet.', style: small),
                        for (final c in covers)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: pane(
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (c['path'] != null && File(c['path'].toString()).existsSync())
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: GestureDetector(
                                        onTap: () => _openExternal(c['path'].toString()),
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(10),
                                          child: ConstrainedBox(
                                            constraints: const BoxConstraints(maxHeight: 160),
                                            child: Image.file(File(c['path'].toString()), fit: BoxFit.cover),
                                          ),
                                        ),
                                      ),
                                    ),
                                  Text(c['title'].toString(), style: label.copyWith(fontSize: 14)),
                                  Text(c['hook'].toString(), style: small),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      c['selected'] == true
                                          ? statusBadge('Selected', color: mint)
                                          : OutlinedButton(
                                              onPressed: () {
                                                ws.selectProjectCover(p, c['id'].toString());
                                                _commit();
                                              },
                                              child: const Text('Select'),
                                            ),
                                      TextButton(
                                        onPressed: () {
                                          showDialog<void>(
                                            context: context,
                                            builder: (ctx) => AlertDialog(
                                              backgroundColor: shade,
                                              title: const Text('Phone cover preview'),
                                              content: SizedBox(
                                                width: 180,
                                                height: 320,
                                                child: c['path'] != null && File(c['path'].toString()).existsSync()
                                                    ? Image.file(File(c['path'].toString()), fit: BoxFit.cover)
                                                    : Center(child: Text(c['title'].toString())),
                                              ),
                                              actions: [
                                                TextButton(
                                                  onPressed: () => Navigator.pop(ctx),
                                                  child: const Text('Close'),
                                                ),
                                              ],
                                            ),
                                          );
                                        },
                                        child: const Text('Preview on phone'),
                                      ),
                                    ],
                                  ),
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
                              onPressed: _addCover,
                              icon: const Icon(Icons.add, size: 17),
                              label: const Text('Add cover option'),
                            ),
                            if (widget.onGenerateCover != null)
                              OutlinedButton.icon(
                                onPressed: () {
                                  Navigator.pop(context);
                                  widget.onGenerateCover!();
                                },
                                icon: const Icon(Icons.auto_awesome, size: 17),
                                label: const Text('Generate cover PNG'),
                              ),
                          ],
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
