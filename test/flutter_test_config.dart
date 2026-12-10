import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/art/art_image.dart';

import 'support/fake_art.dart';
import 'support/fonts.dart';

/// Runs before every test file: loads the bundled fonts, decodes art with
/// [FakeArtDecoder], so no image decode runs on real time outside the
/// test's clock, and empties the image cache before each test, so an image
/// decoded in one test never shows in another under the same key.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  await loadBundledFonts();
  ArtImage.debugDecoder = FakeArtDecoder.decode;
  setUp(() {
    FakeArtDecoder.clear();
    imageCache
      ..clear()
      ..clearLiveImages();
  });
  await testMain();
}
