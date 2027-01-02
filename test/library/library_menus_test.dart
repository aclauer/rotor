import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/library/shuffle_list.dart';
import 'package:rotor/src/library/smart_playlists.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/menu/menu_tree.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_profile.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar)).title;

int _selected(WidgetTester tester) =>
    tester.state<ListScreenState>(find.byType(ListScreen).last).selectedIndex;

List<ListRow> _rows(WidgetTester tester) =>
    tester.widgetList<ListRow>(find.byType(ListRow)).toList();

List<String> _titles(WidgetTester tester) =>
    _rows(tester).map((ListRow row) => row.item.title).toList();

List<String?> _details(WidgetTester tester) =>
    _rows(tester).map((ListRow row) => row.item.detail).toList();

String? _status(WidgetTester tester) {
  final Finder status = find.byKey(ListScreen.statusKey);
  return status.evaluate().isEmpty ? null : tester.widget<Text>(status).data;
}

/// The smart playlists at the top of Playlists, before the user's own.
const List<String> _smartTitles = <String>[
  SmartPlaylists.recentlyAddedTitle,
  SmartPlaylists.top25Title,
  SmartPlaylists.recentlyPlayedTitle,
  SmartPlaylists.likedThisYearTitle,
];
final int _firstPlaylist = _smartTitles.length;
final List<String?> _noDetails = List<String?>.filled(_firstPlaylist, null);
final List<bool> _smartChevrons = List<bool>.filled(_firstPlaylist, true);

final SpotifyArtist _artist = SpotifyArtist(
  id: 'art1',
  uri: 'spotify:artist:art1',
  name: 'The Fakes',
);

final SpotifyAlbum _album = SpotifyAlbum(
  id: 'alb1',
  uri: 'spotify:album:alb1',
  name: 'Stubs',
  artists: <SpotifyArtist>[_artist],
  releaseDate: '2019-05-01',
);

final SpotifyShow _show = SpotifyShow(
  id: 'show1',
  uri: 'spotify:show:show1',
  name: 'The Fixture Hour',
);

final SpotifyPlaylist _own = SpotifyPlaylist(
  id: 'own',
  uri: 'spotify:playlist:own',
  name: 'Road Trip',
  ownerId: 'me',
  totalItems: 2,
);

final SpotifyPlaylist _followed = SpotifyPlaylist(
  id: 'followed',
  uri: 'spotify:playlist:followed',
  name: 'Top Hits',
  ownerId: 'spotify',
  totalItems: 50,
);

SpotifyTrack _episode(
  String name,
  Duration duration, {
  SpotifyResumePoint? resume,
}) => SpotifyTrack(
  id: name,
  uri: 'spotify:episode:$name',
  name: name,
  duration: duration,
  artists: <SpotifyArtist>[
    SpotifyArtist(id: _show.id, uri: _show.uri, name: _show.name),
  ],
  isEpisode: true,
  resumePoint: resume,
);

/// A show's episodes, newest first: one started, one played to the end,
/// one never started, and one just started.
List<SpotifyTrack> _episodes() => <SpotifyTrack>[
  _episode(
    'Episode 4',
    const Duration(minutes: 45, seconds: 30),
    resume: const SpotifyResumePoint(
      fullyPlayed: false,
      position: Duration(minutes: 33, seconds: 30),
    ),
  ),
  _episode(
    'Episode 3',
    const Duration(minutes: 40),
    resume: const SpotifyResumePoint(
      fullyPlayed: true,
      position: Duration.zero,
    ),
  ),
  _episode(
    'Episode 2',
    const Duration(minutes: 45, seconds: 30),
    resume: const SpotifyResumePoint(
      fullyPlayed: false,
      position: Duration.zero,
    ),
  ),
  _episode(
    'Episode 1',
    const Duration(hours: 1, minutes: 2, seconds: 3),
    resume: const SpotifyResumePoint(
      fullyPlayed: false,
      position: Duration(minutes: 2),
    ),
  ),
];

FakeSpotifyLibrary _library({int pageSize = 50}) => FakeSpotifyLibrary(
  pageSize: pageSize,
  playlistList: <SpotifyPlaylist>[_own, _followed],
  playlistItems: <String, List<SpotifyTrack>>{
    'own': <SpotifyTrack>[
      fakeTrack('Highway', artist: 'Driver'),
      fakeTrack('Exit 12', artist: 'Ramp'),
    ],
  },
  savedTrackList: <SpotifyTrack>[
    fakeTrack('Zebra', artist: 'Zed'),
    fakeTrack('apple', artist: 'Ann'),
    fakeTrack('Mango', artist: 'Max'),
  ],
  savedAlbumList: <SpotifyAlbum>[_album],
  albumTrackLists: <String, List<SpotifyTrack>>{
    'alb1': <SpotifyTrack>[fakeTrack('Mocked', artist: 'The Fakes')],
  },
  artistList: <SpotifyArtist>[_artist],
  artistAlbumLists: <String, List<SpotifyAlbum>>{
    'art1': <SpotifyAlbum>[_album],
  },
  showList: <SpotifyShow>[_show],
  showEpisodeLists: <String, List<SpotifyTrack>>{'show1': _episodes()},
);

