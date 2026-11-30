import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// The share of pixels a golden image may differ by and still pass.
///
/// Goldens are made on macOS and checked on Linux in CI. Text and curve
/// anti-aliasing differ slightly between the two, so an exact match would
/// fail there. Layout or color changes differ by far more than this.
const double kGoldenTolerance = 0.005;

/// A [LocalFileComparator] that passes images differing by at most
/// [kGoldenTolerance] of their pixels.
class TolerantGoldenFileComparator extends LocalFileComparator {
  TolerantGoldenFileComparator(super.testFile);

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final ComparisonResult result = await GoldenFileComparator.compareLists(
      imageBytes,
      await getGoldenBytes(golden),
    );
    try {
      if (result.passed || result.diffPercent <= kGoldenTolerance) {
        return true;
      }
      final String error = await generateFailureOutput(result, golden, basedir);
      throw FlutterError(error);
    } finally {
      result.dispose();
    }
  }
}

/// Replaces the default comparator with a [TolerantGoldenFileComparator]
/// for the same test file.
void useTolerantGoldens() {
  final GoldenFileComparator current = goldenFileComparator;
  if (current is LocalFileComparator) {
    goldenFileComparator = TolerantGoldenFileComparator(
      current.basedir.resolve('golden_test.dart'),
    );
  }
}
