import 'package:shared_preferences/shared_preferences.dart';

/// Where the listening history is saved between launches, as one text
/// document. `ListeningHistory` decides what the text holds.
abstract interface class HistoryStore {
  /// The saved document, or null if nothing was saved.
  Future<String?> read();

  /// Saves [document], replacing what was saved.
  Future<void> write(String document);
}

/// A [HistoryStore] in memory only, so the history is lost when the app
/// closes. Used when nothing else is given, such as in tests.
class MemoryHistoryStore implements HistoryStore {
  MemoryHistoryStore([this.document]);

  /// What was saved last, or null.
  String? document;

  @override
  Future<String?> read() async => document;

  @override
  Future<void> write(String document) async {
    this.document = document;
  }
}

/// A [HistoryStore] backed by `shared_preferences`: `NSUserDefaults` on
/// iOS and `DataStore` on Android, under one key.
class SharedPreferencesHistoryStore implements HistoryStore {
  SharedPreferencesHistoryStore({SharedPreferencesAsync? preferences})
    : _preferences = preferences ?? SharedPreferencesAsync();

  /// The key the document is saved under.
  static const String key = 'listeningHistory';

  final SharedPreferencesAsync _preferences;

  @override
  Future<String?> read() => _preferences.getString(key);

  @override
  Future<void> write(String document) => _preferences.setString(key, document);
}
