import 'dart:io' show Platform;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// The tag on golden tests, so `flutter test --tags golden` runs only them.
const String kGoldenTag = 'golden';

/// Whether golden tests run here.
///
/// Golden images are made and checked on Linux, as in CI. macOS draws text
/// with different anti-aliasing (several hundred pixels per image), as much
/// as a missing icon, so the images can't be checked there. Golden tests are
/// skipped on other platforms.
final bool kGoldensSupported = Platform.isLinux;

/// How far apart a color channel (0-255) of the same pixel may be before the
/// pixel counts as different.
///
/// Small rendering changes, such as anti-aliasing after a Flutter upgrade,
/// move channels by small amounts. A missing shape or a changed color moves
/// them by far more.
const int kGoldenChannelThreshold = 48;

/// The share of pixels that may count as different before a golden fails.
///
/// 0.01% is about 140 pixels on a 402 x 874 pt golden at 2x. Small enough to
/// catch one missing transport icon (about 460 pixels there).
const double kGoldenMaxDiffFraction = 0.0001;

/// How two images of the same size differ.
@immutable
class GoldenDiff {
  const GoldenDiff({
    required this.totalPixels,
    required this.changedPixels,
    required this.differentPixels,
    this.sizeMismatch = false,
  });

  /// The number of pixels in each image.
  final int totalPixels;

  /// Pixels that differ at all.
  final int changedPixels;

  /// Pixels with a channel that differs by more than the threshold.
  final int differentPixels;

  /// Whether the images have different sizes. They never pass.
  final bool sizeMismatch;

  /// [differentPixels] as a share of [totalPixels].
  double get diffPercent =>
      totalPixels == 0 ? 0 : differentPixels / totalPixels * 100;

  /// Whether the images are close enough to pass.
  bool get passes =>
      !sizeMismatch && differentPixels <= totalPixels * kGoldenMaxDiffFraction;

  @override
  String toString() => sizeMismatch
      ? 'the images have different sizes'
      : '$differentPixels of $totalPixels pixels differ by more than '
            '$kGoldenChannelThreshold/255 '
            '(${diffPercent.toStringAsFixed(4)}%, limit '
            '${(kGoldenMaxDiffFraction * 100).toStringAsFixed(4)}%); '
            '$changedPixels differ at all';
}

/// Compares two RGBA buffers of the same image size.
GoldenDiff diffRgba(ByteData a, ByteData b) {
  if (a.lengthInBytes != b.lengthInBytes) {
    final int total = a.lengthInBytes ~/ 4;
    return GoldenDiff(
      totalPixels: total,
      changedPixels: total,
      differentPixels: total,
      sizeMismatch: true,
    );
  }
  final Uint8List x = a.buffer.asUint8List(a.offsetInBytes, a.lengthInBytes);
  final Uint8List y = b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes);
  int changed = 0;
  int different = 0;
  for (int i = 0; i < x.length; i += 4) {
    int largest = 0;
    for (int c = 0; c < 4; c++) {
      final int delta = (x[i + c] - y[i + c]).abs();
      if (delta > largest) {
        largest = delta;
      }
    }
    if (largest > 0) {
      changed++;
    }
    if (largest > kGoldenChannelThreshold) {
      different++;
    }
  }
  return GoldenDiff(
    totalPixels: x.length ~/ 4,
    changedPixels: changed,
    differentPixels: different,
  );
}

/// Decodes an encoded image, such as a PNG, into RGBA pixels.
Future<(ByteData, int, int)> decodeRgba(Uint8List encoded) async {
  final ui.Codec codec = await ui.instantiateImageCodec(encoded);
  final ui.FrameInfo frame = await codec.getNextFrame();
  final ui.Image image = frame.image;
  try {
    final ByteData data = (await image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    return (data, image.width, image.height);
  } finally {
    image.dispose();
    codec.dispose();
  }
}

/// Compares two encoded images, such as PNGs.
Future<GoldenDiff> diffImages(Uint8List a, Uint8List b) async {
  final (ByteData pixelsA, int widthA, int heightA) = await decodeRgba(a);
  final (ByteData pixelsB, int widthB, int heightB) = await decodeRgba(b);
  if (widthA != widthB || heightA != heightB) {
    final int total = widthA * heightA;
    return GoldenDiff(
      totalPixels: total,
      changedPixels: total,
      differentPixels: total,
      sizeMismatch: true,
    );
  }
  return diffRgba(pixelsA, pixelsB);
}

/// A [LocalFileComparator] that counts a pixel as different only when a
/// channel differs by more than [kGoldenChannelThreshold], and fails when
/// more than [kGoldenMaxDiffFraction] of the pixels differ.
///
/// It logs the difference whenever any pixel changed, so it's clear how much
/// of the allowance CI uses.
class ThresholdGoldenFileComparator extends LocalFileComparator {
  ThresholdGoldenFileComparator(super.testFile);

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final Uint8List goldenBytes = Uint8List.fromList(
      await getGoldenBytes(golden),
    );
    final GoldenDiff diff = await diffImages(imageBytes, goldenBytes);
    if (diff.changedPixels > 0) {
      debugPrint('Golden $golden: $diff');
    }
    if (diff.passes) {
      return true;
    }
    final ComparisonResult result = await GoldenFileComparator.compareLists(
      imageBytes,
      goldenBytes,
    );
    try {
      final String output = await generateFailureOutput(
        result,
        golden,
        basedir,
      );
      throw FlutterError('$output\nThreshold comparison: $diff');
    } finally {
      result.dispose();
    }
  }
}

/// Makes the golden tests in the enclosing group or file compare with a
/// [ThresholdGoldenFileComparator], and puts the previous comparator back
/// afterwards. Call it at the top of the group that holds the golden tests.
void useThresholdGoldenComparator() {
  late GoldenFileComparator previous;
  setUpAll(() {
    previous = goldenFileComparator;
    final Uri basedir = (previous as LocalFileComparator).basedir;
    goldenFileComparator = ThresholdGoldenFileComparator(
      basedir.resolve('golden_test.dart'),
    );
  });
  tearDownAll(() => goldenFileComparator = previous);
}
