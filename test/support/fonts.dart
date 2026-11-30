import 'package:flutter/services.dart';

import 'package:rotor/src/theme/rotor_theme.dart';

/// The Source Sans 3 files declared in `pubspec.yaml`.
const List<String> sourceSans3Assets = <String>[
  'assets/fonts/source_sans_3/SourceSans3-Regular.ttf',
  'assets/fonts/source_sans_3/SourceSans3-Semibold.ttf',
  'assets/fonts/source_sans_3/SourceSans3-Bold.ttf',
];

/// Registers the bundled fonts with the engine.
///
/// `flutter test` doesn't load the fonts declared in `pubspec.yaml`, so
/// without this, text in tests and golden images uses the test font.
Future<void> loadBundledFonts() async {
  final FontLoader loader = FontLoader(RotorFonts.sourceSans3);
  for (final String asset in sourceSans3Assets) {
    loader.addFont(rootBundle.load(asset));
  }
  await loader.load();
}
