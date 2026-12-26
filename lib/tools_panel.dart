import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'agent_controller.dart';
import 'creator_toolkit.dart';
import 'design.dart';
import 'role_capabilities.dart';
import 'workspace.dart';
import 'smooth_scroll.dart';

/// Local engine health and the tools each role may use.
class ToolsHealthDialog extends StatefulWidget {
  const ToolsHealthDialog({
    super.key,
    required this.controller,
    required this.activeAgentId,
    this.onOpenModels,
    this.initialTab = 0,
  });

  final AgentController controller;
  final String activeAgentId;
  final VoidCallback? onOpenModels;
  final int initialTab;

  @override
  State<ToolsHealthDialog> createState() => _ToolsHealthDialogState();
}

class _ToolsHealthDialogState extends State<ToolsHealthDialog> {
  late int _tab;
  Map<String, dynamic>? _probe;
  String? _testStatus;
  bool _loading = true;
  bool _testing = false;

  CreatorToolkit get _toolkit =>
      widget.controller.bridge?.toolkit ??
      CreatorToolkit(dataDir: widget.controller.dataDir);

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab == 2 ? 2 : 0;
    _load();
  }

  Future<void> _load({bool force = false}) async {
    setState(() => _loading = true);
    final res = await _toolkit.probeCapabilities(force: force);
    if (!mounted) return;
    setState(() {
      _probe = res;
      _loading = false;
    });
  }

  Future<void> _runLiveTest() async {
    setState(() {
      _testing = true;
      _testStatus = 'Testing live yt-dlp search…';
    });
    final res = await _toolkit.invoke(
      'youtube_search',
      {'query': 'youtube shorts hooks', 'maxResults': 2, 'shortsOnly': true},
      timeout: const Duration(seconds: 30),
    );
    if (!mounted) return;
    if (res['ok'] == true && res['videos'] is List) {
      final count = (res['videos'] as List).length;
      setState(() {
        _testing = false;
        _testStatus = 'Live check passed: fetched $count real YouTube result${count == 1 ? "" : "s"} via yt-dlp.';
      });
    } else {
      setState(() {
        _testing = false;
        _testStatus = 'Live check failed: ${res["error"] ?? "unknown error"}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final roleTools = roleToolAllowlist[widget.activeAgentId] ?? const <String>[];
    final items = (_probe?['tools'] as List?)?.cast<Map>() ?? const [];
    final readyCount = _probe?['readyCount'] ?? 0;
    final totalCount = _probe?['totalCount'] ?? items.length;

    return Dialog(
      backgroundColor: shade,
      insetPadding: const EdgeInsets.all(14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: line),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 740, maxHeight: 800),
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
                        Text('Built-in tools', style: label.copyWith(fontSize: 19)),
                        Text(
                          _loading
                              ? 'Checking tools…'
                              : '$readyCount/$totalCount engines ready · ${roleTools.length} tools for ${widget.activeAgentId}',
                          style: small,
                        ),
                      ],
                    ),
                  ),
                  action(Icons.refresh, 'Re-probe engines', _loading ? null : () => _load(force: true)),
                  action(Icons.close, 'Close', () => Navigator.pop(context)),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final entry in const [
                    (0, 'On this device', Icons.memory_rounded),
                    (2, 'Who can use what', Icons.admin_panel_settings_outlined),
                  ])
                    ChoiceChip(
                      selected: _tab == entry.$1,
                      onSelected: (_) => setState(() => _tab = entry.$1),
                      avatar: Icon(entry.$3, size: 16),
                      label: Text(entry.$2),
                    ),
                ],
              ),
              gap,
              Flexible(
                child: switch (_tab) {
                  0 => _buildEnginesTab(items),
                  _ => _buildPermissionsTab(),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEnginesTab(List<Map> items) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            FilledButton.icon(
              onPressed: _testing ? null : _runLiveTest,
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: Text(_testing ? 'Testing…' : 'Test live YouTube search'),
            ),
            if (widget.onOpenModels != null)
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  widget.onOpenModels!();
                },
                icon: const Icon(Icons.hub_outlined, size: 17),
                label: const Text('Models'),
              ),
          ],
        ),
        if (_testStatus != null) ...[
          const SizedBox(height: 8),
          Text(
            _testStatus!,
            style: small.copyWith(
              color: _testStatus!.startsWith('Live check passed') ? mint : amber,
            ),
          ),
        ],
        gap,
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : SmoothScroll(builder: (scroll) => SingleChildScrollView(controller: scroll, 
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final t in items)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 7),
                          child: pane(
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(t['name'].toString(), style: label.copyWith(fontSize: 13.5)),
                                    statusBadge(
                                      t['ready'] == true ? 'Ready' : 'Missing',
                                      color: t['ready'] == true ? mint : coral,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  'Roles: ${(t["roles"] as List?)?.join(", ") ?? ""} · ${t["detail"] ?? ""}',
                                  style: caption,
                                ),
                              ],
                            ),
                            color: studioCard,
                            padding: const EdgeInsets.all(11),
                          ),
                        ),
                      const SizedBox(height: 6),
                      Text(
                        'Local engines ship with the app. Paid search, voice, and image routes use the owner gateway. You do not install tools, add MCP servers, or paste API keys.',
                        style: caption,
                      ),
                    ],
                  ),
                )),
        ),
      ],
    );
  }

  Widget _buildPermissionsTab() {
    final allAgents = ['creator-manager', ...roleAgentIds];
    return SmoothScroll(builder: (scroll) => SingleChildScrollView(controller: scroll, 
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Strict per-role tool isolation enforced by both OpenClaw config and CreatorBridgeServer. Raw OS shell, file mutation outside Outputs/, and publishing remain locked down.',
            style: small,
          ),
          gap,
          for (final aid in allAgents)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: pane(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(aid, style: label.copyWith(fontSize: 14)),
                        if (aid == widget.activeAgentId) statusBadge('Active', color: mint),
                        statusBadge('${(roleToolAllowlist[aid] ?? const []).length} tools', color: iris),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 5,
                      runSpacing: 5,
                      children: [
                        for (final tn in (roleToolAllowlist[aid] ?? const <String>[]))
                          Tooltip(
                            message: toolSummaries[tn] ?? tn,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                              decoration: BoxDecoration(
                                color: line,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: line),
                              ),
                              child: Text(
                                tn.replaceFirst('ca_', ''),
                                style: caption.copyWith(color: ink, fontSize: 10.5),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
                color: studioCard,
                borderColor: aid == widget.activeAgentId ? mint.withValues(alpha: 0.4) : studioLine,
                padding: const EdgeInsets.all(11),
              ),
            ),
        ],
      ),
    ));
  }
}

/// Quick role-index -> agent ID helper used across panels.
String agentIdForRoleIndex(int? roleIdx) {
  if (roleIdx == null) return 'creator-manager';
  return roleAgentIds[roleIdx.clamp(0, roleAgentIds.length - 1)];
}
