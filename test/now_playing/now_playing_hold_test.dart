import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rotor/src/art/item_art.dart';
import 'package:rotor/src/art/list_art_panel.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_options.dart';
import 'package:rotor/src/library/song_links.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

PlayerState _playing(String uri, {bool isEpisode = false, String? imageRef}) =>
    PlayerState(
      trackUri: uri,
      imageRef: imageRef,
      trackName: 'Midnight Drive',
      artistName: 'The Placeholders',
      albumName: 'Night Routes',
      position: const Duration(minutes: 1),
      duration: const Duration(minutes: 3),
      // Paused, so the screen settles.
      isPaused: true,
      isEpisode: isEpisode,
    );

String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar).last).title;

List<String> _titles(WidgetTester tester) => tester
    .widgetList<ListRow>(find.byType(ListRow))
    .map((ListRow row) => row.item.title)
    .toList();

void main() {
  late FakeHaptics haptics;
  late FakePlayback playback;
  late FakeSpotifyLibrary library;

  /// Starts the app, reports [player] and opens Now Playing from the main
  /// menu, logged in unless [withSpotify] is false.
  Future<void> openNowPlaying(
    WidgetTester tester,
    PlayerState player, {
    bool withSpotify = true,
    bool loggedIn = true,
  }) async {
    usePhone(tester, iPhone17Pro);
    haptics = FakeHaptics();
    playback = FakePlayback();
    library = FakeSpotifyLibrary(savedTrackList: <SpotifyTrack>[]);
    await tester.pumpWidget(
      withSpotify
          ? RotorApp(
              haptics: haptics,
              playback: playback,
              spotify: fakeSpotify(
                auth: FakeSpotifyAuth(loggedIn: loggedIn),
                library: library,
              ),
            )
          : RotorApp(haptics: haptics, playback: playback),
    );
    await tester.pumpAndSettle();
    playback.report(player);
    await tester.pumpAndSettle();
    final int row = _titles(tester).indexOf(NowPlayingScreen.title);
    await turnWheel(tester, row);
    await pressCenter(tester);
    expect(_title(tester), NowPlayingScreen.title);
  }

  testWidgets('holding the center button opens the song\'s library options', (
    WidgetTester tester,
  ) async {
    await openNowPlaying(tester, _playing('spotify:track:drive'));
    final int ticks = haptics.ticks;

    await holdCenter(tester);

    expect(haptics.ticks, ticks + 1);
    expect(_title(tester), 'Midnight Drive');
    expect(_titles(tester), <String>[
      GetInfo.title,
      LibraryOptions.addTitle,
      SongLinks.albumTitle,
      SongLinks.artistTitle,
      // This song can't be looked up.
      LibraryOptions.tryAgainTitle,
    ]);

    await turnWheel(tester, 1);
    await pressCenter(tester);
    expect(library.libraryChanges, <String>['+spotify:track:drive']);
    await tester.pump(LibraryOptions.confirmationDuration);
    await tester.pumpAndSettle();
    expect(_title(tester), NowPlayingScreen.title);
  });

  testWidgets('the options keep the cover of the song they opened for', (
    WidgetTester tester,
  ) async {
    await openNowPlaying(
      tester,
      _playing('spotify:track:drive', imageRef: 'cover-drive'),
    );
    await holdCenter(tester);
    String? cover() {
      final ItemArt? art = tester
          .widget<ListArtPanel>(find.byType(ListArtPanel).last)
          .listArt;
      return art is PlayerCoverArt ? art.imageRef : null;
    }

    expect(cover(), 'cover-drive');

    // The track moves on while the options are open.
    playback.report(_playing('spotify:track:next', imageRef: 'cover-next'));
    await tester.pumpAndSettle();
    expect(_title(tester), 'Midnight Drive');
    expect(cover(), 'cover-drive');
  });

  group('Go to', () {
    final SpotifyArtist placeholders = SpotifyArtist(
      id: 'p',
      uri: 'spotify:artist:p',
      name: 'The Placeholders',
    );
    final SpotifyArtist guest = SpotifyArtist(
      id: 'g',
      uri: 'spotify:artist:g',
      name: 'Guest',
    );

    /// The song playing, as Spotify describes it when asked.
    SpotifyTrack drive({List<SpotifyArtist>? artists}) => SpotifyTrack(
      id: 'drive',
      uri: 'spotify:track:drive',
      name: 'Midnight Drive',
      duration: const Duration(minutes: 3),
      artists: artists ?? <SpotifyArtist>[placeholders],
      album: SpotifyAlbum(
        id: 'n',
        uri: 'spotify:album:n',
        name: 'Night Routes',
      ),
    );

    Future<void> choose(WidgetTester tester, String title) async {
      await turnWheel(tester, _titles(tester).indexOf(title));
      await pressCenter(tester);
    }

    testWidgets('Album looks the song up and opens it, and MENU goes back', (
      WidgetTester tester,
    ) async {
      await openNowPlaying(tester, _playing('spotify:track:drive'));
      library.tracks['drive'] = drive();
      await holdCenter(tester);
      // Looked up once, for every row that needs it.
      expect(library.calls['track'], 1);

      await choose(tester, SongLinks.albumTitle);

      expect(library.calls['track'], 1);
      expect(_title(tester), 'Night Routes');
      await pressMenu(tester);
      expect(_title(tester), NowPlayingScreen.title);
    });

    testWidgets('Artist lists several to pick from', (
      WidgetTester tester,
    ) async {
      await openNowPlaying(tester, _playing('spotify:track:drive'));
      library.tracks['drive'] = drive(
        artists: <SpotifyArtist>[placeholders, guest],
      );
      await holdCenter(tester);

      await choose(tester, SongLinks.artistTitle);
      expect(_title(tester), SongLinks.artistsListTitle);
      expect(_titles(tester), <String>['The Placeholders', 'Guest']);

      await choose(tester, 'Guest');
      expect(_title(tester), 'Guest');
      expect(_titles(tester), contains(SpotifyMenus.allAlbumsTitle));
      await pressMenu(tester);
      await pressMenu(tester);
      expect(_title(tester), NowPlayingScreen.title);
    });

    testWidgets('a failure shows below the rows, and can be tried again', (
      WidgetTester tester,
    ) async {
      await openNowPlaying(tester, _playing('spotify:track:drive'));
      library.tracks['drive'] = drive();
      library.errors['track'] = const SpotifyApiUnreachable('offline');
      await holdCenter(tester);
      await choose(tester, SongLinks.artistTitle);
      expect(_title(tester), 'Midnight Drive');
      expect(find.text('offline'), findsOneWidget);
      expect(_titles(tester), hasLength(5));

      library.errors.remove('track');
      await pressCenter(tester);
      expect(_title(tester), 'The Placeholders');
    });

    testWidgets('a slow answer opens nothing once the user left', (
      WidgetTester tester,
    ) async {
      await openNowPlaying(tester, _playing('spotify:track:drive'));
      library.tracks['drive'] = drive();
      final Completer<void> gate = library.gate = Completer<void>();
      await holdCenter(tester);
      await choose(tester, SongLinks.albumTitle);
      expect(find.text(ListScreen.loadingMessage), findsOneWidget);

      await pressMenu(tester);
      gate.complete();
      await tester.pumpAndSettle();

      expect(_title(tester), NowPlayingScreen.title);
    });
  });

  testWidgets('holding MENU goes to the main menu', (
    WidgetTester tester,
  ) async {
    await openNowPlaying(tester, _playing('spotify:track:drive'));

    await holdMenu(tester);
    expect(_title(tester), 'Rotor');

    // From its options too.
    await pressCenter(tester);
    expect(_title(tester), NowPlayingScreen.title);
    await holdCenter(tester);
    expect(_title(tester), 'Midnight Drive');
    await holdMenu(tester);
    expect(_title(tester), 'Rotor');
    expect(library.libraryChanges, isEmpty);
  });

  testWidgets('MENU goes back to Now Playing without a change', (
    WidgetTester tester,
  ) async {
    await openNowPlaying(tester, _playing('spotify:track:drive'));

    await holdCenter(tester);
    await pressMenu(tester);

    expect(_title(tester), NowPlayingScreen.title);
    expect(library.libraryChanges, isEmpty);
  });

  for (final (String name, PlayerState player) in <(String, PlayerState)>[
    ('an episode', _playing('spotify:episode:e', isEpisode: true)),
    ('a local file', _playing('spotify:local:artist:album:song:180')),
  ]) {
    testWidgets('holding during $name is a press', (WidgetTester tester) async {
      await openNowPlaying(tester, player);
      final int ticks = haptics.ticks;

      await holdCenter(tester);

      expect(_title(tester), NowPlayingScreen.title);
      expect(haptics.ticks, ticks);
      expect(library.calls['isInLibrary'], isNull);
    });
  }

  testWidgets('holding while logged out is a press', (
    WidgetTester tester,
  ) async {
    await openNowPlaying(
      tester,
      _playing('spotify:track:drive'),
      loggedIn: false,
    );

    await holdCenter(tester);

    expect(_title(tester), NowPlayingScreen.title);
    expect(library.calls['isInLibrary'], isNull);
  });

  testWidgets('holding without Spotify is a press', (
    WidgetTester tester,
  ) async {
    await openNowPlaying(
      tester,
      _playing('spotify:track:drive'),
      withSpotify: false,
    );

    await holdCenter(tester);

    expect(_title(tester), NowPlayingScreen.title);
  });
}
