import 'package:rotor/src/settings/settings_store.dart';

/// A [SettingsStore] in memory that records every write, standing in for
/// the device's store. Several app launches can share one, to check that
/// settings persist.
class FakeSettingsStore implements SettingsStore {
  FakeSettingsStore([Map<String, bool>? values, Map<String, String>? strings])
    : values = <String, bool>{...?values},
      strings = <String, String>{...?strings};

  /// The on/off values saved.
  final Map<String, bool> values;

  /// What's saved as text.
  final Map<String, String> strings;

  /// Every on/off write, in order.
  final List<(String, bool)> writes = <(String, bool)>[];

  /// Every text write, in order.
  final List<(String, String?)> textWrites = <(String, String?)>[];

  /// Makes every write fail, as a full disk would.
  bool failWrites = false;

  @override
  bool? getBool(String key) => values[key];

  @override
  Future<void> setBool(String key, bool value) async {
    writes.add((key, value));
    if (failWrites) {
      throw StateError('The store is full');
    }
    values[key] = value;
  }

  @override
  String? getString(String key) => strings[key];

  @override
  Future<void> setString(String key, String? value) async {
    textWrites.add((key, value));
    if (failWrites) {
      throw StateError('The store is full');
    }
    if (value == null) {
      strings.remove(key);
    } else {
      strings[key] = value;
    }
  }
}
