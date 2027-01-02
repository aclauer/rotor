import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart' show BuildContext, RichText;
import 'package:flutter_test/flutter_test.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/history/history_store.dart';
import 'package:rotor/src/history/listening_history.dart';
import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_options.dart';
import 'package:rotor/src/library/shuffle_list.dart';
import 'package:rotor/src/library/song_artist_row.dart';
import 'package:rotor/src/library/song_links.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/settings/settings_store.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

/// The Plays label for songs and artists with the tests' history, whose
/// oldest play is on Dec 4.
const String _playsSince = 'Plays since Dec 4';

// Local times, so the labels don't depend on the machine's time zone.
final DateTime _now = DateTime(2026, 12, 10, 21);

final SpotifyArtist _artist = SpotifyArtist(
  id: 'art1',
  uri: 'spotify:artist:art1',
  name: 'The Fakes',
);

final SpotifyArtist _other = SpotifyArtist(
  id: 'art2',
  uri: 'spotify:artist:art2',
  name: 'Someone Else',
);

final SpotifyAlbum _album = SpotifyAlbum(
  id: 'alb1',
  uri: 'spotify:album:alb1',
  name: 'Stubs',
  artists: <SpotifyArtist>[_artist],
  releaseDate: '2004-10-04',
  totalTracks: 2,
  addedAt: DateTime(2026, 3, 5, 12).toUtc(),
);

final SpotifyAlbum _unsaved = SpotifyAlbum(
  id: 'alb2',
  uri: 'spotify:album:alb2',
  name: 'Mocks',
  artists: <SpotifyArtist>[_artist],
  releaseDate: '1999',
);

SpotifyTrack _track(
  String name, {
  SpotifyAlbum? album,
  Duration duration = const Duration(minutes: 3),
  DateTime? addedAt,
}) => SpotifyTrack(
  id: name,
  uri: 'spotify:track:$name',
  name: name,
  duration: duration,
  artists: <SpotifyArtist>[_artist],
  album: album,
  addedAt: addedAt,
);

final SpotifyTrack _liked = _track(
  'Liked',
  album: _album,
  duration: const Duration(minutes: 4, seconds: 5),
  addedAt: DateTime(2026, 11, 2, 9).toUtc(),
);

HistoryPlay _play(
  String track,
  DateTime playedAt, {
  List<String> artists = const <String>['The Fakes'],
  List<String> artistUris = const <String>[],
}) => HistoryPlay(
  trackUri: 'spotify:track:$track',
  name: track,
  artists: artists,
  artistUris: artistUris,
  duration: const Duration(minutes: 3),
  playedAt: playedAt.toUtc(),
);

FakeSpotifyLibrary _library({List<SpotifyArtist>? followed}) =>
    FakeSpotifyLibrary(
      savedTrackList: <SpotifyTrack>[_liked],
      savedAlbumList: <SpotifyAlbum>[_album],
      albumTrackLists: <String, List<SpotifyTrack>>{
        'alb1': <SpotifyTrack>[
          _track('One', duration: const Duration(minutes: 3, seconds: 30)),
          _track('Two', duration: const Duration(minutes: 2, seconds: 45)),
        ],
        'alb2': <SpotifyTrack>[_track('Unsaved')],
      },
      artistList: followed ?? <SpotifyArtist>[_artist],
      artistAlbumLists: <String, List<SpotifyAlbum>>{
        'art1': <SpotifyAlbum>[_album, _unsaved],
      },
    );

/// The history of the tests: three plays of Liked, the oldest on Dec 4,
/// and one song by someone else.
List<HistoryPlay> _history() => <HistoryPlay>[
  _play('Liked', DateTime(2026, 12, 4, 10)),
  _play('Other', DateTime(2026, 12, 6, 10), artists: <String>['Someone Else']),
  _play('Liked', DateTime(2026, 12, 8, 10)),
  _play('Liked', DateTime(2026, 12, 10, 20, 14)),
];

Map<String, String?> _info(ListRows rows) => <String, String?>{
  for (final ListItem item in rows.items) item.title: item.detail,
};

