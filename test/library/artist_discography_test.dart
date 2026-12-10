import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/artist_songs.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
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

final SpotifyArtist _artist = SpotifyArtist(
  id: 'art1',
  uri: 'spotify:artist:art1',
  name: 'The Fakes',
);

final SpotifyArtist _other = SpotifyArtist(
  id: 'art2',
  uri: 'spotify:artist:art2',
  name: 'Somebody Else',
);

SpotifyAlbum _release(String id, String released, {SpotifyArtist? by}) =>
    SpotifyAlbum(
      id: id,
      uri: 'spotify:album:$id',
      name: id,
      artists: <SpotifyArtist>[by ?? _artist],
      releaseDate: released,
    );

List<SpotifyTrack> _songs(String album, int count) => <SpotifyTrack>[
  for (int i = 1; i <= count; i++) fakeTrack('$album $i', artist: 'The Fakes'),
];

/// The artist screen's rows, in order.
const List<String> _menu = <String>[
  SpotifyMenus.albumsInLibraryTitle,
  SpotifyMenus.allAlbumsTitle,
  SpotifyMenus.singlesTitle,
  SpotifyMenus.appearsOnTitle,
  SpotifyMenus.allSongsTitle,
];

FakeSpotifyLibrary _library({
  int pageSize = 50,
  List<SpotifyAlbum>? albums,
  List<SpotifyAlbum>? singles,
  Map<String, List<SpotifyTrack>>? tracks,
}) => FakeSpotifyLibrary(
  pageSize: pageSize,
  artistList: <SpotifyArtist>[_artist],
  savedAlbumList: <SpotifyAlbum>[
    _release('Older Saved', '2001-02-03'),
    _release('Not Theirs', '2024', by: _other),
    _release('Newer Saved', '2015-06'),
  ],
  artistAlbumLists: <String, List<SpotifyAlbum>>{
    'art1':
        albums ??
        <SpotifyAlbum>[
          _release('Second', '2022-01-01'),
          _release('First', '2018'),
        ],
  },
  artistSingleLists: <String, List<SpotifyAlbum>>{
    'art1': singles ?? <SpotifyAlbum>[_release('Single', '2020-07-07')],
  },
  artistAppearsOnLists: <String, List<SpotifyAlbum>>{
    'art1': <SpotifyAlbum>[
      _release('Guest Spot', '2021', by: _other),
      _release('Newer Guest Spot', '2023-03', by: _other),
    ],
  },
  albumTrackLists:
      tracks ??
      <String, List<SpotifyTrack>>{
        'Second': _songs('Second', 2),
        'Single': _songs('Single', 1),
        'First': _songs('First', 2),
      },
);

