import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:material_ui/material_ui.dart';

import 'browser_service.dart';
import 'design.dart';
import 'workspace.dart';

/// Per-project, per-agent native browser inspector & control panel rendered in
/// Project Studio's right pane (`Browser | Preview | Steps | Files | Plan`).
///
/// Mirrors that exact agent's isolated persistent Chromium profile:
/// - Separate cookies, localStorage, history, and tabs per `(projectId, role)`.
/// - Shows live viewport PNG (with direct tap-to-click coordinate forwarding),
///   tab strip, URL bar, interactive `[eN]` accessibility refs, and console errors.
/// - Supports one-click Pop out visible window / Pause & Take control / Reset profile.
class AgentBrowserPanel extends StatefulWidget {
  const AgentBrowserPanel({
    super.key,
    required this.browser,
    required this.projectId,
    required this.roleAgentId,
    required this.roleName,
    required this.accentColor,
    required this.isAgentBusy,
  });

  final BrowserServiceClient? browser;
  final String projectId;
  final String roleAgentId;
  final String roleName;
  final Color accentColor;
  final bool isAgentBusy;

  @override
  State<AgentBrowserPanel> createState() => _AgentBrowserPanelState();
}

class _AgentBrowserPanelState extends State<AgentBrowserPanel> {
  final TextEditingController _urlCtrl = TextEditingController();
  Timer? _pollTimer;

