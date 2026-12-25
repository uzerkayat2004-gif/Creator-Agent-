import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'agent_controller.dart';
import 'creator_toolkit.dart';
import 'design.dart';
import 'mcp_manager.dart';
import 'role_capabilities.dart';
import 'workspace.dart';

/// 3-tab Tools & MCP Hub:
/// 1. Local Engines (21 zero-key Python/CLI engines + live YouTube test)
/// 2. OpenClaw MCP (safe `mcp.servers` registry, one-click recipes, live probe)
/// 3. Role Permissions (canonical 8-role tool allowlist matrix)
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
  String? _mcpStatus;
  bool _loading = true;
  bool _testing = false;
  bool _probingMcp = false;
  List<McpServerEntry> _mcpServers = const [];

  CreatorToolkit get _toolkit =>
      widget.controller.bridge?.toolkit ??
      CreatorToolkit(dataDir: widget.controller.dataDir);
  McpManager get _mcp => McpManager(runtime: widget.controller.runtime);

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab.clamp(0, 2);
    _load();
    _reloadMcp();
  }

  void _reloadMcp() {
    setState(() => _mcpServers = _mcp.listServers());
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

  Future<void> _addRecipe(McpRecipe r) async {
    try {
      _mcp.upsertServer(r.id, r.buildConfig(widget.controller.dataDir));
      _reloadMcp();
      setState(() {
        _mcpStatus = r.defaultEnabled
            ? 'Added "${r.title}". Click Probe or restart Gateway to load tools.'
            : 'Added "${r.title}" (disabled template). ${r.requiresSetupNote ?? ""}';
      });
    } catch (e) {
      setState(() => _mcpStatus = 'Could not add MCP recipe: $e');
    }
  }

  Future<void> _probeMcp([String? name]) async {
    setState(() {
      _probingMcp = true;
      _mcpStatus = name == null ? 'Probing all OpenClaw MCP servers…' : 'Probing "$name"…';
    });
    final res = await _mcp.probe(name: name);
    if (!mounted) return;
    if (res['ok'] == true) {
      final tools = (res['tools'] as List?)?.length ?? 0;
      setState(() {
        _probingMcp = false;
        _mcpStatus = 'MCP probe passed: $tools tool${tools == 1 ? "" : "s"} discovered.';
      });
    } else {
      setState(() {
        _probingMcp = false;
        _mcpStatus = 'MCP probe issue: ${res["error"] ?? "no enabled server responded"}';
      });
    }
  }

  Future<void> _addCustomMcpDialog() async {
    final savedName = await showDialog<String>(
      context: context,
      builder: (_) => _AddCustomMcpDialog(mcp: _mcp),
    );
    if (savedName != null && mounted) {
      _reloadMcp();
      setState(() => _mcpStatus = 'Saved "$savedName" to isolated OpenClaw MCP registry.');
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
        side: const BorderSide(color: line),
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
                        Text('Tools & MCP Hub', style: label.copyWith(fontSize: 19)),
                        Text(
                          _loading
                              ? 'Probing local OpenClaw & Python engines…'
                              : '$readyCount/$totalCount engines ready · ${_mcpServers.length} MCP server${_mcpServers.length == 1 ? "" : "s"} · ${roleTools.length} tools for ${widget.activeAgentId}',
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
                    (0, 'Local Engines', Icons.memory_rounded),
                    (1, 'OpenClaw MCP', Icons.cable_rounded),
                    (2, 'Role Permissions', Icons.admin_panel_settings_outlined),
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
                  1 => _buildMcpTab(),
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
                label: const Text('Models & OpenClaw'),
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
              : SingleChildScrollView(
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
                      const Text(
                        'Optional upgrades: run `pip install typing_extensions` in Python 3.14 for edge-tts neural voices (offline Windows SAPI works today). Official X/LinkedIn/YouTube APIs, Brave/Tavily/Exa search keys, cloud sandboxes, and sync remain opt-in.',
                        style: caption,
                      ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildMcpTab() {
    final existingIds = _mcpServers.map((s) => s.name).toSet();
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              FilledButton.icon(
                onPressed: _addCustomMcpDialog,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add custom MCP'),
              ),
              OutlinedButton.icon(
                onPressed: _probingMcp || _mcpServers.isEmpty ? null : () => _probeMcp(),
                icon: const Icon(Icons.radar_rounded, size: 17),
                label: Text(_probingMcp ? 'Probing…' : 'Probe all'),
              ),
            ],
          ),
          if (_mcpStatus != null) ...[
            const SizedBox(height: 8),
            Text(
              _mcpStatus!,
              style: small.copyWith(color: _mcpStatus!.contains('passed') ? mint : amber),
            ),
          ],
          gap,
          Text('Configured in isolated openclaw.json (${_mcpServers.length})', style: label),
          const SizedBox(height: 6),
          if (_mcpServers.isEmpty)
            const Text(
              'No external MCP servers added yet. All 48 built-in ca_* creator tools work out of the box without adding any MCP server.',
              style: small,
            )
          else
            for (final s in _mcpServers)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: pane(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(s.name, style: label.copyWith(fontSize: 14)),
                          ),
                          Switch(
                            value: s.enabled,
                            onChanged: (v) {
                              _mcp.setEnabled(s.name, v);
                              _reloadMcp();
                            },
                          ),
                          action(Icons.radar_rounded, 'Probe server', _probingMcp ? null : () => _probeMcp(s.name), size: 32),
                          action(Icons.delete_outline, 'Remove server', () {
                            _mcp.removeServer(s.name);
                            _reloadMcp();
                            setState(() => _mcpStatus = 'Removed "${s.name}".');
                          }, size: 32, color: coral),
                        ],
                      ),
                      Text(s.summary, style: caption),
                      if (s.includeTools.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text('Filtered tools: ${s.includeTools.join(", ")}', style: caption.copyWith(color: iris)),
                      ],
                    ],
                  ),
                  color: studioCard,
                  padding: const EdgeInsets.all(11),
                ),
              ),
          gap,
          const Text('Safe one-click OpenClaw MCP recipes', style: label),
          const SizedBox(height: 6),
          for (final r in McpManager.recipes)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: pane(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(r.title, style: label.copyWith(fontSize: 13.5)),
                        ),
                        existingIds.contains(r.id)
                            ? statusBadge('Added', color: mint)
                            : OutlinedButton(
                                onPressed: () => unawaited(_addRecipe(r)),
                                child: const Text('Add'),
                              ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(r.description, style: caption),
                    Text('Roles: ${r.roles}', style: caption.copyWith(color: iris)),
                    if (r.requiresSetupNote != null)
                      Text(r.requiresSetupNote!, style: caption.copyWith(color: amber)),
                  ],
                ),
                color: studioCard,
                padding: const EdgeInsets.all(11),
              ),
            ),
          const SizedBox(height: 4),
          Text(
            'Note: Changes apply to Creator Agent’s isolated profile only. Restart Gateway (Models → Reconnect) after enabling a server.',
            style: caption,
          ),
        ],
      ),
    );
  }

  Widget _buildPermissionsTab() {
    final allAgents = ['creator-manager', ...roleAgentIds];
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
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
                                color: const Color(0x10000000),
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
    );
  }
}

