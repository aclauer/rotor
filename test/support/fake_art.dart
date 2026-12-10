import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// A made-up square cover as PNG bytes, drawn with the engine: a diagonal
/// gradient from [from] to [to] with a faint ring. Never real album art.
Future<Uint8List> fakeArt(
  WidgetTester tester, {
  Color from = const Color(0xFF2B5876),
  Color to = const Color(0xFFE96443),
  int size = 64,
  double ringRadius = 0.22,
  double? ringWidth,
}) {
  final double side = size.toDouble();
  return paintedArt(
    tester,
    size,
    (Canvas canvas) => canvas
      ..drawRect(
        Rect.fromLTWH(0, 0, side, side),
        Paint()
          ..shader = ui.Gradient.linear(
            Offset.zero,
            Offset(side, side),
            <Color>[from, to],
          ),
      )
      ..drawCircle(
        Offset(side / 2, side / 2),
        side * ringRadius,
        Paint()
          ..color = const Color(0x66FFFFFF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = ringWidth ?? side / 32,
      ),
  );
}

/// A square image of [size] pixels drawn by [paint], as PNG bytes.
///
/// The drawn image is kept, so [FakeArtDecoder.decode] gives it back for
/// these bytes without the engine's decoder.
Future<Uint8List> paintedArt(
  WidgetTester tester,
  int size,
  void Function(Canvas canvas) paint,
) async {
  final (Uint8List, ui.Image)? art = await tester.runAsync(() async {
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    paint(Canvas(recorder));
    final ui.Picture picture = recorder.endRecording();
    final ui.Image image = await picture.toImage(size, size);
    picture.dispose();
    final ByteData? data = await image.toByteData(
      format: ui.ImageByteFormat.png,
    );
    return (data!.buffer.asUint8List(), image);
  });
  final (Uint8List bytes, ui.Image image) = art!;
  FakeArtDecoder.keep(bytes, image);
  return bytes;
}

/// Builds the frame that shows the images on screen, once
/// [FakeArtDecoder.decode] has given them.
Future<void> decodeArt(WidgetTester tester) => tester.pump();

/// Decodes the bytes [paintedArt] made, at once and without the engine, so
/// a widget test never waits on real time for an image. Bytes it didn't
/// make fail, as bytes that aren't an image do.
abstract final class FakeArtDecoder {
  static final List<(Uint8List, ui.Image)> _kept = <(Uint8List, ui.Image)>[];

  /// Remembers [image] as what [bytes] decode to.
  static void keep(Uint8List bytes, ui.Image image) =>
      _kept.add((bytes, image));

  /// A copy of the image [bytes] were made from, in a microtask, as a
  /// decode that finishes before the next frame.
  static Future<ui.Image> decode(Uint8List bytes) {
    for (final (Uint8List kept, ui.Image image) in _kept) {
      if (identical(kept, bytes) || listEquals(kept, bytes)) {
        return Future<ui.Image>.value(image.clone());
      }
    }
    return Future<ui.Image>.error(
      Exception('Not an image this test made'),
      StackTrace.current,
    );
  }

  /// Forgets every kept image.
  static void clear() {
    for (final (Uint8List _, ui.Image image) in _kept) {
      image.dispose();
    }
    _kept.clear();
  }
}
