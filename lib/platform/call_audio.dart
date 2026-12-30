import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

abstract class CallAudio {
  static const noMic =
      'The microphone is not available. Check microphone permission, or keep typing.';
  static const androidNoMic =
      'The microphone is off for Creator Agent. Allow it in Android settings, or keep typing.';
  static const windowsNoMic =
      'The microphone is not available. Check Windows Settings → Privacy → Microphone, or keep typing.';
  Future<String?> startCapture(void Function(Uint8List) onChunk);
  Future<void> stopCapture();
  void play(Uint8List pcm);
  void flush();
  Future<void> close();
  void setPlaybackRate(int sampleRate) {}

  factory CallAudio.device() => Platform.isAndroid
      ? AndroidCallAudio()
      : Platform.isWindows
      ? WindowsCallAudio()
      : _UnavailableCallAudio();
}

class _UnavailableCallAudio implements CallAudio {
  @override
  Future<String?> startCapture(void Function(Uint8List) onChunk) async =>
      CallAudio.noMic;
  @override
  Future<void> stopCapture() async {}
  @override
  void play(Uint8List pcm) {}
  @override
  void flush() {}
  @override
  Future<void> close() async {}
  @override
  void setPlaybackRate(int sampleRate) {}
}

class AndroidCallAudio implements CallAudio {
  static const _methods = MethodChannel('studio.creator/audio');
  static const _capture = EventChannel('studio.creator/audio/capture');
  StreamSubscription<dynamic>? _subscription;
  @override
  void setPlaybackRate(int sampleRate) =>
      unawaited(_methods.invokeMethod<void>('setPlaybackRate', sampleRate));

  @override
  Future<String?> startCapture(void Function(Uint8List) onChunk) async {
    await stopCapture();
    _subscription = _capture.receiveBroadcastStream().listen((event) {
      if (event is Uint8List) onChunk(event);
    });
    try {
      final ok = await _methods.invokeMethod<bool>('startCapture') == true;
      if (ok) return null;
      await stopCapture();
      return CallAudio.androidNoMic;
    } catch (_) {
      await stopCapture();
      return CallAudio.androidNoMic;
    }
  }

  @override
  Future<void> stopCapture() async {
    await _subscription?.cancel();
    _subscription = null;
    try {
      await _methods.invokeMethod<void>('stopCapture');
    } catch (_) {}
  }

  @override
  void play(Uint8List pcm) =>
      unawaited(_methods.invokeMethod<void>('play', pcm));
  @override
  void flush() => unawaited(_methods.invokeMethod<void>('flush'));
  @override
  Future<void> close() async {
    await stopCapture();
    try {
      await _methods.invokeMethod<void>('close');
    } catch (_) {}
  }
}

class WindowsCallAudio implements CallAudio {
  static const _done = 1;
  static const _chunkBytes = 3200;
  final DynamicLibrary _winmm = DynamicLibrary.open('winmm.dll');
  final List<Pointer<_WaveHeader>> _inputHeaders = [];
  final List<Pointer<Uint8>> _inputBuffers = [];
  final List<Pointer<_WaveHeader>> _outputHeaders = [];
  final List<Pointer<Uint8>> _outputBuffers = [];
  Pointer<Void>? _input;
  Pointer<Void>? _output;
  Timer? _poll;
  void Function(Uint8List)? _onChunk;
  int _sampleRate = 16000;

