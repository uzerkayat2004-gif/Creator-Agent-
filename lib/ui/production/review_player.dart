import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../design.dart';
import '../video_view.dart';
import 'review.dart';
import 'review_frame.dart';

/// The picture never scrolls. WPF owns the whole rectangle between the
/// header and the caption band. All Flutter controls are outside it.
class ReviewPlayer extends StatefulWidget {
  const ReviewPlayer(this.version, {super.key, this.piece});
  final (String, String)? piece;
  final ReviewVersion version;

  @override
  State<ReviewPlayer> createState() => ReviewPlayerState();
}

class ReviewPlayerState extends State<ReviewPlayer>
    with WidgetsBindingObserver {
  final _picture = GlobalKey();
  Timer? _timer;
  int _generation = 0, _duration = 0, _at = 0;
  int? _pendingSeek, _drag, _texture;
  // _shown: the native player has put its first frame on screen.
  bool _open = false, _playing = false, _failed = false, _shown = false;
  late bool _captions;
  double _aspect = 16 / 9;
  Rect? _last;
  Future<File?>? _poster;
  ReviewFrame? _still;
  ImageProvider? _lastDecoded;
  int get positionMs => _drag ?? _pendingSeek ?? _at;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  void _load() {
    final v = widget.version;
    _captions = !v.captionsBurned;
    _duration = v.durationMs;
    _poster = v.poster != null
        ? Future.value(File(v.poster!))
        : Platform.isWindows
        ? videoPoster(v.video!)
        : null;
  }

  @override
  void didUpdateWidget(ReviewPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final samePiece = widget.piece == oldWidget.piece;
    if (samePiece &&
        oldWidget.version.video == widget.version.video &&
        oldWidget.version.id == widget.version.id) {
      return;
    }
    final compareAt = positionMs;
    final comparing = samePiece && (_open || _still != null);
    if (!samePiece || widget.piece == null) _lastDecoded = null;
    close();
    _failed = false;
    _at = 0;
    _drag = null;
    _load();
    if (comparing) {
      _pendingSeek = compareAt;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pendingSeek != null && !_open) seek(_pendingSeek!);
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_open && state != AppLifecycleState.resumed) {
      unawaited(NativePlayer.send(['pause']));
    }
  }

  @override
  void dispose() {
    close();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void close() {
    _generation++;
    _timer?.cancel();
    _still?.cancel();
    _still = null;
    if (_open) unawaited(NativePlayer.send(['close']));
    _open = _playing = _shown = false;
    _texture = _pendingSeek = null;
    _last = null;
  }

  Future<void> _start({required bool play}) async {
    if (_open || ModalRoute.of(context)?.isCurrent == false) return;
    final generation = ++_generation;
    final resume = play && _still != null;
    // The still or poster stays up until the player has a frame.
    setState(() {
      _open = true;
      _failed = false;
    });
    try {
      final answer = await NativePlayer.send(['open', widget.version.video!]);
      if (generation != _generation) return;
      if (answer != 'ok') return _fail();
      if (!play || resume) unawaited(NativePlayer.send(['pause']));
      if (Platform.isAndroid) {
        final texture = await NativePlayer.send(['texture']);
        if (generation != _generation) return;
        _texture = int.parse(texture);
      }
      _place();
      var reading = false;
      _timer = Timer.periodic(const Duration(milliseconds: 100), (timer) async {
        if (reading) return;
        reading = true;
        try {
          final fields = (await NativePlayer.send(['state'])).split('\t');
          if (generation != _generation) return;
          if (fields.length < 6 || fields[5] != 'ok') return _fail();
          final duration = int.parse(fields[2]);
          if (duration <= 0) {
            if (timer.tick >= 150) _fail();
            return;
          }
          final width = int.parse(fields[3]), height = int.parse(fields[4]);
          setState(() {
            // Hosts without the seventh field show their picture at once.
            if (!_shown && (fields.length < 7 || fields[6] == '1')) {
              _shown = true;
              _still?.cancel();
              _still = null;
            }
            _duration = duration;
            if (width > 0 && height > 0) _aspect = width / height;
            _playing = fields.first == '1';
            _at = int.parse(fields[1]);
            if (_pendingSeek case final ms?) {
              _pendingSeek = null;
              _seek(ms);
              if (resume) unawaited(NativePlayer.send(['play']));
            }
          });
        } catch (_) {
          if (generation == _generation) _fail();
        } finally {
          reading = false;
        }
      });
    } catch (_) {
      if (generation == _generation) _fail();
    }
  }

  void _fail() {
    close();
    setState(() => _failed = true);
  }

  void _place() {
    if (!mounted || !_open || Platform.isAndroid) return;
    final box = _picture.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final scale = MediaQuery.devicePixelRatioOf(context);
    final rect = box.localToGlobal(Offset.zero) * scale & (box.size * scale);
    if (rect == _last) return;
    _last = rect;
    unawaited(
      NativePlayer.send([
        'rect',
        rect.left.round(),
        rect.top.round(),
        rect.width.round(),
        rect.height.round(),
      ]),
    );
  }

  void _seek(int ms) {
    _at = ms.clamp(0, _duration);
    unawaited(NativePlayer.send(['seek', _at]));
  }

  void seek(int ms) {
    if (!_playing && defaultTargetPlatform == TargetPlatform.windows) {
      close();
      setState(() {
        _failed = false;
        _pendingSeek = _duration > 0 ? ms.clamp(0, _duration) : ms;
        _still = ReviewFrame(widget.version.video!, _pendingSeek!);
      });
    } else if (!_open) {
      _pendingSeek = ms;
      _start(play: false);
    } else {
      setState(() => _seek(ms));
    }
  }

  void _toggle() {
    if (!_open) {
      _start(play: true);
    } else {
      unawaited(NativePlayer.send([_playing ? 'pause' : 'play']));
    }
  }

  Widget _waiting() => Stack(
    fit: StackFit.expand,
    children: [
      if (_lastDecoded case final picture?)
        Image(
          image: picture,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => const Center(
            child: Icon(Icons.movie_outlined, color: Colors.white70),
          ),
        ),
      if (_lastDecoded == null)
        const Center(
          child: Icon(Icons.movie_outlined, color: Colors.white70, size: 42),
        ),
      const Align(
        alignment: Alignment.bottomCenter,
        child: ColoredBox(
          color: Colors.black54,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Text(
              'Loading frame…',
              style: TextStyle(color: Colors.white),
            ),
          ),
        ),
      ),
    ],
  );

  Widget _decode(ImageProvider image) => Image(
    image: image,
    fit: BoxFit.contain,
    frameBuilder: (_, child, frame, _) {
      if (frame == null) return _waiting();
      _lastDecoded = image;
      return child;
    },
    errorBuilder: (_, _, _) =>
        const Center(child: Icon(Icons.movie_outlined, color: Colors.white70)),
  );

  Widget _frame() {
    if (_still case final still?) {
      return GestureDetector(
        onTap: _toggle,
        child: FutureBuilder(
          key: ObjectKey(still),
          future: still.bytes,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return _waiting();
            }
            if (snap.data case final bytes?) {
              return _decode(MemoryImage(bytes));
            }
            return const Center(
              child: Text(
                'Frame unavailable. Press Play to review this cut.',
                style: TextStyle(color: Colors.white),
              ),
            );
          },
        ),
      );
    }
    if (_failed) {
      return const Center(
        child: Text(
          'Couldn’t play this video. Try again.',
          style: TextStyle(color: Colors.white),
        ),
      );
    }
    if (_open && _shown) {
      if (_texture case final texture?) {
        return Center(
          child: AspectRatio(
            aspectRatio: _aspect,
            child: Texture(textureId: texture),
          ),
        );
      }
      return const SizedBox.expand();
    }
    return GestureDetector(
      onTap: _toggle,
      child: FutureBuilder(
        future: _poster,
        builder: (context, snap) =>
            snap.connectionState == ConnectionState.waiting
            ? _waiting()
            : snap.data == null
            ? const Center(
                child: Icon(
                  Icons.movie_outlined,
                  color: Colors.white70,
                  size: 42,
                ),
              )
            : _decode(FileImage(snap.data!)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _place());
    final cues = widget.version.timeline?.captions ?? const <ReviewCue>[];
    final ms = positionMs;
    return Column(
      children: [
        Expanded(
          child: SizedBox(
            key: _picture,
            width: double.infinity,
            child: ColoredBox(color: Colors.black, child: _frame()),
          ),
        ),
        if (_captions && cues.isNotEmpty)
          SizedBox(
            height: 44,
            child: Center(
              child: SingleChildScrollView(
                child: Text(
                  cues
                      .where((c) => ms >= c.startMs && ms < c.endMs)
                      .map((c) => c.text)
                      .join('\n'),
                  textAlign: TextAlign.center,
                  style: label.copyWith(fontSize: 14),
                ),
              ),
            ),
          ),
        Row(
          children: [
            action(
              _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              _playing ? 'Pause playback' : 'Play',
              _toggle,
            ),
            Text(reviewTime(ms), style: caption),
            Expanded(
              child: Slider(
                value: ms.clamp(0, _duration).toDouble(),
                max: _duration > 0 ? _duration.toDouble() : 1,
                semanticFormatterCallback: (s) => reviewTime(s.toInt()),
                onChanged: _duration <= 0
                    ? null
                    : (s) => setState(() => _drag = s.round()),
                onChangeEnd: (s) {
                  setState(() => _drag = null);
                  seek(s.round());
                },
              ),
            ),
            Text(reviewTime(_duration), style: caption),
            if (cues.isNotEmpty)
              action(
                _captions
                    ? Icons.closed_caption
                    : Icons.closed_caption_outlined,
                widget.version.captionsBurned
                    ? (_captions ? 'Hide transcript' : 'Show transcript')
                    : (_captions ? 'Hide captions' : 'Show captions'),
                () => setState(() => _captions = !_captions),
              ),
          ],
        ),
      ],
    );
  }
}
