import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/theme/font_licenses.dart';

const List<String> _fontAssets = <String>[
  'assets/fonts/source_sans_3/SourceSans3-Regular.ttf',
  'assets/fonts/source_sans_3/SourceSans3-Semibold.ttf',
  'assets/fonts/source_sans_3/SourceSans3-Bold.ttf',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(LicenseRegistry.reset);

  test('the Source Sans 3 font files are bundled', () async {
    for (final String asset in _fontAssets) {
      final ByteData data = await rootBundle.load(asset);
      // TrueType files start with the version number 0x00010000.
      expect(data.getUint32(0), 0x00010000, reason: asset);
    }
  });

  test('the Source Sans 3 license is bundled', () async {
    final String license = await rootBundle.loadString(sourceSans3LicenseAsset);

    expect(license, contains('SIL OPEN FONT LICENSE Version 1.1'));
  });

  test('registerFontLicenses adds the font license to the registry', () async {
    registerFontLicenses();

    final List<LicenseEntry> entries = await LicenseRegistry.licenses.toList();
    final LicenseEntry entry = entries.singleWhere(
      (LicenseEntry e) => e.packages.contains('Source Sans 3'),
    );
    final String text = entry.paragraphs
        .map((LicenseParagraph p) => p.text)
        .join('\n');

    expect(text, contains('SIL OPEN FONT LICENSE Version 1.1'));
  });
}
