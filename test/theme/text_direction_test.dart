import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/theme/text_direction.dart';

void main() {
  for (final (String text, TextDirection direction)
      in <(String, TextDirection)>[
        ('Song', TextDirection.ltr),
        ('ليلة', TextDirection.rtl),
        ('שיר', TextDirection.rtl),
        ('Habibi (حبيبي)', TextDirection.ltr),
        ('Album · فرقة المصابيح', TextDirection.ltr),
        ('ليلة (Live at Cairo Opera House)', TextDirection.rtl),
        ('1. "ليلة"', TextDirection.rtl),
        ('🎸 ليلة', TextDirection.rtl),
        ('❤\u{FE0F} ليلة', TextDirection.rtl),
        ('🎸 Song', TextDirection.ltr),
        ('夜の歌', TextDirection.ltr),
        ('1999', TextDirection.ltr),
        ('', TextDirection.ltr),
      ]) {
    test('"$text" is ${direction.name}', () {
      expect(directionOf(text), direction);
    });
  }
}
