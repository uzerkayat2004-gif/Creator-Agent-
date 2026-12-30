import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute, visibleForTesting;
import 'package:flutter/services.dart' show Uint8List;
import 'package:material_ui/material_ui.dart';

import '../tools/browser_service.dart';
import 'design.dart';
import 'viewer.dart';

/// What one agent is looking at in its browser during one reply. Pictures stay
/// in memory only, because pages can show signed-in accounts.
class BrowserLive extends ChangeNotifier {
  BrowserLive({
    required this.client,
    required this.project,
    required this.role,
    required this.running,
    this.anonymous = false,
  }) {
    _syncPolling();
  }

  final BrowserServiceClient client;
  final String project, role;
  final bool anonymous;

  /// Whether the reply that opened the browser is still being written.
  final bool Function() running;

  Uint8List? frame;
  double aspect = 1.6;
  String page = '';
  String title = '';
  String identity = '';
  String action = '';
  String _state = '';
  String? _tabId;
  int? _revision;
  bool needsUser = false;
  bool _finished = false;
  bool get done => _finished || !running();

  /// The creator's own choice to open or shrink the view, if any.
  bool? open;
  bool get showing => open ?? !done;

  /// Set while the full browser is on screen, which takes its own pictures.
  bool _paused = false;
  bool get paused => _paused;
  set paused(bool value) {
    if (_paused == value) return;
    _paused = value;
    _syncPolling();
  }

  Timer? _timer;
  BrowserCancellation? _capture;
  bool _gone = false;
  String? _raw;

  String get text {
    if (_state.isNotEmpty) return _state;
    if (needsUser && !done) return 'Needs you in the browser';
    if (page.isEmpty) return done ? 'Used the browser' : 'Opening the browser';
    return done ? 'Browsed $page' : 'Browsing $page';
  }

  void toggle() {
    open = !showing;
    _syncPolling();
    notifyListeners();
  }

  void _syncPolling() {
    if (_gone || done || paused || !showing) {
      _timer?.cancel();
      _timer = null;
      _capture?.cancel();
      _capture = null;
    } else if (_timer == null) {
      _timer = Timer.periodic(
        const Duration(milliseconds: 900),
        (_) => unawaited(poll()),
      );
      unawaited(poll());
    }
  }

  @visibleForTesting
  Future<void> poll() async {
    if (_capture != null || _finished || _gone || paused || open == false) {
      return;
    }
    final last = !running();
    final capture = _capture = BrowserCancellation();
    try {
      final res = await client.callCancellable(
        {
          'action': 'screenshot',
          'onlyIfAwake': true,
          'includeBase64': true,
          'fromAgent': false,
          if (anonymous) 'anonymous': true,
          'projectId': project,
          'role': role,
        },
        cancellation: capture,
        allowLazyStart: false,
      );
      if (_gone || capture.isCancelled) return;
      final state = BrowserLiveState.fromPayload(res);
      final changed =
          _tabId != state.tabId || _revision != state.pageGeneration;
      _tabId = state.tabId;
      _revision = state.pageGeneration;
      _state = state.authRedacted
          ? 'Sign-in preview hidden'
          : state.paused
          ? 'Browser paused'
          : res['staleSnapshot'] == true
          ? 'Page changed'
          : res['ok'] != true
          ? 'Browser disconnected'
          : '';
      title = state.authRedacted ? '' : res['title']?.toString() ?? '';
      identity = anonymous || res['anonymous'] == true
          ? 'Anonymous'
          : res['identityLabel']?.toString() ?? 'Owner';
      action = state.authRedacted ? '' : res['lastAction']?.toString() ?? '';
      if (state.authRedacted) page = '';
      if (changed || _state.isNotEmpty || res['awake'] == false) {
        frame = null;
        _raw = null;
      }
      final raw = res['imageBase64']?.toString() ?? '';
      if (_state.isEmpty &&
          res['ok'] == true &&
          raw.isNotEmpty &&
          raw != _raw) {
        final bytes = raw.length > 64000
            ? await compute(base64Decode, raw)
            : base64Decode(raw);
        final shape = frame == null ? await _shape(bytes) : null;
        if (_gone || capture.isCancelled) return;
        _raw = raw;
        aspect = shape ?? aspect;
        frame = bytes;
      }
      if (_gone) return;
      if (!state.authRedacted && res['ok'] == true) {
        final host = Uri.tryParse(res['url']?.toString() ?? '')?.host ?? '';
        if (host.isNotEmpty) page = host.replaceFirst('www.', '');
        needsUser = res['needsUser'] == true;
      }
    } on FormatException {
      // A cut-off picture is replaced by the next one.
    } finally {
      if (identical(_capture, capture)) _capture = null;
      if (!_gone && !capture.isCancelled) {
        if (last) {
          _finished = true;
          _raw = null;
          _timer?.cancel();
          _timer = null;
        }
        notifyListeners();
      }
    }
  }

