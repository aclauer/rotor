import 'package:rotor/src/art/art_cache.dart';
import 'package:rotor/src/history/history_store.dart';
import 'package:rotor/src/library/album_of_the_day.dart';
import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/spotify/spotify_devices.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_profile.dart';
import 'package:rotor/src/spotify/spotify_search.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';

import '../spotify/fakes.dart';
import 'fake_spotify_devices.dart';
import 'fake_spotify_stats.dart';

/// The logged-in user of [fakeSpotify].
const SpotifyProfile fakeProfile = SpotifyProfile(
  id: 'me',
  displayName: 'Test Listener',
);

/// A [RotorSpotify] on fakes, with no network or platform code. Its account
/// starts at once; pump to let it read the login.
RotorSpotify fakeSpotify({
  FakeSpotifyAuth? auth,
  SpotifyLibrary? library,
  SpotifySearch? search,
  SpotifyStats? stats,
  ArtCache? art,
  SpotifyDevices? devices,
  Future<SpotifyProfile> Function()? loadProfile,
  DateTime Function()? clock,
  HistoryStore? historyStore,
  AlbumOfTheDayStore? albumOfTheDayStore,
}) {
  final SpotifyAccount account = SpotifyAccount(
    auth: auth ?? FakeSpotifyAuth(loggedIn: true),
    loadProfile: loadProfile ?? () async => fakeProfile,
  );
  account.start();
  return RotorSpotify(
    account: account,
    library: library ?? FakeSpotifyLibrary(),
    search: search,
    stats: stats ?? FakeSpotifyStats(),
    art: art,
    devices: devices ?? FakeSpotifyDevices(),
    historyStore: historyStore,
    albumOfTheDayStore: albumOfTheDayStore,
    clock: clock,
  );
}