/// Lets the account, the history and any loads finish.
Future<void> _settle() async {
  for (int i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late FakeSpotifyLibrary library;
  late RotorSpotify spotify;
  late DateTime now;

  Future<GetInfoSource> open(
    InfoSubject subject, {
    List<HistoryPlay>? plays,
    FakeSpotifyLibrary? withLibrary,
    bool warmFollowed = false,
  }) async {
    library = withLibrary ?? _library();
    now = _now;
    spotify = fakeSpotify(
      library: library,
      clock: () => now,
      historyStore: MemoryHistoryStore(
        ListeningHistory.encode('me', plays ?? _history()),
      ),
    );
    await _settle();
    if (warmFollowed) {
      spotify.followedArtists.request(50);
      await _settle();
    }
    final GetInfoSource source = GetInfoSource(spotify, subject);
    addTearDown(source.dispose);
    // A screen listens while it shows the rows.
    source.addListener(() {});
    await _settle();
    return source;
  }

  group('a song', () {
    test(
      'shows its plays, length, album, artist, year and date added',
      () async {
        final GetInfoSource source = await open(SongInfo(_liked));

        expect(_info(source.value), <String, String?>{
          'Plays since Dec 4': '3',
          GetInfo.lastPlayedLabel: 'Today 8:14 PM',
          GetInfo.lengthLabel: '4:05',
          GetInfo.albumLabel: 'Stubs',
          GetInfo.artistLabel: 'The Fakes',
          GetInfo.yearLabel: '2004',
          GetInfo.dateAddedLabel: 'Nov 2, 2026',
        });
        expect(source.value.isLoading, isFalse);
        expect(library.calls, isEmpty);
      },
    );

    test('takes the album and date added from the liked songs', () async {
      await open(SongInfo(_likedStub));
      spotify.savedTracks.request(50);
      await _settle();
      final GetInfoSource source = GetInfoSource(spotify, SongInfo(_likedStub));
      addTearDown(source.dispose);
      await _settle();

      final Map<String, String?> info = _info(source.value);
      expect(info[GetInfo.albumLabel], 'Stubs');
      expect(info[GetInfo.yearLabel], '2004');
      expect(info[GetInfo.dateAddedLabel], 'Nov 2, 2026');
      // Nothing was loaded just for it.
      expect(library.calls['savedTracks'], 1);
    });

    test('a song never played and not liked', () async {
      final GetInfoSource source = await open(
        SongInfo(_track('New', album: _unsaved)),
        plays: <HistoryPlay>[],
      );

      expect(_info(source.value), <String, String?>{
        GetInfo.playsLabel: '0',
        GetInfo.lastPlayedLabel: GetInfo.noHistory,
        GetInfo.lengthLabel: '3:00',
        GetInfo.albumLabel: 'Mocks',
        GetInfo.artistLabel: 'The Fakes',
        GetInfo.yearLabel: '1999',
      });
      // A dash says nothing when read aloud.
      expect(
        source.value.items
            .singleWhere((ListItem item) => item.detail == GetInfo.noHistory)
            .spokenDetail,
        GetInfo.spokenNoHistory,
      );
      expect(library.calls, isEmpty);
    });

    test(
      'a song the history has no play of: not since its oldest play',
      () async {
        final GetInfoSource source = await open(SongInfo(_track('New')));

        final Map<String, String?> info = _info(source.value);
        expect(info['Plays since Dec 4'], '0');
        expect(info[GetInfo.lastPlayedLabel], 'Not since Dec 4');
      },
    );
  });

  group('an album', () {
    test(
      'a saved album shows its year, tracks, length and date added',
      () async {
        final GetInfoSource source = await open(AlbumInfo(_album));

        expect(_info(source.value), <String, String?>{
          GetInfo.artistLabel: 'The Fakes',
          GetInfo.yearLabel: '2004',
          GetInfo.tracksLabel: '2',
          GetInfo.lengthLabel: '6:15',
          GetInfo.dateAddedLabel: 'Mar 5, 2026',
        });
        // Maps compare equal in any order; the rows have one.
        expect(_info(source.value).keys, <String>[
          GetInfo.artistLabel,
          GetInfo.yearLabel,
          GetInfo.tracksLabel,
          GetInfo.lengthLabel,
          GetInfo.dateAddedLabel,
        ]);
        // One request, for the songs.
        expect(library.calls, <String, int>{'albumTracks': 1});
      },
    );

    test('an album that is not saved has no date added', () async {
      final GetInfoSource source = await open(AlbumInfo(_unsaved));

      expect(_info(source.value), <String, String?>{
        GetInfo.artistLabel: 'The Fakes',
        GetInfo.yearLabel: '1999',
        GetInfo.tracksLabel: '1',
        GetInfo.lengthLabel: '3:00',
      });
    });

    test('a failed load leaves Length out, and a turn retries', () async {
      library = _library();
      library.errors['albumTracks'] = const SpotifyApiUnreachable(
        'Could not reach Spotify.',
      );
      final GetInfoSource source = await open(
        AlbumInfo(_album),
        withLibrary: library,
      );

      // The values that don't need the songs show, with the error.
      expect(_info(source.value), <String, String?>{
        GetInfo.artistLabel: 'The Fakes',
        GetInfo.yearLabel: '2004',
        GetInfo.tracksLabel: '2',
        GetInfo.dateAddedLabel: 'Mar 5, 2026',
      });
      expect(source.value.error, isNotNull);

      library.errors.clear();
      now = now.add(const Duration(seconds: 3));
      source.request(10);
      await _settle();
      expect(source.value.error, isNull);
      expect(_info(source.value)[GetInfo.lengthLabel], '6:15');
    });
  });

  group('an artist', () {
    test('a followed artist, known from the followed artists', () async {
      final GetInfoSource source = await open(
        ArtistInfo(_artist),
        warmFollowed: true,
      );

      expect(_info(source.value), <String, String?>{
        _playsSince: '3',
        GetInfo.albumsInLibraryLabel: '1',
        GetInfo.followedLabel: 'Yes',
      });
      expect(library.calls['isInLibrary'], isNull);
    });

    test(
      'asks Spotify once when the followed artists are not loaded',
      () async {
        final GetInfoSource source = await open(ArtistInfo(_other));

        expect(_info(source.value), <String, String?>{
          _playsSince: '1',
          GetInfo.albumsInLibraryLabel: '0',
          GetInfo.followedLabel: 'No',
        });
        expect(library.calls['isInLibrary'], 1);
      },
    );

    test('a failed check leaves Followed out and retries', () async {
      library = _library();
      library.errors['isInLibrary'] = const SpotifyApiUnreachable(
        'Could not reach Spotify.',
      );
      final GetInfoSource source = await open(
        ArtistInfo(_artist),
        withLibrary: library,
      );

      expect(_info(source.value).keys, <String>[
        _playsSince,
        GetInfo.albumsInLibraryLabel,
      ]);
      expect(source.value.error, isNotNull);

      library.errors.clear();
      source.request(10);
      await _settle();
      expect(source.value.error, isNull);
      expect(_info(source.value)[GetInfo.followedLabel], 'Yes');
      expect(library.calls['isInLibrary'], 2);
    });
  });

  group('loading', () {
    test('an artist shows the rows it has at once', () async {
      library = _library();
      library.gate = Completer<void>();
      final GetInfoSource source = await open(
        ArtistInfo(_artist),
        withLibrary: library,
      );

      expect(source.value.isLoading, isFalse);
      expect(_info(source.value), <String, String?>{
        _playsSince: '3',
        GetInfo.albumsInLibraryLabel: GetInfo.loadingValue,
        GetInfo.followedLabel: GetInfo.loadingValue,
      });

      library.gate!.complete();
      await _settle();
      expect(_info(source.value), <String, String?>{
        _playsSince: '3',
        GetInfo.albumsInLibraryLabel: '1',
        GetInfo.followedLabel: 'Yes',
      });
    });

    test('an album shows its length loading', () async {
      library = _library();
      library.gate = Completer<void>();
      final GetInfoSource source = await open(
        AlbumInfo(_unsaved),
        withLibrary: library,
      );

      expect(_info(source.value)[GetInfo.lengthLabel], GetInfo.loadingValue);
      library.gate!.complete();
      await _settle();
      expect(_info(source.value)[GetInfo.lengthLabel], '3:00');
    });

    test('saved albums that are complete but out of date load again', () async {
      library = _library();
      await open(SongInfo(_liked), withLibrary: library, warmFollowed: true);
      spotify.savedAlbums.request(50);
      await _settle();
      expect(spotify.savedAlbums.isComplete, isTrue);
      // Nothing shows the saved albums, so the refresh only marks them.
      library.savedAlbumList.add(_unsaved);
      spotify.cache.refresh('savedAlbums');
      expect(spotify.savedAlbums.isStale, isTrue);
      expect(spotify.savedAlbums.isComplete, isTrue);

      final GetInfoSource source = GetInfoSource(spotify, ArtistInfo(_artist));
      addTearDown(source.dispose);
      source.addListener(() {});
      await _settle();

      expect(_info(source.value)[GetInfo.albumsInLibraryLabel], '2');
      expect(library.calls['savedAlbums'], 2);
    });

    test('out-of-date followed artists ask Spotify', () async {
      library = _library();
      await open(ArtistInfo(_other), withLibrary: library, warmFollowed: true);
      library.artistList.clear();
      spotify.cache.refresh('followedArtists');

      final GetInfoSource source = GetInfoSource(spotify, ArtistInfo(_artist));
      addTearDown(source.dispose);
      source.addListener(() {});
      await _settle();

      expect(_info(source.value)[GetInfo.followedLabel], 'No');
      expect(library.calls['isInLibrary'], 1);
    });
  });

  group('artist plays', () {
    final SpotifyArtist twin = SpotifyArtist(
      id: 'art3',
      uri: 'spotify:artist:art3',
      name: 'The Fakes',
    );

    test('count by URI, and by name for plays saved without URIs', () async {
      final GetInfoSource source = await open(
        ArtistInfo(_artist),
        plays: <HistoryPlay>[
          _play(
            'Mine',
            DateTime(2026, 12, 9, 10),
            artistUris: <String>[_artist.uri],
          ),
          // Another artist with the same name.
          _play(
            'Theirs',
            DateTime(2026, 12, 9, 11),
            artistUris: <String>[twin.uri],
          ),
          _play('Old', DateTime(2026, 12, 9, 12)),
        ],
      );
      expect(_info(source.value)['Plays since Dec 9'], '2');

      final GetInfoSource other = GetInfoSource(spotify, ArtistInfo(twin));
      addTearDown(other.dispose);
      await _settle();
      expect(_info(other.value)['Plays since Dec 9'], '2');
    });

    test('the history keeps the artists\' URIs', () {
      final HistoryPlay play = _play(
        'Mine',
        DateTime(2026, 12, 9, 10),
        artistUris: <String>[_artist.uri],
      );
      expect(HistoryPlay.tryParse(play.toJson()), play);
      final Map<String, Object?> old = play.toJson()..remove('artistUris');
      expect(HistoryPlay.tryParse(old)!.artistUris, isEmpty);
    });
  });

  group('labels', () {
    test('Last Played says today, yesterday or the weekday', () {
      expect(
        GetInfo.lastPlayed(DateTime(2026, 12, 10, 0, 5).toUtc(), _now),
        'Today 12:05 AM',
      );
      expect(
        GetInfo.lastPlayed(DateTime(2026, 12, 9, 23, 59).toUtc(), _now),
        'Yesterday 11:59 PM',
      );
      expect(
        GetInfo.lastPlayed(DateTime(2026, 12, 7, 8, 14).toUtc(), _now),
        'Mon 8:14 AM',
      );
    });

    test('Last Played without a play says since when', () {
      expect(GetInfo.notPlayedSince(null), GetInfo.noHistory);
      expect(
        GetInfo.notPlayedSince(DateTime(2026, 12, 4, 0, 1).toUtc()),
        'Not since Dec 4',
      );
    });

    test('Plays says since when', () {
      expect(GetInfo.playsLabelSince(null), 'Plays');
      expect(
        GetInfo.playsLabelSince(DateTime(2026, 12, 4, 0, 1).toUtc()),
        'Plays since Dec 4',
      );
    });
  });

  group('on the screen', () {
    late FakePlayback playback;

    String title(WidgetTester tester) =>
        tester.widget<TitleBar>(find.byType(TitleBar).last).title;

    List<ListItem> rows(WidgetTester tester) => tester
        .widgetList<ListRow>(find.byType(ListRow))
        .map((ListRow row) => row.item)
        .toList();

    List<String> titles(WidgetTester tester) =>
        rows(tester).map((ListItem item) => item.title).toList();

    Future<void> start(WidgetTester tester) async {
      usePhone(tester, iPhone17Pro);
      playback = FakePlayback();
      library = _library();
      await tester.pumpWidget(
        RotorApp(
          haptics: FakeHaptics(),
          playback: playback,
          spotify: fakeSpotify(
            library: library,
            clock: () => _now,
            historyStore: MemoryHistoryStore(
              ListeningHistory.encode('me', _history()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> openRow(WidgetTester tester, String row) async {
      final int selected = tester
          .state<ListScreenState>(find.byType(ListScreen).last)
          .selectedIndex;
      await turnWheel(tester, titles(tester).indexOf(row) - selected);
      await pressCenter(tester);
    }

    testWidgets('a song\'s options open Get Info, and MENU goes back', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await openRow(tester, 'Music');
      await openRow(tester, 'Liked Songs');
      await holdCenter(tester);
      expect(titles(tester), <String>[
        GetInfo.title,
        LibraryOptions.removeTitle,
        SongLinks.albumTitle,
        SongLinks.artistTitle,
        SongArtistRow.removeTitle,
      ]);

      await openRow(tester, GetInfo.title);
      expect(title(tester), 'Liked');
      expect(titles(tester).first, startsWith(GetInfo.playsLabel));
      expect(titles(tester), contains(GetInfo.dateAddedLabel));
      // Read-only: the center button does nothing.
      await pressCenter(tester);
      expect(title(tester), 'Liked');
      expect(playback.requests, isEmpty);
      expect(library.libraryChanges, isEmpty);

      await pressMenu(tester);
      expect(titles(tester), <String>[
        GetInfo.title,
        LibraryOptions.removeTitle,
        SongLinks.albumTitle,
        SongLinks.artistTitle,
        SongArtistRow.removeTitle,
      ]);
    });

    testWidgets('an artist\'s options open Get Info', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await openRow(tester, 'Music');
      await openRow(tester, 'Artists');
      await holdCenter(tester);
      expect(title(tester), 'The Fakes');
      expect(titles(tester), <String>[
        GetInfo.title,
        ShuffleList.title,
        LibraryOptions.removeTitle,
      ]);

      await openRow(tester, GetInfo.title);
      expect(titles(tester), <String>[
        _playsSince,
        GetInfo.albumsInLibraryLabel,
        GetInfo.followedLabel,
      ]);
      expect(rows(tester).last.detail, 'Yes');
    });

    testWidgets('Now Playing\'s options describe the song playing', (
      WidgetTester tester,
    ) async {
      await start(tester);
      playback.report(
        const PlayerState(
          trackUri: 'spotify:track:Liked',
          trackName: 'Liked',
          artistName: 'The Fakes',
          albumName: 'Stubs',
          position: Duration(minutes: 1),
          duration: Duration(minutes: 4, seconds: 5),
          isPaused: true,
          isEpisode: false,
        ),
      );
      await tester.pumpAndSettle();
      await openRow(tester, 'Now Playing');
      await holdCenter(tester);
      await openRow(tester, GetInfo.title);

      final Map<String, String?> info = <String, String?>{
        for (final ListItem item in rows(tester)) item.title: item.detail,
      };
      expect(info[GetInfo.lengthLabel], '4:05');
      expect(info[GetInfo.albumLabel], 'Stubs');
      expect(info[GetInfo.artistLabel], 'The Fakes');
    });

    for (final Phone phone in <Phone>[narrowPhone, smallPhone, iPhone17Pro]) {
      for (final bool largeText in <bool>[false, true]) {
        testWidgets('every song value shows whole on ${phone.name}'
            '${largeText ? ' with Large Text' : ''}', (
          WidgetTester tester,
        ) async {
          usePhone(tester, phone);
          await tester.pumpWidget(
            RotorApp(
              root: ListSpec.source(
                title: 'New',
                source: (BuildContext context) => GetInfoSource(
                  SpotifyScope.maybeOf(context)!,
                  SongInfo(_track('New')),
                ),
              ),
              haptics: FakeHaptics(),
              settings: RotorSettings(
                MemorySettingsStore(<String, bool>{'large_text': largeText}),
              ),
              spotify: fakeSpotify(
                library: _library(),
                clock: () => DateTime(2026, 12, 30, 21),
                historyStore: MemoryHistoryStore(
                  ListeningHistory.encode('me', <HistoryPlay>[
                    _play('Other', DateTime(2026, 12, 28, 10)),
                  ]),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Not since Dec 28'), findsOneWidget);
          for (final RenderParagraph text
              in tester.renderObjectList<RenderParagraph>(
                find.descendant(
                  of: find.byType(ListRow),
                  matching: find.byType(RichText),
                ),
              )) {
            expect(
              text.didExceedMaxLines,
              isFalse,
              reason: text.text.toPlainText(),
            );
          }
        });
      }
    }

    testWidgets('a screen reader hears each label with its value', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await start(tester);
      await openRow(tester, 'Music');
      await openRow(tester, 'Artists');
      await holdCenter(tester);
      await openRow(tester, GetInfo.title);

      final SemanticsNode wheel = find.semantics
          .byLabel('Click wheel')
          .evaluate()
          .single;
      expect(wheel.value, 'Plays since Dec 4, 3');
      expect(wheel.increasedValue, '${GetInfo.albumsInLibraryLabel}, 1');
      handle.dispose();
    });
  });
}

// A copy of the liked song as another list holds it: no album and no save
// time.
final SpotifyTrack _likedStub = SpotifyTrack(
  id: 'Liked',
  uri: 'spotify:track:Liked',
  name: 'Liked',
  duration: const Duration(minutes: 4, seconds: 5),
);
