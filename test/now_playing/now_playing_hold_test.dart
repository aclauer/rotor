import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/art/item_art.dart';
import 'package:rotor/src/art/list_art_panel.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_options.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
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
    expect(_titles(tester), <String>[GetInfo.title, LibraryOptions.addTitle]);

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