void main() {
  late FakeSpotifyLibrary library;
  late FakePlayback playback;

  Future<void> start(
    WidgetTester tester,
    FakeSpotifyLibrary withLibrary,
  ) async {
    usePhone(tester, iPhone17Pro);
    library = withLibrary;
    playback = FakePlayback();
    await tester.pumpWidget(
      RotorApp(
        haptics: FakeHaptics(),
        playback: playback,
        spotify: fakeSpotify(
          auth: FakeSpotifyAuth(loggedIn: true),
          library: library,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, int index) async {
    await turnWheel(tester, index - _selected(tester));
    await pressCenter(tester);
  }

  /// Opens Music → Artists → the artist.
  Future<void> openArtist(WidgetTester tester) async {
    await open(tester, 0);
    await open(tester, 1);
    await open(tester, 0);
  }

  testWidgets('an artist opens their saved albums first, then the groups', (
    WidgetTester tester,
  ) async {
    await start(tester, _library());
    await openArtist(tester);

    expect(_title(tester), 'The Fakes');
    expect(_titles(tester), _menu);
    // Nothing of theirs loads until a row opens.
    expect(library.calls.keys, <String>['followedArtists']);
  });

  testWidgets('Albums in Library lists their saved albums, newest first', (
    WidgetTester tester,
  ) async {
    await start(tester, _library());
    await openArtist(tester);

    await open(tester, 0);
    expect(_title(tester), SpotifyMenus.albumsInLibraryTitle);
    expect(_titles(tester), <String>['Newer Saved', 'Older Saved']);
    expect(_details(tester), <String?>['2015', '2001']);
    // Holding an album opens its library options, as elsewhere.
    expect(_rows(tester).first.item.onHold, isNotNull);
  });

  testWidgets('each group lists its releases, and an album its songs', (
    WidgetTester tester,
  ) async {
    await start(tester, _library());
    await openArtist(tester);

    await open(tester, 1);
    expect(_title(tester), SpotifyMenus.allAlbumsTitle);
    expect(_titles(tester), <String>['Second', 'First']);
    expect(_details(tester), <String?>['2022', '2018']);
    expect(_rows(tester).first.item.onHold, isNotNull);
    expect(library.calls.keys, <String>['followedArtists', 'artistAlbums']);

    await open(tester, 0);
    expect(_title(tester), 'Second');
    expect(_titles(tester), <String>['Second 1', 'Second 2']);

    await pressMenu(tester);
    await pressMenu(tester);
    await open(tester, 2);
    expect(_titles(tester), <String>['Single']);

    await pressMenu(tester);
    await open(tester, 3);
    // Spotify doesn't send these by date, so they're sorted.
    expect(_titles(tester), <String>['Newer Guest Spot', 'Guest Spot']);
    expect(library.calls['artistAppearsOn'], 1);
  });

  testWidgets('an empty group says so', (WidgetTester tester) async {
    await start(tester, _library(singles: <SpotifyAlbum>[]));
    await openArtist(tester);

    await open(tester, 2);
    expect(_titles(tester), isEmpty);
    expect(_status(tester), SpotifyMenus.noAlbumsMessage);
  });

  testWidgets('a group loads a page at a time as the list scrolls', (
    WidgetTester tester,
  ) async {
    await start(
      tester,
      _library(
        pageSize: 10,
        albums: <SpotifyAlbum>[
          for (int i = 0; i < 40; i++) _release('Album $i', '${2040 - i}'),
        ],
      ),
    );
    await openArtist(tester);
    await open(tester, 1);
    final int first = library.pagesLoaded['artistAlbums']!;
    expect(first, lessThan(4));

    await turnWheel(tester, 30);
    expect(library.pagesLoaded['artistAlbums'], greaterThan(first));
    expect(_rows(tester).last.item.title, startsWith('Album'));
  });

  testWidgets('a failed group shows the error and keeps the menu usable', (
    WidgetTester tester,
  ) async {
    final FakeSpotifyLibrary failing = _library();
    failing.errors['artistSingles'] = const SpotifyApiFailed(500);
    await start(tester, failing);
    await openArtist(tester);

    await open(tester, 2);
    expect(_titles(tester), isEmpty);
    expect(_status(tester), isNotNull);

    await pressMenu(tester);
    await open(tester, 1);
    expect(_titles(tester), <String>['Second', 'First']);
  });

  group('All Songs', () {
    testWidgets('goes album by album, newest first, in track order', (
      WidgetTester tester,
    ) async {
      await start(tester, _library());
      await openArtist(tester);

      await open(tester, 4);
      expect(_title(tester), SpotifyMenus.allSongsTitle);
      expect(_titles(tester), <String>[
        'Second 1',
        'Second 2',
        'Single 1',
        'First 1',
        'First 2',
      ]);
      // It doesn't include the releases the artist only appears on.
      expect(library.calls['artistAppearsOn'], isNull);
    });

    testWidgets('a song plays its album from that song', (
      WidgetTester tester,
    ) async {
      await start(tester, _library());
      await openArtist(tester);
      await open(tester, 4);

      await open(tester, 4);
      expect(playback.requests, <PlayRequest>[
        const PlayRequest.inContext(
          contextUri: 'spotify:album:First',
          trackUri: 'spotify:track:First 2',
          index: 1,
          trackName: 'First 2',
        ),
      ]);
    });

    testWidgets('loads one album at a time, only as far as it scrolls', (
      WidgetTester tester,
    ) async {
      final List<SpotifyAlbum> albums = <SpotifyAlbum>[
        for (int i = 0; i < 30; i++) _release('Album $i', '${2040 - i}'),
      ];
      await start(
        tester,
        _library(
          pageSize: 10,
          albums: albums,
          singles: <SpotifyAlbum>[],
          tracks: <String, List<SpotifyTrack>>{
            for (final SpotifyAlbum album in albums)
              album.id: _songs(album.id, 3),
          },
        ),
      );
      await openArtist(tester);

      await open(tester, 4);
      final int opened = library.calls['albumTracks']!;
      // A screenful of songs needs a few albums, not all of them.
      expect(opened, lessThan(10));
      expect(library.calls['artistAlbums'], 1);
      expect(_titles(tester).first, 'Album 0 1');

      await turnWheel(tester, 40);
      final int scrolled = library.calls['albumTracks']!;
      expect(scrolled, greaterThan(opened));
      expect(scrolled, lessThan(30));

      // Going back and opening it again loads nothing more.
      await pressMenu(tester);
      await open(tester, 4);
      expect(library.calls['albumTracks'], scrolled);
    });

    testWidgets('a failed album shows the error', (WidgetTester tester) async {
      final FakeSpotifyLibrary failing = _library();
      failing.errors['albumTracks'] = const SpotifyApiFailed(500);
      await start(tester, failing);
      await openArtist(tester);

      await open(tester, 4);
      expect(_titles(tester), isEmpty);
      expect(_status(tester), isNotNull);
    });

    testWidgets('an artist without releases has no songs', (
      WidgetTester tester,
    ) async {
      await start(
        tester,
        _library(albums: <SpotifyAlbum>[], singles: <SpotifyAlbum>[]),
      );
      await openArtist(tester);

      await open(tester, 4);
      expect(_status(tester), SpotifyMenus.noSongsMessage);
    });
  });

  group('ArtistSongs', () {
    test('merges albums and singles, newest first', () async {
      final FakeSpotifyLibrary fake = _library(pageSize: 1);
      final List<String> names = <String>[];
      final List<String> albums = <String>[];
      await for (final SpotifyPage<ArtistSong> page
          in (await ArtistSongs.firstPage(fake, _artist)).andFollowing()) {
        for (final ArtistSong song in page.items) {
          names.add(song.track.name);
          albums.add(song.album.id);
        }
      }
      expect(names, <String>[
        'Second 1',
        'Second 2',
        'Single 1',
        'First 1',
        'First 2',
      ]);
      expect(albums, <String>['Second', 'Second', 'Single', 'First', 'First']);
    });

    test('a failed request asks for the same album again', () async {
      final FakeSpotifyLibrary fake = _library();
      final SpotifyPage<ArtistSong> first = await ArtistSongs.firstPage(
        fake,
        _artist,
      );
      expect(first.items.map((ArtistSong s) => s.track.name), <String>[
        'Second 1',
        'Second 2',
      ]);

      fake.errors['albumTracks'] = const SpotifyApiFailed(500);
      await expectLater(first.next(), throwsA(isA<SpotifyApiFailed>()));
      fake.errors.remove('albumTracks');

      final SpotifyPage<ArtistSong> second = await first.next();
      expect(second.items.single.track.name, 'Single 1');
    });

    test('a release without a date counts as the oldest', () {
      final SpotifyAlbum dated = _release('Dated', '1999');
      final SpotifyAlbum undated = SpotifyAlbum(
        id: 'u',
        uri: 'spotify:album:u',
        name: 'u',
      );
      expect(ArtistSongs.isNewer(dated, undated), isTrue);
      expect(ArtistSongs.isNewer(undated, dated), isFalse);
    });
  });
}
