import 'package:flutter/widgets.dart';

import 'package:rotor/src/feedback/click_sound.dart';
import 'package:rotor/src/haptics/haptics.dart';
import 'package:rotor/src/settings/rotor_settings.dart';

/// The feedback for one click wheel step: the haptic tick and the click
/// sound, each only while its setting is on.
///
/// It is a [Haptics], so the app passes it to the wheel in place of plain
/// haptics: the wheel calls [tick] once for each step that moves, and both
/// follow the settings.
class WheelFeedback implements Haptics {
  const WheelFeedback({
    required this.settings,
    required this.haptics,
    required this.sound,
  });

  /// Whether each kind of feedback is on.
  final RotorSettings settings;

  /// Plays the haptic tick.
  final Haptics haptics;

  /// Plays the click sound.
  final ClickSound sound;

  /// The feedback from the closest [WheelFeedbackScope] above [context], or
  /// null.
  static WheelFeedback? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<WheelFeedbackScope>()?.feedback;

  /// Plays the haptic tick and the click sound for one step, each if its
  /// setting is on. They start together.
  @override
  Future<void> tick() async {
    final List<Future<void>> playing = <Future<void>>[
      if (settings[BoolSetting.haptics]) haptics.tick(),
      if (settings[BoolSetting.clickSound]) sound.play(),
    ];
    await Future.wait(playing);
  }
}

/// Provides the [WheelFeedback] to screens that play it themselves, such as
/// the tick when the center button changes a setting.
class WheelFeedbackScope extends InheritedWidget {
  const WheelFeedbackScope({
    required this.feedback,
    required super.child,
    super.key,
  });

  final WheelFeedback feedback;

  @override
  bool updateShouldNotify(WheelFeedbackScope oldWidget) =>
      feedback != oldWidget.feedback;
}
