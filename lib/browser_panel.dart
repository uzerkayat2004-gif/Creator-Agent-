import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/gestures.dart' show PointerScrollEvent, GestureBinding;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import 'browser_service.dart';
import 'design.dart';

class BrowserLink {
  BrowserLink(this.url);
  final String url;
  bool consumed = false;
}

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
    this.link,
    this.expanded = false,
    this.onExpand,
    this.onClose,
    this.onDetails,
  });

  final BrowserServiceClient? browser;
  final String projectId;
  final String roleAgentId;
  final String roleName;
  final Color accentColor;
  final bool isAgentBusy;
  final BrowserLink? link;
  final bool expanded;
  final VoidCallback? onExpand, onClose, onDetails;

  @override
  State<AgentBrowserPanel> createState() => _AgentBrowserPanelState();
}

class _AgentBrowserPanelState extends State<AgentBrowserPanel> {
  final _addressFocus = FocusNode();
  String _url = '';
  String _title = '';
  String _text = '';
  String _running = '';
  Timer? _wheelTimer;
  double _scroll = 0;
  StreamSubscription<BrowserActivity>? _subscription;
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
    _watch();
    _start();
  }

  void _watch() {
    _subscription?.cancel();
    _subscription = widget.browser?.activity.listen((e) {
      if (!mounted ||
          e.project != widget.projectId ||
          e.role != widget.roleAgentId)
        return;
      setState(() => _running = e.busy ? e.action : '');
      if (!e.busy) unawaited(_refresh(captureWhenAwake: true));
    });
  }

  void _start() {
    final link = widget.link;
    if (link != null && !link.consumed) {
      link.consumed = true;
      _urlCtrl.text = link.url;
      unawaited(_run({'action': 'open', 'url': link.url, 'newTab': true}));
    } else {
      unawaited(_refresh());
    }
    _syncPoll();
  }

  @override
  void didUpdateWidget(covariant AgentBrowserPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.projectId != widget.projectId ||
        oldWidget.roleAgentId != widget.roleAgentId ||
        oldWidget.browser != widget.browser) {
      _clearView();
      _watch();
      _start();
    } else if (widget.link != null && !widget.link!.consumed) {
      if (!_loading) _start();
    } else if (oldWidget.isAgentBusy && !widget.isAgentBusy) {
      unawaited(_refresh(captureWhenAwake: true));
    }
    _syncPoll();
  }

  void _clearView() {
    _requestGeneration++;
    _refreshGeneration = null;
    _loading = _awake = _visible = _paused = _needsUser = _hasSavedProfile =
        _showRefs = false;
    _pngBytes = null;
    _lastImage = null;
    _tabs = const [];
    _consoleErrors = const [];
    _url = _title = _text = _running = _blockerReason = _elementsText = _error =
        '';
    _lastAction = 'Ready to browse';
    _maxActive = _awakeCount = 0;
    _urlCtrl.clear();
    _wheelTimer?.cancel();
    _scroll = 0;
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _pollTimer?.cancel();
    _wheelTimer?.cancel();
    _addressFocus.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  void _syncPoll() {
    final shouldPoll =
        widget.browser != null &&
        (widget.isAgentBusy || _awake || _visible || _paused);
    if (shouldPoll && _pollTimer == null) {
      _pollTimer = Timer.periodic(const Duration(milliseconds: 1250), (tick) {
        if (mounted &&
            !_loading &&
            (widget.isAgentBusy || _running.isNotEmpty || tick.tick.isEven)) {
          unawaited(_refresh(captureWhenAwake: true));
        }
      });
    } else if (!shouldPoll) {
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
      }
      if (res.containsKey('awake')) _awake = res['awake'] == true;
      if (res.containsKey('hasSavedProfile')) {
        _hasSavedProfile = res['hasSavedProfile'] == true;
      }
      if (res.containsKey('visible')) _visible = res['visible'] == true;
      if (res.containsKey('pausedByUser'))
        _paused = res['pausedByUser'] == true;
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
      if (res.containsKey('url')) {
        final url = res['url']?.toString() ?? '';
        if (url != _url) {
          _pngBytes = null;
          _lastImage = null;
          _elementsText = _text = '';
        }
        _url = url;
        if (updateUrl && !_addressFocus.hasFocus && _error.isEmpty) {
          final address = url == 'about:blank' ? '' : url;
          if (_urlCtrl.text != address) _urlCtrl.text = address;
        }
      }
      if (res.containsKey('title')) _title = res['title']?.toString() ?? '';
      if (res['elementsText'] is String)
        _elementsText = res['elementsText'] as String;
      if (res['text'] is String) _text = res['text'] as String;
      if (res['awake'] == false || _visible || _paused) {
        _pngBytes = null;
        _lastImage = null;
        _elementsText = _text = '';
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
      final res = await client.call({
        'action': captureWhenAwake && _awake && !_paused && !_visible
            ? 'screenshot'
            : 'status',
        'onlyIfAwake': true,
        'projectId': widget.projectId,
        'role': widget.roleAgentId,
        'fromAgent': false,
        'includeBase64': true,
      }, allowLazyStart: allowLazyStart);
      await _applyPayload(
        res,
        generation: generation,
        updateUrl: !_addressFocus.hasFocus,
      );
      if (mounted &&
          generation == _requestGeneration &&
          res['ok'] == true &&
          _awake &&
          !_paused &&
          !_visible &&
          _pngBytes == null &&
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

  Future<void> _run(Map<String, dynamic> body, {bool updateUrl = true}) async {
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
      if (mounted &&
          generation == _requestGeneration &&
          body['action'] == 'reset_profile' &&
          res['ok'] == true) {
        _urlCtrl.clear();
      }
      await _applyPayload(res, generation: generation, updateUrl: updateUrl);
    } finally {
      if (mounted && generation == _requestGeneration) {
        setState(() => _loading = false);
        if (widget.link != null && !widget.link!.consumed) _start();
      }
    }
  }

  Future<void> _confirmReset() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: shade,
        title: Text(
          _shared
              ? 'Clear shared sign-ins?'
              : 'Reset ${widget.roleName} browser?',
        ),
        content: Text(
          _shared
              ? 'This signs out every project and agent on this device and clears all shared tabs. Separate profiles are kept.'
              : 'This clears only the separate profile for this agent in this project.',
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
      await _run({'action': 'reset_profile', 'confirmSharedReset': _shared});
    }
  }

  bool get _shared => widget.browser?.shared ?? true;
  bool get _live => _awake && !_paused && !_visible;
  bool get _busy => _running.isNotEmpty || _loading;

  String? _address(String raw) {
    var address = raw.trim();
    if (address.isEmpty) return null;
    if (!address.contains('://')) {
      if (address.contains(' ') || !address.contains('.')) {
        return Uri.https('www.google.com', '/search', {
          'q': address,
        }).toString();
      }
      address = 'https://$address';
    }
    final u = Uri.tryParse(address);
    if (u == null ||
        !u.hasAuthority ||
        u.host.isEmpty ||
        u.userInfo.isNotEmpty ||
        !['https', 'http'].contains(u.scheme))
      return null;
    return u.toString();
  }

  void _navigateSubmitted([String? value]) {
    final target = _address(value ?? _urlCtrl.text);
    if (target == null) {
      setState(
        () => _error = 'Enter a public website address or a search term.',
      );
      return;
    }
    _addressFocus.unfocus();
    _urlCtrl.text = target;
    unawaited(_run({'action': 'open', 'url': target}));
  }

  void _popOut() {
    final target = _address(_urlCtrl.text);
    _addressFocus.unfocus();
    unawaited(
      _run({
        'action': 'pop_out',
        if (target != null && target != _url) 'url': target,
      }),
    );
  }

  Future<void> _switchProfiles() async {
    final client = widget.browser;
    if (client == null || _loading) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          _shared
              ? 'Use separate sign-ins?'
              : 'Share sign-ins across projects?',
        ),
        content: Text(
          _shared
              ? 'All agents will switch to their own project profiles. Your shared sign-ins stay on this device. Switch back at any time.'
              : 'All agents on this device can access sites signed in through the shared browser. Their tabs remain separate. Existing private profiles stay on this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(_shared ? 'Use separate profiles' : 'Share sign-ins'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    try {
      await client.useShared(!client.shared);
      if (!mounted) return;
      setState(_clearView);
      _start();
    } catch (_) {
      if (mounted)
        setState(
          () => _error = 'Could not save the browser setting. Please retry.',
        );
    }
  }

  void _wheel(double delta) {
    if (!_live || _loading) return;
    _scroll += delta;
    _wheelTimer ??= Timer(const Duration(milliseconds: 120), () {
      _wheelTimer = null;
      final amount = _scroll;
      _scroll = 0;
      if (mounted && _live && !_loading && amount != 0) {
        unawaited(
          _run({
            'action': 'scroll',
            'direction': amount > 0 ? 'down' : 'up',
            'amount': amount.abs().round().clamp(100, 1400),
          }),
        );
      }
    });
  }

  Widget _icon(
    IconData icon,
    String tip,
    VoidCallback? onTap, {
    bool active = false,
  }) => IconButton(
    tooltip: tip,
    onPressed: onTap,
    style: IconButton.styleFrom(
      foregroundColor: active ? mint : ink,
      backgroundColor: active ? const Color(0xFFE1F4ED) : null,
      minimumSize: const Size(32, 32),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.all(6),
    ),
    icon: Icon(icon, size: 17),
  );

  Widget _pill(
    String text,
    IconData icon,
    VoidCallback? tap, {
    bool primary = false,
  }) => TextButton.icon(
    onPressed: tap,
    icon: Icon(icon, size: 15),
    label: Text(text),
    style: TextButton.styleFrom(
      backgroundColor: primary ? ink : studioCard,
      foregroundColor: primary ? Colors.white : ink,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      minimumSize: const Size(0, 34),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: label.copyWith(fontSize: 12),
    ),
  );

  Widget _tabsBar() => SizedBox(
    height: 39,
    child: Row(
      children: [
        Expanded(
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final tab in _tabs)
                Container(
                  constraints: const BoxConstraints(maxWidth: 196),
                  margin: const EdgeInsets.only(right: 5, top: 2, bottom: 2),
                  decoration: BoxDecoration(
                    color: tab['active'] == true
                        ? Colors.white
                        : Colors.transparent,
                    border: Border.all(
                      color: tab['active'] == true
                          ? studioLine
                          : Colors.transparent,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: InkWell(
                          onTap: _loading || _paused
                              ? null
                              : () => _run({
                                  'action': 'switch_tab',
                                  'tabIndex': tab['index'],
                                }),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 7,
                            ),
                            child: Text(
                              tab['title']?.toString() ?? 'New tab',
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                              style: caption.copyWith(
                                color: tab['active'] == true ? ink : dim,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (_awake)
                        _icon(
                          Icons.close,
                          'Close tab',
                          _loading || _paused
                              ? null
                              : () => _run({
                                  'action': 'close_tab',
                                  'tabIndex': tab['index'],
                                }),
                        ),
                    ],
                  ),
                ),
              if (_tabs.isEmpty)
                const Center(child: Text('New tab', style: caption)),
            ],
          ),
        ),
        _icon(
          Icons.add,
          'New tab',
          _loading || _paused
              ? null
              : () async {
                  await _run({'action': 'new_tab'});
                  if (mounted) _addressFocus.requestFocus();
                },
        ),
      ],
    ),
  );

  Widget _navigation(double width) {
    final canMove = _live && !_loading;
    final travel = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _icon(
          Icons.arrow_back_rounded,
          'Back',
          canMove ? () => _run({'action': 'back'}) : null,
        ),
        _icon(
          Icons.arrow_forward_rounded,
          'Forward',
          canMove ? () => _run({'action': 'forward'}) : null,
        ),
        _icon(
          Icons.refresh_rounded,
          'Reload',
          canMove ? () => _run({'action': 'reload'}) : null,
        ),
      ],
    );
    return Column(
      children: [
        Row(
          children: [
            if (width > 380) travel,
            Expanded(
              child: TextField(
                controller: _urlCtrl,
                focusNode: _addressFocus,
                enabled: !_loading && !_paused,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                onTap: () {
                  _urlCtrl.selection = TextSelection(
                    baseOffset: 0,
                    extentOffset: _urlCtrl.text.length,
                  );
                },
                onSubmitted: _navigateSubmitted,
                style: small.copyWith(fontSize: 13, color: ink),
                decoration: InputDecoration(
                  hintText: 'Search or enter address',
                  hintStyle: caption,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    vertical: 11,
                    horizontal: 14,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                    borderSide: BorderSide.none,
                  ),
                  filled: true,
                  fillColor: Colors.white,
                  suffixIconConstraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  suffixIcon: _icon(
                    Icons.arrow_forward_rounded,
                    'Go',
                    _loading || _paused ? null : _navigateSubmitted,
                  ),
                ),
              ),
            ),
            if (width > 380)
              _icon(
                Icons.copy_rounded,
                'Copy address',
                _url.startsWith('http')
                    ? () => Clipboard.setData(ClipboardData(text: _url))
                    : null,
              ),
          ],
        ),
        if (width <= 380)
          Row(
            children: [
              travel,
              const Spacer(),
              _icon(
                Icons.copy_rounded,
                'Copy address',
                _url.startsWith('http')
                    ? () => Clipboard.setData(ClipboardData(text: _url))
                    : null,
              ),
            ],
          ),
      ],
    );
  }

  Widget _preview() {
    if (_pngBytes == null || _url == 'about:blank' || !_live) {
      final text = _visible
          ? 'Sign-in window open'
          : _paused
          ? 'You have control'
          : _busy
          ? 'Opening page…'
          : _hasSavedProfile
          ? 'Pick up where you left off'
          : 'Open a website';
      return Container(
        constraints: const BoxConstraints(minHeight: 166),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _visible
                  ? Icons.open_in_new_rounded
                  : _paused
                  ? Icons.pause_circle_outline
                  : Icons.language_rounded,
              size: 32,
              color: widget.accentColor,
            ),
            const SizedBox(height: 12),
            Text(text, style: label, textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text(
              _visible
                  ? 'Complete sign-in in Chromium. Resume when you are ready.'
                  : _paused
                  ? 'Agent actions and previews are paused.'
                  : _busy
                  ? 'Waiting for the browser…'
                  : 'Paste a link above or open a source from chat.',
              style: caption,
              textAlign: TextAlign.center,
            ),
            if (!_awake && _hasSavedProfile && !_paused) ...[
              const SizedBox(height: 14),
              _pill(
                'Resume session',
                Icons.restore_rounded,
                _loading
                    ? null
                    : () => _run({'action': 'snapshot', 'screenshot': true}),
                primary: true,
              ),
            ],
          ],
        ),
      );
    }
    return AspectRatio(
      aspectRatio: 1.6,
      child: LayoutBuilder(
        builder: (context, box) => Listener(
          onPointerSignal: (event) {
            if (event is PointerScrollEvent) {
              GestureBinding.instance.pointerSignalResolver.register(
                event,
                (_) => _wheel(event.scrollDelta.dy),
              );
            }
          },
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onVerticalDragUpdate: (d) => _wheel(-d.delta.dy * 3),
              onTapUp: (d) {
                if (_busy || !_live || _pngBytes == null) return;
                unawaited(
                  _run({
                    'action': 'click',
                    'expectedUrl': _url,
                    'xNorm': (d.localPosition.dx / box.maxWidth).clamp(0, 1),
                    'yNorm': (d.localPosition.dy / box.maxHeight).clamp(0, 1),
                  }),
                );
              },
              child: Image.memory(
                _pngBytes!,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                filterQuality: FilterQuality.medium,
                semanticLabel: 'Live browser preview',
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.browser == null)
      return const Padding(
        padding: EdgeInsets.all(20),
        child: Text(
          'Browser unavailable. Reconnect the desktop service.',
          style: small,
        ),
      );
    final state = _visible
        ? 'Private window'
        : _paused
        ? 'Paused'
        : _busy
        ? 'Working'
        : _awake
        ? 'Live'
        : 'Sleeping';
    final activity = _running.isNotEmpty
        ? '${widget.roleName} · ${_running.replaceAll("_", " ")}'
        : _loading
        ? 'Working…'
        : _lastAction == 'Sleeping (lazy launch)'
        ? 'Ready to browse'
        : _lastAction;
    return Material(
      color: Colors.transparent,
      child: LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.language_rounded,
                    size: 19,
                    color: widget.accentColor,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${widget.roleName} browser',
                      style: label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (widget.onDetails != null)
                    _icon(
                      Icons.dashboard_outlined,
                      'Work details',
                      widget.onDetails,
                    ),
                  if (widget.onExpand != null)
                    _icon(
                      widget.expanded
                          ? Icons.fullscreen_exit_rounded
                          : Icons.fullscreen_rounded,
                      widget.expanded ? 'Restore sidebar' : 'Expand browser',
                      widget.onExpand,
                    ),
                  if (widget.onClose != null)
                    _icon(Icons.close, 'Close browser', widget.onClose),
                ],
              ),
              const SizedBox(height: 8),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xFFF0F1F4),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: studioLine),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
                      child: Column(
                        children: [
                          _tabsBar(),
                          const SizedBox(height: 5),
                          _navigation(width),
                        ],
                      ),
                    ),
                    if (_busy)
                      const LinearProgressIndicator(
                        minHeight: 2,
                        color: mint,
                        backgroundColor: studioLine,
                      )
                    else
                      const Divider(height: 1, color: studioLine),
                    ColoredBox(color: Colors.white, child: _preview()),
                    const Divider(height: 1, color: studioLine),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.circle,
                            size: 7,
                            color: _paused
                                ? amber
                                : _awake || _busy
                                ? mint
                                : muted,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            state,
                            style: caption.copyWith(
                              color: ink,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              activity,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: caption,
                            ),
                          ),
                          if (_live) ...[
                            _icon(
                              Icons.keyboard_arrow_up,
                              'Scroll up',
                              () => _wheel(-520),
                            ),
                            _icon(
                              Icons.keyboard_arrow_down,
                              'Scroll down',
                              () => _wheel(520),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (_error.isNotEmpty || (_needsUser && !_paused)) ...[
                const SizedBox(height: 10),
                SelectableText(
                  _error.isEmpty ? _blockerReason : _error,
                  style: caption.copyWith(
                    color: _error.isEmpty ? amber : coral,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 7,
                children: [
                  if (_paused)
                    _pill(
                      'Resume agent',
                      Icons.play_arrow_rounded,
                      _loading
                          ? null
                          : () =>
                                _run({'action': 'set_paused', 'paused': false}),
                      primary: true,
                    ),
                  if (!_visible)
                    _pill(
                      'Pop out window',
                      Icons.open_in_new_rounded,
                      _loading ? null : _popOut,
                      primary: !_paused,
                    ),
                  if (_visible)
                    _pill(
                      'Back to pane',
                      Icons.picture_in_picture_alt,
                      _loading ? null : () => _run({'action': 'dock'}),
                    ),
                  if (!_paused)
                    _pill(
                      'Take control',
                      Icons.pan_tool_outlined,
                      _loading
                          ? null
                          : () =>
                                _run({'action': 'set_paused', 'paused': true}),
                    ),
                  _pill(
                    _showRefs ? 'Hide inspector' : 'Inspect refs',
                    Icons.manage_search_rounded,
                    _loading || _paused
                        ? null
                        : () {
                            setState(() => _showRefs = !_showRefs);
                            if (_showRefs && _awake)
                              unawaited(
                                _run({
                                  'action': 'snapshot',
                                  'screenshot': true,
                                }),
                              );
                          },
                  ),
                ],
              ),
              if (_showRefs && !_paused) ...[
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _title.isEmpty ? 'Page inspector' : _title,
                        style: label,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    _icon(
                      Icons.refresh,
                      'Refresh inspection',
                      _live && !_loading
                          ? () =>
                                _run({'action': 'snapshot', 'screenshot': true})
                          : null,
                    ),
                  ],
                ),
                for (final entry in {
                  'Page text': _text,
                  'Interactive elements': _elementsText,
                  'Console': _consoleErrors.join('\n'),
                }.entries)
                  if (entry.value.isNotEmpty)
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: const EdgeInsets.only(bottom: 10),
                      title: Text(entry.key, style: small.copyWith(color: ink)),
                      initiallyExpanded: entry.key == 'Interactive elements',
                      expandedCrossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText(
                          entry.value,
                          style: caption.copyWith(
                            fontFamily: entry.key == 'Page text'
                                ? null
                                : 'Consolas',
                          ),
                        ),
                      ],
                    ),
                if (_elementsText.isEmpty && _text.isEmpty)
                  const Text(
                    'Open a page to inspect its content and controls.',
                    style: caption,
                  ),
              ],
              const SizedBox(height: 18),
              const Divider(height: 1, color: studioLine),
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(
                    _shared ? Icons.people_outline : Icons.lock_outline,
                    size: 17,
                    color: dim,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      _shared ? 'Shared sign-ins' : 'Separate sign-ins',
                      style: label.copyWith(fontSize: 13),
                    ),
                  ),
                  TextButton(
                    onPressed: _loading || _paused ? null : _switchProfiles,
                    child: const Text('Change'),
                  ),
                ],
              ),
              Text(
                _shared
                    ? 'Sign in once per site. All projects and agents on this device can use the account. Each keeps its own tabs. Signing out affects everyone.'
                    : 'Only this agent in this project can use these site sessions.',
                style: caption,
              ),
              const SizedBox(height: 8),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  if (!_visible && !_paused)
                    _pill(
                      'Sign in',
                      Icons.login_rounded,
                      _loading ? null : _popOut,
                    ),
                  if (_maxActive > 0)
                    Text('$_awakeCount/$_maxActive awake', style: caption),
                  if (_awake && !_paused)
                    TextButton(
                      onPressed: _loading
                          ? null
                          : () => _run({'action': 'sleep'}),
                      child: const Text('Sleep'),
                    ),
                  TextButton(
                    onPressed: _loading ? null : _confirmReset,
                    child: Text(
                      _shared ? 'Clear shared sign-ins' : 'Reset profile',
                      style: caption,
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
