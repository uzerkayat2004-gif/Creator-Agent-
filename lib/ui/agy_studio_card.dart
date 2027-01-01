import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/accounts.dart';
import '../engine/agent_controller.dart';
import 'design.dart';

typedef _GetDiskFreeSpaceExWNative = Int32 Function(
  Pointer<Utf16> lpDirectoryName,
  Pointer<Uint64> lpFreeBytesAvailableToCaller,
  Pointer<Uint64> lpTotalNumberOfBytes,
  Pointer<Uint64> lpTotalNumberOfFreeBytes,
);

typedef _GetDiskFreeSpaceExWDart = int Function(
  Pointer<Utf16> lpDirectoryName,
  Pointer<Uint64> lpFreeBytesAvailableToCaller,
  Pointer<Uint64> lpTotalNumberOfBytes,
  Pointer<Uint64> lpTotalNumberOfFreeBytes,
);

/// Calm, compact Settings card controlling Antigravity CLI Studio mode for
/// project chats while Main Chat stays on Creator Agent's built-in engine.
class AgyStudioCard extends StatefulWidget {
  const AgyStudioCard({
    super.key,
    required this.controller,
    required this.onOpenGoogleSignIn,
    this.onChanged,
  });

  final AgentController controller;
  final VoidCallback onOpenGoogleSignIn;
  final VoidCallback? onChanged;

  @override
  State<AgyStudioCard> createState() => _AgyStudioCardState();
}

class _AgyStudioCardState extends State<AgyStudioCard> {
  static double? _cachedFreeGb;
  static String? _cachedDriveRoot;

  AntigravityStatus? _status;
  String? _error;
  bool _loading = true;
  bool _saving = false;
  double? _freeGb;
  String? _driveLabel;
  bool? _lastHasGoogle;
  int _probeTick = 0;

  AgentController get _ctrl => widget.controller;

  @override
  void initState() {
    super.initState();
    _lastHasGoogle = _ctrl.authStatus?.hasGoogle;
    _ctrl.addListener(_onControllerChanged);
    _freeGb = _cachedFreeGb;
    _driveLabel = _cachedDriveRoot;
    unawaited(_refreshAll(force: false));
  }

  @override
  void dispose() {
    ++_probeTick;
    _ctrl.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final hasGoogle = _ctrl.authStatus?.hasGoogle;
    final authChanged =
        hasGoogle != null && _lastHasGoogle != null && hasGoogle != _lastHasGoogle;
    _lastHasGoogle = hasGoogle;
    setState(() {});
    if (authChanged && !_loading) {
      unawaited(_refreshAll(force: true));
    }
  }

  Future<void> _refreshAll({required bool force}) async {
    final tick = ++_probeTick;
    if (mounted) {
      setState(() {
        _loading = true;
        if (force) _error = null;
      });
    }
    _readDiskFreeSpace(force: force);
    try {
      final status = await _ctrl.engine.backend.inspectAntigravity(force: force);
      if (!mounted || tick != _probeTick) return;
      setState(() {
        _status = status;
        _error = status.error == null ? null : _sanitizeError(status.error!);
        _loading = false;
      });
    } catch (_) {
      if (!mounted || tick != _probeTick) return;
      setState(() {
        _error = 'Could not check the Antigravity CLI right now.';
        _loading = false;
      });
    }
  }

  void _readDiskFreeSpace({required bool force}) {
    if (!Platform.isWindows) return;
    final drive = _driveRootFor(_ctrl.agyStudioOutputsRoot);
    if (!force && _cachedFreeGb != null && _cachedDriveRoot == drive) {
      _freeGb = _cachedFreeGb;
      _driveLabel = _cachedDriveRoot;
      return;
    }
    final gb = _queryWindowsFreeGb(drive);
    if (gb != null) {
      _cachedFreeGb = gb;
      _cachedDriveRoot = drive;
      _freeGb = gb;
      _driveLabel = drive;
    }
  }

