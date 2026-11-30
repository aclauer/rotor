import 'package:rotor/src/settings/settings_store.dart';

/// A [SettingsStore] in memory that records every write, standing in for
/// the device's store. Several app launches can share one, to check that
/// settings persist.
class FakeSettingsStore implements SettingsStore {
  FakeSettingsStore([Map<String, bool>? values])
    : values = <String, bool>{...?values};

  /// What's saved.
  final Map<String, bool> values;

  /// Every write, in order.
  final List<(String, bool)> writes = <(String, bool)>[];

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
}
