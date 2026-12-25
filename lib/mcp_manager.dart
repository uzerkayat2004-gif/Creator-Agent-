import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'openclaw_runtime.dart';
import 'openclaw_secrets.dart';

/// Represents one saved OpenClaw outbound MCP server entry under `mcp.servers.<name>`.
class McpServerEntry {
  const McpServerEntry({
    required this.name,
    required this.config,
  });

  final String name;
  final Map<String, dynamic> config;

  bool get enabled => config['enabled'] != false;
  bool get isHttp =>
      (config['url']?.toString().isNotEmpty ?? false) ||
      config['transport'] == 'streamable-http' ||
      config['type'] == 'http';

  String get summary {
    if (isHttp) {
      return '${config["transport"] ?? "streamable-http"} · ${config["url"] ?? ""}';
    }
    final cmd = config['command']?.toString() ?? '';
    final args = (config['args'] is List)
        ? (config['args'] as List).join(' ')
        : '';
    return '$cmd $args'.trim();
  }

  List<String> get includeTools {
    final tf = config['toolFilter'];
    if (tf is Map && tf['include'] is List) {
      return (tf['include'] as List).map((e) => e.toString()).toList();
    }
    return const [];
  }
}

/// Safe one-click MCP server preset aligned with OpenClaw 2026.6.6 `mcp.servers`.
class McpRecipe {
  const McpRecipe({
    required this.id,
    required this.title,
    required this.description,
    required this.roles,
    required this.defaultEnabled,
    required this.buildConfig,
    this.requiresSetupNote,
  });

  final String id;
  final String title;
  final String description;
  final String roles;
  final bool defaultEnabled;
  final String? requiresSetupNote;
  final Map<String, dynamic> Function(String dataDir) buildConfig;
}

/// Manages OpenClaw's isolated `mcp.servers` registry inside
/// `%LOCALAPPDATA%\CreatorAgent\openclaw\openclaw.json`.
///
/// Safety invariants:
/// - Never touches `~/.openclaw/openclaw.json` or global `~/.codex`.
/// - Never stores literal API tokens/secrets in JSON (env var references only).
/// - Validates server names strictly (`^[a-zA-Z0-9_-]{1,40}$`).
class McpManager {
  McpManager({required this.runtime});

  final OpenClawRuntime runtime;

  static final RegExp validNamePattern = RegExp(r'^[a-zA-Z0-9_-]{1,40}$');

