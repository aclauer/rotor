import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/placeholder_screen.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

import '../support/fake_haptics.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';

const double _pixelRatio = 2;
const Key _boundary = Key('capture');

/// Renders the device on an iPhone 17 Pro at 2x, like the goldens, and
/// returns its RGBA pixels.
Future<ByteData> _render(WidgetTester tester, RotorTheme theme) async {
  usePhone(tester, iPhone17Pro, devicePixelRatio: _pixelRatio);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: RotorApp(
        theme: theme,
        home: PlaceholderScreen(haptics: FakeHaptics()),
      ),
    ),
  );
  final RenderRepaintBoundary boundary = tester.renderObject(
    find.byKey(_boundary),
  );
  return (await tester.runAsync(() async {
    final ui.Image image = await boundary.toImage(pixelRatio: _pixelRatio);
    try {
      return (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    } finally {
      image.dispose();
    }
  }))!;
}

/// A copy of [pixels] with the play/pause icon painted over by the plain
/// wheel next to it, as if the icon were never drawn. The wheel's gradient
/// is vertical, so the same rows a little to the left match the background.
ByteData _withoutPlayPause(WidgetTester tester, ByteData pixels) {
  final Rect wheel = tester.getRect(find.byType(ClickWheel));
  final double radius = wheel.width / 2;
  final double scale = radius / 112;
  final Offset icon = wheel.center + Offset(0, radius * 0.768);
  // The icon is 18.6 x 12 units; add a pixel of margin for anti-aliasing.
  final Rect box = Rect.fromCenter(
    center: icon * _pixelRatio,
    width: (18.6 * scale + 2) * _pixelRatio,
    height: (12 * scale + 2) * _pixelRatio,
  );
  final int shift = (box.width + 4 * _pixelRatio).ceil();
  final int width = (iPhone17Pro.size.width * _pixelRatio).round();
  final Uint8List copy = Uint8List.fromList(pixels.buffer.asUint8List());
  for (int y = box.top.floor(); y < box.bottom.ceil(); y++) {
    for (int x = box.left.floor(); x < box.right.ceil(); x++) {
      final int to = (y * width + x) * 4;
      final int from = (y * width + x - shift) * 4;
      copy.setRange(to, to + 4, copy, from);
    }
  }
  return ByteData.sublistView(copy);
}

/// A 40 x 40 PNG: light gray, with a dark square of [square] pixels a side
/// in the corner (none when 0).
Future<Uint8List> _png({int square = 0}) async {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  final Canvas canvas = Canvas(recorder)
    ..drawRect(
      const Rect.fromLTWH(0, 0, 40, 40),
      Paint()..color = const Color(0xFFEEEEEE),
    );
  if (square > 0) {
    canvas.drawRect(
      Rect.fromLTWH(0, 0, square.toDouble(), square.toDouble()),
      Paint()..color = const Color(0xFF222222),
    );
  }
  final ui.Image image = await recorder.endRecording().toImage(40, 40);
  try {
    final ByteData png = (await image.toByteData(
      format: ui.ImageByteFormat.png,
    ))!;
    return png.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

void main() {
  testWidgets('identical renders pass with no changed pixels', (
    WidgetTester tester,
  ) async {
    final ByteData first = await _render(tester, RotorTheme.classic);
    final ByteData second = await _render(tester, RotorTheme.classic);

    final GoldenDiff diff = diffRgba(first, second);
    expect(diff.changedPixels, 0);
    expect(diff.passes, isTrue);
  });

  testWidgets('a missing play/pause icon fails', (WidgetTester tester) async {
    final ByteData baseline = await _render(tester, RotorTheme.classic);
    final ByteData missing = _withoutPlayPause(tester, baseline);

    final GoldenDiff diff = diffRgba(baseline, missing);
    expect(diff.passes, isFalse, reason: '$diff');
    // Only the icon changed, so this is about the icon's size.
    expect(diff.differentPixels, inInclusiveRange(150, 1500), reason: '$diff');
  });

  testWidgets('a changed icon color fails', (WidgetTester tester) async {
    final ByteData baseline = await _render(tester, RotorTheme.classic);
    final ByteData red = await _render(
      tester,
      RotorTheme.classic.copyWith(wheelIconColor: const Color(0xFFFF0000)),
    );

    final GoldenDiff diff = diffRgba(baseline, red);
    expect(diff.passes, isFalse, reason: '$diff');
  });

  testWidgets('a changed label color fails', (WidgetTester tester) async {
    final ByteData baseline = await _render(tester, RotorTheme.classic);
    final ByteData red = await _render(
      tester,
      RotorTheme.classic.copyWith(
        wheelLabelStyle: RotorTheme.classic.wheelLabelStyle.copyWith(
          color: const Color(0xFFFF0000),
        ),
      ),
    );

    final GoldenDiff diff = diffRgba(baseline, red);
    expect(diff.passes, isFalse, reason: '$diff');
  });

  test('small channel changes stay under the threshold', () {
    final Uint8List a = Uint8List(4 * 100);
    final Uint8List b = Uint8List(4 * 100);
    // Every pixel off by the threshold: changed, but not different.
    for (int i = 0; i < b.length; i++) {
      b[i] = kGoldenChannelThreshold;
    }

    final GoldenDiff diff = diffRgba(
      ByteData.sublistView(a),
      ByteData.sublistView(b),
    );
    expect(diff.changedPixels, 100);
    expect(diff.differentPixels, 0);
    expect(diff.passes, isTrue);
  });

  test('images of different sizes never pass', () {
    final GoldenDiff diff = diffRgba(ByteData(4 * 10), ByteData(4 * 11));
    expect(diff.sizeMismatch, isTrue);
    expect(diff.passes, isFalse);
  });

  group('ThresholdGoldenFileComparator.compare', () {
    late Directory dir;
    late ThresholdGoldenFileComparator comparator;
    final Uri golden = Uri.parse('golden.png');

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('rotor_golden_');
      File('${dir.path}/golden.png').writeAsBytesSync(await _png());
      comparator = ThresholdGoldenFileComparator(
        Uri.file('${dir.path}/golden_test.dart'),
      );
    });

    tearDown(() => dir.deleteSync(recursive: true));

    test('decodes the PNGs and passes a matching image', () async {
      expect(await comparator.compare(await _png(), golden), isTrue);
    });

    test('decodeRgba reads the PNG pixels', () async {
      final (ByteData pixels, int width, int height) = await decodeRgba(
        await _png(),
      );
      expect((width, height), (40, 40));
      expect(pixels.getUint8(0), 0xEE);
    });

    test('throws with the threshold result when the image differs', () async {
      final Uint8List changed = await _png(square: 10);

      await expectLater(
        comparator.compare(changed, golden),
        throwsA(
          isA<FlutterError>().having(
            (FlutterError e) => e.message,
            'message',
            allOf(
              contains('Threshold comparison'),
              contains('100 of 1600 pixels differ'),
            ),
          ),
        ),
      );
      // The usual failure images are written next to the golden.
      expect(Directory('${dir.path}/failures').existsSync(), isTrue);
    });
  });
}
