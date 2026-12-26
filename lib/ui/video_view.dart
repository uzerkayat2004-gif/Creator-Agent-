import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../tools/render.dart';
import '../platform/runtime_paths.dart';
import 'viewer.dart';

final _videoFile = RegExp(r'\.(mp4|mov|m4v|webm|mkv)$', caseSensitive: false);
final _imageFile = RegExp(r'\.(png|jpe?g|webp|gif)$', caseSensitive: false);
bool isVideoFile(String path) => _videoFile.hasMatch(path);
bool isImageFile(String path) => _imageFile.hasMatch(path);

final _posters = <String, Future<File?>>{};

/// A still from the start of a video, made once per version of the file.
Future<File?> videoPoster(String path) {
  final file = File(path);
  if (!file.existsSync()) return Future.value();
  final stamp = file.lastModifiedSync().millisecondsSinceEpoch;
  return _posters['$path|$stamp'] ??= () async {
    final ffmpeg = RuntimePaths.engine('ffmpeg') ?? LocalCut.binary('ffmpeg');
    if (ffmpeg == null) return null;
    try {
      final dir = await Directory('${Directory.systemTemp.path}/creator-agent-posters').create(recursive: true);
      final out = File('${dir.path}/${Object.hash(path, stamp).toUnsigned(32)}.jpg');
      if (!out.existsSync()) {
        await Process.run(ffmpeg, [
          '-v', 'error', '-y', '-ss', '0.6', '-i', path, '-frames:v', '1', '-vf', 'scale=480:-2', out.path,
        ]).timeout(const Duration(seconds: 20));
      }
      return out.existsSync() ? out : null;
    } catch (_) {
      return null;
    }
  }();
}

