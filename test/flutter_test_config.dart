import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'support/fonts.dart';
import 'support/tolerant_golden_comparator.dart';

/// Runs before every test file: loads the bundled fonts and allows golden
/// images to differ by a few anti-aliased pixels.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  await loadBundledFonts();
  useTolerantGoldens();
  await testMain();
}
