import 'package:rotor/src/feedback/click_sound.dart';

/// A [ClickSound] that counts clicks instead of playing them.
class FakeClickSound implements ClickSound {
  int plays = 0;

  @override
  Future<void> play() async {
    plays++;
  }
}
