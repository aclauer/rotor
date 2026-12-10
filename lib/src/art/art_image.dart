import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// Decodes the first frame of encoded image bytes, or fails when they
/// aren't an image.
typedef ArtDecoder = Future<ui.Image> Function(Uint8List bytes);

/// Encoded image bytes, decoded once per [name] in the image cache, however
/// many copies of the bytes there are.
///
/// Two providers with the same [name] are the same image, so [name] must
/// change whenever the image does.
@immutable
class ArtImage extends ImageProvider<ArtImage> {
  const ArtImage(this.name, this.bytes);

  /// Names the image, for the image cache.
  final String name;

  /// The encoded image.
  final Uint8List bytes;

  /// Decodes every [ArtImage] in place of the engine's decoder when set,
  /// so tests can decode without waiting on the engine.
  @visibleForTesting
  static ArtDecoder? debugDecoder;

  @override
  Future<ArtImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<ArtImage>(this);

  @override
  ImageStreamCompleter loadImage(ArtImage key, ImageDecoderCallback decode) {
    final ArtDecoder? decoder = debugDecoder;
    return OneFrameImageStreamCompleter(
      decoder == null
          ? _decode(key, decode)
          : decoder(key.bytes).then(
              (ui.Image image) => ImageInfo(image: image, debugLabel: key.name),
            ),
    );
  }

  static Future<ImageInfo> _decode(
    ArtImage key,
    ImageDecoderCallback decode,
  ) async {
    final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(
      key.bytes,
    );
    final ui.Codec codec = await decode(buffer);
    try {
      final ui.FrameInfo frame = await codec.getNextFrame();
      return ImageInfo(image: frame.image, debugLabel: key.name);
    } finally {
      codec.dispose();
    }
  }

  @override
  bool operator ==(Object other) => other is ArtImage && other.name == name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => 'ArtImage($name)';
}