  Future<void> _updateStudio({
    bool? enabled,
    bool? sandbox,
    bool? allowMcp,
  }) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _ctrl.setAgyStudio(
        enabled: enabled,
        sandbox: sandbox,
        allowMcp: allowMcp,
      );
      widget.onChanged?.call();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  (String text, Color color) _badgeFor(bool enabled) {
    if (!enabled) return ('Off', muted);
    final s = _status;
    if (_loading && s == null) return ('Checking', muted);
    if (s == null) return ('Unavailable', amber);
    if (!s.installed) return ('Not installed', amber);
    if (!s.supportsSettings) return ('Update needed', amber);
    if (!s.signedIn) return ('Sign in needed', amber);
    return ('Ready', mint);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _ctrl.agyStudioEnabled;
    final allowMcp = _ctrl.agyStudioAllowMcp;
    final sandbox = _ctrl.agyStudioSandbox;
    final outputsRoot = _ctrl.agyStudioOutputsRoot;
    final badge = _badgeFor(enabled);
    final s = _status;
    final needsSignIn = s != null && (!s.installed || !s.signedIn);
    final mcpNames = _cleanMcpNames(s?.mcpServers ?? const []);

    return Material(
      color: studioCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: studioLine),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 15, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.auto_awesome_rounded, size: 19, color: iris),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        'Antigravity CLI for projects',
                        style: label.copyWith(fontSize: 15),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    statusBadge(badge.$1, color: badge.$2),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Runs your signed-in Antigravity CLI behind every project chat for video production, research, skills, and MCP tools. Main Chat stays on Creator Agent\u2019s built-in engine.',
                  style: caption.copyWith(fontSize: 12.2, color: muted, height: 1.38),
                ),
                const SizedBox(height: 12),
                if (_loading && s == null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      minHeight: 2.5,
                      color: iris,
                      backgroundColor: studioLine,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Checking CLI version, sign-in, plugins, and workspace\u2026',
                    style: caption,
                  ),
                ] else ...[
                  if (s != null && s.installed && !s.supportsSettings) ...[
                    _warningNote(
                      'Detected ${_formatVersion(s.version)}, which does not support project permission settings (--settings). Update Antigravity CLI to v1.6+ in Creator Agent runtime.',
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (_error != null && (s == null || !s.installed || !s.signedIn)) ...[
                    _warningNote(_error!),
                    const SizedBox(height: 10),
                  ],
                  _infoRow(
                    icon: Icons.terminal_rounded,
                    label: 'CLI',
                    value: s == null
                        ? 'Not checked'
                        : !s.installed
                        ? 'Not installed'
                        : '${_formatVersion(s.version)}  \u00b7  ${_shortenPath(s.executablePath)}',
                    tooltip: s?.executablePath,
                  ),
                  const SizedBox(height: 7),
                  _infoRow(
                    icon: s?.signedIn == true
                        ? Icons.verified_user_outlined
                        : Icons.person_outline_rounded,
                    iconColor: s?.signedIn == true ? mint : amber,
                    label: 'Account',
                    value: s == null
                        ? 'Unknown'
                        : s.signedIn
                        ? 'Signed in'
                        : 'Not signed in',
                  ),
                  const SizedBox(height: 7),
                  _infoRow(
                    icon: Icons.extension_outlined,
                    label: 'Plugins',
                    value: s == null
                        ? 'Unavailable'
                        : '${s.enabledPluginCount} enabled of ${s.pluginCount}',
                  ),
                  const SizedBox(height: 7),
                  _infoRow(
                    icon: Icons.folder_outlined,
                    label: 'Workspace',
                    value: _workspaceSummary(outputsRoot),
                    tooltip: outputsRoot,
                    trailing: _freeGb == null
                        ? null
                        : _freeSpaceChip(_driveLabel ?? 'C:\\', _freeGb!),
                  ),
                  const SizedBox(height: 9),
                  _mcpRow(mcpNames),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (needsSignIn)
                      FilledButton.icon(
                        onPressed: widget.onOpenGoogleSignIn,
                        icon: const Icon(Icons.login_rounded, size: 16),
                        label: const Text('Sign in to Antigravity'),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: widget.onOpenGoogleSignIn,
                        icon: const Icon(Icons.manage_accounts_outlined, size: 16),
                        label: const Text('Manage account'),
                      ),
                    TextButton.icon(
                      onPressed: _loading ? null : () => unawaited(_refreshAll(force: true)),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Refresh'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Divider(height: 1, color: studioLine),
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            title: const Text('Full Antigravity CLI for projects'),
            value: enabled,
            onChanged: _saving ? null : (v) => unawaited(_updateStudio(enabled: v)),
          ),
          Divider(height: 1, indent: 16, color: studioLine),
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            title: const Text('Use connected Antigravity MCP servers & plugins'),
            value: allowMcp,
            onChanged: (!enabled || _saving)
                ? null
                : (v) => unawaited(_updateStudio(allowMcp: v)),
          ),
          Divider(height: 1, indent: 16, color: studioLine),
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            title: const Text('Windows sandbox'),
            subtitle: Text(
              'Keep off on Windows 11 if Python or FFmpeg are blocked.',
              style: caption,
            ),
            value: sandbox,
            onChanged: (!enabled || _saving)
                ? null
                : (v) => unawaited(_updateStudio(sandbox: v)),
          ),
          Divider(height: 1, color: studioLine),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1.5),
                  child: Icon(Icons.shield_outlined, size: 14, color: dim),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    'Project tools run with your Windows user permissions inside each project folder. Publishing, spending, and deleting still require your approval.',
                    style: caption.copyWith(fontSize: 11.5, height: 1.35),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _warningNote(String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
    decoration: BoxDecoration(
      color: amber.withValues(alpha: 0.09),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: amber.withValues(alpha: 0.22)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(Icons.warning_amber_rounded, size: 15, color: amber),
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            text,
            style: caption.copyWith(fontSize: 12, color: amber, height: 1.32),
          ),
        ),
      ],
    ),
  );

  Widget _infoRow({
    required IconData icon,
    required String label,
    required String value,
    Color? iconColor,
    String? tooltip,
    Widget? trailing,
  }) {
    final text = Text(
      value,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: caption.copyWith(fontSize: 12, color: ink),
    );
    return Row(
      children: [
        Icon(icon, size: 15, color: iconColor ?? dim),
        const SizedBox(width: 8),
        SizedBox(
          width: 68,
          child: Text(
            label,
            style: caption.copyWith(fontSize: 12, color: dim),
          ),
        ),
        Expanded(
          child: tooltip != null && tooltip.trim().isNotEmpty
              ? Tooltip(message: tooltip, child: text)
              : text,
        ),
        if (trailing != null) ...[
          const SizedBox(width: 8),
          trailing,
        ],
      ],
    );
  }

  Widget _mcpRow(List<String> names) {
    const maxVisible = 10;
    final visible = names.take(maxVisible).toList();
    final extra = names.length - visible.length;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(Icons.hub_outlined, size: 15, color: dim),
        ),
        const SizedBox(width: 8),
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: SizedBox(
            width: 68,
            child: Text(
              'MCP',
              style: caption.copyWith(fontSize: 12, color: dim),
            ),
          ),
        ),
        Expanded(
          child: names.isEmpty
              ? Text(
                  'None listed',
                  style: caption.copyWith(fontSize: 12, color: muted),
                )
              : Wrap(
                  spacing: 6,
                  runSpacing: 5,
                  children: [
                    for (final name in visible) _nameChip(name),
                    if (extra > 0)
                      Tooltip(
                        message: names.skip(maxVisible).join(', '),
                        child: _nameChip('+$extra more', subdued: true),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _nameChip(String name, {bool subdued = false}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
    decoration: BoxDecoration(
      color: subdued ? Colors.transparent : studioRaised,
      borderRadius: BorderRadius.circular(99),
      border: Border.all(color: studioLine),
    ),
    child: Text(
      name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 11.2,
        fontWeight: FontWeight.w500,
        color: subdued ? muted : ink,
        height: 1.2,
      ),
    ),
  );

  Widget _freeSpaceChip(String drive, double gb) {
    final letter = drive.length >= 2 && drive[1] == ':'
        ? drive.substring(0, 2).toUpperCase()
        : 'C:';
    final low = gb < 5.0;
    final tint = low ? amber : muted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: tint.withValues(alpha: 0.14)),
      ),
      child: Text(
        '$letter ${gb.toStringAsFixed(1)} GB free',
        style: TextStyle(
          fontSize: 10.8,
          fontWeight: FontWeight.w600,
          color: tint,
          height: 1.15,
        ),
      ),
    );
  }

  String _workspaceSummary(String path) =>
      path.trim().isEmpty ? 'Outputs\\' : _shortenPath(path);

  static String _formatVersion(String? raw) {
    final v = (raw ?? '').trim();
    if (v.isEmpty) return 'Installed';
    final clean = _sanitizeError(v);
    if (clean.isEmpty) return 'Installed';
    return clean.startsWith(RegExp(r'v\d', caseSensitive: false))
        ? clean
        : 'v$clean';
  }

  static String _shortenPath(String? raw) {
    final value = (raw ?? '').trim();
    if (value.isEmpty) return 'Unavailable';
    var display = value;
    final replacements = <(String, String)>[
      if ((Platform.environment['LOCALAPPDATA'] ?? '').isNotEmpty)
        (Platform.environment['LOCALAPPDATA']!, '%LOCALAPPDATA%'),
      if ((Platform.environment['USERPROFILE'] ?? '').isNotEmpty)
        (Platform.environment['USERPROFILE']!, '%USERPROFILE%'),
    ];
    for (final (prefix, token) in replacements) {
      if (display.toLowerCase().startsWith(prefix.toLowerCase())) {
        display = '$token${display.substring(prefix.length)}';
        break;
      }
    }
    if (display.length <= 46) return display;
    final parts = display.split(RegExp(r'[\\/]')).where((p) => p.isNotEmpty).toList();
    if (parts.length >= 3) {
      return '${parts.first}\\...\\${parts[parts.length - 2]}\\${parts.last}';
    }
    return '\u2026${display.substring(display.length - 44)}';
  }

  static List<String> _cleanMcpNames(List<String> raw) {
    final seen = <String>{};
    final out = <String>[];
    for (final entry in raw) {
      final name = entry.trim();
      if (name.isEmpty || name.length > 40) continue;
      if (name.contains('://') ||
          name.contains('@') ||
          name.contains('=') ||
          name.contains(':')) {
        continue;
      }
      final lower = name.toLowerCase();
      if (lower.contains('bearer') ||
          lower.contains('token') ||
          lower.contains('secret') ||
          lower.contains('authorization')) {
        continue;
      }
      if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._ -]*$').hasMatch(name)) continue;
      if (seen.add(lower)) out.add(name);
    }
    return out;
  }

  static String _sanitizeError(String raw) {
    var s = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    s = s.replaceAll(RegExp(r'https?://\S+', caseSensitive: false), '[link]');
    s = s.replaceAll(RegExp(r'[\w.+-]+@[\w-]+(?:\.[\w-]+)+'), '[account]');
    s = s.replaceAll(RegExp(r'Bearer\s+\S+', caseSensitive: false), 'Bearer [hidden]');
    s = s.replaceAll(RegExp(r'[A-Za-z0-9_\-]{28,}'), '[hidden]');
    if (s.length > 160) s = '${s.substring(0, 157)}...';
    return s;
  }

  static String _driveRootFor(String path) {
    final match = RegExp(r'^([A-Za-z]):[\\/]').firstMatch(path.trim());
    return match != null ? '${match.group(1)!.toUpperCase()}:\\' : 'C:\\';
  }

  static double? _queryWindowsFreeGb(String driveRoot) {
    if (!Platform.isWindows) return null;
    try {
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      final fn = kernel32.lookupFunction<_GetDiskFreeSpaceExWNative, _GetDiskFreeSpaceExWDart>(
        'GetDiskFreeSpaceExW',
      );
      final rootPtr = driveRoot.toNativeUtf16();
      final freeCaller = calloc<Uint64>();
      final totalBytes = calloc<Uint64>();
      final totalFree = calloc<Uint64>();
      try {
        final ok = fn(rootPtr, freeCaller, totalBytes, totalFree);
        if (ok == 0) return null;
        return freeCaller.value / (1024 * 1024 * 1024);
      } finally {
        calloc.free(rootPtr);
        calloc.free(freeCaller);
        calloc.free(totalBytes);
        calloc.free(totalFree);
      }
    } catch (_) {
      return null;
    }
  }
}
