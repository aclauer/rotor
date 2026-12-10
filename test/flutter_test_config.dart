import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fonts.dart';

/// Runs before every test file: loads the bundled fonts, and empties the
/// image cache before each test, so an image decoded in one test never
/// shows in another under the same key.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  await loadBundledFonts();
  setUp(() {
    imageCache
      ..clear()
      ..clearLiveImages();
  });
  await testMain();
}
