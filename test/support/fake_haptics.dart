import 'package:rotor/src/haptics/haptics.dart';

/// A [Haptics] that counts ticks instead of playing them.
class FakeHaptics implements Haptics {
  int ticks = 0;

  @override
  Future<void> tick() async {
    ticks++;
  }
}
