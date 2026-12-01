import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/settings/settings_store.dart';

/// An on/off setting.
enum BoolSetting {
  /// A haptic tick on each wheel step that moves.
  haptics(key: 'haptics', defaultValue: true),

  /// A click sound on each wheel step that moves.
  clickSound(key: 'click_sound', defaultValue: true),

  /// Keeping Rotor running in the background while Spotify plays, so the
  /// Live Activity stays current. Its play/pause and next buttons need it:
  /// with it off they're hidden, and a tap on the activity opens Rotor. See
  /// `BackgroundKeepalive`.
  keepalive(key: 'background_keepalive', defaultValue: true);

  const BoolSetting({required this.key, required this.defaultValue});

  /// The key the value is saved under.
  final String key;

  /// The value until the user changes it.
  final bool defaultValue;

  /// Every setting's key, for opening the store.
  static Set<String> get keys => <String>{
    for (final BoolSetting setting in values) setting.key,
  };
}

/// The user's settings.
///
/// Reads come from the [SettingsStore], or a setting's default when nothing
/// was saved. Changes notify listeners at once and save in the background.
class RotorSettings extends ChangeNotifier {
  RotorSettings(this._store);

  /// Settings kept in memory only, all at their defaults.
  RotorSettings.inMemory() : this(MemorySettingsStore());

  final SettingsStore _store;

  // Values changed this launch, so a read never waits on a save.
  final Map<BoolSetting, bool> _changed = <BoolSetting, bool>{};

  /// The settings from the closest [RotorSettingsScope] above [context], or
  /// null. Rebuilds [context] when a setting changes.
  static RotorSettings? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<RotorSettingsScope>()
      ?.notifier;

  /// Like [maybeOf], without rebuilding [context] on changes. For event
  /// handlers.
  static RotorSettings? maybeRead(BuildContext context) =>
      context.getInheritedWidgetOfExactType<RotorSettingsScope>()?.notifier;

  /// Whether [setting] is on.
  bool operator [](BoolSetting setting) =>
      _changed[setting] ?? _store.getBool(setting.key) ?? setting.defaultValue;

  /// Turns [setting] on or off.
  void set(BoolSetting setting, bool value) {
    if (this[setting] == value) {
      return;
    }
    _changed[setting] = value;
    unawaited(_save(setting, value));
    notifyListeners();
  }

  /// Turns [setting] off if it's on, and on if it's off.
  void toggle(BoolSetting setting) => set(setting, !this[setting]);

  Future<void> _save(BoolSetting setting, bool value) async {
    try {
      await _store.setBool(setting.key, value);
    } on Object catch (error, stack) {
      // The setting still changes for this launch; it just isn't kept.
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'rotor settings',
          context: ErrorDescription('while saving ${setting.key}'),
        ),
      );
    }
  }
}

/// Provides [RotorSettings] to the widgets below it, and rebuilds those that
/// read them with [RotorSettings.maybeOf] when a setting changes.
class RotorSettingsScope extends InheritedNotifier<RotorSettings> {
  const RotorSettingsScope({
    required RotorSettings settings,
    required super.child,
    super.key,
  }) : super(notifier: settings);
}
