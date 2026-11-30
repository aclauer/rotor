import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/feedback/click_sound.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/settings/settings_store.dart';
import 'package:rotor/src/theme/font_licenses.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerFontLicenses();
  final RotorSettings settings = RotorSettings(
    await openSettingsStore(BoolSetting.keys),
  );
  final AudioClickSound clickSound = AudioClickSound();
  runApp(RotorApp(settings: settings, clickSound: clickSound));
  // Loads the sound and sets up the audio session after the first frame, so
  // it doesn't slow startup. Nobody turns the wheel that soon, so the first
  // click is still on time.
  WidgetsBinding.instance.addPostFrameCallback(
    (_) => unawaited(clickSound.load()),
  );
}
