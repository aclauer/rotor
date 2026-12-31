import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart' show Bidi;

/// The direction [text] is written in: that of its first letter, whatever
/// comes later. Drawn that way, mixed text reads in its own order, and text
/// that's cut off loses its end rather than its start.
TextDirection directionOf(String text) =>
    // [Bidi] takes the halves of emoji and variation selectors for letters.
    Bidi.startsWithRtl(
      text.replaceAll(RegExp(r'[\uD800-\uDFFF\uFE00-\uFE0F]'), ''),
    )
    ? TextDirection.rtl
    : TextDirection.ltr;