  bool _loading = false;
  bool _awake = false;
  bool _hasSavedProfile = false;
  bool _visible = false;
  bool _paused = false;
  bool _needsUser = false;
  bool _showRefs = false;
  int _awakeCount = 0;
  int _maxActive = 0;
  String _blockerReason = '';
  String _lastAction = 'Sleeping (lazy launch)';
  String _error = '';
  String _elementsText = '';
  List<String> _consoleErrors = const [];
  List<Map<String, dynamic>> _tabs = const [];
  Uint8List? _pngBytes;
  String? _lastImage;
  int _requestGeneration = 0;
  int? _refreshGeneration;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh(allowLazyStart: false));
    _syncPoll();
  }

  @override
  void didUpdateWidget(covariant AgentBrowserPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.projectId != widget.projectId ||
        oldWidget.roleAgentId != widget.roleAgentId ||
        oldWidget.browser != widget.browser) {
      _requestGeneration++;
      _refreshGeneration = null;
      _loading = false;
      _pngBytes = null;
      _lastImage = null;
      _awake = false;
      _hasSavedProfile = false;
      _lastAction = 'Ready to browse';
      _blockerReason = '';
      _awakeCount = 0;
      _maxActive = 0;
      _visible = false;
      _paused = false;
      _needsUser = false;
      _tabs = const [];
      _consoleErrors = const [];
      _elementsText = '';
      _error = '';
      _urlCtrl.clear();
      unawaited(_refresh(allowLazyStart: false));
    }
    _syncPoll();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _urlCtrl.dispose();
    super.dispose();
  }

  void _syncPoll() {
    final shouldPoll =
        widget.browser != null &&
        (widget.isAgentBusy || _visible);
    if (shouldPoll && _pollTimer == null) {
      _pollTimer = Timer.periodic(const Duration(milliseconds: 2400), (_) {
        if (mounted && !_loading) {
          unawaited(_refresh(allowLazyStart: false, captureWhenAwake: true));
        }
      });
    } else if (!shouldPoll && _pollTimer != null) {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  Future<void> _applyPayload(
    Map<String, dynamic> res, {
    required int generation,
    bool updateUrl = true,
  }) async {
    if (!mounted || generation != _requestGeneration) return;
    final b64 = res['imageBase64']?.toString() ?? '';
    Uint8List? decoded;
    if (b64.isNotEmpty && b64 != _lastImage) {
      try {
        decoded = b64.length > 64000
            ? await compute(base64Decode, b64)
            : base64Decode(b64);
      } on FormatException {
        // An incomplete preview should not take down the inspector.
      }
    }
    if (!mounted || generation != _requestGeneration) return;
    setState(() {
      if (res['ok'] == false) {
        _error = res['error']?.toString() ?? 'Browser action failed.';
      } else {
        _error = '';
      }
      if (res.containsKey('awake')) _awake = res['awake'] == true;
      if (res.containsKey('hasSavedProfile')) {
        _hasSavedProfile = res['hasSavedProfile'] == true;
      }
      if (res.containsKey('visible')) _visible = res['visible'] == true;
      if (res.containsKey('pausedByUser')) _paused = res['pausedByUser'] == true;
      if (res.containsKey('needsUser')) _needsUser = res['needsUser'] == true;
      if (res.containsKey('blockerReason')) {
        _blockerReason = res['blockerReason']?.toString() ?? '';
      }
      if (res.containsKey('lastAction')) {
        _lastAction = res['lastAction']?.toString() ?? _lastAction;
      }
      if (res['awakeCount'] is int) _awakeCount = res['awakeCount'] as int;
      if (res['maxActive'] is int) _maxActive = res['maxActive'] as int;
      if (res['tabs'] is List) {
        _tabs = (res['tabs'] as List)
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList();
      }
      if (res['consoleErrors'] is List) {
        _consoleErrors = (res['consoleErrors'] as List)
            .map((e) => e.toString())
            .toList();
      }
      if (res['elementsText'] is String) {
        _elementsText = res['elementsText'] as String;
      }
      final url = res['url']?.toString() ?? '';
      if (updateUrl && url.isNotEmpty && url != 'about:blank' && url != _urlCtrl.text) {
        _urlCtrl.text = url;
      }
      if (res['awake'] == false || _visible || _paused) {
        _pngBytes = null;
        _lastImage = null;
        _elementsText = '';
      } else if (decoded != null) {
        _pngBytes = decoded;
        _lastImage = b64;
      }
    });
    _syncPoll();
  }

  Future<void> _refresh({
    bool allowLazyStart = false,
    bool captureWhenAwake = false,
  }) async {
    final client = widget.browser;
    if (client == null || _refreshGeneration != null || _loading) return;
    final generation = _requestGeneration;
    _refreshGeneration = generation;
    try {
      final res = await client.call(
        {
          'action': captureWhenAwake && _awake && !_paused && !_visible
              ? 'screenshot'
              : 'status',
          'onlyIfAwake': true,
          'projectId': widget.projectId,
          'role': widget.roleAgentId,
          'fromAgent': false,
          'includeBase64': true,
        },
        allowLazyStart: allowLazyStart,
      );
      await _applyPayload(
        res,
        generation: generation,
        updateUrl: !_urlCtrl.text.startsWith('http') || widget.isAgentBusy,
      );
      if (mounted && generation == _requestGeneration && res['ok'] == true &&
          _awake && !_paused && !_visible && _pngBytes == null &&
          !res.containsKey('imageBase64')) {
        final preview = await client.call({
          'action': 'screenshot',
          'projectId': widget.projectId,
          'role': widget.roleAgentId,
          'onlyIfAwake': true,
          'includeBase64': true,
          'fromAgent': false,
        }, allowLazyStart: false);
        await _applyPayload(preview, generation: generation, updateUrl: false);
      }
    } finally {
      if (_refreshGeneration == generation) _refreshGeneration = null;
    }
  }

  Future<void> _run(
    Map<String, dynamic> body, {
    bool updateUrl = true,
  }) async {
    final client = widget.browser;
    if (client == null || _loading) return;
    final generation = ++_requestGeneration;
    _refreshGeneration = null;
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final res = await client.call({
        ...body,
        'projectId': widget.projectId,
        'role': widget.roleAgentId,
        'fromAgent': false,
      });
      if (mounted && generation == _requestGeneration &&
          body['action'] == 'reset_profile' && res['ok'] == true) {
        _urlCtrl.clear();
      }
      await _applyPayload(res, generation: generation, updateUrl: updateUrl);
    } finally {
      if (mounted && generation == _requestGeneration) setState(() => _loading = false);
    }
  }

  Future<void> _confirmReset() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: shade,
        title: Text('Reset ${widget.roleName} browser?'),
        content: const Text(
          'This clears cookies, saved logins, cache, and open tabs ONLY for this agent inside this project. Other agents and your personal browser are untouched.',
          style: small,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reset profile'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      _pngBytes = null;
      _urlCtrl.clear();
      _elementsText = '';
      await _run({'action': 'reset_profile'});
    }
  }

  void _navigateSubmitted([String? value]) {
    final raw = (value ?? _urlCtrl.text).trim();
    if (raw.isEmpty) return;
    unawaited(_run({'action': 'open', 'url': raw}));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.browser == null) {
      return pane(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: widget.accentColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.language_rounded,
                    size: 18,
                    color: widget.accentColor,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${widget.roleName} browser',
                    style: label.copyWith(fontSize: 13.5),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Text(
              'Isolated persistent Chromium browsers run on Windows desktop.',
              style: small,
            ),
          ],
        ),
        color: studioRaised,
        borderColor: studioLine,
        radius: 20,
        padding: const EdgeInsets.all(16),
      );
    }

    final statusText = _paused
        ? 'Paused'
        : _needsUser
        ? 'Needs you'
        : _visible
        ? 'Window open'
        : _awake
        ? 'Background'
        : 'Sleeping';
    final statusColor = _paused
        ? iris
        : _needsUser
        ? amber
        : _visible || _awake
        ? mint
        : muted;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Identity & status row
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                color: widget.accentColor,
                shape: BoxShape.circle,
              ),
            ),
            Text(
              '${widget.roleName} browser',
              style: label.copyWith(fontSize: 13),
            ),
            statusBadge(statusText, color: statusColor),
            Text(
              _maxActive > 0 ? '$_awakeCount/$_maxActive awake' : 'Local',
              style: caption,
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          _lastAction,
          style: caption,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        if (!_awake && _hasSavedProfile && !_paused)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _loading
                  ? null
                  : () => unawaited(_run({'action': 'snapshot', 'screenshot': true})),
              icon: const Icon(Icons.restore_rounded, size: 16),
              label: const Text('Resume session'),
            ),
          ),
        const SizedBox(height: 4),
        Text(
          'Site sign-ins stay on this device for this project and agent. Sites can ask you to sign in again.',
          style: caption,
        ),
        if (!_paused && _needsUser && _blockerReason.isNotEmpty) ...[
          const SizedBox(height: 8),
          pane(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _blockerReason,
                  style: small.copyWith(color: const Color(0xFF92400E)),
                ),
                const SizedBox(height: 6),
                FilledButton.icon(
                  onPressed: _loading ? null : () => unawaited(_run({'action': 'pop_out'})),
                  icon: const Icon(Icons.open_in_new_rounded, size: 15),
                  label: const Text('Pop out window'),
                ),
              ],
            ),
            color: const Color(0xFFFFFBEB),
            borderColor: amber.withValues(alpha: 0.55),
            padding: const EdgeInsets.all(10),
          ),
        ],
        if (_paused) ...[
          const SizedBox(height: 8),
          pane(
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text(
                  'You have control. The agent stays paused until you resume it.',
                  style: small,
                ),
                TextButton(
                  onPressed: _loading
                      ? null
                      : () => unawaited(_run({'action': 'set_paused', 'paused': false})),
                  child: const Text('Resume agent'),
                ),
              ],
            ),
            color: studioCard,
            borderColor: iris.withValues(alpha: 0.5),
            padding: const EdgeInsets.all(10),
          ),
        ],
        if (_error.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(_error, style: caption.copyWith(color: coral)),
        ],
        const SizedBox(height: 8),
        // URL bar + nav controls
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _urlCtrl,
                textInputAction: TextInputAction.go,
                onSubmitted: _navigateSubmitted,
                style: const TextStyle(fontSize: 12.5),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'https://example.com',
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  filled: true,
                  fillColor: studioCard,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: studioLine),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            IconButton.filledTonal(
              tooltip: 'Go',
              visualDensity: VisualDensity.compact,
              onPressed: _loading ? null : () => _navigateSubmitted(),
              icon: _loading
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.arrow_forward_rounded, size: 16),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            IconButton(
              tooltip: 'Back',
              visualDensity: VisualDensity.compact,
              onPressed: _loading || !_awake ? null : () => unawaited(_run({'action': 'back'})),
              icon: const Icon(Icons.arrow_back_rounded, size: 16),
            ),
            IconButton(
              tooltip: 'Forward',
              visualDensity: VisualDensity.compact,
              onPressed: _loading || !_awake ? null : () => unawaited(_run({'action': 'forward'})),
              icon: const Icon(Icons.arrow_forward_ios_rounded, size: 14),
            ),
            IconButton(
              tooltip: 'Reload',
              visualDensity: VisualDensity.compact,
              onPressed: _loading || !_awake ? null : () => unawaited(_run({'action': 'reload'})),
              icon: const Icon(Icons.refresh_rounded, size: 16),
            ),
            IconButton(
              tooltip: 'New tab',
              visualDensity: VisualDensity.compact,
              onPressed: _loading ? null : () => unawaited(_run({'action': 'new_tab'})),
              icon: const Icon(Icons.add_box_outlined, size: 16),
            ),
            IconButton(
              tooltip: 'Sleep browser',
              visualDensity: VisualDensity.compact,
              onPressed: _loading || !_awake ? null : () => unawaited(_run({'action': 'sleep'})),
              icon: const Icon(Icons.bedtime_outlined, size: 16),
            ),
            IconButton(
              tooltip: 'Reset profile',
              visualDensity: VisualDensity.compact,
              onPressed: _loading ? null : () => unawaited(_confirmReset()),
              icon: const Icon(Icons.delete_outline_rounded, size: 16, color: coral),
            ),
          ],
        ),
        if (_tabs.isNotEmpty) ...[
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final tab in _tabs)
                  Padding(
                    padding: const EdgeInsets.only(right: 5),
                    child: InputChip(
                      visualDensity: VisualDensity.compact,
                      selected: tab['active'] == true,
                      label: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 120),
                        child: Text(
                          tab['title']?.toString() ?? 'Tab',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5),
                        ),
                      ),
                      onSelected: _loading
                          ? null
                          : (_) => unawaited(_run({
                              'action': 'switch_tab',
                              'tabIndex': tab['index'] ?? 0,
                            })),
                      onDeleted: _loading || !_awake
                          ? null
                          : () => unawaited(_run({
                              'action': 'close_tab',
                              'tabIndex': tab['index'] ?? 0,
                            })),
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 8),
        // Live viewport canvas
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: studioCard,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: _needsUser
                  ? amber.withValues(alpha: 0.6)
                  : _awake
                  ? mint.withValues(alpha: 0.45)
                  : studioLine,
            ),
          ),
          child: _pngBytes != null
              ? LayoutBuilder(
                  builder: (ctx, box) => GestureDetector(
                    onTapDown: (details) {
                      if (_loading || !_awake) return;
                      final w = box.maxWidth;
                      final h = w * 10 / 16;
                      if (w <= 0 || h <= 0) return;
                      unawaited(_run({
                        'action': 'click',
                        'xNorm': (details.localPosition.dx / w).clamp(0.0, 1.0),
                        'yNorm': (details.localPosition.dy / h).clamp(0.0, 1.0),
                      }));
                    },
                    child: AspectRatio(
                      aspectRatio: 16 / 10,
                      child: Image.memory(
                        _pngBytes!,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                      ),
                    ),
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Icon(
                        _visible ? Icons.open_in_new_rounded : Icons.language_rounded,
                        size: 28,
                        color: widget.accentColor,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _visible
                            ? 'Live Chromium window is open'
                            : 'Isolated profile ready',
                        style: label.copyWith(fontSize: 13.5),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Use Pop out window to sign in privately. Choose Resume agent when you finish.',
                        style: caption,
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
        ),
        const SizedBox(height: 8),
        // Action buttons
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            FilledButton.icon(
              onPressed: _loading
                  ? null
                  : () => unawaited(_run({'action': _visible ? 'dock' : 'pop_out'})),
              icon: Icon(
                _visible ? Icons.picture_in_picture_alt_rounded : Icons.open_in_new_rounded,
                size: 15,
              ),
              label: Text(_visible ? 'Back to pane' : 'Pop out window'),
            ),
            OutlinedButton.icon(
              onPressed: _loading
                  ? null
                  : () => unawaited(_run({'action': 'set_paused', 'paused': !_paused})),
              icon: Icon(
                _paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                size: 15,
              ),
              label: Text(_paused ? 'Resume agent' : 'Take control'),
            ),
            OutlinedButton.icon(
              onPressed: _loading
                  ? null
                  : () async {
                      setState(() => _showRefs = !_showRefs);
                      if (_showRefs && _awake) {
                        await _run({'action': 'snapshot', 'screenshot': true});
                      }
                    },
              icon: const Icon(Icons.account_tree_outlined, size: 15),
              label: Text(_showRefs ? 'Hide refs' : 'Inspect refs'),
            ),
          ],
        ),
        if (_showRefs) ...[
          const SizedBox(height: 8),
          pane(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Interactive refs', style: label.copyWith(fontSize: 12.5)),
                const SizedBox(height: 4),
                SelectableText(
                  _elementsText.isEmpty
                      ? 'Open a URL or run Inspect refs while awake to view [eN] controls.'
                      : clip(_elementsText, 2400),
                  style: const TextStyle(fontFamily: 'Consolas', fontSize: 11.2, color: ink),
                ),
                if (_consoleErrors.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text('Console errors (${_consoleErrors.length})', style: caption.copyWith(color: coral)),
                  for (final e in _consoleErrors.take(5))
                    Text('• $e', style: caption.copyWith(color: coral), maxLines: 2, overflow: TextOverflow.ellipsis),
                ],
              ],
            ),
            color: studioCard,
            borderColor: studioLine,
            padding: const EdgeInsets.all(10),
          ),
        ],
      ],
    );
  }
}
