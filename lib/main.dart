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
  final RotorSettings settings = RotorSettings(await _openSettingsStore());
  // Loads the sound and sets up the audio session before the first step,
  // so the first click isn't late.
  final AudioClickSound clickSound = AudioClickSound();
  unawaited(clickSound.load());
  runApp(RotorApp(settings: settings, clickSound: clickSound));
}

/// The device's settings store, or one in memory if it can't be opened, so
/// the app still starts (with the defaults).
Future<SettingsStore> _openSettingsStore() async {
  try {
    return await SharedPreferencesSettingsStore.open(BoolSetting.keys);
  } on Object catch (error, stack) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'rotor settings',
        context: ErrorDescription('while opening the settings store'),
      ),
    );
    return MemorySettingsStore();
  }
}