/// A video in a chat: its first picture with a play button.
class VideoTile extends StatelessWidget {
  const VideoTile(this.path, {super.key, required this.onPlay});
  final String path;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: videoPoster(path),
    builder: (context, snap) {
      final poster = snap.data;
      return Semantics(
        button: true,
        label: 'Play video',
        child: Material(
          color: const Color(0xFF0B0C0F),
          borderRadius: BorderRadius.circular(22),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPlay,
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (poster != null)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 300, maxWidth: 380),
                    child: Image.file(poster, fit: BoxFit.contain),
                  )
                else
                  const SizedBox(width: 200, height: 124),
                Container(
                  width: 52,
                  height: 52,
                  decoration: const BoxDecoration(color: Color(0xB3101216), shape: BoxShape.circle),
                  child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 30),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Commands for the player that WindowsHost.cs draws above this window.
class NativePlayer {
  static const _channel = BasicMessageChannel<String>('studio.creator/player', StringCodec());
  static Future<String> send(List<Object> parts) async => await _channel.send(parts.join('\t')) ?? '';
}

/// Plays a file inside the app. [onExternal] runs if it cannot play here.
Future<void> openVideo(
  BuildContext context,
  String path, {
  required VoidCallback onExternal,
  required VoidCallback onReveal,
}) => openViewer<void>(
  context,
  dark: true,
  builder: (context) => VideoPage(path: path, onExternal: onExternal, onReveal: onReveal),
);

class VideoPage extends StatefulWidget {
  const VideoPage({super.key, required this.path, required this.onExternal, required this.onReveal});
  final String path;
  final VoidCallback onExternal, onReveal;

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  final _slot = GlobalKey();
  Timer? _poll;
  bool _asking = false;
  bool _opened = false;
  bool _closing = false;
  bool _playing = false;
  bool _big = false;
  double _at = 0, _length = 0, _aspect = 16 / 9;
  double? _drag;
  double _volume = 1;
  double _speed = 1;
  String _saved = '';
  Rect? _rect;
  Animation<double>? _entry;

  bool get _ready => _length > 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_entry != null) return;
    // The native picture sits above Flutter, so it waits for the page to settle.
    final entry = _entry = ModalRoute.of(context)?.animation;
    if (entry == null || entry.isCompleted) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _open());
    } else {
      entry.addStatusListener(_entered);
    }
  }

  void _entered(AnimationStatus status) {
    if (status == AnimationStatus.completed) _open();
  }

  Future<void> _open() async {
    if (_opened || _closing || !mounted) return;
    _opened = true;
    final answer = await NativePlayer.send(['open', widget.path]);
    if (!mounted || _closing) {
      unawaited(NativePlayer.send(['close']));
      return;
    }
    if (answer != 'ok') return _fallback();
    _place();
    _poll = Timer.periodic(const Duration(milliseconds: 200), (_) => unawaited(_read()));
  }

  void _fallback() {
    if (_closing) return;
    _close();
    widget.onExternal();
  }

  Future<void> _read() async {
    if (_asking || _closing) return;
    _asking = true;
    try {
      final v = (await NativePlayer.send(['state'])).split('\t');
      if (!mounted || _closing || v.length < 6) return;
      if (v[5] == 'failed') return _fallback();
      final w = double.tryParse(v[3]) ?? 0, h = double.tryParse(v[4]) ?? 0;
      setState(() {
        _playing = v[0] == '1';
        _at = (double.tryParse(v[1]) ?? 0) / 1000;
        _length = (double.tryParse(v[2]) ?? 0) / 1000;
        if (w > 0 && h > 0) _aspect = w / h;
      });
    } finally {
      _asking = false;
    }
  }

  /// Keeps the native picture exactly over its place in this page.
  void _place() {
    if (!mounted || !_opened || _closing) return;
    final box = _slot.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final scale = MediaQuery.devicePixelRatioOf(context);
    final at = box.localToGlobal(Offset.zero) * scale;
    final rect = at & (box.size * scale);
    if (rect == _rect) return;
    _rect = rect;
    unawaited(NativePlayer.send(['rect', for (final v in [rect.left, rect.top, rect.width, rect.height]) v.round()]));
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    _poll?.cancel();
    unawaited(NativePlayer.send(['close']));
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    _entry?.removeStatusListener(_entered);
    _poll?.cancel();
    if (!_closing) {
      _closing = true;
      unawaited(NativePlayer.send(['close']));
    }
    super.dispose();
  }

  void _toggle() {
    if (!_ready) return;
    unawaited(NativePlayer.send([_playing ? 'pause' : 'play']));
    setState(() => _playing = !_playing);
  }

  void _seek(double seconds) {
    final to = seconds.clamp(0, _length).toDouble();
    unawaited(NativePlayer.send(['seek', (to * 1000).round()]));
    setState(() => _at = to);
  }

  Future<void> _download() async {
    final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '';
    final name = widget.path.split(RegExp(r'[\\/]')).last;
    final dot = name.lastIndexOf('.');
    try {
      final folder = Directory('$home${Platform.pathSeparator}Downloads');
      if (!folder.existsSync()) throw const FileSystemException('No Downloads folder');
      var to = File('${folder.path}${Platform.pathSeparator}$name');
      for (var i = 2; to.existsSync(); i++) {
        to = File('${folder.path}${Platform.pathSeparator}${name.substring(0, dot)} ($i)${name.substring(dot)}');
      }
      await File(widget.path).copy(to.path);
      if (mounted) setState(() => _saved = 'Saved to Downloads');
    } on FileSystemException {
      if (mounted) setState(() => _saved = 'Could not save');
    }
  }

  static String _clock(double seconds) {
    final s = seconds.floor();
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  Widget _control(IconData icon, String tip, VoidCallback? tap) => IconButton(
    tooltip: tip,
    onPressed: tap,
    color: Colors.white,
    disabledColor: Colors.white38,
    icon: Icon(icon, size: 21),
  );

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _place());
    final name = widget.path.split(RegExp(r'[\\/]')).last;
    final player = LayoutBuilder(
      builder: (context, box) {
        const bar = 62.0;
        const inset = 10.0;
        final maxW = (_big ? box.maxWidth : box.maxWidth.clamp(0.0, 1080.0)) - inset * 2;
        final maxH = box.maxHeight - bar - inset;
        final w = maxW / _aspect <= maxH ? maxW : maxH * _aspect;
        // A tall Short still needs room for the controls below it.
        final frame = w.clamp(380.0 < maxW ? 380.0 : maxW, maxW);
        return Center(
          child: Container(
            width: frame + inset * 2,
            padding: const EdgeInsets.fromLTRB(inset, inset, inset, 0),
            decoration: BoxDecoration(
              color: const Color(0xFF050608),
              borderRadius: BorderRadius.circular(24),
              boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 50, offset: Offset(0, 18))],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  key: _slot,
                  width: w,
                  height: w / _aspect,
                  child: _ready
                      ? null
                      : const Center(
                          child: SizedBox.square(
                            dimension: 44,
                            child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white),
                          ),
                        ),
                ),
                SizedBox(
                  height: bar,
                  child: Row(
                    children: [
                      _control(
                        _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                        _playing ? 'Pause' : 'Play',
                        _ready ? _toggle : null,
                      ),
                      Text(
                        '${_clock(_drag ?? _at)} / ${_clock(_length)}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      Expanded(
                        child: SliderTheme(
                          data: const SliderThemeData(
                            trackHeight: 3,
                            activeTrackColor: Colors.white,
                            inactiveTrackColor: Color(0x4DFFFFFF),
                            thumbColor: Colors.white,
                            overlayColor: Color(0x22FFFFFF),
                            thumbShape: RoundSliderThumbShape(enabledThumbRadius: 5.5),
                            overlayShape: RoundSliderOverlayShape(overlayRadius: 13),
                          ),
                          child: Slider(
                            max: _ready ? _length : 1,
                            value: (_drag ?? _at).clamp(0, _ready ? _length : 1).toDouble(),
                            onChanged: _ready ? (v) => setState(() => _drag = v) : null,
                            onChangeEnd: (v) {
                              _drag = null;
                              _seek(v);
                            },
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          const speeds = [1.0, 1.5, 2.0, .5];
                          _speed = speeds[(speeds.indexOf(_speed) + 1) % speeds.length];
                          unawaited(NativePlayer.send(['speed', _speed]));
                          setState(() {});
                        },
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          minimumSize: const Size(44, 36),
                          padding: EdgeInsets.zero,
                        ),
                        child: Text('${_speed.toString().replaceAll('.0', '')}×'),
                      ),
                      _control(
                        _volume > 0 ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                        _volume > 0 ? 'Mute' : 'Unmute',
                        () {
                          _volume = _volume > 0 ? 0 : 1;
                          unawaited(NativePlayer.send(['volume', _volume]));
                          setState(() {});
                        },
                      ),
                      _control(
                        _big ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                        _big ? 'Smaller' : 'Fill window',
                        () => setState(() => _big = !_big),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    return PopScope(
      canPop: _closing,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _close();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.space): _toggle,
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _seek(_at - 5),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => _seek(_at + 5),
        },
        child: ViewerFrame(
          title: name,
          dark: true,
          onClose: _close,
          actions: [
            viewerButton(Icons.folder_open_rounded, 'Show in folder', widget.onReveal, dark: true, size: 40),
            const SizedBox(width: 8),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF141416),
                minimumSize: const Size(0, 40),
              ),
              onPressed: _saved == 'Saved to Downloads' ? null : _download,
              icon: Icon(_saved.isEmpty ? Icons.download_rounded : Icons.check_rounded, size: 17),
              label: Text(_saved.isEmpty ? 'Download' : _saved),
            ),
          ],
          child: Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 20), child: player),
        ),
      ),
    );
  }
}
