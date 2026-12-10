import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart' hide test;

import 'package:rotor/src/library/library_warmer.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';
import '../support/fake_time.dart';
import '../support/spotify.dart';

/// A [FakeSpotifyLibrary] that records the order of the warmed lists'
/// requests and how many run at once. While [hold] is set, each of those
/// requests waits for it.
class _RecordingLibrary extends FakeSpotifyLibrary {
  _RecordingLibrary()
    : super(
        playlistList: <SpotifyPlaylist>[
          for (int i = 0; i < 3; i++)
            SpotifyPlaylist(
              id: 'p$i',
              uri: 'spotify:playlist:p$i',
              name: 'Playlist $i',
            ),
        ],
        savedTrackList: <SpotifyTrack>[
          for (int i = 0; i < 3; i++) fakeTrack('Song $i'),
        ],
        savedAlbumList: <SpotifyAlbum>[
          for (int i = 0; i < 3; i++)
            SpotifyAlbum(id: 'a$i', uri: 'spotify:album:a$i', name: 'A$i'),
        ],
        artistList: <SpotifyArtist>[
          for (int i = 0; i < 3; i++)
            SpotifyArtist(id: 'r$i', uri: 'spotify:artist:r$i', name: 'R$i'),
        ],
        pageSize: 2,
      );

  final List<String> started = <String>[];
  int inFlight = 0;
  int maxInFlight = 0;
  Completer<void>? hold;

  Future<SpotifyPage<T>> _record<T>(
    String name,
    Future<SpotifyPage<T>> Function() load,
  ) async {
    started.add(name);
    inFlight++;
    if (inFlight > maxInFlight) {
      maxInFlight = inFlight;
    }
    try {
      await hold?.future;
      return await load();
    } finally {
      inFlight--;
    }
  }

  @override
  Future<SpotifyPage<SpotifyPlaylist>> playlists() =>
      _record('playlists', super.playlists);

  @override
  Future<SpotifyPage<SpotifyTrack>> savedTracks() =>
      _record('savedTracks', super.savedTracks);

  @override
  Future<SpotifyPage<SpotifyAlbum>> savedAlbums() =>
      _record('savedAlbums', super.savedAlbums);

  @override
  Future<SpotifyPage<SpotifyArtist>> followedArtists() =>
      _record('followedArtists', super.followedArtists);
}

