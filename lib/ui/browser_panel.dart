import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/gestures.dart' show PointerScrollEvent, GestureBinding;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../tools/browser_service.dart';
import 'design.dart';

class BrowserLink {
  BrowserLink(this.url);
  final String url;
  bool consumed = false;
}

/// Scoped Chromium tabs with shared or private site data. The owner can
/// pause automation and hand off to Chromium for native input and video.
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
  int _recentFrames = 0;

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
  String? _frameId;
  int _frameWidth = 1280, _frameHeight = 800;
  Size? _paneSize;
  Timer? _resizeTimer;
  bool _scrolling = false;
  bool _settings = false;

  Map<String, dynamic> get _pane => {
    'pane': true,
    if (_paneSize != null) ...{
      'paneWidth': _paneSize!.width.round(),
      'paneHeight': _paneSize!.height.round(),
    },
  };

  void _measure(Size box) {
    final size = Size(box.width.clamp(360, 1920), box.height.clamp(240, 1440));
    if (_paneSize == size) return;
    _paneSize = size;
    _resizeTimer?.cancel();
    _resizeTimer = Timer(const Duration(milliseconds: 160), () {
      if (mounted && _live) unawaited(_refresh(captureWhenAwake: true));
    });
  }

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
      _settings = _showRefs = false;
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
    _wheelTimer = null;
    _scroll = 0;
    _frameId = null;
    _scrolling = false;
    _settings = false;
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _pollTimer?.cancel();
    _wheelTimer?.cancel();
    _resizeTimer?.cancel();
    _addressFocus.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  void _syncPoll() {
    final shouldPoll =
        widget.browser != null &&
        (widget.isAgentBusy || _awake || _visible || _paused);
    if (shouldPoll && _pollTimer == null) {
      _pollTimer = Timer.periodic(const Duration(milliseconds: 500), (tick) {
        if (mounted &&
            !_loading &&
            !_scrolling &&
            !_settings &&
            !_showRefs &&
            (_recentFrames > 0 ||
                _running.isNotEmpty ||
                widget.isAgentBusy ||
                tick.tick % 5 == 0)) {
          if (_recentFrames > 0) _recentFrames--;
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
        decoded = b64.length > 262144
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
        _showRefs = false;
        _elementsText = _text = '';
      } else if (decoded != null) {
        _frameWidth = res['frameWidth'] as int? ?? 1280;
        _frameHeight = res['frameHeight'] as int? ?? 800;
        _frameId = res['frameId'] as String?;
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
    if (client == null || _scrolling || _refreshGeneration != null || _loading)
      return;
    final generation = _requestGeneration;
    _refreshGeneration = generation;
    try {
      final res = await client.call({
        'action': captureWhenAwake && _awake && !_paused && !_visible
            ? 'screenshot'
            : 'status',
        ..._pane,
        if (_pngBytes != null && _frameId != null) 'lastFrame': _frameId,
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
          ..._pane,
          if (_pngBytes != null && _frameId != null) 'lastFrame': _frameId,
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
    _recentFrames = 4;
    _addressFocus.unfocus();
    _scroll = 0;
    _scrolling = false;
    _wheelTimer?.cancel();
    _wheelTimer = null;
    _refreshGeneration = null;
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final res = await client.call({
        ..._pane,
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

  bool get _shared => widget.browser?.shared ?? false;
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
    setState(() {
      _settings = false;
      _showRefs = false;
    });
    final target = _address(_urlCtrl.text);
    _addressFocus.unfocus();
    unawaited(
      _run({
        'action': 'pop_out',
        if (target != null && target != _url) 'url': target,
      }),
    );
  }

  /// Opens an ordinary browser window for the creator to sign in by hand.
  void _signIn() {
    setState(() => _settings = false);
    unawaited(
      _run({'action': 'sign_in', 'url': _address(_urlCtrl.text) ?? (_url.isEmpty ? 'https://accounts.google.com/' : _url)}),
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
    if (!_live || _loading || _running.isNotEmpty || delta == 0) return;
    _scroll = (_scroll + delta).clamp(-4800.0, 4800.0);
    if (!_scrolling)
      _wheelTimer ??= Timer(const Duration(milliseconds: 16), _flushWheel);
  }

  Future<void> _flushWheel() async {
    _wheelTimer = null;
    if (!mounted || !_live || _loading || _scrolling || _scroll.round() == 0)
      return;
    final generation = ++_requestGeneration;
    _refreshGeneration = null;
    _scrolling = true;
    final amount = _scroll.round().clamp(-2400, 2400);
    _scroll -= amount;
    final url = _url;
    try {
      final res = await widget.browser!.call({
        ..._pane,
        'projectId': widget.projectId,
        'role': widget.roleAgentId,
        'fromAgent': false,
        'action': 'scroll',
        'direction': amount > 0 ? 'down' : 'up',
        'amount': amount.abs(),
        'expectedUrl': url,
        'lastFrame': _frameId,
      });
      await _applyPayload(res, generation: generation, updateUrl: false);
      if (generation == _requestGeneration &&
          (res['ok'] != true || _url != url))
        _scroll = 0;
    } finally {
      if (mounted && generation == _requestGeneration) {
        _scrolling = false;
        if (_scroll.round() != 0 && _running.isEmpty) unawaited(_flushWheel());
      }
    }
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
      backgroundColor: active ? tone(0xFFE1F4ED, 0xFF1D3A31) : null,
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
      foregroundColor: primary ? onInk : ink,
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
                    color: tab['active'] == true ? onInk : Colors.transparent,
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
                              vertical: 4,
                            ),
                            child: Text(
                              (tab['title'] ?? '').toString().trim().isEmpty
                                  ? 'New tab'
                                  : tab['title'].toString(),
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
              if (_tabs.isEmpty) Center(child: Text('New tab', style: caption)),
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
                  hintText: 'Search or enter a web address',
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
                  fillColor: studioRaised,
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
      return _landing();
    }
    return Center(
      child: AspectRatio(
        aspectRatio: _frameWidth / _frameHeight,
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
                  if (_busy || _scrolling || !_live || _pngBytes == null)
                    return;
                  unawaited(
                    _run({
                      'action': 'click',
                      'expectedUrl': _url,
                      'frameWidth': _frameWidth,
                      'frameHeight': _frameHeight,
                      'xNorm': (d.localPosition.dx / box.maxWidth).clamp(0, 1),
                      'yNorm': (d.localPosition.dy / box.maxHeight).clamp(0, 1),
                    }),
                  );
                },
                child: Image.memory(
                  _pngBytes!,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                  filterQuality: FilterQuality.low,
                  semanticLabel: 'Live browser preview',
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _inspector() => ListView(
    primary: false,
    padding: const EdgeInsets.all(16),
    children: [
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
                ? () => _run({'action': 'snapshot', 'screenshot': true})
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
                  fontFamily: entry.key == 'Page text' ? null : 'Consolas',
                ),
              ),
            ],
          ),
      if (_elementsText.isEmpty && _text.isEmpty)
        Text(
          'Open a page to inspect its content and controls.',
          style: caption,
        ),
    ],
  );

  void _toggleInspector() {
    setState(() {
      _showRefs = !_showRefs;
      _settings = false;
    });
    if (_showRefs && _live)
      unawaited(_run({'action': 'snapshot', 'screenshot': false}));
  }

  Widget _landing() {
    final paused = _visible || _paused;
    final resume = !paused && !_awake && _hasSavedProfile;
    final heading = _visible
        ? 'Continue in Chromium'
        : _paused
        ? 'You have control'
        : _busy
        ? 'Opening page…'
        : resume
        ? 'Continue browsing'
        : 'Where to next?';
    final detail = _visible
        ? 'Finish signing in or watching your video there. Resume here when you’re done.'
        : _paused
        ? 'Agent actions and page previews are paused.'
        : _busy
        ? 'Loading your website…'
        : resume
        ? 'Restore your tabs or enter a new address above.'
        : 'Search above, open a chat link, or pick a site.';
    return Center(
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 54,
              height: 54,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: mint.withValues(alpha: .10),
              ),
              child: Icon(
                paused ? Icons.pan_tool_outlined : Icons.explore_outlined,
                color: mint,
                size: 28,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              heading,
              style: label.copyWith(
                fontSize: 20,
                letterSpacing: -.4,
                color: ink,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 7),
            Text(
              detail,
              style: small.copyWith(color: muted),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 21),
            if (paused)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  _pill(
                    'Resume agent',
                    Icons.play_arrow_rounded,
                    _loading
                        ? null
                        : () => _run({'action': 'set_paused', 'paused': false}),
                    primary: true,
                  ),
                  if (_visible)
                    _pill(
                      'Back to pane',
                      Icons.picture_in_picture_alt,
                      _loading ? null : () => _run({'action': 'dock'}),
                    )
                  else
                    _pill(
                      'Open window',
                      Icons.open_in_new,
                      _loading ? null : _popOut,
                    ),
                ],
              )
            else if (resume)
              _pill(
                'Resume session',
                Icons.restore_rounded,
                _loading
                    ? null
                    : () => _run({'action': 'snapshot', 'screenshot': true}),
                primary: true,
              )
            else if (!_busy)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final site in [
                    (
                      'YouTube',
                      Icons.play_circle_outline,
                      'https://www.youtube.com/',
                    ),
                    ('X', Icons.alternate_email, 'https://x.com/'),
                    (
                      'LinkedIn',
                      Icons.work_outline,
                      'https://www.linkedin.com/',
                    ),
                  ])
                    _pill(site.$1, site.$2, () => _navigateSubmitted(site.$3)),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _preferences() => SingleChildScrollView(
    primary: false,
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Browser settings', style: label.copyWith(fontSize: 17)),
        const SizedBox(height: 20),
        Text(_shared ? 'Shared sign-ins' : 'Separate sign-ins', style: label),
        const SizedBox(height: 6),
        Text(
          _shared
              ? 'You sign in to each site once and every agent in every project can read it with that account. Each site keeps its own account, so YouTube and LinkedIn can use different ones. Agents cannot post, send or delete.'
              : 'Each agent in each project has its own sign-ins, so you sign in again for every agent that needs a site.',
          style: small.copyWith(color: muted),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _pill(
              'Sign in',
              Icons.login_rounded,
              _loading || _visible ? null : _signIn,
              primary: true,
            ),
            _pill(
              _shared ? 'Use separate profiles' : 'Share sign-ins',
              Icons.swap_horiz_rounded,
              _loading || _paused ? null : _switchProfiles,
            ),
          ],
        ),
        const SizedBox(height: 20),
        Divider(color: studioLine),
        const SizedBox(height: 12),
        Text('Browser session', style: label),
        if (_maxActive > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('$_awakeCount/$_maxActive awake', style: caption),
          ),
        const SizedBox(height: 6),
        Text(
          'Open Chromium for sign-in, typing and smooth video playback. The agent will pause while you use the window.',
          style: small.copyWith(color: muted),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (!_visible)
              _pill(
                'Pop out window',
                Icons.open_in_new_rounded,
                _loading ? null : _popOut,
              ),
            if (!_paused)
              _pill(
                'Take control',
                Icons.pan_tool_outlined,
                _loading
                    ? null
                    : () => _run({'action': 'set_paused', 'paused': true}),
              ),
            if (_awake && !_paused)
              _pill(
                'Sleep',
                Icons.bedtime_outlined,
                _loading ? null : () => _run({'action': 'sleep'}),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: _loading || _paused ? null : _confirmReset,
            child: Text(
              _shared ? 'Clear shared sign-ins' : 'Reset profile',
              style: small.copyWith(color: coral),
            ),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (widget.browser == null)
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Text(
          'Browser unavailable. Reconnect the desktop service.',
          style: small,
        ),
      );
    return Material(
      color: studioRail,
      child: LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth;
          final compact = width < 440;
          final height = box.hasBoundedHeight
              ? box.maxHeight
              : MediaQuery.sizeOf(context).height - 32;
          final live = _live && _url.startsWith('http');
          final status = _visible
              ? 'In Chromium'
              : _paused
              ? 'Paused'
              : _busy
              ? 'Working'
              : live
              ? 'Live'
              : _hasSavedProfile
              ? 'Sleeping'
              : 'Ready';
          final activity = _running.isNotEmpty
              ? _running.replaceAll('_', ' ')
              : _loading
              ? 'Working…'
              : live
              ? _lastAction
              : '';
          final details = _settings || _showRefs;
          final body = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 9, 8, 9),
                child: Row(
                  children: [
                    Icon(
                      Icons.language_rounded,
                      color: widget.accentColor,
                      size: 18,
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        '${widget.roleName} browser',
                        style: label.copyWith(fontSize: 14),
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
                      _icon(
                        Icons.close_rounded,
                        'Close browser',
                        widget.onClose,
                      ),
                  ],
                ),
              ),
              if (!details) ...[
                if (_tabs.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 7, 6),
                    child: _tabsBar(),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                  child: _navigation(width - 16),
                ),
              ],
              if (_busy)
                LinearProgressIndicator(
                  minHeight: 2,
                  color: mint,
                  backgroundColor: studioLine,
                )
              else
                Divider(color: studioLine, height: 1),
              if (_error.isNotEmpty || (_needsUser && !_paused && !details))
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  color: studioCard,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _error.isNotEmpty ? _error : _blockerReason,
                          style: caption.copyWith(
                            color: _error.isEmpty ? amber : coral,
                          ),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (_error.isNotEmpty)
                        _icon(
                          Icons.close,
                          'Dismiss error',
                          () => setState(() => _error = ''),
                        )
                      else
                        TextButton(
                          onPressed: _loading ? null : _signIn,
                          child: const Text('Sign in'),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: ColoredBox(
                  color: studioBg,
                  child: LayoutBuilder(
                    builder: (context, bounds) {
                      if (_settings) return _preferences();
                      if (_showRefs) return _inspector();
                      _measure(bounds.biggest);
                      return RepaintBoundary(child: _preview());
                    },
                  ),
                ),
              ),
              Divider(color: studioLine, height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Row(
                  children: [
                    if (details)
                      TextButton.icon(
                        onPressed: () => setState(() {
                          _settings = false;
                          _showRefs = false;
                        }),
                        icon: const Icon(Icons.arrow_back_rounded, size: 16),
                        label: Text('Browser', style: small),
                      )
                    else ...[
                      Icon(
                        Icons.circle,
                        size: 7,
                        color: _paused
                            ? amber
                            : live || _busy
                            ? mint
                            : dim,
                      ),
                      const SizedBox(width: 7),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: width * 0.27),
                        child: Text(
                          status,
                          style: label.copyWith(fontSize: 12),
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      ),
                    ],
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 3,
                      child: Text(
                        details || compact ? '' : activity,
                        style: caption,
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                    if (!details && !_paused) ...[
                      if (!compact && !live)
                        TextButton.icon(
                          onPressed: _loading ? null : _signIn,
                          icon: Icon(
                            Icons.login_rounded,
                            size: 16,
                            color: muted,
                          ),
                          label: Text(
                            'Sign in',
                            style: caption.copyWith(color: ink),
                          ),
                        )
                      else
                        _icon(
                          Icons.open_in_new_rounded,
                          'Open window for sign-in, typing or video',
                          _loading ? null : _popOut,
                        ),
                      if (live)
                        _icon(
                          Icons.manage_search_rounded,
                          'Inspect page',
                          _loading ? null : _toggleInspector,
                        ),
                    ],
                    if (!compact && !details)
                      Padding(
                        padding: const EdgeInsets.only(left: 6, right: 4),
                        child: Text(
                          _shared ? 'Shared sign-ins' : 'Separate sign-ins',
                          style: caption,
                        ),
                      ),
                    _icon(
                      Icons.tune_rounded,
                      'Browser settings',
                      _toggleSettings,
                      active: _settings,
                    ),
                  ],
                ),
              ),
            ],
          );
          if (height < 410)
            return SingleChildScrollView(
              primary: false,
              child: SizedBox(height: 460, child: body),
            );
          return SizedBox(height: height, child: body);
        },
      ),
    );
  }

  void _toggleSettings() => setState(() {
    _settings = !_settings;
    _showRefs = false;
  });
}