  _WaveInOpenDart get _waveInOpen =>
      _winmm.lookupFunction<_WaveInOpenNative, _WaveInOpenDart>('waveInOpen');
  _WaveFnDart get _waveInStart =>
      _winmm.lookupFunction<_WaveFnNative, _WaveFnDart>('waveInStart');
  _WaveFnDart get _waveInStop =>
      _winmm.lookupFunction<_WaveFnNative, _WaveFnDart>('waveInStop');
  _WaveFnDart get _waveInReset =>
      _winmm.lookupFunction<_WaveFnNative, _WaveFnDart>('waveInReset');
  _WaveFnDart get _waveInClose =>
      _winmm.lookupFunction<_WaveFnNative, _WaveFnDart>('waveInClose');
  _WaveHeaderFnDart get _waveInPrepare =>
      _winmm.lookupFunction<_WaveHeaderFnNative, _WaveHeaderFnDart>(
        'waveInPrepareHeader',
      );
  _WaveHeaderFnDart get _waveInAdd =>
      _winmm.lookupFunction<_WaveHeaderFnNative, _WaveHeaderFnDart>(
        'waveInAddBuffer',
      );
  _WaveHeaderFnDart get _waveInUnprepare =>
      _winmm.lookupFunction<_WaveHeaderFnNative, _WaveHeaderFnDart>(
        'waveInUnprepareHeader',
      );
  _WaveInOpenDart get _waveOutOpen =>
      _winmm.lookupFunction<_WaveInOpenNative, _WaveInOpenDart>('waveOutOpen');
  _WaveHeaderFnDart get _waveOutPrepare =>
      _winmm.lookupFunction<_WaveHeaderFnNative, _WaveHeaderFnDart>(
        'waveOutPrepareHeader',
      );
  _WaveHeaderFnDart get _waveOutWrite => _winmm
      .lookupFunction<_WaveHeaderFnNative, _WaveHeaderFnDart>('waveOutWrite');
  _WaveHeaderFnDart get _waveOutUnprepare =>
      _winmm.lookupFunction<_WaveHeaderFnNative, _WaveHeaderFnDart>(
        'waveOutUnprepareHeader',
      );
  _WaveFnDart get _waveOutReset =>
      _winmm.lookupFunction<_WaveFnNative, _WaveFnDart>('waveOutReset');
  _WaveFnDart get _waveOutClose =>
      _winmm.lookupFunction<_WaveFnNative, _WaveFnDart>('waveOutClose');

  @override
  Future<String?> startCapture(void Function(Uint8List) onChunk) async {
    if (!Platform.isWindows) return CallAudio.windowsNoMic;
    await stopCapture();
    try {
      _onChunk = onChunk;
      final format = _format(16000);
      final handle = calloc<Pointer<Void>>();
      final opened = _waveInOpen(
        handle,
        0xffffffff,
        format,
        nullptr.cast(),
        0,
        0,
      );
      calloc.free(format);
      if (opened != 0) {
        calloc.free(handle);
        return CallAudio.windowsNoMic;
      }
      _input = handle.value;
      calloc.free(handle);
      for (var i = 0; i < 4; i++) {
        final buffer = calloc<Uint8>(_chunkBytes);
        final header = calloc<_WaveHeader>();
        header.ref
          ..data = buffer
          ..bufferLength = _chunkBytes
          ..bytesRecorded = 0;
        _waveInPrepare(_input!, header, sizeOf<_WaveHeader>());
        _waveInAdd(_input!, header, sizeOf<_WaveHeader>());
        _inputBuffers.add(buffer);
        _inputHeaders.add(header);
      }
      _waveInStart(_input!);
      _poll ??= Timer.periodic(
        const Duration(milliseconds: 20),
        (_) => _pollBuffers(),
      );
      return null;
    } catch (_) {
      await stopCapture();
      return CallAudio.windowsNoMic;
    }
  }

  Pointer<_WaveFormat> _format(int rate) {
    final format = calloc<_WaveFormat>();
    format.ref
      ..tag = 1
      ..channels = 1
      ..samplesPerSecond = rate
      ..averageBytesPerSecond = rate * 2
      ..blockAlign = 2
      ..bitsPerSample = 16
      ..extraSize = 0;
    return format;
  }

  void _pollBuffers() {
    final input = _input;
    if (input != null) {
      for (final header in _inputHeaders) {
        if (header.ref.flags & _done == 0) continue;
        final count = header.ref.bytesRecorded;
        if (count > 0) {
          _onChunk?.call(header.ref.data.asTypedList(count).sublist(0));
        }
        header.ref.bytesRecorded = 0;
        _waveInAdd(input, header, sizeOf<_WaveHeader>());
      }
    }
    for (var i = _outputHeaders.length - 1; i >= 0; i--) {
      final header = _outputHeaders[i];
      if (header.ref.flags & _done == 0) continue;
      final output = _output;
      if (output != null) {
        _waveOutUnprepare(output, header, sizeOf<_WaveHeader>());
      }
      calloc.free(_outputBuffers.removeAt(i));
      calloc.free(_outputHeaders.removeAt(i));
    }
  }

