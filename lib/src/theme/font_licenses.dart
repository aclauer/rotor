import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Asset path of the Source Sans 3 license (SIL Open Font License 1.1).
const String sourceSans3LicenseAsset = 'assets/fonts/source_sans_3/OFL.txt';

/// Adds the licenses of the bundled fonts to the app's [LicenseRegistry], as
/// the SIL Open Font License requires when the fonts are redistributed.
void registerFontLicenses() {
  LicenseRegistry.addLicense(() async* {
    final String text = await rootBundle.loadString(sourceSans3LicenseAsset);
    yield LicenseEntryWithLineBreaks(const <String>['Source Sans 3'], text);
  });
}
