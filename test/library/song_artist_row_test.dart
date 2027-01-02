import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/library_options.dart';
import 'package:rotor/src/library/permission_prompt.dart';
import 'package:rotor/src/library/shuffle_list.dart';
import 'package:rotor/src/library/song_artist_row.dart';
import 'package:rotor/src/library/song_links.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

SpotifyArtist _artist(String name) =>
    SpotifyArtist(id: name, uri: 'spotify:artist:$name', name: name);

final SpotifyArtist _ann = _artist('Ann');
final SpotifyArtist _bob = _artist('Bob');

SpotifyTrack _song(List<SpotifyArtist> artists) => SpotifyTrack(
  id: 's',
  uri: 'spotify:track:s',
  name: 'Song',
  duration: const Duration(minutes: 3),
  artists: artists,
  album: SpotifyAlbum(id: 'a', uri: 'spotify:album:a', name: 'Album'),
);

const PlayerState _playing = PlayerState(
  trackUri: 'spotify:track:s',
  trackName: 'Song',
  artistName: 'Ann',
  albumName: 'Album',
  position: Duration.zero,
  duration: Duration(minutes: 3),
  isPaused: true,
);

String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar).last).title;

List<ListItem> _items(WidgetTester tester) => tester
    .widgetList<ListRow>(find.byType(ListRow))
    .map((ListRow row) => row.item)
    .toList();

List<String> _titles(WidgetTester tester) =>
    _items(tester).map((ListItem item) => item.title).toList();

/// For rows whose action doesn't use the screen.
class _NoContext extends Fake implements BuildContext {}