  /// Width over height of the page picture, so the view never jumps.
  static Future<double?> _shape(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final image = await ui.ImageDescriptor.encoded(buffer);
      final shape = (image.width / image.height).clamp(.5, 3.0).toDouble();
      image.dispose();
      return shape;
    } catch (_) {
      return null;
    } finally {
      buffer.dispose();
    }
  }

  @override
  void dispose() {
    _gone = true;
    _syncPolling();
    super.dispose();
  }
}

/// The browser inside a chat: a live picture that shrinks to a small label.
class BrowserLiveCard extends StatelessWidget {
  const BrowserLiveCard(this.live, {super.key, required this.onControl});
  final BrowserLive live;

  /// Opens the full, usable browser.
  final VoidCallback onControl;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: live,
    builder: (context, _) {
      final pill = WorkPill(
        live.text,
        busy: !live.done && !live.needsUser,
        icon: live.needsUser && !live.done ? Icons.pan_tool_alt_outlined : null,
        onTap: live.needsUser && !live.done
            ? onControl
            : live.frame != null || !live.done
            ? live.toggle
            : onControl,
      );
      final show = live.showing && (live.frame != null || !live.done);
      final still = MediaQuery.disableAnimationsOf(context);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: AnimatedSize(
          duration: Duration(milliseconds: still ? 0 : 240),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topLeft,
          child: !show
              ? pill
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        [
                          if (live.title.isNotEmpty) live.title,
                          if (live.page.isNotEmpty) live.page,
                          if (live.identity.isNotEmpty) live.identity,
                          if (live.action.isNotEmpty) live.action,
                        ].join(' · '),
                        style: caption,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Flexible(
                      child: _Screen(
                        live: live,
                        onTap: () => openBrowserLive(
                          context,
                          live,
                          onControl: onControl,
                        ),
                        corner: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Flexible(child: pill),
                            const SizedBox(width: 7),
                            viewerButton(
                              Icons.close_fullscreen_rounded,
                              'Shrink browser view',
                              live.toggle,
                              dark: true,
                              size: 36,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      );
    },
  );
}

class _Screen extends StatelessWidget {
  const _Screen({required this.live, this.corner, this.onTap});
  final BrowserLive live;
  final Widget? corner;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final frame = live.frame;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: tone(0xFFE9ECF1, 0xFF1D212B),
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [
          BoxShadow(
            color: Color(0x2E101828),
            blurRadius: 26,
            offset: Offset(0, 9),
          ),
        ],
      ),
      child: Stack(
        children: [
          MouseRegion(
            cursor: onTap == null || frame == null
                ? MouseCursor.defer
                : SystemMouseCursors.click,
            child: GestureDetector(
              onTap: frame == null ? null : onTap,
              child: AspectRatio(
                aspectRatio: live.aspect,
                child: frame == null
                    ? Center(
                        child: Text(
                          live._state.isEmpty
                              ? 'Waiting for the page…'
                              : live._state,
                          style: small,
                        ),
                      )
                    : Image.memory(
                        frame,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        filterQuality: FilterQuality.medium,
                        semanticLabel: 'Browser page ${live.page}',
                      ),
              ),
            ),
          ),
          if (corner != null)
            Positioned(left: 12, right: 12, bottom: 12, child: corner!),
        ],
      ),
    );
  }
}

/// The same live picture, large, over a blurred chat.
Future<void> openBrowserLive(
  BuildContext context,
  BrowserLive live, {
  required VoidCallback onControl,
}) => openViewer<void>(
  context,
  dark: true,
  builder: (context) => ViewerFrame(
    title: '',
    dark: true,
    child: ListenableBuilder(
      listenable: live,
      builder: (context, _) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1080),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Flexible(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: live.frame == null
                        ? _Screen(live: live)
                        : Image.memory(
                            live.frame!,
                            gaplessPlayback: true,
                            fit: BoxFit.contain,
                          ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: WorkPill(live.text, busy: !live.done)),
                    const SizedBox(width: 8),
                    viewerButton(
                      Icons.ads_click_rounded,
                      'Use this browser yourself',
                      () {
                        Navigator.pop(context);
                        onControl();
                      },
                      dark: true,
                      size: 38,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  ),
);