  static List<McpRecipe> get recipes => [
    McpRecipe(
      id: 'playwright',
      title: 'Playwright Browser MCP',
      description: 'Interactive headless Chromium browser actions (navigate, snapshot, click) via @playwright/mcp.',
      roles: 'Researcher · Social · Designer',
      defaultEnabled: true,
      buildConfig: (_) => {
        'command': 'npx',
        'args': ['-y', '@playwright/mcp', '--headless'],
        'enabled': true,
        'timeout': 30,
        'connectTimeout': 20,
        'toolFilter': {
          'include': [
            'browser_navigate',
            'browser_snapshot',
            'browser_take_screenshot',
            'browser_click',
            'browser_wait_for',
          ],
        },
      },
    ),
    McpRecipe(
      id: 'creator-files',
      title: 'Project Filesystem MCP',
      description: 'Read/list/search files strictly inside Creator Agent Outputs/. Never grants OS-wide disk access.',
      roles: 'All roles (sandboxed)',
      defaultEnabled: true,
      buildConfig: (dataDir) {
        final outRoot = '$dataDir${Platform.pathSeparator}Outputs';
        Directory(outRoot).createSync(recursive: true);
        return {
          'command': 'npx',
          'args': ['-y', '@modelcontextprotocol/server-filesystem', outRoot],
          'enabled': true,
          'timeout': 20,
          'toolFilter': {
            'include': ['read_file', 'list_directory', 'search_files', 'get_file_info'],
          },
        };
      },
    ),
    McpRecipe(
      id: 'memory-graph',
      title: 'Knowledge Graph Memory MCP',
      description: 'Persistent entity/relation graph across sessions via @modelcontextprotocol/server-memory.',
      roles: 'Manager · Researcher · Analyst',
      defaultEnabled: true,
      buildConfig: (_) => {
        'command': 'npx',
        'args': ['-y', '@modelcontextprotocol/server-memory'],
        'enabled': true,
        'timeout': 20,
      },
    ),
    McpRecipe(
      id: 'github-mcp',
      title: 'GitHub MCP (env token template)',
      description: 'Connects repo issues/PRs/commits for build-in-public stories. Disabled until you set GITHUB_PERSONAL_ACCESS_TOKEN.',
      roles: 'Manager · Social · Researcher',
      defaultEnabled: false,
      requiresSetupNote: 'Set GITHUB_PERSONAL_ACCESS_TOKEN in your environment before enabling (never paste tokens into JSON).',
      buildConfig: (_) => {
        'command': 'npx',
        'args': ['-y', '@modelcontextprotocol/server-github'],
        'enabled': false,
        'timeout': 25,
      },
    ),
    McpRecipe(
      id: 'obsidian-local',
      title: 'Obsidian Local REST MCP (template)',
      description: 'Bridge your local Obsidian creator vault (scripts, notes, research). Disabled until Obsidian Local REST plugin is enabled.',
      roles: 'Manager · Producer · Social',
      defaultEnabled: false,
      requiresSetupNote: 'Enable Obsidian Local REST API plugin on http://127.0.0.1:27123 before enabling.',
      buildConfig: (_) => {
        'url': 'http://127.0.0.1:27123/mcp',
        'transport': 'streamable-http',
        'enabled': false,
        'timeout': 15,
        'connectTimeout': 5,
      },
    ),
  ];

  Map<String, dynamic> _readConfig() {
    final f = File(runtime.configPath);
    if (!f.existsSync()) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return <String, dynamic>{};
  }