/// Quick role-index -> agent ID helper used across panels.
String agentIdForRoleIndex(int? roleIdx) {
  if (roleIdx == null) return 'creator-manager';
  return roleAgentIds[roleIdx.clamp(0, roleAgentIds.length - 1)];
}

/// Keep unused dart:convert warnings away if needed by future custom JSON view.
String formatMcpConfigPreview(Map<String, dynamic> cfg) =>
    const JsonEncoder.withIndent('  ').convert(cfg);

class _AddCustomMcpDialog extends StatefulWidget {
  const _AddCustomMcpDialog({required this.mcp});
  final McpManager mcp;

  @override
  State<_AddCustomMcpDialog> createState() => _AddCustomMcpDialogState();
}

class _AddCustomMcpDialogState extends State<_AddCustomMcpDialog> {
  final _nameCtrl = TextEditingController();
  final _cmdCtrl = TextEditingController(text: 'npx');
  final _argsCtrl = TextEditingController(
    text: '-y, @modelcontextprotocol/server-memory',
  );
  final _urlCtrl = TextEditingController();
  bool _isHttp = false;
  String? _err;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _cmdCtrl.dispose();
    _argsCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: shade,
      title: const Text('Add custom OpenClaw MCP server'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Saved ONLY inside Creator Agent’s isolated openclaw.json. Never paste raw API keys or tokens here.',
              style: caption,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Server name (a-z, 0-9, -, _)',
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Remote Streamable HTTP'),
              value: _isHttp,
              onChanged: (v) => setState(() => _isHttp = v),
            ),
            if (_isHttp)
              TextField(
                controller: _urlCtrl,
                decoration: const InputDecoration(
                  labelText: 'HTTP URL (e.g. http://127.0.0.1:27123/mcp)',
                ),
              )
            else ...[
              TextField(
                controller: _cmdCtrl,
                decoration: const InputDecoration(
                  labelText: 'Command (e.g. npx, uvx, node)',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _argsCtrl,
                decoration: const InputDecoration(
                  labelText: 'Args (comma-separated)',
                ),
              ),
            ],
            if (_err != null) ...[
              const SizedBox(height: 8),
              Text(_err!, style: small.copyWith(color: coral)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            try {
              final cfg = _isHttp
                  ? <String, dynamic>{
                      'url': _urlCtrl.text.trim(),
                      'transport': 'streamable-http',
                      'enabled': true,
                      'timeout': 20,
                    }
                  : <String, dynamic>{
                      'command': _cmdCtrl.text.trim(),
                      'args': _argsCtrl.text
                          .split(',')
                          .map((s) => s.trim())
                          .where((s) => s.isNotEmpty)
                          .toList(),
                      'enabled': true,
                      'timeout': 25,
                    };
              widget.mcp.upsertServer(_nameCtrl.text, cfg);
              Navigator.pop(context, _nameCtrl.text.trim());
            } catch (e) {
              setState(() => _err = e.toString());
            }
          },
          child: const Text('Save server'),
        ),
      ],
    );
  }
}