void main() {
  late FakeSpotifyLibrary library;
  late FakeSpotifyAuth auth;

  /// Opens the options of [song], from Liked Songs.
  Future<void> openOptions(
    WidgetTester tester,
    SpotifyTrack song, {
    List<SpotifyArtist> followed = const <SpotifyArtist>[],
    Set<String> scopes = const <String>{SpotifyLibrary.followModifyScope},
    Phone phone = iPhone17Pro,
    bool largeText = false,
  }) async {
    usePhone(tester, phone);
    library = FakeSpotifyLibrary(
      savedTrackList: <SpotifyTrack>[song],
      artistList: followed,
      otherArtists: <SpotifyArtist>[_ann, _bob],
    );
    auth = FakeSpotifyAuth(loggedIn: true)..scopes = scopes;
    await tester.pumpWidget(
      RotorApp(
        root: const ListSpec.source(
          title: 'Liked Songs',
          source: SpotifyMenus.likedSongs,
        ),
        haptics: FakeHaptics(),
        playback: FakePlayback(),
        settings: RotorSettings.inMemory()
          ..set(BoolSetting.largeText, largeText),
        spotify: fakeSpotify(library: library, auth: auth),
      ),
    );
    await tester.pumpAndSettle();
    await holdCenter(tester);
    expect(_title(tester), 'Song');
  }

  Future<void> choose(WidgetTester tester, String title) async {
    final int from = tester
        .state<ListScreenState>(find.byType(ListScreen).last)
        .selectedIndex;
    await turnWheel(tester, _titles(tester).indexOf(title) - from);
    await pressCenter(tester);
  }

  testWidgets('it is the last row, names the artist, and adds them at once', (
    WidgetTester tester,
  ) async {
    await openOptions(tester, _song(<SpotifyArtist>[_ann]));
    expect(_titles(tester), <String>[
      GetInfo.title,
      LibraryOptions.removeTitle,
      SongLinks.albumTitle,
      SongLinks.artistTitle,
      SongArtistRow.addTitle,
    ]);
    expect(_items(tester).last.detail, 'Ann');

    await choose(tester, SongArtistRow.addTitle);
    expect(library.libraryChanges, <String>['+spotify:artist:Ann']);
    expect(_titles(tester), <String>[SongArtistRow.addedTitle]);

    await tester.pump(LibraryOptions.confirmationDuration);
    await tester.pumpAndSettle();
    expect(_title(tester), 'Liked Songs');
    await holdCenter(tester);
    expect(_titles(tester).last, SongArtistRow.removeTitle);
  });

  testWidgets('removing asks first, about the artist, and leaves the song', (
    WidgetTester tester,
  ) async {
    await openOptions(
      tester,
      _song(<SpotifyArtist>[_ann]),
      followed: <SpotifyArtist>[_ann],
    );
    await choose(tester, SongArtistRow.removeTitle);
    expect(_title(tester), SongArtistRow.confirmRemoveTitle);
    expect(_titles(tester), <String>[
      SpotifyMenus.cancelTitle,
      SongArtistRow.removeTitle,
    ]);
    expect(find.text(LibraryOptions.unfollowNote('Ann')), findsOneWidget);
    await pressCenter(tester);
    expect(_title(tester), 'Song');
    expect(library.libraryChanges, isEmpty);

    await pressCenter(tester);
    await choose(tester, SongArtistRow.removeTitle);
    expect(library.libraryChanges, <String>['-spotify:artist:Ann']);
    expect(library.savedTrackList, hasLength(1));
    await tester.pump(LibraryOptions.confirmationDuration);
    await tester.pumpAndSettle();
    expect(_title(tester), 'Liked Songs');
  });

  testWidgets('several artists open a list to pick from, then the options of '
      'the one picked', (WidgetTester tester) async {
    await openOptions(tester, _song(<SpotifyArtist>[_ann, _bob]));
    expect(_titles(tester).last, SongArtistRow.artistsTitle);
    // Only the song was checked, and the artist picked is later.
    expect(library.calls['isInLibrary'], 1);

    await choose(tester, SongArtistRow.artistsTitle);
    expect(library.calls['isInLibrary'], 1);
    expect(_title(tester), SongArtistRow.pickTitle);
    expect(SongArtistRow.pickTitle, isNot(SongLinks.artistsListTitle));
    expect(_titles(tester), <String>['Ann', 'Bob']);
    await choose(tester, 'Bob');
    expect(_title(tester), 'Bob');
    expect(library.calls['isInLibrary'], 2);
    expect(_titles(tester), <String>[
      GetInfo.title,
      ShuffleList.title,
      LibraryOptions.addTitle,
    ]);
    await choose(tester, LibraryOptions.addTitle);
    expect(library.libraryChanges, <String>['+spotify:artist:Bob']);
  });

  testWidgets('without the permission it asks for a new login, and changes '
      'nothing by itself', (WidgetTester tester) async {
    await openOptions(
      tester,
      _song(<SpotifyArtist>[_ann]),
      scopes: const <String>{'user-library-modify'},
    );
    auth.newScopes = <String>{SpotifyLibrary.followModifyScope};
    await choose(tester, SongArtistRow.addTitle);
    expect(_title(tester), LibraryOptions.artistPermissionTitle);
    await choose(tester, PermissionPrompt.logInAgainTitle);
    expect(_title(tester), 'Song');
    expect(library.libraryChanges, isEmpty);
    expect(_titles(tester).last, SongArtistRow.addTitle);

    await choose(tester, SongArtistRow.addTitle);
    expect(library.libraryChanges, <String>['+spotify:artist:Ann']);
  });

  testWidgets('a failed change keeps the row, with the message', (
    WidgetTester tester,
  ) async {
    await openOptions(tester, _song(<SpotifyArtist>[_ann]));
    library.errors['addToLibrary'] = const SpotifyApiUnreachable('offline');
    await choose(tester, SongArtistRow.addTitle);
    expect(find.text('offline'), findsOneWidget);
    expect(_titles(tester).last, SongArtistRow.addTitle);

    library.errors.clear();
    await pressCenter(tester);
    expect(_titles(tester), <String>[SongArtistRow.addedTitle]);
  });

  testWidgets('one Try Again checks the song and its artist again, and the '
      "artist's row only keeps its place", (WidgetTester tester) async {
    await openOptions(tester, _song(<SpotifyArtist>[_ann]));
    await pressMenu(tester);
    library.errors['isInLibrary'] = const SpotifyApiUnreachable('offline');
    await holdCenter(tester);
    expect(_titles(tester), <String>[
      GetInfo.title,
      LibraryOptions.tryAgainTitle,
      SongLinks.albumTitle,
      SongLinks.artistTitle,
      SongArtistRow.unknownTitle,
    ]);
    expect(_items(tester).last.detail, 'Ann');
    final int checks = library.calls['isInLibrary']!;
    await choose(tester, SongArtistRow.unknownTitle);
    expect(library.calls['isInLibrary'], checks);

    library.errors.clear();
    await choose(tester, LibraryOptions.tryAgainTitle);
    expect(library.calls['isInLibrary'], checks + 2);
    expect(_titles(tester)[1], LibraryOptions.removeTitle);
    expect(_titles(tester).last, SongArtistRow.addTitle);
    expect(library.libraryChanges, isEmpty);
  });

  for (final (String name, SpotifyApiException error, Duration wait)
      in <(String, SpotifyApiException, Duration)>[
        (
          'a busy Spotify',
          const SpotifyRateLimited(retryAfter: Duration(seconds: 30)),
          const Duration(seconds: 30),
        ),
        (
          'a used-up quota',
          const SpotifyQuotaExceeded(),
          CachedList.defaultQuotaRetryGap,
        ),
      ]) {
    test(
      'after $name, Try Again sends nothing until the wait is over',
      () async {
        DateTime now = DateTime.utc(2026, 12, 9, 12);
        library = FakeSpotifyLibrary();
        library.errors['isInLibrary'] = error;
        final LibraryOptionsSource source = LibraryOptionsSource(
          fakeSpotify(library: library, clock: () => now),
          'spotify:track:s',
          info: SongInfo(_song(<SpotifyArtist>[_ann])),
        );
        addTearDown(source.dispose);
        await pumpEventQueue();
        expect(library.calls['isInLibrary'], 2);
        expect(source.value.items[1].title, LibraryOptions.tryAgainTitle);
        library.errors.clear();

        now = now.add(wait - const Duration(seconds: 1));
        // The press shows that it was heard. Neither it, more presses nor a
        // turn past the end ask Spotify.
        for (int i = 0; i < 3; i++) {
          source.value.items[1].onSelect!(_NoContext());
        }
        source.request(100);
        await pumpEventQueue();
        expect(source.value.isLoading, isTrue);
        expect(library.calls['isInLibrary'], 2);
        await Future<void>.delayed(
          RetryOffer.briefly + const Duration(milliseconds: 50),
        );
        expect(source.value.isLoading, isFalse);
        expect(source.value.error, error);
        source.request(100);
        await pumpEventQueue();
        expect(library.calls['isInLibrary'], 2);

        now = now.add(const Duration(seconds: 1));
        source.value.items[1].onSelect!(_NoContext());
        await pumpEventQueue();
        expect(library.calls['isInLibrary'], 4);
        expect(source.value.items[1].title, LibraryOptions.addTitle);
        expect(source.value.items.last.title, SongArtistRow.addTitle);
      },
    );
  }

  test("the artist's own Try Again waits too, when only the lookup was "
      'refused', () async {
    const Duration wait = Duration(seconds: 30);
    DateTime now = DateTime.utc(2026, 12, 9, 12);
    library = FakeSpotifyLibrary()
      ..tracks['s'] = _song(<SpotifyArtist>[_ann])
      ..errors['track'] = const SpotifyRateLimited(retryAfter: wait);
    final LibraryOptionsSource source = LibraryOptionsSource(
      fakeSpotify(library: library, clock: () => now),
      'spotify:track:s',
      info: SongInfo(GetInfo.songOf(_playing)),
    );
    addTearDown(source.dispose);
    await pumpEventQueue();
    // The song's own check worked.
    expect(source.value.items[1].title, LibraryOptions.addTitle);
    expect(source.value.items.last.title, LibraryOptions.tryAgainTitle);
    expect(library.calls['track'], 1);
    library.errors.clear();

    now = now.add(wait - const Duration(seconds: 1));
    source.value.items.last.onSelect!(_NoContext());
    source.value.items.last.onSelect!(_NoContext());
    await pumpEventQueue();
    expect(source.value.isLoading, isTrue);
    expect(library.calls['track'], 1);

    now = now.add(const Duration(seconds: 1));
    source.value.items.last.onSelect!(_NoContext());
    await pumpEventQueue();
    expect(library.calls['track'], 2);
    expect(source.value.items.last.title, SongArtistRow.addTitle);
  });

  test('no title is longer than the longest of the song\'s own row', () {
    for (final String title in <String>[
      SongArtistRow.addTitle,
      SongArtistRow.removeTitle,
      SongArtistRow.addedTitle,
      SongArtistRow.removedTitle,
      SongArtistRow.checkingTitle,
      SongArtistRow.artistsTitle,
      SongArtistRow.unknownTitle,
    ]) {
      expect(
        title.length,
        lessThanOrEqualTo(LibraryOptions.removeTitle.length),
      );
    }
  });

  testWidgets('the song and its artist never change at the same time', (
    WidgetTester tester,
  ) async {
    await openOptions(tester, _song(<SpotifyArtist>[_ann]));
    await turnWheel(tester, 4);
    final Completer<void> gate = library.gate = Completer<void>();
    await pressCenter(tester);
    expect(find.text(ListScreen.loadingMessage), findsOneWidget);
    await turnWheel(tester, -3);
    await pressCenter(tester);
    expect(_title(tester), 'Song');

    library.gate = null;
    gate.complete();
    await tester.pumpAndSettle();
    expect(library.libraryChanges, <String>['+spotify:artist:Ann']);
  });

  for (final Phone phone in <Phone>[narrowPhone, smallPhone]) {
    for (final bool largeText in <bool>[false, true]) {
      testWidgets('${phone.name}${largeText ? ' with Large Text' : ''}: every '
          'title shows whole', (WidgetTester tester) async {
        for (final List<SpotifyArtist> followed in <List<SpotifyArtist>>[
          <SpotifyArtist>[],
          <SpotifyArtist>[_ann],
        ]) {
          await tester.pumpWidget(const SizedBox());
          await openOptions(
            tester,
            _song(<SpotifyArtist>[_ann]),
            followed: followed,
            phone: phone,
            largeText: largeText,
          );
          for (final String title in _titles(tester)) {
            expect(
              tester
                  .renderObject<RenderParagraph>(
                    find.descendant(
                      of: find.text(title),
                      matching: find.byType(RichText),
                    ),
                  )
                  .didExceedMaxLines,
              isFalse,
              reason: title,
            );
          }
        }
      });
    }
  }

  group('on Now Playing', () {
    Future<void> openOnNowPlaying(WidgetTester tester) async {
      usePhone(tester, iPhone17Pro);
      auth = FakeSpotifyAuth(loggedIn: true)
        ..scopes = <String>{SpotifyLibrary.followModifyScope};
      await tester.pumpWidget(
        RotorApp(
          root: const NowPlayingSpec(),
          haptics: FakeHaptics(),
          playback: FakePlayback()..report(_playing),
          spotify: fakeSpotify(library: library, auth: auth),
        ),
      );
      await tester.pumpAndSettle();
      expect(_title(tester), NowPlayingScreen.title);
      await holdCenter(tester);
    }

    testWidgets('the artist is looked up, as the player only names them', (
      WidgetTester tester,
    ) async {
      library = FakeSpotifyLibrary(otherArtists: <SpotifyArtist>[_ann])
        ..tracks['s'] = _song(<SpotifyArtist>[_ann]);
      await openOnNowPlaying(tester);
      expect(library.calls['track'], 1);
      await choose(tester, SongArtistRow.addTitle);
      expect(library.libraryChanges, <String>['+spotify:artist:Ann']);
    });

    testWidgets('a failed lookup is not repeated by changing the song', (
      WidgetTester tester,
    ) async {
      library = FakeSpotifyLibrary()
        ..errors['track'] = const SpotifyApiUnreachable('offline');
      await openOnNowPlaying(tester);
      expect(library.calls['track'], 1);
      await choose(tester, LibraryOptions.addTitle);
      expect(library.libraryChanges, <String>['+spotify:track:s']);
      expect(library.calls['track'], 1);
      await tester.pump(LibraryOptions.confirmationDuration);
      await tester.pumpAndSettle();
      expect(_title(tester), NowPlayingScreen.title);
    });

    testWidgets('a failed Go to message goes once Try Again works, and does '
        'not hide a new one', (WidgetTester tester) async {
      library = FakeSpotifyLibrary(otherArtists: <SpotifyArtist>[_ann])
        ..tracks['s'] = _song(<SpotifyArtist>[_ann])
        ..errors['track'] = const SpotifyApiUnreachable('offline');
      await openOnNowPlaying(tester);
      await choose(tester, SongLinks.artistTitle);
      expect(find.text('offline'), findsOneWidget);

      library.errors.clear();
      await choose(tester, LibraryOptions.tryAgainTitle);
      expect(find.text('offline'), findsNothing);
      expect(_titles(tester).last, SongArtistRow.addTitle);

      library.errors['addToLibrary'] = const SpotifyApiFailed(500);
      await choose(tester, SongArtistRow.addTitle);
      expect(find.text(const SpotifyApiFailed(500).message), findsOneWidget);
      library.errors['addToLibrary'] = const SpotifyApiUnreachable('gone');
      await choose(tester, LibraryOptions.addTitle);
      expect(find.text('gone'), findsOneWidget);
      library.errors['addToLibrary'] = const SpotifyApiFailed(500);
      await choose(tester, SongArtistRow.addTitle);
      expect(find.text('gone'), findsNothing);
      expect(find.text(const SpotifyApiFailed(500).message), findsOneWidget);
    });

    testWidgets('a failed Go to message does not hide why a change failed', (
      WidgetTester tester,
    ) async {
      library = FakeSpotifyLibrary()
        ..errors['track'] = const SpotifyApiUnreachable('offline');
      await openOnNowPlaying(tester);
      await choose(tester, SongLinks.artistTitle);
      expect(find.text('offline'), findsOneWidget);
      library.errors['addToLibrary'] = const SpotifyApiUnreachable('gone');
      await choose(tester, LibraryOptions.addTitle);
      expect(find.text('gone'), findsOneWidget);
      expect(find.text('offline'), findsNothing);
    });

    testWidgets('a failed lookup says why, and the row tries again', (
      WidgetTester tester,
    ) async {
      library = FakeSpotifyLibrary()
        ..tracks['s'] = _song(<SpotifyArtist>[_ann, _bob])
        ..errors['track'] = const SpotifyApiUnreachable('offline');
      await openOnNowPlaying(tester);
      expect(_titles(tester), hasLength(5));
      expect(_titles(tester).last, LibraryOptions.tryAgainTitle);
      expect(_items(tester).last.detail, 'Ann');
      expect(find.text('offline'), findsOneWidget);

      library.errors.clear();
      await choose(tester, LibraryOptions.tryAgainTitle);
      expect(find.text('offline'), findsNothing);
      expect(_titles(tester).last, SongArtistRow.artistsTitle);
    });
  });

  test('an artist\'s own songs don\'t offer that artist again', () async {
    final LibraryOptionsSource source = LibraryOptionsSource(
      fakeSpotify(),
      'spotify:track:s',
      info: SongInfo(_song(<SpotifyArtist>[_ann])),
      openedFrom: _ann.uri,
    );
    await pumpEventQueue();
    expect(
      source.value.items.map((ListItem item) => item.title).last,
      SongLinks.albumTitle,
    );
    source.dispose();
  });
}