  @override
  Future<void> stopCapture() async {
    final input = _input;
    if (input != null) {
      _waveInStop(input);
      _waveInReset(input);
      for (var i = 0; i < _inputHeaders.length; i++) {
        _waveInUnprepare(input, _inputHeaders[i], sizeOf<_WaveHeader>());
        calloc.free(_inputHeaders[i]);
        calloc.free(_inputBuffers[i]);
      }
      _inputHeaders.clear();
      _inputBuffers.clear();
      _waveInClose(input);
      _input = null;
    }
    _onChunk = null;
    if (_output == null) {
      _poll?.cancel();
      _poll = null;
    }
  }

  @override
  void play(Uint8List pcm) {
    if (!Platform.isWindows || pcm.isEmpty) return;
    try {
      if (_output == null) {
        final format = _format(_sampleRate);
        final handle = calloc<Pointer<Void>>();
        final result = _waveOutOpen(
          handle,
          0xffffffff,
          format,
          nullptr.cast(),
          0,
          0,
        );
        calloc.free(format);
        if (result != 0) {
          calloc.free(handle);
          return;
        }
        _output = handle.value;
        calloc.free(handle);
        _poll ??= Timer.periodic(
          const Duration(milliseconds: 20),
          (_) => _pollBuffers(),
        );
      }
      final buffer = calloc<Uint8>(pcm.length);
      buffer.asTypedList(pcm.length).setAll(0, pcm);
      final header = calloc<_WaveHeader>();
      header.ref
        ..data = buffer
        ..bufferLength = pcm.length
        ..bytesRecorded = 0;
      _waveOutPrepare(_output!, header, sizeOf<_WaveHeader>());
      _waveOutWrite(_output!, header, sizeOf<_WaveHeader>());
      _outputBuffers.add(buffer);
      _outputHeaders.add(header);
    } catch (_) {}
  }

  @override
  void setPlaybackRate(int sampleRate) {
    if (sampleRate < 8000 || sampleRate > 48000 || _sampleRate == sampleRate) {
      return;
    }
    flush();
    _sampleRate = sampleRate;
  }

  @override
  void flush() {
    final output = _output;
    if (output != null) {
      _waveOutReset(output);
      for (var i = 0; i < _outputHeaders.length; i++) {
        _waveOutUnprepare(output, _outputHeaders[i], sizeOf<_WaveHeader>());
        calloc.free(_outputHeaders[i]);
        calloc.free(_outputBuffers[i]);
      }
      _outputHeaders.clear();
      _outputBuffers.clear();
      _waveOutClose(output);
      _output = null;
    }
  }

  @override
  Future<void> close() async {
    await stopCapture();
    flush();
    _poll?.cancel();
    _poll = null;
  }
}

final class _WaveFormat extends Struct {
  @Uint16()
  external int tag;
  @Uint16()
  external int channels;
  @Uint32()
  external int samplesPerSecond;
  @Uint32()
  external int averageBytesPerSecond;
  @Uint16()
  external int blockAlign;
  @Uint16()
  external int bitsPerSample;
  @Uint16()
  external int extraSize;
}

final class _WaveHeader extends Struct {
  external Pointer<Uint8> data;
  @Uint32()
  external int bufferLength;
  @Uint32()
  external int bytesRecorded;
  @IntPtr()
  external int user;
  @Uint32()
  external int flags;
  @Uint32()
  external int loops;
  external Pointer<_WaveHeader> next;
  @IntPtr()
  external int reserved;
}

typedef _WaveInOpenNative = Uint32 Function(
  Pointer<Pointer<Void>>,
  Uint32,
  Pointer<_WaveFormat>,
  Pointer<NativeFunction<Void Function()>>,
  IntPtr,
  Uint32,
);
typedef _WaveInOpenDart = int Function(
  Pointer<Pointer<Void>>,
  int,
  Pointer<_WaveFormat>,
  Pointer<NativeFunction<Void Function()>>,
  int,
  int,
);
typedef _WaveFnNative = Uint32 Function(Pointer<Void>);
typedef _WaveFnDart = int Function(Pointer<Void>);
typedef _WaveHeaderFnNative = Uint32 Function(
  Pointer<Void>,
  Pointer<_WaveHeader>,
  Uint32,
);
typedef _WaveHeaderFnDart = int Function(
  Pointer<Void>,
  Pointer<_WaveHeader>,
  int,
);
