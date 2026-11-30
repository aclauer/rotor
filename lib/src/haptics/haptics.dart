import 'package:flutter/services.dart';

/// Plays haptic feedback.
///
/// Widgets depend on this interface rather than on [HapticFeedback] directly,
/// so tests can count ticks with a fake and a platform-specific
/// implementation can be swapped in later without touching the widgets.
abstract interface class Haptics {
  /// Plays one short tick, as felt for a single click wheel step.
  Future<void> tick();
}

/// [Haptics] backed by Flutter's built-in [HapticFeedback].
class SystemHaptics implements Haptics {
  const SystemHaptics();

  @override
  Future<void> tick() => HapticFeedback.selectionClick();
}
