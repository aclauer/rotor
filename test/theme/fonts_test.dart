import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/theme/font_licenses.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

import '../support/fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(LicenseRegistry.reset);

  test('the Source Sans 3 font files are bundled', () async {
    for (final String asset in sourceSans3Assets) {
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

  group('the bundled font is loaded in tests', () {
    double width(String? family, [FontWeight weight = FontWeight.w400]) {
      final TextPainter painter = TextPainter(
        text: TextSpan(
          text: 'Shuffle Songs',
          style: TextStyle(
            fontFamily: family,
            fontSize: 12,
            fontWeight: weight,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final double result = painter.width;
      painter.dispose();
      return result;
    }

    test('Source Sans 3 lays out differently from the test font', () {
      final double testFont = width(null);

      // An unknown family falls back to the test font.
      expect(width('Not A Bundled Font'), testFont);
      expect(width(RotorFonts.sourceSans3), isNot(testFont));
    });

    test('the Semibold and Bold weights are loaded', () {
      final double regular = width(RotorFonts.sourceSans3);
      final double semibold = width(RotorFonts.sourceSans3, FontWeight.w600);
      final double bold = width(RotorFonts.sourceSans3, FontWeight.w700);

      expect(semibold, greaterThan(regular));
      expect(bold, greaterThan(semibold));
    });
  });
}