/// Every test runs in fake time ([test] from `fake_time.dart`), so no
/// outcome depends on how fast the machine runs it.
void main() {
  late FakeSpotifyAuth auth;
  late _RecordingLibrary library;
  late ValueNotifier<bool> foreground;
  late RotorSpotify spotify;
  late LibraryWarmer warmer;

  const List<String> all = <String>[
    'playlists',
    'savedTracks',
    'savedAlbums',
    'followedArtists',
  ];

  /// Starts the app's Spotify and the warmer, with no delay.
  Future<void> start({bool loggedIn = true, bool inForeground = true}) async {
    auth = FakeSpotifyAuth(loggedIn: loggedIn);
    library = _RecordingLibrary();
    foreground = ValueNotifier<bool>(inForeground);
    spotify = fakeSpotify(auth: auth, library: library);
    warmer = LibraryWarmer(
      spotify: spotify,
      foreground: foreground,
      startDelay: Duration.zero,
    )..start();
    await pumpEventQueue();
  }

  tearDown(() => warmer.dispose());

  test('loads the first page of each list, one at a time', () async {
    await start();
    expect(library.started, all);
    expect(library.maxInFlight, 1);
    // Only the first page of each, though each has more.
    expect(library.pagesLoaded, <String, int>{
      'playlists': 1,
      'savedTracks': 1,
      'savedAlbums': 1,
      'followedArtists': 1,
    });
    expect(spotify.playlists.items, hasLength(2));
    expect(spotify.playlists.isStarted, isFalse);

    // Opening a list shows what's loaded without asking again.
    spotify.savedTracks.addListener(() {});
    spotify.savedTracks.request(2);
    await pumpEventQueue();
    expect(library.pagesLoaded['savedTracks'], 1);
  });

  test('waits before the first request', () async {
    auth = FakeSpotifyAuth(loggedIn: true);
    library = _RecordingLibrary();
    foreground = ValueNotifier<bool>(true);
    spotify = fakeSpotify(auth: auth, library: library);
    warmer = LibraryWarmer(
      spotify: spotify,
      foreground: foreground,
      startDelay: const Duration(milliseconds: 50),
    )..start();
    await pumpEventQueue();
    expect(library.started, isEmpty);
    // Fake time: just before the delay ends, nothing has started yet.
    await Future<void>.delayed(const Duration(milliseconds: 49));
    expect(library.started, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 1));
    await pumpEventQueue();
    expect(library.started, all);
  });

  test('does nothing while logged out, and starts on login', () async {
    await start(loggedIn: false);
    expect(library.started, isEmpty);

    await spotify.account.logIn();
    await pumpEventQueue();
    expect(library.started, all);
  });

  test('does nothing in the background', () async {
    await start(inForeground: false);
    expect(library.started, isEmpty);

    foreground.value = true;
    await pumpEventQueue();
    expect(library.started, all);
  });

  test('going to the background stops before the next list', () async {
    auth = FakeSpotifyAuth(loggedIn: true);
    library = _RecordingLibrary()..hold = Completer<void>();
    foreground = ValueNotifier<bool>(true);
    spotify = fakeSpotify(auth: auth, library: library);
    warmer = LibraryWarmer(
      spotify: spotify,
      foreground: foreground,
      startDelay: Duration.zero,
    )..start();
    await pumpEventQueue();
    expect(library.started, <String>['playlists']);

    foreground.value = false;
    library.hold!.complete();
    await pumpEventQueue();
    expect(library.started, <String>['playlists']);
    expect(spotify.playlists.items, hasLength(2));

    // Back in the foreground, it carries on from there.
    foreground.value = true;
    await pumpEventQueue();
    expect(library.started, all);
  });

  test('logging out cancels it', () async {
    auth = FakeSpotifyAuth(loggedIn: true);
    library = _RecordingLibrary()..hold = Completer<void>();
    foreground = ValueNotifier<bool>(true);
    spotify = fakeSpotify(auth: auth, library: library);
    warmer = LibraryWarmer(
      spotify: spotify,
      foreground: foreground,
      startDelay: Duration.zero,
    )..start();
    await pumpEventQueue();
    expect(library.started, <String>['playlists']);

    await spotify.account.logOut();
    library.hold!.complete();
    await pumpEventQueue();
    expect(library.started, <String>['playlists']);
    // The page that arrived after the logout was dropped.
    expect(spotify.cache.length, 0);

    // The next login warms its own lists.
    await spotify.account.logIn();
    await pumpEventQueue();
    expect(library.started, <String>['playlists', ...all]);
    expect(spotify.playlists.items, hasLength(2));
  });

  test('logging out and in while a page loads warms the new login', () async {
    auth = FakeSpotifyAuth(loggedIn: true);
    library = _RecordingLibrary()..hold = Completer<void>();
    foreground = ValueNotifier<bool>(true);
    spotify = fakeSpotify(auth: auth, library: library);
    warmer = LibraryWarmer(
      spotify: spotify,
      foreground: foreground,
      startDelay: Duration.zero,
    )..start();
    await pumpEventQueue();
    expect(library.started, <String>['playlists']);

    await spotify.account.logOut();
    await spotify.account.logIn();
    await pumpEventQueue();
    // Still waiting for the old login's page.
    expect(library.started, <String>['playlists']);

    library.hold!.complete();
    library.hold = null;
    await pumpEventQueue();
    expect(library.started, <String>['playlists', ...all]);
    expect(library.maxInFlight, 1);
    expect(spotify.playlists.items, hasLength(2));
    expect(spotify.savedAlbums.items, hasLength(2));
  });

  test('waits for a screen\'s request before the next list', () async {
    auth = FakeSpotifyAuth(loggedIn: true);
    library = _RecordingLibrary();
    foreground = ValueNotifier<bool>(true);
    spotify = fakeSpotify(auth: auth, library: library);
    await pumpEventQueue();
    // Playlists is opened and its page is still loading.
    library.hold = Completer<void>();
    spotify.playlists
      ..addListener(() {})
      ..request(1);
    await pumpEventQueue();
    warmer = LibraryWarmer(
      spotify: spotify,
      foreground: foreground,
      startDelay: Duration.zero,
    )..start();
    await pumpEventQueue();
    expect(library.started, <String>['playlists']);

    library.hold!.complete();
    library.hold = null;
    await pumpEventQueue();
    expect(library.started, all);
    expect(library.maxInFlight, 1);
    expect(library.pagesLoaded['playlists'], 1);
  });

  test('skips a list that is already open', () async {
    auth = FakeSpotifyAuth(loggedIn: true);
    library = _RecordingLibrary();
    foreground = ValueNotifier<bool>(true);
    spotify = fakeSpotify(auth: auth, library: library);
    await pumpEventQueue();
    spotify.savedTracks
      ..addListener(() {})
      ..request(1);
    await pumpEventQueue();
    warmer = LibraryWarmer(
      spotify: spotify,
      foreground: foreground,
      startDelay: Duration.zero,
    )..start();
    await pumpEventQueue();
    // Liked Songs was opened first; the warmer didn't ask for it again.
    expect(library.started, <String>[
      'savedTracks',
      'playlists',
      'savedAlbums',
      'followedArtists',
    ]);
    expect(library.pagesLoaded['savedTracks'], 1);
  });

  test('stops after a failure and leaves no error behind', () async {
    auth = FakeSpotifyAuth(loggedIn: true);
    library = _RecordingLibrary();
    library.errors['playlists'] = const SpotifyApiUnreachable('offline');
    foreground = ValueNotifier<bool>(true);
    spotify = fakeSpotify(auth: auth, library: library);
    warmer = LibraryWarmer(
      spotify: spotify,
      foreground: foreground,
      startDelay: Duration.zero,
    )..start();
    await pumpEventQueue();
    expect(library.started, <String>['playlists']);
    expect(spotify.playlists.error, isNull);
    expect(spotify.playlists.isStarted, isFalse);

    // It doesn't try again for this login, even after coming back.
    foreground.value = false;
    foreground.value = true;
    await pumpEventQueue();
    expect(library.started, <String>['playlists']);

    // Opening the list loads it as usual, without waiting out a retry gap.
    library.errors.clear();
    spotify.playlists
      ..addListener(() {})
      ..request(1);
    await pumpEventQueue();
    expect(spotify.playlists.items, hasLength(2));
  });

  test('a lost login found while warming logs out', () async {
    auth = FakeSpotifyAuth(loggedIn: true);
    library = _RecordingLibrary();
    foreground = ValueNotifier<bool>(true);
    spotify = fakeSpotify(auth: auth, library: library);
    await pumpEventQueue();
    auth.loggedIn = false;
    library.errors['playlists'] = const SpotifyNotLoggedIn();
    warmer = LibraryWarmer(
      spotify: spotify,
      foreground: foreground,
      startDelay: Duration.zero,
    )..start();
    await pumpEventQueue();
    expect(spotify.account.isLoggedIn, isFalse);
    expect(library.started, <String>['playlists']);
  });
}