  void _writeConfig(Map<String, dynamic> cfg) {
    final f = File(runtime.configPath);
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(cfg),
      flush: true,
    );
  }

  List<McpServerEntry> listServers() {
    final cfg = _readConfig();
    final mcp = cfg['mcp'];
    if (mcp is! Map || mcp['servers'] is! Map) return const [];
    final servers = mcp['servers'] as Map;
    final entries = <McpServerEntry>[];
    for (final k in servers.keys.map((e) => e.toString()).toList()..sort()) {
      final v = servers[k];
      if (v is Map) {
        entries.add(McpServerEntry(name: k, config: Map<String, dynamic>.from(v)));
      }
    }
    return entries;
  }

  /// Add or replace one MCP server definition inside isolated `openclaw.json`.
  /// Rejects invalid names or obvious inline secret literals.
  void upsertServer(String name, Map<String, dynamic> serverConfig) {
    final trimmed = name.trim();
    if (!validNamePattern.hasMatch(trimmed)) {
      throw const FormatException(
        'Server name must be 1-40 letters, numbers, dashes, or underscores.',
      );
    }
    final serialized = jsonEncode(serverConfig);
    if (RegExp(
      r'(?:sk-[\w-]{16,}|gh[pousr]_[\w-]{20,}|AIza[\w-]{20,}|Bearer\s+[A-Za-z0-9._-]{20,})',
      caseSensitive: false,
    ).hasMatch(serialized)) {
      throw const FormatException(
        'Never paste raw API tokens or Bearer secrets into MCP config JSON. Use environment variables or OAuth login.',
      );
    }

    final cfg = _readConfig();
    final mcp = cfg['mcp'] is Map
        ? Map<String, dynamic>.from(cfg['mcp'] as Map)
        : <String, dynamic>{};
    final servers = mcp['servers'] is Map
        ? Map<String, dynamic>.from(mcp['servers'] as Map)
        : <String, dynamic>{};
    servers[trimmed] = Map<String, dynamic>.from(serverConfig);
    mcp['servers'] = servers;
    cfg['mcp'] = mcp;
    _syncBundleMcpAllow(cfg, servers);
    _writeConfig(cfg);
  }

  void setEnabled(String name, bool enabled) {
    final cfg = _readConfig();
    final mcp = cfg['mcp'];
    if (mcp is! Map || mcp['servers'] is! Map) return;
    final servers = Map<String, dynamic>.from(mcp['servers'] as Map);
    final cur = servers[name];
    if (cur is! Map) return;
    final updated = Map<String, dynamic>.from(cur);
    updated['enabled'] = enabled;
    servers[name] = updated;
    final nextMcp = Map<String, dynamic>.from(mcp)..['servers'] = servers;
    cfg['mcp'] = nextMcp;
    _syncBundleMcpAllow(cfg, servers);
    _writeConfig(cfg);
  }

  void removeServer(String name) {
    final cfg = _readConfig();
    final mcp = cfg['mcp'];
    if (mcp is! Map || mcp['servers'] is! Map) return;
    final servers = Map<String, dynamic>.from(mcp['servers'] as Map)
      ..remove(name);
    if (servers.isEmpty) {
      cfg.remove('mcp');
    } else {
      cfg['mcp'] = Map<String, dynamic>.from(mcp)..['servers'] = servers;
    }
    _syncBundleMcpAllow(cfg, servers);
    _writeConfig(cfg);
  }

  /// Ensures `tools.allow` includes `bundle-mcp` whenever enabled MCP servers exist.
  void _syncBundleMcpAllow(
    Map<String, dynamic> cfg,
    Map<String, dynamic> servers,
  ) {
    final hasEnabled = servers.values.any((v) => v is Map && v['enabled'] != false);
    if (cfg['tools'] is! Map) return;
    final tools = Map<String, dynamic>.from(cfg['tools'] as Map);
    final allow = tools['allow'] is List
        ? (tools['allow'] as List).map((e) => e.toString()).toList()
        : <String>[];
    if (hasEnabled && !allow.contains('bundle-mcp')) {
      allow.add('bundle-mcp');
    } else if (!hasEnabled) {
      allow.remove('bundle-mcp');
    }
    tools['allow'] = allow;
    cfg['tools'] = tools;
  }

  /// Run OpenClaw's real read-only MCP probe (`openclaw mcp probe [name] --json`)
  /// inside Creator Agent's isolated profile.
  Future<Map<String, dynamic>> probe({String? name}) async {
    final paths = runtime.locate();
    if (paths == null) {
      return {'ok': false, 'error': 'OpenClaw runtime not found on this PC.'};
    }
    if (!File(runtime.configPath).existsSync()) {
      runtime.ensureConfig(paths);
    }
    final args = [
      paths.openclawMjs,
      'mcp',
      'probe',
      if (name != null && name.isNotEmpty) name,
      '--json',
    ];
    try {
      final res = await Process.run(
        paths.nodeExe,
        args,
        workingDirectory: runtime.workspaceDir,
        environment: runtime.buildEnv(includeBridge: false),
        includeParentEnvironment: false,
      ).timeout(const Duration(seconds: 45));
      final out = (res.stdout ?? '').toString().trim();
      final err = (res.stderr ?? '').toString().trim();
      final sIdx = out.indexOf('{');
      final eIdx = out.lastIndexOf('}');
      if (sIdx >= 0 && eIdx > sIdx) {
        final decoded = jsonDecode(out.substring(sIdx, eIdx + 1));
        if (decoded is Map) {
          return {
            'ok': res.exitCode == 0,
            ...Map<String, dynamic>.from(decoded),
            if (err.isNotEmpty && res.exitCode != 0)
              'error': SecretVault.redact(err),
          };
        }
      }
      return {
        'ok': false,
        'error': SecretVault.redact(
          err.isNotEmpty ? err : (out.isNotEmpty ? out : 'Probe exited ${res.exitCode}.'),
        ),
      };
    } catch (e) {
      return {'ok': false, 'error': SecretVault.redact('MCP probe failed: $e')};
    }
  }
}
