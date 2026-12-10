import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// A made-up square cover as PNG bytes, drawn with the engine: a diagonal
/// gradient from [from] to [to] with a faint ring. Never real album art.
Future<Uint8List> fakeArt(
  WidgetTester tester, {
  Color from = const Color(0xFF2B5876),
  Color to = const Color(0xFFE96443),
  int size = 64,
}) async {
  final Uint8List? bytes = await tester.runAsync(() async {
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final double side = size.toDouble();
    Canvas(recorder)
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
        side * 0.22,
        Paint()
          ..color = const Color(0x66FFFFFF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = side / 32,
      );
    final ui.Image image = await recorder.endRecording().toImage(size, size);
    final ByteData? data = await image.toByteData(
      format: ui.ImageByteFormat.png,
    );
    image.dispose();
    return data!.buffer.asUint8List();
  });
  return bytes!;
}

/// Lets images on screen decode, which takes real time, then builds the
/// frame that shows them.
Future<void> decodeArt(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 100)),
  );
  await tester.pump();
}