void main() {
  late FakeHaptics haptics;
  late FakeSpotifyAuth auth;
  late FakeSpotifyLibrary library;
  late FakePlayback playback;

  Future<void> start(
    WidgetTester tester, {
    bool loggedIn = true,
    FakeSpotifyLibrary? withLibrary,
    Future<SpotifyProfile> Function()? loadProfile,
    RotorSettings? settings,
  }) async {
    usePhone(tester, iPhone17Pro);
    haptics = FakeHaptics();
    auth = FakeSpotifyAuth(loggedIn: loggedIn);
    library = withLibrary ?? _library();
    playback = FakePlayback();
    await tester.pumpWidget(
      RotorApp(
        haptics: haptics,
        playback: playback,
        settings: settings,
        spotify: fakeSpotify(
          auth: auth,
          library: library,
          loadProfile: loadProfile,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Highlights row [index] of the list on top and presses the center
  /// button.
  Future<void> open(WidgetTester tester, int index) async {
    await turnWheel(tester, index - _selected(tester));
    await pressCenter(tester);
  }

  group('logged out', () {
    testWidgets('Music and Podcasts offer only the login', (
      WidgetTester tester,
    ) async {
      await start(tester, loggedIn: false);

      await open(tester, 0);
      expect(_title(tester), 'Music');
      expect(_titles(tester), <String>[SpotifyMenus.logInTitle]);
      expect(_rows(tester).single.item.showsChevron, isFalse);

      await pressMenu(tester);
      await open(tester, 1);
      expect(_title(tester), 'Podcasts');
      expect(_titles(tester), <String>[SpotifyMenus.logInTitle]);
      expect(library.pagesLoaded, isEmpty);
    });

    testWidgets('logging in from Music shows the library in place', (
      WidgetTester tester,
    ) async {
      await start(tester, loggedIn: false);
      await open(tester, 0);

      await pressCenter(tester);

      expect(auth.logInCalls, 1);
      expect(_title(tester), 'Music');
      expect(
        _titles(tester),
        MenuTree.musicItems.map((ListItem item) => item.title),
      );
      expect(_selected(tester), 0);
    });

    testWidgets('a failed login shows its message below the row', (
      WidgetTester tester,
    ) async {
      await start(tester, loggedIn: false);
      auth.logInError = const SpotifyLoginCancelled();
      await open(tester, 1);

      await pressCenter(tester);

      expect(_titles(tester), <String>[SpotifyMenus.logInTitle]);
      expect(_status(tester), 'Login was cancelled.');

      // Trying again clears it.
      await pressCenter(tester);
      expect(_status(tester), isNull);
      expect(_titles(tester), <String>['The Fixture Hour']);
    });
  });

  group('Music', () {
    testWidgets('Playlists list the songs of the user\'s own playlists', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, 0);
      await open(tester, 0);

      expect(_title(tester), 'Playlists');
      expect(_titles(tester), <String>[
        ..._smartTitles,
        'Road Trip',
        'Top Hits',
      ]);
      // Only the playlist whose songs Rotor can list is counted.
      expect(_details(tester), <String?>[..._noDetails, '2', null]);
      // The followed playlist plays instead of opening.
      expect(_rows(tester).map((ListRow row) => row.item.showsChevron), <bool>[
        ..._smartChevrons,
        true,
        false,
      ]);
      // It has a play marker in the chevron's place.
      expect(
        _rows(tester).map((ListRow row) => row.item.startsPlayback),
        <bool>[..._smartChevrons.map((_) => false), false, true],
      );

      await open(tester, _firstPlaylist);
      expect(_title(tester), 'Road Trip');
      expect(_titles(tester), <String>[
        ShuffleList.title,
        'Highway',
        'Exit 12',
      ]);
      expect(_details(tester), <String?>[null, 'Driver', 'Ramp']);
    });

    testWidgets('a followed playlist plays as a whole without a request', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, 0);
      await open(tester, 0);

      await open(tester, _firstPlaylist + 1);

      // It opens Now Playing once it starts.
      expect(_title(tester), 'Now Playing');
      expect(playback.requests, <PlayRequest>[
        const PlayRequest.context('spotify:playlist:followed'),
      ]);
      expect(library.pagesLoaded['playlistTracks'], isNull);
    });

    testWidgets('without the profile, a 403 shows the same message', (
      WidgetTester tester,
    ) async {
      await start(tester, loadProfile: () async => throw Exception('offline'));
      library.errors['playlistTracks'] = const SpotifyPlaylistNotReadable();
      await open(tester, 0);
      await open(tester, 0);
      // Without the profile, nothing is counted.
      expect(_details(tester), <String?>[..._noDetails, null, null]);

      await open(tester, _firstPlaylist + 1);

      expect(_status(tester), unreadablePlaylistMessage);
      // It won't be shared by trying again, so nothing offers that.
      expect(find.text(ListScreen.retryHint), findsNothing);
    });

    testWidgets('Artists list albums with their year, then songs', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, 0);
      await open(tester, 2);
      expect(_titles(tester), <String>['The Fakes']);

      await open(tester, 0);
      expect(_title(tester), 'The Fakes');
      await open(tester, 2);
      expect(_title(tester), SpotifyMenus.allAlbumsTitle);
      expect(_titles(tester), <String>['Stubs']);
      expect(_details(tester), <String?>['2019']);

      await open(tester, 0);
      expect(_title(tester), 'Stubs');
      expect(_titles(tester), <String>['Mocked']);
    });

    testWidgets('Albums list saved albums with their artist, then songs', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, 0);
      await open(tester, 3);
      expect(_titles(tester), <String>['Stubs']);
      expect(_details(tester), <String?>['The Fakes']);

      await open(tester, 0);
      expect(_titles(tester), <String>['Mocked']);
      // A song by the album's artist shows its length instead.
      expect(_details(tester), <String?>['3:00']);
    });

    testWidgets('an album shows a song by other artists with its artists', (
      WidgetTester tester,
    ) async {
      final FakeSpotifyLibrary compilation = FakeSpotifyLibrary(
        savedAlbumList: <SpotifyAlbum>[_album],
        albumTrackLists: <String, List<SpotifyTrack>>{
          'alb1': <SpotifyTrack>[
            fakeTrack('Mocked', artist: 'The Fakes'),
            fakeTrack('Guest Spot', artist: 'Someone Else'),
            SpotifyTrack(
              id: 'feat',
              uri: 'spotify:track:feat',
              name: 'Duet',
              duration: const Duration(minutes: 4, seconds: 5),
              artists: <SpotifyArtist>[
                _artist,
                SpotifyArtist(
                  id: 'guest',
                  uri: 'spotify:artist:guest',
                  name: 'A Guest',
                ),
              ],
            ),
            SpotifyTrack(
              id: 'unknown',
              uri: 'spotify:track:unknown',
              name: 'No Length',
              duration: Duration.zero,
              artists: <SpotifyArtist>[_artist],
            ),
            SpotifyTrack(
              id: 'long',
              uri: 'spotify:track:long',
              name: 'Epic',
              duration: const Duration(hours: 1, minutes: 2, seconds: 3),
              artists: <SpotifyArtist>[_artist],
            ),
          ],
        },
      );
      await start(tester, withLibrary: compilation);
      await open(tester, 0);
      await open(tester, 3);
      await open(tester, 0);

      expect(_titles(tester), <String>[
        ShuffleList.title,
        'Mocked',
        'Guest Spot',
        'Duet',
        'No Length',
        'Epic',
      ]);
      expect(_details(tester), <String?>[
        null,
        '3:00',
        'Someone Else',
        'The Fakes, A Guest',
        // A missing length shows the artist rather than "0:00".
        'The Fakes',
        '1:02:03',
      ]);
      // Long names give way to the title, and a length never does.
      expect(_rows(tester).map((ListRow row) => row.item.titleFirst), <bool>[
        false,
        false,
        true,
        true,
        true,
        false,
      ]);
    });

    testWidgets('a saved album opens with the songs it came with', (
      WidgetTester tester,
    ) async {
      int laterPages = 0;
      final SpotifySavedAlbum saved = SpotifySavedAlbum(
        _album,
        firstTracks: SpotifyPage<SpotifyTrack>(
          items: <SpotifyTrack>[
            fakeTrack('One', artist: 'The Fakes').atPosition(0),
            fakeTrack('Two', artist: 'The Fakes').atPosition(1),
          ],
          total: 3,
          next: () async {
            laterPages++;
            return SpotifyPage<SpotifyTrack>(
              items: <SpotifyTrack>[
                fakeTrack('Three', artist: 'The Fakes').atPosition(2),
              ],
              total: 3,
            );
          },
        ),
      );
      final FakeSpotifyLibrary withEmbedded = FakeSpotifyLibrary(
        savedAlbumList: <SpotifyAlbum>[saved],
        albumTrackLists: <String, List<SpotifyTrack>>{
          'alb1': <SpotifyTrack>[fakeTrack('Requested')],
        },
      );
      await start(tester, withLibrary: withEmbedded);
      await open(tester, 0);
      await open(tester, 3);
      await open(tester, 0);
      expect(_title(tester), 'Stubs');
      // The first page came with the album; only the rest is asked for.
      expect(_titles(tester), <String>[
        ShuffleList.title,
        'One',
        'Two',
        'Three',
      ]);
      expect(library.calls['albumTracks'], isNull);
      expect(laterPages, 1);

      await turnWheel(tester, 1);
      await pressCenter(tester);
      expect(
        playback.requests.single,
        const PlayRequest.inContext(
          contextUri: 'spotify:album:alb1',
          trackUri: 'spotify:track:Two',
          index: 1,
          trackName: 'Two',
        ),
      );
    });

    testWidgets('a saved album with all its songs asks for none', (
      WidgetTester tester,
    ) async {
      final SpotifySavedAlbum saved = SpotifySavedAlbum(
        _album,
        firstTracks: SpotifyPage<SpotifyTrack>(
          items: <SpotifyTrack>[fakeTrack('Only').atPosition(0)],
          total: 1,
        ),
      );
      await start(
        tester,
        withLibrary: FakeSpotifyLibrary(savedAlbumList: <SpotifyAlbum>[saved]),
      );
      await open(tester, 0);
      await open(tester, 3);
      await open(tester, 0);
      expect(_titles(tester), <String>['Only']);
      expect(_status(tester), isNull);
      expect(library.calls['albumTracks'], isNull);
    });

    testWidgets('Songs are A–Z and Liked Songs in Spotify\'s order', (
      WidgetTester tester,
    ) async {
      await start(tester, withLibrary: _library(pageSize: 1));
      await open(tester, 0);
      await open(tester, 4);
      expect(_title(tester), 'Songs');
      expect(_titles(tester), <String>['apple', 'Mango', 'Zebra']);
      expect(_details(tester), <String?>['Ann', 'Max', 'Zed']);
      expect(library.pagesLoaded['savedTracks'], 3);

      await pressMenu(tester);
      await open(tester, 5);
      expect(_title(tester), 'Liked Songs');
      expect(_titles(tester), <String>['Zebra', 'apple', 'Mango']);
      // The same list, already loaded.
      expect(library.pagesLoaded['savedTracks'], 3);
    });

    testWidgets('Songs follow the order chosen in Settings, while open', (
      WidgetTester tester,
    ) async {
      final RotorSettings settings = RotorSettings.inMemory();
      await start(
        tester,
        withLibrary: _library(pageSize: 1),
        settings: settings,
      );
      await open(tester, 0);
      await open(tester, 4);
      expect(_titles(tester), <String>['apple', 'Mango', 'Zebra']);

      settings.setSort(SortedList.songs, LibrarySort.dateAdded);
      await tester.pumpAndSettle();
      expect(_title(tester), 'Songs');
      expect(_titles(tester), <String>['Zebra', 'apple', 'Mango']);

      settings.setSort(SortedList.songs, LibrarySort.artist);
      await tester.pumpAndSettle();
      // By artist: Ann, Max, Zed.
      expect(_titles(tester), <String>['apple', 'Mango', 'Zebra']);
      expect(_details(tester), <String?>['Ann', 'Max', 'Zed']);
      // The list loaded once, whatever the order.
      expect(library.pagesLoaded['savedTracks'], 3);
    });

    testWidgets('a new order starts the open list at its first row', (
      WidgetTester tester,
    ) async {
      final RotorSettings settings = RotorSettings.inMemory();
      await start(
        tester,
        settings: settings,
        withLibrary: FakeSpotifyLibrary(
          savedTrackList: <SpotifyTrack>[
            for (int i = 39; i >= 0; i--)
              fakeTrack('Song ${i.toString().padLeft(2, '0')}'),
          ],
        ),
      );
      await open(tester, 0);
      await open(tester, 4);
      expect(_titles(tester).first, 'Song 00');
      await turnWheel(tester, 30);
      final int selected = _selected(tester);
      expect(selected, greaterThan(20));
      double offset() => tester
          .widget<ListView>(find.byKey(ListScreen.rowsKey))
          .controller!
          .offset;
      expect(offset(), greaterThan(0));

      settings.setSort(SortedList.songs, LibrarySort.dateAdded);
      await tester.pumpAndSettle();

      expect(_titles(tester).first, 'Song 39');
      expect(_selected(tester), 0);
      expect(offset(), 0);

      // Another list's order leaves this one where it is.
      await turnWheel(tester, 1);
      expect(_selected(tester), 1);
      settings.setSort(SortedList.albums, LibrarySort.title);
      await tester.pumpAndSettle();
      expect(_selected(tester), 1);
    });

    testWidgets('Albums follow the order chosen in Settings', (
      WidgetTester tester,
    ) async {
      SpotifyAlbum album(String name, String artist, String? released) =>
          SpotifyAlbum(
            id: name,
            uri: 'spotify:album:$name',
            name: name,
            artists: <SpotifyArtist>[
              SpotifyArtist(
                id: artist,
                uri: 'spotify:artist:$artist',
                name: artist,
              ),
            ],
            releaseDate: released,
          );
      final RotorSettings settings = RotorSettings.inMemory();
      await start(
        tester,
        settings: settings,
        withLibrary: FakeSpotifyLibrary(
          savedAlbumList: <SpotifyAlbum>[
            album('Kid A', 'Radiohead', '2000-10-02'),
            album('Abbey Road', 'The Beatles', '1969-09-26'),
            album('Undated', 'ABBA', null),
          ],
        ),
      );
      await open(tester, 0);
      await open(tester, 3);
      // Date Added: Spotify's order.
      expect(_titles(tester), <String>['Kid A', 'Abbey Road', 'Undated']);

      settings.setSort(SortedList.albums, LibrarySort.releaseDate);
      await tester.pumpAndSettle();
      expect(_titles(tester), <String>['Kid A', 'Abbey Road', 'Undated']);

      settings.setSort(SortedList.albums, LibrarySort.title);
      await tester.pumpAndSettle();
      expect(_titles(tester), <String>['Abbey Road', 'Kid A', 'Undated']);

      settings.setSort(SortedList.albums, LibrarySort.artist);
      await tester.pumpAndSettle();
      expect(_titles(tester), <String>['Undated', 'Abbey Road', 'Kid A']);
    });

    testWidgets('Podcasts follow the order chosen in Settings', (
      WidgetTester tester,
    ) async {
      final RotorSettings settings = RotorSettings.inMemory()
        ..setSort(SortedList.podcasts, LibrarySort.publisher);
      await start(
        tester,
        settings: settings,
        withLibrary: FakeSpotifyLibrary(
          showList: <SpotifyShow>[
            SpotifyShow(
              id: 'a',
              uri: 'spotify:show:a',
              name: 'Alpha',
              publisher: 'Zed Media',
            ),
            SpotifyShow(
              id: 'b',
              uri: 'spotify:show:b',
              name: 'Beta',
              publisher: 'The Ann Network',
            ),
          ],
        ),
      );
      await open(tester, 1);
      expect(_titles(tester), <String>['Beta', 'Alpha']);

      settings.setSort(SortedList.podcasts, LibrarySort.title);
      await tester.pumpAndSettle();
      expect(_titles(tester), <String>['Alpha', 'Beta']);
    });

    testWidgets('going back and forth doesn\'t load a list again', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, 0);
      await open(tester, 0);
      await open(tester, _firstPlaylist);
      await pressMenu(tester);
      await pressMenu(tester);
      await open(tester, 0);
      await open(tester, _firstPlaylist);

      expect(_titles(tester), <String>[
        ShuffleList.title,
        'Highway',
        'Exit 12',
      ]);
      expect(library.pagesLoaded['playlists'], 1);
      expect(library.pagesLoaded['playlistTracks'], 1);
    });

    testWidgets('a playlist song plays the playlist from that song', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, 0);
      await open(tester, 0);
      await open(tester, _firstPlaylist);
      final int ticks = haptics.ticks;

      await open(tester, 2);

      // Now Playing opens over the songs once it starts.
      expect(_title(tester), 'Now Playing');
      expect(haptics.ticks, ticks + 1);
      expect(find.byType(ListScreen, skipOffstage: false), findsNWidgets(4));
      expect(playback.requests, <PlayRequest>[
        const PlayRequest.inContext(
          contextUri: 'spotify:playlist:own',
          trackUri: 'spotify:track:Exit 12',
          index: 1,
          trackName: 'Exit 12',
        ),
      ]);
    });

    testWidgets('an album song plays the album from that song', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, 0);
      await open(tester, 3);
      await open(tester, 0);

      await pressCenter(tester);

      expect(playback.requests, <PlayRequest>[
        const PlayRequest.inContext(
          contextUri: 'spotify:album:alb1',
          trackUri: 'spotify:track:Mocked',
          index: 0,
          trackName: 'Mocked',
        ),
      ]);
    });

    testWidgets('Liked Songs and Songs play Liked Songs from the song', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, 0);
      await open(tester, 5);
      await open(tester, 2);
      // Back from Now Playing, then to Music.
      await pressMenu(tester);
      await pressMenu(tester);
      // Songs is A–Z, so 'Mango' is its second row, but third in Liked Songs.
      await open(tester, 4);
      await open(tester, 1);

      const PlayRequest mango = PlayRequest.inContext(
        contextUri: 'spotify:user:me:collection',
        trackUri: 'spotify:track:Mango',
        index: 2,
        trackName: 'Mango',
        alternativeContextUri: 'spotify:collection:tracks',
        // The last liked song: the queue is the songs before it.
        queueUris: <String>[
          'spotify:track:Zebra',
          'spotify:track:apple',
          'spotify:track:Mango',
        ],
        queueIndex: 2,
      );
      expect(playback.requests, <PlayRequest>[mango, mango]);
    });

    testWidgets('a liked song in the middle queues the songs around it', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, 0);
      await open(tester, 5);
      await open(tester, 1);

      expect(playback.requests, <PlayRequest>[
        const PlayRequest.inContext(
          contextUri: 'spotify:user:me:collection',
          trackUri: 'spotify:track:apple',
          index: 1,
          trackName: 'apple',
          alternativeContextUri: 'spotify:collection:tracks',
          queueUris: <String>[
            'spotify:track:Zebra',
            'spotify:track:apple',
            'spotify:track:Mango',
          ],
          queueIndex: 1,
        ),
      ]);
    });

    testWidgets('without the profile, a liked song plays the collection', (
      WidgetTester tester,
    ) async {
      await start(tester, loadProfile: () async => throw Exception('offline'));
      await open(tester, 0);
      await open(tester, 5);

      await pressCenter(tester);

      expect(playback.requests, <PlayRequest>[
        const PlayRequest.inContext(
          contextUri: 'spotify:collection:tracks',
          trackUri: 'spotify:track:Zebra',
          index: 0,
          trackName: 'Zebra',
          queueUris: <String>[
            'spotify:track:Zebra',
            'spotify:track:apple',
            'spotify:track:Mango',
          ],
        ),
      ]);
    });

    testWidgets('an episode plays on its own, from where it was left', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, 1);
      await open(tester, 0);

      await open(tester, 0);

      expect(playback.requests, <PlayRequest>[
        const PlayRequest.track(
          'spotify:episode:Episode 4',
          resumeAt: Duration(minutes: 33, seconds: 30),
        ),
      ]);
    });

    testWidgets('a played or new episode plays from the start', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, 1);
      await open(tester, 0);

      await open(tester, 1);
      await pressMenu(tester);
      await open(tester, 2);

      expect(playback.requests, <PlayRequest>[
        const PlayRequest.track('spotify:episode:Episode 3'),
        const PlayRequest.track('spotify:episode:Episode 2'),
      ]);
    });

    testWidgets(
      'an episode in a playlist plays the playlist from it, resumed',
      (WidgetTester tester) async {
        final SpotifyTrack episode = _episodes().first;
        await start(
          tester,
          withLibrary: FakeSpotifyLibrary(
            playlistList: <SpotifyPlaylist>[_own],
            playlistItems: <String, List<SpotifyTrack>>{
              'own': <SpotifyTrack>[episode],
            },
          ),
        );
        await open(tester, 0);
        await open(tester, 0);
        await open(tester, _firstPlaylist);

        await open(tester, 0);

        expect(playback.requests, <PlayRequest>[
          PlayRequest.inContext(
            contextUri: _own.uri,
            trackUri: episode.uri,
            index: 0,
            trackName: episode.name,
            resumeAt: const Duration(minutes: 33, seconds: 30),
          ),
        ]);
      },
    );

    testWidgets('without playback, selecting a song does nothing', (
      WidgetTester tester,
    ) async {
      usePhone(tester, iPhone17Pro);
      await tester.pumpWidget(
        RotorApp(
          haptics: FakeHaptics(),
          spotify: fakeSpotify(library: _library()),
        ),
      );
      await tester.pumpAndSettle();
      await open(tester, 0);
      await open(tester, 5);

      await pressCenter(tester);

      expect(_title(tester), 'Liked Songs');
      expect(find.byType(ListScreen, skipOffstage: false), findsNWidgets(3));
    });

    testWidgets('long lists load a page at a time as they scroll', (
      WidgetTester tester,
    ) async {
      await start(
        tester,
        withLibrary: FakeSpotifyLibrary(
          savedTrackList: <SpotifyTrack>[
            for (int i = 1; i <= 200; i++) fakeTrack('Song $i'),
          ],
          pageSize: 20,
        ),
      );
      await open(tester, 0);
      await open(tester, 5);
      final int first = library.pagesLoaded['savedTracks']!;
      expect(first, lessThan(4));

      await turnWheel(tester, 60);
      expect(_selected(tester), 60);
      expect(library.pagesLoaded['savedTracks'], greaterThan(first));
      expect(library.pagesLoaded['savedTracks'], lessThan(10));
    });

    testWidgets('a load error shows its message', (WidgetTester tester) async {
      await start(tester);
      library.errors['savedAlbums'] = const SpotifyApiUnreachable(
        'Could not reach Spotify.',
      );
      await open(tester, 0);
      await open(tester, 3);

      expect(_status(tester), 'Could not reach Spotify.');
    });

    testWidgets('a failed list behind the login retries after the gap too', (
      WidgetTester tester,
    ) async {
      DateTime now = DateTime(2026, 11, 30, 9);
      usePhone(tester, iPhone17Pro);
      library = _library();
      library.errors['savedShows'] = const SpotifyApiUnreachable(
        'Could not reach Spotify.',
      );
      await tester.pumpWidget(
        RotorApp(
          haptics: FakeHaptics(),
          spotify: fakeSpotify(library: library, clock: () => now),
        ),
      );
      await tester.pumpAndSettle();
      await open(tester, 1);
      expect(_status(tester), 'Could not reach Spotify.');

      // Within the gap: ignored.
      await turnWheel(tester, 1);
      expect(library.calls['savedShows'], 1);

      library.errors.clear();
      now = now.add(const Duration(seconds: 3));
      await turnWheel(tester, 2);
      expect(library.calls['savedShows'], 2);
      expect(_titles(tester), <String>['The Fixture Hour']);
    });

    testWidgets('leaving Songs stops loading its pages', (
      WidgetTester tester,
    ) async {
      final FakeSpotifyLibrary big = FakeSpotifyLibrary(
        savedTrackList: <SpotifyTrack>[
          for (int i = 1; i <= 500; i++) fakeTrack('Song $i'),
        ],
        pageSize: 10,
      );
      await start(tester, withLibrary: big);
      await open(tester, 0);
      await turnWheel(tester, 4);
      big.gate = Completer<void>();
      await pressCenter(tester);
      expect(_title(tester), 'Songs');

      // MENU while the first page is on its way.
      await pressMenu(tester);
      big.gate!.complete();
      big.gate = null;
      await tester.pumpAndSettle();

      expect(_title(tester), 'Music');
      expect(big.pagesLoaded['savedTracks'], 1);
    });

    testWidgets('turning past a failed list retries at most every 2 s', (
      WidgetTester tester,
    ) async {
      DateTime now = DateTime(2026, 11, 30, 9);
      usePhone(tester, iPhone17Pro);
      library = _library();
      library.errors['savedTracks'] = const SpotifyApiUnreachable(
        'Could not reach Spotify.',
      );
      await tester.pumpWidget(
        RotorApp(
          haptics: FakeHaptics(),
          spotify: fakeSpotify(library: library, clock: () => now),
        ),
      );
      await tester.pumpAndSettle();
      await open(tester, 0);
      await open(tester, 5);
      expect(_status(tester), 'Could not reach Spotify.');
      expect(library.calls['savedTracks'], 1);

      // A full turn moments later: no requests.
      await turnWheel(tester, 24);
      expect(library.calls['savedTracks'], 1);
      expect(_status(tester), 'Could not reach Spotify.');

      // Two seconds after the failure, the next turn retries.
      library.errors.clear();
      now = now.add(const Duration(seconds: 2));
      await turnWheel(tester, 1);
      expect(library.calls['savedTracks'], 2);
      expect(_titles(tester), <String>['Zebra', 'apple', 'Mango']);
    });

    testWidgets('the center button retries a failed list, after the gap', (
      WidgetTester tester,
    ) async {
      DateTime now = DateTime(2026, 11, 30, 9);
      usePhone(tester, iPhone17Pro);
      library = _library();
      library.errors['savedTracks'] = const SpotifyApiUnreachable(
        'Could not reach Spotify.',
      );
      await tester.pumpWidget(
        RotorApp(
          haptics: FakeHaptics(),
          spotify: fakeSpotify(library: library, clock: () => now),
        ),
      );
      await tester.pumpAndSettle();
      await open(tester, 0);
      await open(tester, 5);
      expect(find.text(ListScreen.retryHint), findsOneWidget);

      library.errors.clear();
      await pressCenter(tester);
      await tester.pump(RetryOffer.briefly);
      expect(library.calls['savedTracks'], 1);

      now = now.add(const Duration(seconds: 2));
      await pressCenter(tester);
      expect(library.calls['savedTracks'], 2);
      expect(_titles(tester), <String>['Zebra', 'apple', 'Mango']);
    });

    testWidgets('a session that ended switches the menus to logged out', (
      WidgetTester tester,
    ) async {
      await start(tester);
      library.errors['followedArtists'] = const SpotifySessionExpired();
      await open(tester, 0);
      auth.loggedIn = false;
      await open(tester, 2);

      expect(_status(tester), const SpotifySessionExpired().message);
      await pressMenu(tester);
      expect(_title(tester), 'Music');
      expect(_titles(tester), <String>[SpotifyMenus.logInTitle]);
    });
  });

  testWidgets('a login in progress shows Loading… under the row', (
    WidgetTester tester,
  ) async {
    final _SlowAuth slow = _SlowAuth();
    usePhone(tester, iPhone17Pro);
    await tester.pumpWidget(
      RotorApp(
        haptics: FakeHaptics(),
        spotify: fakeSpotify(auth: slow, library: _library()),
      ),
    );
    await tester.pumpAndSettle();
    await pressCenter(tester);

    await pressCenter(tester);
    expect(_titles(tester), <String>[SpotifyMenus.logInTitle]);
    expect(_status(tester), ListScreen.loadingMessage);
    // Pressing again while it runs starts nothing more.
    await pressCenter(tester);

    slow.done.complete();
    await tester.pumpAndSettle();
    expect(slow.logInCalls, 1);
    expect(_titles(tester), MenuTree.musicItems.map((ListItem i) => i.title));
  });

  testWidgets('playlist counts appear once the profile loads', (
    WidgetTester tester,
  ) async {
    final Completer<SpotifyProfile> profile = Completer<SpotifyProfile>();
    await start(tester, loadProfile: () => profile.future);
    await open(tester, 0);
    await open(tester, 0);
    expect(_details(tester), <String?>[..._noDetails, null, null]);

    profile.complete(fakeProfile);
    await tester.pumpAndSettle();

    expect(_details(tester), <String?>[..._noDetails, '2', null]);
    // And the followed playlist now plays without a request.
    await open(tester, _firstPlaylist + 1);
    expect(_title(tester), 'Now Playing');
    expect(playback.requests, <PlayRequest>[
      const PlayRequest.context('spotify:playlist:followed'),
    ]);
    expect(library.calls['playlistTracks'], isNull);
  });

  testWidgets('a list that finishes loading after a logout isn\'t kept', (
    WidgetTester tester,
  ) async {
    usePhone(tester, iPhone17Pro);
    library = _library()..gate = Completer<void>();
    final RotorSpotify spotify = fakeSpotify(library: library);
    await tester.pumpWidget(RotorApp(haptics: FakeHaptics(), spotify: spotify));
    await tester.pump();
    await pressCenter(tester);
    await turnWheel(tester, 3);
    await pressCenter(tester);
    expect(_title(tester), 'Albums');
    final CachedList<SpotifyAlbum> old = spotify.savedAlbums;

    await spotify.account.logOut();
    await tester.pump();
    // The screen still open says the login ended instead of loading.
    expect(_status(tester), const SpotifyNotLoggedIn().message);
    library.gate!.complete();
    library.gate = null;
    await tester.pumpAndSettle();

    expect(old.items, isEmpty);
    expect(old.isCancelled, isTrue);
    expect(_status(tester), const SpotifyNotLoggedIn().message);
    // A new login loads its own list.
    await spotify.account.logIn();
    expect(spotify.savedAlbums, isNot(same(old)));
  });

  testWidgets('Podcasts list saved shows, then episodes and how far in', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await open(tester, 1);
    expect(_titles(tester), <String>['The Fixture Hour']);

    await open(tester, 0);
    expect(_title(tester), 'The Fixture Hour');
    expect(_titles(tester), <String>[
      'Episode 4',
      'Episode 3',
      'Episode 2',
      'Episode 1',
    ]);
    expect(_details(tester), <String?>[
      '12 min left',
      'Played',
      '45:30',
      '1 hr 1 min left',
    ]);
  });

  testWidgets('a show\'s episodes load again each time it opens', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await open(tester, 1);
    await open(tester, 0);
    expect(library.calls['showEpisodes'], 1);

    await pressMenu(tester);
    await open(tester, 0);

    expect(library.calls['showEpisodes'], 2);
  });

  test('an episode\'s detail shows how far the user got', () {
    SpotifyTrack episode(Duration duration, SpotifyResumePoint? resume) =>
        _episode('E', duration, resume: resume);
    const Duration hour = Duration(hours: 1);
    expect(SpotifyMenus.episodeDetail(episode(hour, null)), '1:00:00');
    expect(
      SpotifyMenus.episodeDetail(
        episode(
          hour,
          const SpotifyResumePoint(fullyPlayed: true, position: Duration.zero),
        ),
      ),
      'Played',
    );
    expect(
      SpotifyMenus.episodeDetail(
        episode(
          hour,
          const SpotifyResumePoint(
            fullyPlayed: false,
            position: Duration(minutes: 59, seconds: 50),
          ),
        ),
      ),
      '1 min left',
    );
    expect(SpotifyMenus.timeLeft(const Duration(minutes: 12)), '12 min left');
    expect(
      SpotifyMenus.timeLeft(const Duration(minutes: 11, seconds: 1)),
      '12 min left',
    );
    expect(SpotifyMenus.timeLeft(hour), '1 hr left');
    expect(
      SpotifyMenus.timeLeft(const Duration(hours: 2, minutes: 5)),
      '2 hr 5 min left',
    );
    // Past the end, as Spotify may report, still shows a minute.
    expect(SpotifyMenus.timeLeft(const Duration(seconds: -4)), '1 min left');
  });

  group('Settings → Spotify', () {
    // After the toggles.
    final int spotifyRow = MenuTree.settings.items!
        .where((ListItem item) => !item.hidden)
        .toList()
        .indexWhere((ListItem item) => item.title == 'Spotify');

    testWidgets('shows the account and logs out and in', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, 4);
      expect(_title(tester), 'Settings');
      expect(_titles(tester), <String>[
        'About',
        'Haptics',
        'Click Sound',
        'Large Text',
        'Backlight',
        'Background Updates',
        'Sorting',
        'Podcasts',
        'Similar Songs',
        'Engraving',
        'Speakers',
        'Spotify',
      ]);

      await open(tester, spotifyRow);
      expect(_titles(tester), <String>['Test Listener', 'Log Out']);
      expect(_rows(tester).first.item.showsChevron, isFalse);
      // Log Out opens a screen that asks first.
      expect(_rows(tester).last.item.showsChevron, isTrue);

      await open(tester, 1);
      expect(_title(tester), 'Log Out?');
      await open(tester, 1);
      expect(auth.logOutCalls, 1);
      expect(_title(tester), 'Spotify');
      expect(_titles(tester), <String>['Log In']);

      await open(tester, 0);
      expect(auth.logInCalls, 1);
      expect(_titles(tester), <String>['Test Listener', 'Log Out']);
    });

    testWidgets('Log Out asks first, with Cancel highlighted', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, 4);
      await open(tester, spotifyRow);
      await open(tester, 1);

      expect(_title(tester), 'Log Out?');
      expect(_titles(tester), <String>['Cancel', 'Log Out']);
      expect(_selected(tester), 0);
      expect(
        _rows(tester).map((ListRow row) => row.item.showsChevron),
        everyElement(isFalse),
      );

      // Cancel goes back without logging out.
      await pressCenter(tester);
      expect(_title(tester), 'Spotify');
      expect(_titles(tester), <String>['Test Listener', 'Log Out']);
      expect(auth.logOutCalls, 0);

      // So does MENU.
      await pressCenter(tester);
      expect(_title(tester), 'Log Out?');
      await pressMenu(tester);
      expect(_title(tester), 'Spotify');
      expect(_titles(tester), <String>['Test Listener', 'Log Out']);
      expect(auth.logOutCalls, 0);
    });

    testWidgets('holding MENU on Log Out? logs nothing out', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, 4);
      await open(tester, spotifyRow);
      await open(tester, 1);
      expect(_title(tester), 'Log Out?');
      await turnWheel(tester, 1);

      await holdMenu(tester);

      expect(_title(tester), 'Rotor');
      expect(auth.logOutCalls, 0);
    });

    testWidgets('Log Out does nothing while a logout runs', (
      WidgetTester tester,
    ) async {
      await start(tester);
      auth.logOutGate = Completer<void>();
      await open(tester, 4);
      await open(tester, spotifyRow);
      await open(tester, 1);
      await open(tester, 1);
      expect(_title(tester), 'Spotify');
      expect(auth.logOutCalls, 1);

      // Pressing Log Out again while it runs doesn't ask again.
      expect(_titles(tester), <String>['Test Listener', 'Log Out']);
      await pressCenter(tester);
      expect(_title(tester), 'Spotify');
      expect(auth.logOutCalls, 1);

      auth.logOutGate!.complete();
      await tester.pumpAndSettle();
      expect(_titles(tester), <String>['Log In']);
      expect(auth.logOutCalls, 1);
    });

    testWidgets('logging out empties the cache', (WidgetTester tester) async {
      await start(tester);
      await open(tester, 0);
      await open(tester, 0);
      expect(library.pagesLoaded['playlists'], 1);
      await pressMenu(tester);
      await pressMenu(tester);

      await open(tester, 4);
      await open(tester, spotifyRow);
      // Log Out, and confirm.
      await open(tester, 1);
      await open(tester, 1);
      await open(tester, 0);
      await pressMenu(tester);
      await pressMenu(tester);

      await open(tester, 0);
      await open(tester, 0);
      expect(library.pagesLoaded['playlists'], 2);
    });
  });

  testWidgets('without Spotify, the menus act as logged out', (
    WidgetTester tester,
  ) async {
    usePhone(tester, iPhone17Pro);
    await tester.pumpWidget(RotorApp(haptics: FakeHaptics()));
    await pressCenter(tester);

    expect(_titles(tester), <String>[SpotifyMenus.logInTitle]);
    await pressCenter(tester);
    expect(_title(tester), 'Music');
    expect(tester.takeException(), isNull);
  });

  group('golden', () {
    useThresholdGoldenComparator();

    Future<void> startGolden(
      WidgetTester tester,
      Phone phone, {
      bool loggedIn = true,
      FakeSpotifyLibrary? withLibrary,
      Future<SpotifyProfile> Function()? loadProfile,
    }) async {
      usePhone(tester, phone, devicePixelRatio: 2);
      await tester.pumpWidget(
        RotorApp(
          haptics: FakeHaptics(),
          spotify: fakeSpotify(
            auth: FakeSpotifyAuth(loggedIn: loggedIn),
            library: withLibrary ?? _library(),
            loadProfile: loadProfile,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'Classic Music menu logged out on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await startGolden(tester, iPhone17Pro, loggedIn: false);
        await pressCenter(tester);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile(
            'goldens/music_logged_out_iphone_17_pro_402x874.png',
          ),
        );
      },
    );

    testWidgets(
      'Classic Liked Songs with artists on a small phone',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await startGolden(
          tester,
          smallPhone,
          withLibrary: FakeSpotifyLibrary(
            savedTrackList: <SpotifyTrack>[
              fakeTrack('Highway', artist: 'Driver'),
              fakeTrack(
                'A Song With a Rather Long Title',
                artist: 'Somebody, Somebody Else and Their Orchestra',
              ),
              fakeTrack('Exit 12', artist: 'Ramp'),
              for (int i = 1; i <= 20; i++)
                fakeTrack('Track $i', artist: 'Artist $i'),
            ],
          ),
        );
        await pressCenter(tester);
        await turnWheel(tester, 5);
        await pressCenter(tester);
        await turnWheel(tester, 1);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/liked_songs_small_375x667.png'),
        );
      },
    );

    testWidgets(
      'Classic podcast episodes with how far in on a small phone',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await startGolden(
          tester,
          smallPhone,
          withLibrary: FakeSpotifyLibrary(
            showList: <SpotifyShow>[_show],
            showEpisodeLists: <String, List<SpotifyTrack>>{
              'show1': <SpotifyTrack>[
                ..._episodes(),
                _episode(
                  'Episode 0: A Pilot With a Rather Long Title',
                  const Duration(hours: 2, minutes: 58),
                  resume: const SpotifyResumePoint(
                    fullyPlayed: false,
                    position: Duration(minutes: 1),
                  ),
                ),
              ],
            },
          ),
        );
        await turnWheel(tester, 1);
        await pressCenter(tester);
        await pressCenter(tester);
        await turnWheel(tester, 4);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/podcast_episodes_small_375x667.png'),
        );
      },
    );

    testWidgets(
      'Classic unreadable playlist message on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        // Without the profile, Rotor opens the followed playlist, and
        // Spotify answers 403.
        final FakeSpotifyLibrary library = _library();
        library.errors['playlistTracks'] = const SpotifyPlaylistNotReadable();
        await startGolden(
          tester,
          iPhone17Pro,
          withLibrary: library,
          loadProfile: () async => throw Exception('offline'),
        );
        await pressCenter(tester);
        await pressCenter(tester);
        await turnWheel(tester, _firstPlaylist + 1);
        await pressCenter(tester);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile(
            'goldens/followed_playlist_iphone_17_pro_402x874.png',
          ),
        );
      },
    );
  });

  test('playFrom marks a track that is in the loaded list more than once', () {
    SpotifyTrack track(String uri, int position) => SpotifyTrack(
      id: uri,
      uri: uri,
      name: uri,
      duration: const Duration(minutes: 3),
      position: position,
    );
    final List<SpotifyTrack> loaded = <SpotifyTrack>[
      track('spotify:track:a', 0),
      track('spotify:track:b', 1),
      track('spotify:track:a', 2),
    ];

    PlayInContext from(SpotifyTrack selected) =>
        SpotifyMenus.playFrom('spotify:playlist:p', selected, loaded: loaded)
            as PlayInContext;

    expect(from(loaded[2]).trackRepeats, isTrue);
    expect(from(loaded[2]).index, 2);
    expect(from(loaded[1]).trackRepeats, isFalse);
  });

  test('playFrom with a queue lists the songs around the track', () {
    SpotifyTrack track(String uri, int position) => SpotifyTrack(
      id: uri,
      uri: uri,
      name: uri,
      duration: const Duration(minutes: 3),
      position: position,
    );
    final List<SpotifyTrack> loaded = <SpotifyTrack>[
      for (int i = 0; i < SpotifyMenus.maxQueue + 20; i++)
        track(i == 3 ? 'spotify:local:x' : 'spotify:track:$i', i),
    ];

    PlayInContext from(SpotifyTrack selected, {bool withQueue = true}) =>
        SpotifyMenus.playFrom(
          'spotify:user:me:collection',
          selected,
          loaded: loaded,
          withQueue: withQueue,
        ) as PlayInContext;

    // Near the start: the songs before it, then the rest after it.
    final PlayInContext second = from(loaded[1]);
    expect(second.queueIndex, 1);
    expect(second.queueUris.take(4), <String>[
      'spotify:track:0',
      'spotify:track:1',
      'spotify:track:2',
      // A local file can't be queued by URI.
      'spotify:track:4',
    ]);
    expect(second.queueUris, hasLength(SpotifyMenus.maxQueue));

    // In the middle: up to maxQueueBefore before it.
    final PlayInContext middle = from(loaded[30]);
    expect(middle.queueIndex, SpotifyMenus.maxQueueBefore);
    expect(middle.queueUris.first, 'spotify:track:20');
    expect(middle.queueUris[middle.queueIndex], 'spotify:track:30');
    expect(middle.queueUris, hasLength(SpotifyMenus.maxQueue));

    // At the end: more before it, as nothing follows.
    final PlayInContext last = from(loaded.last);
    expect(last.queueUris, hasLength(SpotifyMenus.maxQueue));
    expect(last.queueIndex, SpotifyMenus.maxQueue - 1);
    expect(last.queueUris.last, loaded.last.uri);

    // A track that isn't in the list plays alone.
    final PlayInContext alone = from(track('spotify:track:other', 99));
    expect(alone.queueUris, <String>['spotify:track:other']);
    expect(alone.queueIndex, 0);

    expect(from(loaded[1], withQueue: false).queueUris, isEmpty);
  });
}

/// A [FakeSpotifyAuth] whose login waits for [done].
class _SlowAuth extends FakeSpotifyAuth {
  final Completer<void> done = Completer<void>();

  @override
  Future<void> logIn() async {
    logInCalls++;
    await done.future;
    loggedIn = true;
  }
}
