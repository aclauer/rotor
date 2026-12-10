import 'package:flutter/foundation.dart';

import 'package:shared_preferences/shared_preferences.dart';

/// Where settings are saved between launches.
///
/// Reads are synchronous: a store loads what was saved before the app
/// starts. Writes save in the background.
abstract interface class SettingsStore {
  /// The saved value for [key], or null if none was saved.
  bool? getBool(String key);

  /// Saves [value] for [key].
  Future<void> setBool(String key, bool value);

  /// The saved text for [key], or null if none was saved.
  String? getString(String key);

  /// Saves [value] for [key], or removes what was saved when it's null.
  Future<void> setString(String key, String? value);
}

/// A [SettingsStore] that keeps values in memory only, so they're lost when
/// the app closes. Used when nothing else is given, and when the device's
/// store can't be opened.
class MemorySettingsStore implements SettingsStore {
  MemorySettingsStore([Map<String, bool>? values, Map<String, String>? strings])
    : values = <String, bool>{...?values},
      strings = <String, String>{...?strings};

  /// The on/off values saved so far.
  final Map<String, bool> values;

  /// The text values saved so far.
  final Map<String, String> strings;

  @override
  bool? getBool(String key) => values[key];

  @override
  Future<void> setBool(String key, bool value) async {
    values[key] = value;
  }

  @override
  String? getString(String key) => strings[key];

  @override
  Future<void> setString(String key, String? value) async {
    if (value == null) {
      strings.remove(key);
    } else {
      strings[key] = value;
    }
  }
}

/// A [SettingsStore] backed by `shared_preferences`: `NSUserDefaults` on
/// iOS and `DataStore` on Android.
class SharedPreferencesSettingsStore implements SettingsStore {
  SharedPreferencesSettingsStore._(this._preferences);

  /// Opens the device's store and loads the values for [keys]. Other keys
  /// can't be read or written.
  static Future<SharedPreferencesSettingsStore> open(Set<String> keys) async {
    final SharedPreferencesWithCache preferences =
        await SharedPreferencesWithCache.create(
          cacheOptions: SharedPreferencesWithCacheOptions(allowList: keys),
        );
    return SharedPreferencesSettingsStore._(preferences);
  }

  final SharedPreferencesWithCache _preferences;

  @override
  bool? getBool(String key) => _preferences.getBool(key);

  @override
  Future<void> setBool(String key, bool value) =>
      _preferences.setBool(key, value);

  /// The saved text for [key], or null if none was saved or the saved
  /// value isn't text, so the setting reads as its default.
  @override
  String? getString(String key) {
    try {
      return _preferences.getString(key);
    } on TypeError {
      return null;
    }
  }

  @override
  Future<void> setString(String key, String? value) => value == null
      ? _preferences.remove(key)
      : _preferences.setString(key, value);
}

/// Opens the device's store for [keys]. If it can't be opened, reports the
/// error and returns a [MemorySettingsStore], so the app still starts, with
/// the defaults.
Future<SettingsStore> openSettingsStore(Set<String> keys) async {
  try {
    return await SharedPreferencesSettingsStore.open(keys);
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
