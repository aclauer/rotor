import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/feedback/wheel_feedback.dart';
import 'package:rotor/src/settings/rotor_settings.dart';

import '../support/fake_click_sound.dart';
import '../support/fake_haptics.dart';

void main() {
  late RotorSettings settings;
  late FakeHaptics haptics;
  late FakeClickSound sound;
  late WheelFeedback feedback;

  setUp(() {
    settings = RotorSettings.inMemory();
    haptics = FakeHaptics();
    sound = FakeClickSound();
    feedback = WheelFeedback(
      settings: settings,
      haptics: haptics,
      sound: sound,
    );
  });

  test('a tick plays the haptic and the click once each', () async {
    await feedback.tick();

    expect(haptics.ticks, 1);
    expect(sound.plays, 1);
  });

  test('the click sound setting turns only the sound off', () async {
    settings.set(BoolSetting.clickSound, false);

    await feedback.tick();

    expect(haptics.ticks, 1);
    expect(sound.plays, 0);
  });

  test('the haptics setting turns only the haptic off', () async {
    settings.set(BoolSetting.haptics, false);

    await feedback.tick();

    expect(haptics.ticks, 0);
    expect(sound.plays, 1);
  });

  test('with both off, a tick does nothing', () async {
    settings
      ..set(BoolSetting.haptics, false)
      ..set(BoolSetting.clickSound, false);

    await feedback.tick();

    expect(haptics.ticks, 0);
    expect(sound.plays, 0);
  });

  test('follows a setting changed after it was made', () async {
    await feedback.tick();
    settings.toggle(BoolSetting.clickSound);
    await feedback.tick();
    settings.toggle(BoolSetting.clickSound);
    await feedback.tick();

    expect(haptics.ticks, 3);
    expect(sound.plays, 2);
  });
}
