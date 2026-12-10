import 'package:rotor/src/settings/settings_store.dart';

/// A [SettingsStore] in memory that records every write, standing in for
/// the device's store. Several app launches can share one, to check that
/// settings persist.
class FakeSettingsStore implements SettingsStore {
  FakeSettingsStore([Map<String, bool>? values, Map<String, String>? texts])
    : values = <String, bool>{...?values},
      texts = <String, String>{...?texts};

  /// The on/off values saved.
  final Map<String, bool> values;

  /// The text values saved.
  final Map<String, String> texts;

  /// Every on/off write, in order.
  final List<(String, bool)> writes = <(String, bool)>[];

  /// Every text write, in order.
  final List<(String, String)> textWrites = <(String, String)>[];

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
  String? getString(String key) => texts[key];

  @override
  Future<void> setString(String key, String value) async {
    textWrites.add((key, value));
    if (failWrites) {
      throw StateError('The store is full');
    }
    texts[key] = value;
  }
}
