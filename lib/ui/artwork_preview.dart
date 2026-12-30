import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

final _generated = RegExp(
  r'(?:^|[\\/])production[\\/][^\\/]+[\\/]visuals[\\/][a-f0-9]{24}\.(png|jpe?g)$',
);

FileImage artworkPreview(String path) {
  final file = File(path);
  return _generated.hasMatch(path) ? _ArtworkPreview(file) : FileImage(file);
}

// FileImage can keep the PNG mapped on Windows for the lifetime of a codec.
// Close generated artwork before decoding, retaining the path-based cache key.
class _ArtworkPreview extends FileImage {
  const _ArtworkPreview(super.file);

  @override
  ImageStreamCompleter loadImage(FileImage key, ImageDecoderCallback decode) {
    Future<ui.Codec> load() async {
      final bytes = key.file.readAsBytesSync();
      return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    }

    return MultiFrameImageStreamCompleter(codec: load(), scale: key.scale);
  }
}
