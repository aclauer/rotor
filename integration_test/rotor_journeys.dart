import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/status_icons.dart';
import 'package:rotor/src/library/library_options.dart';
import 'package:rotor/src/library/permission_prompt.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/lyrics/lrclib.dart';
import 'package:rotor/src/lyrics/lyrics_library.dart';
import 'package:rotor/src/lyrics/lyrics_panel.dart';
import 'package:rotor/src/now_playing/album_art.dart';
import 'package:rotor/src/now_playing/artists_and_album_panel.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/now_playing/page_dots.dart';
import 'package:rotor/src/now_playing/panel_rows.dart';
import 'package:rotor/src/now_playing/scrolling_names.dart';
import 'package:rotor/src/now_playing/shuffle_icon.dart';
import 'package:rotor/src/now_playing/up_next.dart';
import 'package:rotor/src/now_playing/up_next_panel.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/hold_hint.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/search/search_screen.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/stats/charts/chart_screen.dart';
import 'package:rotor/src/stats/charts/chart_views.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/support/phones.dart';
import 'play_in_rotor_journeys.dart';
import 'support/fake_catalog.dart';
import 'support/fake_lrclib.dart';
import 'support/fake_spotify.dart';
import 'support/frame_keeper.dart';
import 'support/rotor_robot.dart';
import 'web_player_page.dart';

/// Journeys through the whole app, against a made-up Spotify.
///
/// See docs/end-to-end-tests.md for how to run them.
void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // The app draws and moves on by itself, as it does for a person.
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  FrameKeeper.start(binding);

  // First, before any app that could load a page of its own.
  group("the web player's page", webPlayerPageTests);
  group('Play in Rotor:', playInRotorJourneys);

  String nameOf(Object? track) => FakeCatalog.nameOf(track! as Json);

  /// Names the songs of a playlist or an album.
  List<String> names(List<Json> songs) => songs.map(nameOf).toList();

  List<String> likedSongs(FakeSpotify spotify) => <String>[
    for (final Json saved in spotify.catalog.savedSongs) nameOf(saved['track']),
  ];

  /// Plays an album and goes back to the main menu, which leaves Rotor
  /// connected to Spotify. Only then does a list without a Spotify URI, such
  /// as Top 25, play on after its first song on a fresh install.
  Future<void> connect(RotorRobot rotor) async {
    await rotor.go(<String>['Music', 'Albums', 'Rain Check']);
    await rotor.waitUntil('the songs', () => rotor.rowTitles.length > 1);
    await rotor.center();
    await rotor.seeScreen('Now Playing');
    await rotor.home();
  }

  /// How often Rotor has read the player.
  int playerReads(RotorRobot rotor) => rotor.spotify.requests
      .where((String request) => request == 'GET me/player')
      .length;

  /// Waits for the keyboard of the focused field. A simulator with a hardware
  /// keyboard shows none: then the app is told that one covers the bottom of
  /// the screen.
  Future<void> keyboardUp(WidgetTester tester) async {
    final Stopwatch waited = Stopwatch()..start();
    while (tester.view.viewInsets.bottom == 0 &&
        waited.elapsed < const Duration(seconds: 3)) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    if (tester.view.viewInsets.bottom == 0) {
      debugPrint('No keyboard in this simulator: using a made-up one.');
      tester.view.viewInsets = FakeViewPadding(
        bottom: 336 * tester.view.devicePixelRatio,
      );
      addTearDown(tester.view.resetViewInsets);
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.view.viewInsets.bottom, greaterThan(0));
  }

  /// Lays the app out for a 320 x 568 pt phone. The simulator can't show
  /// that: its screen stands still until the journey ends.
  Future<void> useSmallScreen(WidgetTester tester) async {
    usePhone(tester, narrowPhone);
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.getSize(find.byType(RotorApp)), narrowPhone.size);
  }

  /// Expects [text] on the screen without an ellipsis.
  void expectWhole(WidgetTester tester, String text) {
    // A text with a label of its own for screen readers is wrapped in it.
    final RenderParagraph drawn = tester.renderObject(
      find.descendant(
        of: find.text(text),
        matching: find.byType(RichText),
        matchRoot: true,
      ),
    );
    expect(
      drawn.getMaxIntrinsicWidth(double.infinity),
      lessThanOrEqualTo(drawn.size.width + 1),
      reason: text,
    );
  }

  /// Lets the song end, and checks that [song] follows.
  Future<void> followsWith(RotorRobot rotor, String song) async {
    rotor.player.skipToEnd();
    await rotor.seeNowPlaying(song);
  }

  group('playing from a list starts the chosen song, then the next one:', () {
    testWidgets('a playlist', (WidgetTester tester) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final List<String> songs = names(
        rotor.spotify.catalog.playlistSongs['playlist1']!,
      );
      await rotor.go(<String>['Music', 'Playlists', 'Rainy Commute', songs[1]]);
      await rotor.seeNowPlaying(songs[1]);
      expect(rotor.player.contextUri, 'spotify:playlist:playlist1');
      await followsWith(rotor, songs[2]);
    });

    testWidgets('a song that is in a playlist twice', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final List<String> songs = names(
        rotor.spotify.catalog.playlistSongs['playlist2']!,
      );
      await rotor.go(<String>['Music', 'Playlists', 'Twice Around']);
      // Shuffle comes first.
      await rotor.waitUntil('4 songs', () => rotor.rowTitles.length == 5);
      await rotor.turn(2);
      expect(rotor.highlighted, songs[2]);
      await rotor.center();
      await rotor.seeNowPlaying(songs[2]);
      await followsWith(rotor, songs[3]);
    });

    testWidgets('a followed playlist, as a whole', (WidgetTester tester) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.go(<String>['Music', 'Playlists', 'Someone Else’s Mix']);
      await rotor.seeNowPlaying(
        nameOf(rotor.spotify.catalog.playlistSongs['playlist3']!.first),
      );
      expect(rotor.player.contextUri, 'spotify:playlist:playlist3');
    });

    testWidgets('an album', (WidgetTester tester) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final List<String> songs = names(
        rotor.spotify.catalog.albumSongs['album3']!,
      );
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio', songs[4]]);
      await rotor.seeNowPlaying(songs[4]);
      await rotor.see('Kitchen Radio');
      await rotor.see('Marlow & Finch');
      await followsWith(rotor, songs[5]);
    });

    testWidgets('an album of an artist', (WidgetTester tester) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final List<String> songs = names(
        rotor.spotify.catalog.albumSongs['album2']!,
      );
      await rotor.go(<String>[
        'Music',
        'Artists',
        'The Paper Lanterns',
        'All Albums',
        'Slow Tide',
        songs[0],
      ]);
      await rotor.seeNowPlaying(songs[0]);
      await followsWith(rotor, songs[1]);
    });

    testWidgets('Liked Songs, past the first page', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final List<String> songs = likedSongs(rotor.spotify);
      await rotor.go(<String>['Music', 'Liked Songs', songs[55]]);
      await rotor.seeNowPlaying(songs[55]);
      await followsWith(rotor, songs[56]);
    });

    testWidgets('Songs, in the order of the liked songs', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final List<String> liked = likedSongs(rotor.spotify);
      final List<String> sorted = List<String>.of(liked)..sort();
      await rotor.go(<String>['Music', 'Songs', sorted[3]]);
      await rotor.seeNowPlaying(sorted[3]);
      await followsWith(
        rotor,
        liked[(liked.indexOf(sorted[3]) + 1) % liked.length],
      );
    });

    testWidgets('Top 25', (WidgetTester tester) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await connect(rotor);
      await rotor.go(<String>['Music', 'Playlists', 'Top 25']);
      await rotor.waitUntil(
        'the songs',
        () => rotor.rowTitles.firstOrNull?.startsWith('1. ') ?? false,
      );
      final List<String> rows = rotor.rowTitles;
      await rotor.choose(rows[1]);
      await rotor.seeNowPlaying(rows[1].substring(3));
      await followsWith(rotor, rows[2].substring(3));
    });

    testWidgets('Recently Played, also once connected', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final List<String> songs = names(
        rotor.spotify.catalog.albumSongs['album1']!,
      );
      await rotor.go(<String>['Stats', 'Recently Played', songs[2]]);
      await rotor.seeNowPlaying(songs[2]);
      expect(rotor.spotify.connected, isTrue);
      await rotor.menu();
      // While connected, a list plays on Spotify's active device, and the
      // song after it follows. The newest play is first.
      await rotor.choose(songs[1]);
      await rotor.seeNowPlaying(songs[1]);
      await followsWith(rotor, songs[0]);
    });
  });

  group('Now Playing', () {
    testWidgets('moves on, pauses, scrubs, skips and goes back', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final List<String> songs = names(
        rotor.spotify.catalog.albumSongs['album1']!,
      );
      expect(rotor.playIndicator, isNull);
      expect(rotor.rowTitles, isNot(contains('Now Playing')));
      await rotor.go(<String>['Music', 'Albums', 'Harbour Lights', songs[1]]);
      await rotor.seeNowPlaying(songs[1]);
      await rotor.seePlayIndicator(PlayIndicator.playing);
      await rotor.waitUntil(
        'the cover',
        () => find
            .descendant(
              of: find.byType(AlbumArt),
              matching: find.byType(RawImage),
            )
            .evaluate()
            .isNotEmpty,
      );

      // The time moves by itself, and stands still while paused.
      await rotor.waitUntil(
        'three seconds to pass',
        () => rotor.elapsed >= const Duration(seconds: 3),
      );
      await rotor.playPause();
      await rotor.seePlayIndicator(PlayIndicator.paused);
      final Duration paused = rotor.elapsed;
      await tester.pump(const Duration(milliseconds: 1500));
      expect(rotor.elapsed, paused);
      expect(
        (rotor.elapsed + rotor.remaining - rotor.player.duration).abs(),
        lessThanOrEqualTo(const Duration(seconds: 1)),
      );

      // Each step scrubs five seconds, and one seek follows the turn.
      rotor.spotify.remoteCalls.clear();
      await rotor.turn(6);
      await rotor.waitUntil(
        'the seek',
        () => rotor.player.position >= paused + const Duration(seconds: 30),
      );
      expect(
        rotor.spotify.remoteCalls.where(
          (String call) => call.startsWith('seekTo'),
        ),
        hasLength(1),
      );
      expect(
        (rotor.elapsed - rotor.player.position).abs(),
        lessThanOrEqualTo(const Duration(seconds: 1)),
      );
      await rotor.playPause();
      await rotor.seePlayIndicator(PlayIndicator.playing);

      await rotor.next();
      await rotor.seeNowPlaying(songs[2]);
      expect(rotor.elapsed, lessThan(const Duration(seconds: 5)));
      await rotor.previous();
      await rotor.seeNowPlaying(songs[1]);

      // MENU leaves the song playing, one press from the main menu.
      await rotor.menu();
      await rotor.seeScreen('Harbour Lights');
      expect(rotor.highlighted, songs[1]);
      await rotor.home();
      await rotor.seePlayIndicator(PlayIndicator.playing);
      await rotor.choose('Now Playing');
      await rotor.seeNowPlaying(songs[1]);
    });

    testWidgets('follows changes made in the Spotify app', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.go(<String>['Music', 'Albums', 'Rain Check']);
      await rotor.waitUntil('the songs', () => rotor.rowTitles.length > 1);
      await rotor.center();
      await rotor.seeScreen('Now Playing');

      final Json other = rotor.spotify.catalog.albumSongs['album3']!.first;
      rotor.player.start(<String>[FakeCatalog.uriOf(other)]);
      await rotor.seeNowPlaying(nameOf(other));
      rotor.player.pause();
      await rotor.seePlayIndicator(PlayIndicator.paused);
      rotor.player
        ..seek(const Duration(seconds: 90))
        ..resume();
      await rotor.waitUntil(
        'the new position',
        () => rotor.elapsed >= const Duration(seconds: 90),
      );
      await rotor.seePlayIndicator(PlayIndicator.playing);
    });

    testWidgets('keeps the Live Activity up to date', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final List<String> songs = names(
        rotor.spotify.catalog.albumSongs['album7']!,
      );
      await rotor.go(<String>['Music', 'Albums', 'Rain Check', songs[0]]);
      await rotor.seeNowPlaying(songs[0]);
      await rotor.waitUntil(
        'the activity, with its buttons',
        () =>
            rotor.activity?['title'] == songs[0] &&
            rotor.activity?['controlsEnabled'] == true,
      );
      expect(rotor.keepaliveRuns, isTrue);
      expect(rotor.activity?['isPaused'], isFalse);

      // In the background, the keepalive holds the connection.
      await rotor.leave();
      rotor.player.next();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(rotor.activity?['title'], songs[1]);
      rotor.player.pause();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(rotor.activity?['isPaused'], isTrue);
      await rotor.comeBack();
      await rotor.seeNowPlaying(songs[1]);
    });
  });

  group('a list without a Spotify URI, picked before Rotor connects,', () {
    /// Plays the second song of Top 25, and answers the third.
    Future<String> playFromTop25(RotorRobot rotor) async {
      await rotor.go(<String>['Music', 'Playlists', 'Top 25']);
      await rotor.waitUntil(
        'the songs',
        () => rotor.rowTitles.firstOrNull?.startsWith('1. ') ?? false,
      );
      final List<String> rows = rotor.rowTitles;
      await rotor.choose(rows[1]);
      await rotor.seeNowPlaying(rows[1].substring(3));
      return rows[2].substring(3);
    }

    testWidgets('starts the chosen song', (WidgetTester tester) async {
      await playFromTop25(await RotorRobot.install(tester));
    });

    // Known gap: Rotor learns the phone's Spotify device only after a first
    // play, so on a fresh install the Web API has none to play the list on.
    // App Remote can't play a list of songs, so the chosen song plays on its
    // own. See "Playing a list of tracks" in docs/playback.md.
    testWidgets('goes on with the next one', skip: true, (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await followsWith(rotor, await playFromTop25(rotor));
    });

    // Known gap: with Spotify closed, the Web API doesn't find the phone,
    // which leaves App Remote, as above.
    testWidgets('goes on with the next one with Spotify closed', skip: true, (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(
        tester,
        prepare: (FakeSpotify spotify) => spotify.running = false,
      );
      await followsWith(rotor, await playFromTop25(rotor));
    });
  });

  group('shuffle', () {
    testWidgets('Shuffle Songs plays the liked songs shuffled', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.choose('Shuffle Songs');
      await rotor.seeScreen('Now Playing');
      expect(rotor.player.shuffle, isTrue);
      expect(rotor.player.contextUri, endsWith(':collection'));
      final String first = rotor.player.currentName!;
      final String second = nameOf(
        rotor.spotify.catalog.tracks[rotor.player.upcoming[1]],
      );
      await rotor.seeNowPlaying(first);
      await rotor.next();
      await rotor.seeNowPlaying(second);
    });

    testWidgets('Now Playing shows it, also when it changes in Spotify', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      Future<void> seeIcon({required bool shown}) => rotor.waitUntil(
        shown ? 'the shuffle icon' : 'no shuffle icon',
        () => find.byType(ShuffleIcon).evaluate().isNotEmpty == shown,
      );
      await rotor.choose('Shuffle Songs');
      await rotor.seeScreen('Now Playing');
      await seeIcon(shown: true);
      for (final bool on in <bool>[false, true]) {
        rotor.player.setShuffle(on);
        await seeIcon(shown: on);
      }
      await rotor.home();
      final List<String> songs = names(
        rotor.spotify.catalog.albumSongs['album3']!,
      );
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio', songs[2]]);
      await rotor.seeNowPlaying(songs[2]);
      await seeIcon(shown: false);
    });

    testWidgets('a song picked after it plays its list in order', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.choose('Shuffle Songs');
      await rotor.seeScreen('Now Playing');
      await rotor.home();
      final List<String> songs = names(
        rotor.spotify.catalog.albumSongs['album3']!,
      );
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio', songs[2]]);
      await rotor.seeNowPlaying(songs[2]);
      expect(rotor.player.shuffle, isFalse);
      await followsWith(rotor, songs[3]);
    });

    testWidgets('Album of the Day plays its album from the first song', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.choose('Shuffle Songs');
      await rotor.seeScreen('Now Playing');
      await rotor.home();
      await rotor.go(<String>['Music', 'Album of the Day']);
      await rotor.waitUntil('the album', () => rotor.highlighted != null);
      final String album = rotor.highlighted!;
      await rotor.center();
      await rotor.seeScreen('Now Playing');
      await rotor.see(album);
      expect(rotor.player.shuffle, isFalse);
      expect(rotor.player.current!['track_number'], 1);
    });

    for (final (String kind, List<String> path, String uri)
        in <(String, List<String>, String)>[
          (
            'an artist',
            <String>['Artists', 'The Paper Lanterns'],
            'spotify:artist:artist1',
          ),
          (
            'a playlist',
            <String>['Playlists', 'Rainy Commute'],
            'spotify:playlist:playlist1',
          ),
          (
            'an album',
            <String>['Albums', 'Kitchen Radio'],
            'spotify:album:album3',
          ),
        ]) {
      testWidgets('$kind plays shuffled from its own screen', (
        WidgetTester tester,
      ) async {
        final RotorRobot rotor = await RotorRobot.install(tester);
        await rotor.go(<String>['Music', ...path]);
        await rotor.waitUntil('the rows', () => rotor.rowTitles.length > 2);
        // Above the first song, in view.
        expect(rotor.rowTitles.first, 'Shuffle');
        expect(rotor.highlighted == 'Shuffle', kind == 'an artist');
        await rotor.choose('Shuffle');
        await rotor.seeScreen('Now Playing');
        expect(rotor.player.shuffle, isTrue);
        expect(rotor.player.contextUri, uri);
        final String second = nameOf(
          rotor.spotify.catalog.tracks[rotor.player.upcoming[1]],
        );
        await rotor.seeNowPlaying(rotor.player.currentName!);
        await followsWith(rotor, second);

        await rotor.menu();
        await rotor.seeScreen(path.last);
        expect(rotor.highlighted, 'Shuffle');
      });
    }

    for (final (String kind, String name, String uri)
        in <(String, String, String)>[
          ('of the user', 'Rainy Commute', 'spotify:playlist:playlist1'),
          (
            'whose songs Spotify does not share',
            'Someone Else’s Mix',
            'spotify:playlist:playlist3',
          ),
        ]) {
      testWidgets('a playlist $kind shuffles from its options', (
        WidgetTester tester,
      ) async {
        final RotorRobot rotor = await RotorRobot.install(tester);
        await rotor.go(<String>['Music', 'Playlists']);
        await rotor.highlight(name);
        await rotor.holdCenter();
        await rotor.seeScreen(name);
        expect(rotor.rowTitles, <String>['Shuffle']);
        await rotor.center();
        await rotor.seeScreen('Now Playing');
        expect(rotor.player.shuffle, isTrue);
        expect(rotor.player.contextUri, uri);
        final String second = nameOf(
          rotor.spotify.catalog.tracks[rotor.player.upcoming[1]],
        );
        await followsWith(rotor, second);

        await rotor.menu();
        await rotor.seeScreen('Playlists');
        expect(rotor.highlighted, name);

        if (name == 'Rainy Commute') {
          // Holding Shuffle on its own screen opens the same options.
          await rotor.center();
          await rotor.highlight('Shuffle');
          final int plays = rotor.spotify.plays;
          expect(plays, greaterThan(0));
          await rotor.holdCenter();
          await rotor.waitUntil(
            'the options',
            () => rotor.rowTitles.length == 1,
          );
          expect(rotor.spotify.plays, plays);
        }
      });
    }

    testWidgets('an album shuffles from its options, and a song of it still '
        'plays in order', (WidgetTester tester) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.go(<String>['Music', 'Albums']);
      await rotor.highlight('Kitchen Radio');
      await rotor.holdCenter();
      await rotor.choose('Shuffle');
      await rotor.seeScreen('Now Playing');
      expect(rotor.player.shuffle, isTrue);
      expect(rotor.player.contextUri, 'spotify:album:album3');

      // MENU goes back to the list, not to the options.
      await rotor.menu();
      await rotor.seeScreen('Albums');
      final List<String> songs = names(
        rotor.spotify.catalog.albumSongs['album3']!,
      );
      await rotor.choose('Kitchen Radio');
      await rotor.highlight('Shuffle');

      // Holding Shuffle there opens the same options and plays nothing.
      final int plays = rotor.spotify.plays;
      expect(plays, greaterThan(0));
      await rotor.holdCenter();
      await rotor.see('Get Info');
      expect(rotor.spotify.plays, plays);
      await rotor.menu();
      await rotor.choose(songs[2]);
      await rotor.seeNowPlaying(songs[2]);
      expect(rotor.player.shuffle, isFalse);
      await followsWith(rotor, songs[3]);
    });
  });

  group('episodes', () {
    testWidgets('resume, skip within the episode and follow the speed', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      const String half = 'Episode 2: Platform Nine';
      await rotor.go(<String>['Podcasts', 'The Lost Umbrella']);
      await rotor.see(half);
      expect(rotor.detailOf('Episode 3: The Turnstile'), '42:00');
      expect(rotor.detailOf(half), '26 min left');
      expect(rotor.detailOf('Episode 1: Left on the Bench'), 'Played');
      await rotor.choose(half);
      await rotor.seeNowPlaying(half);
      await rotor.see('The Lost Umbrella');
      await rotor.waitUntil(
        'the episode to resume',
        () => rotor.player.position >= const Duration(minutes: 12),
      );
      await rotor.waitUntil(
        'the time to follow',
        () => rotor.elapsed >= const Duration(minutes: 12),
      );

      final Duration before = rotor.player.position;
      await rotor.next();
      await rotor.waitUntil(
        'the skip forward',
        () => rotor.player.position >= before + const Duration(seconds: 29),
      );
      final Duration ahead = rotor.player.position;
      await rotor.previous();
      await rotor.waitUntil(
        'the skip back',
        () => rotor.player.position < ahead - const Duration(seconds: 5),
      );
      expect(rotor.player.currentName, half);

      await rotor.home();
      await rotor.go(<String>['Settings', 'Podcasts', 'Speed', '1.5×']);
      await rotor.waitUntil(
        'the speed',
        () => rotor.player.podcastSpeed == 1.5,
      );
    });

    testWidgets('one stopped here resumes there the next time', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      const String episode = 'Episode 3: The Turnstile';
      await rotor.go(<String>['Podcasts', 'The Lost Umbrella', episode]);
      await rotor.seeNowPlaying(episode);
      rotor.player.seek(const Duration(minutes: 5));
      await rotor.home();
      await rotor.go(<String>['Music', 'Albums', 'Rain Check']);
      await rotor.waitUntil('the songs', () => rotor.rowTitles.length > 1);
      await rotor.center();
      await rotor.waitUntil('a song to play', () => !rotor.player.isEpisode);
      await rotor.home();
      await rotor.go(<String>['Podcasts', 'The Lost Umbrella']);
      await rotor.see(episode);
      expect(rotor.detailOf(episode), '37 min left');
      await rotor.choose(episode);
      await rotor.waitUntil(
        'the episode to resume',
        () =>
            rotor.player.currentName == episode &&
            rotor.player.position >= const Duration(minutes: 5),
      );
    });
  });

  group(
    'a song from Search plays on in its album, not with the other results,',
    () {
      const String query = 'lantern';

      /// Searches for an artist with two albums, plays the last song but one
      /// of the first album from all the songs found, and lets it end. Only
      /// the last song of that album follows, though more were found.
      Future<void> playsInAlbum(RotorRobot rotor) async {
        final List<Json> songs = rotor.spotify.catalog.albumSongs['album1']!;
        final String chosen = nameOf(songs[songs.length - 2]);
        await rotor.go(<String>['Music', 'Search']);
        await rotor.seeScreen('Search');
        await rotor.tester.enterText(find.byType(EditableText), query);
        await rotor.see('All Songs');
        await rotor.see('Artist');
        // Right after new results show, a press does nothing.
        await rotor.tester.pump(SearchScreen.replacedPause);
        await rotor.choose('All Songs');
        await rotor.waitUntil(
          'the songs',
          () => rotor.title != 'Search' && rotor.rowTitles.length > 2,
        );
        await rotor.choose(chosen);
        await rotor.seeNowPlaying(chosen);
        expect(rotor.player.contextUri, 'spotify:album:album1');
        expect(rotor.player.upcoming, <String>[
          FakeCatalog.uriOf(songs[songs.length - 2]),
          FakeCatalog.uriOf(songs.last),
        ]);
        await followsWith(rotor, nameOf(songs.last));
      }

      testWidgets('and Search keeps the query', (WidgetTester tester) async {
        final RotorRobot rotor = await RotorRobot.install(tester);
        await connect(rotor);
        await playsInAlbum(rotor);
        await rotor.home();
        await rotor.go(<String>['Music', 'Search']);
        await rotor.see('All Songs');
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .controller
              .text,
          query,
        );
        expect(find.byKey(SearchScreen.fieldKey), findsOneWidget);
      });

      testWidgets('also as the first song after installing', (
        WidgetTester tester,
      ) async {
        await playsInAlbum(await RotorRobot.install(tester));
      });

      testWidgets('also with Spotify closed', (WidgetTester tester) async {
        final RotorRobot rotor = await RotorRobot.install(
          tester,
          prepare: (FakeSpotify spotify) => spotify.running = false,
        );
        await playsInAlbum(rotor);
      });

      testWidgets('also with Similar Songs off, when nothing is sent', (
        WidgetTester tester,
      ) async {
        final RotorRobot rotor = await RotorRobot.install(
          tester,
          prepare: (FakeSpotify spotify) => spotify.knowsSimilarSongs = true,
        );
        await rotor.go(<String>['Settings', 'Similar Songs', 'After Search']);
        await rotor.home();
        await playsInAlbum(rotor);
        expect(rotor.spotify.similarRequests, isEmpty);
      });
    },
  );

  testWidgets('similar songs follow a song from Search, and Previous goes back '
      'to it', (WidgetTester tester) async {
    final RotorRobot rotor = await RotorRobot.install(
      tester,
      prepare: (FakeSpotify spotify) => spotify.knowsSimilarSongs = true,
    );
    final Json chosen = rotor.spotify.catalog.albumSongs['album1']!.first;
    await rotor.go(<String>['Music', 'Search']);
    await rotor.seeScreen('Search');
    await tester.enterText(find.byType(EditableText), nameOf(chosen));
    // The field shows the same text, so only a row counts.
    await rotor.waitUntil(
      'the result',
      () => rotor.rowTitles.contains(nameOf(chosen)),
    );
    // Right after new results show, a press does nothing.
    await tester.pump(SearchScreen.replacedPause);
    await rotor.choose(nameOf(chosen));
    await rotor.seeNowPlaying(nameOf(chosen));
    await rotor.waitUntil(
      'the similar songs',
      () =>
          rotor.spotify.similarRequests.length == 3 &&
          rotor.spotify.requests.contains('GET albums/album1/tracks'),
    );
    // The song plays on in its album meanwhile.
    expect(rotor.player.contextUri, 'spotify:album:album1');
    expect(rotor.player.currentName, nameOf(chosen));
    // Only its title and artist were sent.
    expect(
      rotor.spotify.similarRequests.first,
      '/acr-lookup/json [{"artist_credit_name":"The Paper Lanterns",'
      '"recording_name":"${nameOf(chosen)}"}]',
    );

    rotor.player.skipToEnd();
    await rotor.waitUntil(
      'a song by another artist',
      () =>
          rotor.player.contextUri == null &&
          rotor.player.currentName != nameOf(chosen),
    );
    final List<String> upcoming = rotor.player.upcoming;
    expect(upcoming, isNot(contains(FakeCatalog.uriOf(chosen))));
    expect(upcoming.toSet(), hasLength(upcoming.length));
    await rotor.seeNowPlaying(rotor.player.currentName!);

    await rotor.previous();
    await rotor.seeNowPlaying(nameOf(chosen));
  });

  testWidgets('typing on and pressing quickly in Search never plays a song of '
      'the last search', (WidgetTester tester) async {
    final RotorRobot rotor = await RotorRobot.install(tester);
    await rotor.go(<String>['Music', 'Search']);
    await rotor.seeScreen('Search');
    await tester.enterText(find.byType(EditableText), 'marlow');
    await rotor.see('All Songs');
    final String old = rotor.rowTitles.first;

    // The rows are still those of the last search when the press comes.
    await tester.enterText(find.byType(EditableText), 'vector');
    await tester.pump();
    expect(rotor.rowTitles.first, old);
    await rotor.center();
    expect(rotor.title, 'Search');
    expect(rotor.playIndicator, isNull);

    await rotor.waitUntil(
      'the new results',
      () => rotor.rowTitles.isNotEmpty && rotor.rowTitles.first != old,
    );
    await rotor.see('All Songs');
    // Turning as soon as they show, then pressing once they were there for
    // a moment, plays the song highlighted.
    await rotor.turn(1);
    final String chosen = rotor.highlighted!;
    expect(chosen, rotor.rowTitles[1]);
    await tester.pump(SearchScreen.replacedPause);
    await rotor.center();
    await rotor.seeNowPlaying(chosen);
    expect(chosen, isNot(old));
  });

  group('holding the center button', () {
    /// Opens the options of the song or album highlighted or playing, and
    /// answers Remove from Library's question with [answer].
    Future<void> remove(RotorRobot rotor, {required String answer}) async {
      await rotor.holdCenter();
      await rotor.choose('Remove from Library');
      await rotor.seeScreen('Remove from Library?');
      expect(rotor.highlighted, 'Cancel');
      await rotor.choose(answer);
    }

    /// Checks cancelling, removing and adding again, starting on [screen].
    Future<void> changeLibrary(RotorRobot rotor, Json song) async {
      final String screen = rotor.title;
      final String uri = FakeCatalog.uriOf(song);
      expect(rotor.spotify.isSaved(uri), isTrue);

      await remove(rotor, answer: 'Cancel');
      await rotor.seeScreen(nameOf(song));
      expect(rotor.spotify.isSaved(uri), isTrue);
      await rotor.menu();
      await rotor.seeScreen(screen);

      await remove(rotor, answer: 'Remove from Library');
      await rotor.see('Removed from Library');
      await rotor.seeScreen(screen);
      expect(rotor.spotify.isSaved(uri), isFalse);

      // Adding asks nothing.
      await rotor.holdCenter();
      await rotor.choose('Add to Library');
      await rotor.see('Added to Library');
      await rotor.seeScreen(screen);
      expect(rotor.spotify.isSaved(uri), isTrue);
      expect(
        rotor.spotify.requests.where(
          (String line) => line == 'DELETE me/library',
        ),
        hasLength(1),
      );
      expect(
        rotor.spotify.requests.where((String line) => line == 'PUT me/library'),
        hasLength(1),
      );
    }

    testWidgets('on a song row removes it, if sure, and adds it again', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final Json song = rotor.spotify.catalog.albumSongs['album3']![2];
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio']);
      await rotor.highlight(nameOf(song));
      await changeLibrary(rotor, song);

      // Added last, so it leads the liked songs.
      await rotor.home();
      await rotor.go(<String>['Music', 'Liked Songs']);
      await rotor.waitUntil(
        'the song first',
        () => rotor.rowTitles.firstOrNull == nameOf(song),
      );
    });

    testWidgets('on Now Playing does the same for the song playing', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final Json song = rotor.spotify.catalog.albumSongs['album3']![2];
      await rotor.go(<String>[
        'Music',
        'Albums',
        'Kitchen Radio',
        nameOf(song),
      ]);
      await rotor.seeNowPlaying(nameOf(song));
      await changeLibrary(rotor, song);
      await rotor.seeNowPlaying(nameOf(song));
    });

    testWidgets('a song removed elsewhere is not added by a confirmed remove', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final Json song = rotor.spotify.catalog.albumSongs['album3']![2];
      final String uri = FakeCatalog.uriOf(song);
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio']);
      await rotor.highlight(nameOf(song));
      await rotor.holdCenter();
      await rotor.choose('Remove from Library');
      await rotor.seeScreen('Remove from Library?');

      rotor.spotify.removeElsewhere(uri);
      // The options check the song again after a new login.
      final int checks = rotor.spotify.libraryChecks;
      await rotor.logInAgain();
      await rotor.waitUntil(
        'the song to be checked again',
        () => rotor.spotify.libraryChecks > checks,
      );
      expect(rotor.title, 'Remove from Library?');
      await rotor.choose('Remove from Library');
      await rotor.seeScreen(nameOf(song));
      await rotor.see('Add to Library');
      await tester.pump(const Duration(seconds: 1));
      expect(rotor.spotify.isSaved(uri), isFalse);
      expect(
        rotor.spotify.requests.where(
          (String line) =>
              line == 'PUT me/library' || line == 'DELETE me/library',
        ),
        isEmpty,
      );
    });

    testWidgets('Try Again asks nothing while Spotify wants Rotor to wait', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.go(<String>['Music', 'Liked Songs']);
      await rotor.waitUntil('the songs', () => rotor.highlighted != null);
      // For the song, and for its artist if that has to be asked too. Rotor
      // waits at least a minute after a used-up quota.
      rotor.spotify.failNext(
        'GET me/library/contains',
        429,
        times: 2,
        reason: 'QUOTA_EXCEEDED',
      );
      await rotor.holdCenter();
      await rotor.see('Try Again');
      final String message = const SpotifyQuotaExceeded().message;
      await rotor.see(message);
      final List<String> rows = rotor.rowTitles;
      final int checks = rotor.spotify.libraryChecks;

      await rotor.highlight('Try Again');
      for (int i = 0; i < 3; i++) {
        await rotor.center();
      }
      // The press shows "Loading…" for a moment, then the message is back.
      await tester.pump(const Duration(seconds: 1));
      await rotor.see(message);
      expect(rotor.spotify.libraryChecks, checks);
      expect(rotor.rowTitles, rows);
      expect(rotor.highlighted, 'Try Again');
    });

    testWidgets('a change Spotify refuses can be tried again', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.go(<String>['Music', 'Albums']);
      await rotor.highlight('Kitchen Radio');
      // The app retries a server error once by itself.
      rotor.spotify.failNext('DELETE me/library', 500, times: 2);
      await remove(rotor, answer: 'Remove from Library');
      await rotor.waitUntil(
        'both tries to fail',
        () =>
            rotor.spotify.requests
                .where((String line) => line == 'DELETE me/library')
                .length ==
            2,
      );
      expect(rotor.spotify.isSaved('spotify:album:album3'), isTrue);
      await rotor.seeScreen('Kitchen Radio');
      await rotor.choose('Remove from Library');
      await rotor.seeScreen('Remove from Library?');
      await rotor.choose('Remove from Library');
      await rotor.see('Removed from Library');
      expect(rotor.spotify.isSaved('spotify:album:album3'), isFalse);
    });

    testWidgets('Get Info shows the right song, from Now Playing too', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final Json song = rotor.spotify.catalog.albumSongs['album1']![1];
      await rotor.go(<String>[
        'Music',
        'Albums',
        'Harbour Lights',
        nameOf(song),
      ]);
      await rotor.seeNowPlaying(nameOf(song));
      await rotor.holdCenter();
      await rotor.choose('Get Info');
      await rotor.seeScreen(nameOf(song));
      await rotor.waitUntil(
        'the info',
        () => rotor.rowTitles.contains('Length'),
      );
      expect(rotor.detailOf('Album'), 'Harbour Lights');
      expect(rotor.detailOf('Artist'), 'The Paper Lanterns');
      expect(rotor.detailOf('Last Played'), startsWith('Today'));
    });
  });

  testWidgets('a finished song shows in History, which plays in order', (
    WidgetTester tester,
  ) async {
    final RotorRobot rotor = await RotorRobot.install(tester);
    await connect(rotor);
    await rotor.go(<String>['Stats', 'History']);
    await rotor.see('Today');
    await rotor.see('Yesterday');
    await rotor.choose('Yesterday');
    await rotor.seeScreen('Yesterday');
    await rotor.center();
    final List<String> songs = names(
      rotor.spotify.catalog.albumSongs['album3']!,
    ).take(5).toList();
    await rotor.waitUntil('the songs', () => rotor.rowTitles.length == 5);
    expect(rotor.rowTitles, songs);
    await rotor.choose(songs[3]);
    await rotor.seeNowPlaying(songs[3]);
    await followsWith(rotor, songs[4]);

    await rotor.home();
    await rotor.go(<String>['Stats', 'Recently Played']);
    await rotor.waitUntil(
      'the finished song first',
      () => rotor.rowTitles.firstOrNull == songs[3],
    );
  });

  testWidgets('every chart shows', (WidgetTester tester) async {
    final RotorRobot rotor = await RotorRobot.install(tester);
    await rotor.go(<String>['Stats', 'Charts']);
    await rotor.waitUntil('the charts', () => rotor.highlighted != null);
    int charts = 0;
    while (true) {
      final String chart = rotor.highlighted!;
      await rotor.center();
      await rotor.waitUntil(
        'the chart "$chart"',
        () =>
            rotor.title == chart &&
            find.byType(ChartView).evaluate().isNotEmpty,
      );
      expect(find.byKey(ChartScreen.messageKey), findsNothing, reason: chart);
      charts++;
      await rotor.menu();
      await rotor.seeScreen('Charts');
      await rotor.turn(1);
      if (rotor.highlighted == chart) {
        break;
      }
    }
    expect(charts, greaterThan(8));
  });

  testWidgets('a hint tells that holding center opens options, in lists and on '
      'Now Playing, until it was held there', (WidgetTester tester) async {
    final RotorRobot rotor = await RotorRobot.install(tester);
    final List<String> songs = names(
      rotor.spotify.catalog.albumSongs['album3']!,
    );
    Future<void> openAlbum() async {
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio']);
      await rotor.highlight(songs[1]);
    }

    /// Waits longer than the hint needs to show.
    Future<void> rest() async {
      await tester.pump(HoldHint.rest + const Duration(seconds: 1));
    }

    await openAlbum();
    await rotor.see(HoldHint.text);
    // It goes away by itself.
    await rotor.see('Kitchen Radio');
    await rotor.holdCenter();
    await rotor.seeScreen(songs[1]);
    await rotor.menu();

    await rotor.choose(songs[1]);
    await rotor.seeNowPlaying(songs[1]);
    await rotor.see(HoldHint.text);

    // Held in a list, but not on Now Playing yet.
    await rotor.relaunch();
    await openAlbum();
    await rest();
    expect(find.text(HoldHint.text), findsNothing);
    await rotor.choose(songs[1]);
    await rotor.seeNowPlaying(songs[1]);
    await rotor.see(HoldHint.text);
    await rotor.holdCenter();
    await rotor.seeScreen(songs[1]);

    await rotor.relaunch();
    await openAlbum();
    await rotor.choose(songs[1]);
    await rotor.seeNowPlaying(songs[1]);
    await rest();
    expect(find.text(HoldHint.text), findsNothing);
  });

  testWidgets('settings and the login survive a relaunch', (
    WidgetTester tester,
  ) async {
    final RotorRobot rotor = await RotorRobot.install(tester);
    await rotor.go(<String>['Settings', 'Large Text']);
    await rotor.choose('Click Sound');
    await rotor.go(<String>['Backlight', '1 Minute']);
    await rotor.menu();
    await rotor.go(<String>['Sorting', 'Songs', 'Date Added']);

    await rotor.relaunch();
    await rotor.choose('Settings');
    await rotor.seeScreen('Settings');
    expect(rotor.detailOf('Haptics'), 'On');
    expect(rotor.detailOf('Click Sound'), 'Off');
    expect(rotor.detailOf('Large Text'), 'On');
    expect(rotor.detailOf('Backlight'), '1 Minute');
    await rotor.choose('Sorting');
    await rotor.seeScreen('Sorting');
    expect(rotor.detailOf('Songs'), 'Date Added');
    await rotor.home();
    await rotor.go(<String>['Music', 'Songs']);
    await rotor.waitUntil(
      'the newest liked song first',
      () => rotor.rowTitles.firstOrNull == likedSongs(rotor.spotify).first,
    );
  });

  testWidgets('logging in shows the library, and logging out hides it', (
    WidgetTester tester,
  ) async {
    final RotorRobot rotor = await RotorRobot.install(tester, loggedIn: false);
    await rotor.go(<String>['Music', 'Log in to Spotify']);
    await rotor.see('Playlists');
    await rotor.go(<String>['Albums', 'Kitchen Radio']);
    await rotor.home();
    await rotor.go(<String>['Settings', 'Spotify']);
    await rotor.see(FakeCatalog.userName);
    await rotor.choose('Log Out');
    await rotor.seeScreen('Log Out?');
    await rotor.choose('Log Out');
    await rotor.see('Log In');
    await rotor.home();
    await rotor.choose('Music');
    await rotor.see('Log in to Spotify');
    expect(find.text('Albums'), findsNothing);
  });

  group('the connection', () {
    testWidgets('comes back after the background, without a switch', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.go(<String>['Settings', 'Background Updates']);
      await rotor.home();
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio']);
      await rotor.waitUntil('the songs', () => rotor.rowTitles.length > 1);
      await rotor.center();
      await rotor.seeScreen('Now Playing');
      expect(rotor.keepaliveRuns, isFalse);

      await rotor.leave();
      expect(rotor.spotify.connected, isFalse);
      rotor.player.next();
      await rotor.comeBack();
      await rotor.waitUntil('the connection', () => rotor.spotify.connected);
      await rotor.seeNowPlaying(rotor.player.currentName!);
      await rotor.playPause();
      await rotor.waitUntil('the pause', () => rotor.player.paused);
      expect(rotor.spotify.appSwitches, 0);
    });

    testWidgets('lost while playing, comes back with the next press', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio']);
      await rotor.waitUntil('the songs', () => rotor.rowTitles.length > 1);
      await rotor.center();
      await rotor.seeScreen('Now Playing');
      final String song = rotor.player.currentName!;

      rotor.spotify.dropConnection();
      // The song plays on in Spotify, so the time still moves.
      final Duration lost = rotor.elapsed;
      await rotor.waitUntil(
        'the time to move on',
        () => rotor.elapsed >= lost + const Duration(seconds: 2),
      );
      await rotor.playPause();
      await rotor.waitUntil('the pause', () => rotor.player.paused);
      await rotor.seePlayIndicator(PlayIndicator.paused);
      expect(rotor.player.currentName, song);
      expect(rotor.spotify.appSwitches, 0);
    });

    testWidgets('with Spotify closed, playing opens it once', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(
        tester,
        prepare: (FakeSpotify spotify) => spotify.running = false,
      );
      final List<String> songs = names(
        rotor.spotify.catalog.albumSongs['album3']!,
      );
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio', songs[2]]);
      await rotor.seeNowPlaying(songs[2]);
      expect(rotor.spotify.appSwitches, 1);
      await followsWith(rotor, songs[3]);
      await rotor.menu();
      await rotor.choose(songs[5]);
      await rotor.seeNowPlaying(songs[5]);
      expect(rotor.spotify.appSwitches, 1);
    });

    testWidgets('without Spotify or Premium, says why and stays put', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(
        tester,
        prepare: (FakeSpotify spotify) => spotify.installed = false,
      );
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio']);
      await rotor.waitUntil('the songs', () => rotor.rowTitles.length > 1);
      await rotor.center();
      await rotor.see("Spotify isn't installed.");
      expect(rotor.title, 'Kitchen Radio');
      rotor.spotify
        ..installed = true
        ..premium = false;
      await rotor.center();
      await rotor.see('Playing needs Spotify Premium.');
      expect(rotor.title, 'Kitchen Radio');
    });

    testWidgets('offline, a list says so and loads once back online', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(
        tester,
        prepare: (FakeSpotify spotify) => spotify.online = false,
      );
      await rotor.go(<String>['Music', 'Albums']);
      await rotor.see('Could not reach Spotify.');
      rotor.spotify.online = true;
      // Turning past the end of a list tries again.
      for (
        int turns = 0;
        turns < 20 && !rotor.rowTitles.contains('Kitchen Radio');
        turns++
      ) {
        await rotor.turn(1);
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(rotor.rowTitles, contains('Kitchen Radio'));
    });

    testWidgets('slow, a list says it is loading', (WidgetTester tester) async {
      final RotorRobot rotor = await RotorRobot.install(
        tester,
        prepare: (FakeSpotify spotify) =>
            spotify.latency = const Duration(seconds: 2),
      );
      await rotor.go(<String>['Music', 'Albums']);
      await rotor.see('Loading…');
      await rotor.see('Kitchen Radio');
    });
  });

  group('when Rotor opens', () {
    /// Opens Rotor again after an album has played in the Spotify app for a
    /// while, on the phone Rotor knows from an earlier play, and waits until
    /// Rotor has asked what plays. Answers the song.
    Future<(RotorRobot, String)> openAfterMusic(
      WidgetTester tester, {
      void Function(FakeSpotify spotify)? then,
    }) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final FakeSpotify spotify = rotor.spotify;
      await connect(rotor);
      await rotor.waitUntil(
        'the phone to be remembered',
        () => playerReads(rotor) == 1,
      );
      await tester.pump(const Duration(milliseconds: 500));
      spotify.player.start(
        spotify.catalog.albumSongs['album3']!.map(FakeCatalog.uriOf).toList(),
        context: 'spotify:album:album3',
        at: const Duration(seconds: 40),
      );
      then?.call(spotify);
      spotify.remoteCalls.clear();
      await rotor.relaunch();
      await rotor.waitUntil(
        'Rotor to ask what plays',
        () => playerReads(rotor) == 2,
      );
      return (rotor, nameOf(spotify.catalog.albumSongs['album3']!.first));
    }

    /// Checks that Rotor shows nothing playing and left Spotify alone.
    Future<void> showsNothing(WidgetTester tester, RotorRobot rotor) async {
      await tester.pump(const Duration(seconds: 2));
      expect(rotor.rowTitles, isNot(contains('Now Playing')));
      expect(rotor.playIndicator, isNull);
      expect(rotor.spotify.remoteCalls, isEmpty);
      expect(rotor.spotify.appSwitches, 0);
    }

    testWidgets('music that plays already shows without a press', (
      WidgetTester tester,
    ) async {
      final (RotorRobot rotor, String song) = await openAfterMusic(tester);

      await rotor.see('Now Playing');
      await rotor.seePlayIndicator(PlayIndicator.playing);
      // It only connected: the song plays on, and Spotify never opened.
      expect(rotor.spotify.remoteCalls, <String>['connect']);
      expect(rotor.spotify.appSwitches, 0);
      expect(rotor.player.currentName, song);
      expect(rotor.player.paused, isFalse);
      expect(rotor.player.position, greaterThan(const Duration(seconds: 40)));

      await rotor.choose('Now Playing');
      await rotor.seeNowPlaying(song);
      expect(rotor.elapsed, greaterThanOrEqualTo(const Duration(seconds: 40)));
      // Showing it starts nothing beside it, until Rotor is used.
      await tester.pump(const Duration(seconds: 2));
      expect(rotor.activity, isNull);
      expect(rotor.keepaliveRuns, isFalse);

      await rotor.next();
      await rotor.waitUntil(
        'the Live Activity',
        () => rotor.activity != null && rotor.keepaliveRuns,
      );
      expect(rotor.spotify.appSwitches, 0);
    });

    testWidgets('paused music stays paused, and nothing shows', (
      WidgetTester tester,
    ) async {
      final (RotorRobot rotor, _) = await openAfterMusic(
        tester,
        then: (FakeSpotify spotify) => spotify.player.pause(),
      );

      await showsNothing(tester, rotor);
      expect(rotor.player.paused, isTrue);
    });

    testWidgets('a closed Spotify stays closed until a song is chosen', (
      WidgetTester tester,
    ) async {
      final (RotorRobot rotor, _) = await openAfterMusic(
        tester,
        then: (FakeSpotify spotify) => spotify
          ..player.pause()
          ..running = false,
      );

      await showsNothing(tester, rotor);
      expect(rotor.spotify.running, isFalse);

      final String song = nameOf(
        rotor.spotify.catalog.albumSongs['album3']![2],
      );
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio', song]);
      await rotor.seeNowPlaying(song);
      expect(rotor.spotify.appSwitches, 1);
    });
  });

  testWidgets('a chosen speaker keeps playing, also a list picked after', (
    WidgetTester tester,
  ) async {
    final RotorRobot rotor = await RotorRobot.install(tester);
    // Rotor reads the player a moment after a play, to remember the phone,
    // and may have read it before.
    final int before = playerReads(rotor);
    await connect(rotor);
    await rotor.waitUntil(
      'the phone to be remembered',
      () => playerReads(rotor) > before,
    );
    await rotor.go(<String>['Settings', 'Speakers']);
    await rotor.see('Kitchen Speaker');
    await rotor.choose('Kitchen Speaker');
    await rotor.waitUntil(
      'the speaker to play',
      () => rotor.spotify.activeDevice == FakeSpotify.speakerId,
    );
    await rotor.home();
    final List<String> songs = names(
      rotor.spotify.catalog.albumSongs['album1']!,
    );
    await rotor.go(<String>['Stats', 'Recently Played', songs[2]]);
    await rotor.seeNowPlaying(songs[2]);
    expect(rotor.spotify.webPlays, <String?>[null]);
    expect(rotor.spotify.activeDevice, FakeSpotify.speakerId);
    await followsWith(rotor, songs[1]);
  });

  group('holding MENU goes straight to the main menu', () {
    testWidgets('from deep in the menus', (WidgetTester tester) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.go(<String>[
        'Music',
        'Artists',
        'The Paper Lanterns',
        'All Albums',
        'Slow Tide',
      ]);
      await rotor.waitUntil('the songs', () => rotor.rowTitles.length > 1);

      await rotor.holdMenu();

      await rotor.seeScreen('Rotor');
      // Nothing is left behind it: MENU has nowhere to go.
      await rotor.menu();
      expect(rotor.title, 'Rotor');
      expect(rotor.highlighted, 'Music');
    });

    testWidgets('from a question, which changes nothing', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.go(<String>['Settings', 'Spotify', 'Log Out']);
      await rotor.seeScreen('Log Out?');
      await rotor.highlight('Log Out');

      await rotor.holdMenu();

      await rotor.seeScreen('Rotor');
      await rotor.go(<String>['Settings', 'Spotify']);
      expect(rotor.rowTitles, contains('Log Out'));
    });

    testWidgets('from Now Playing, and the song plays on', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio']);
      await rotor.waitUntil('the songs', () => rotor.rowTitles.length > 1);
      await rotor.center();
      await rotor.seeScreen('Now Playing');

      await rotor.holdMenu();

      await rotor.seeScreen('Rotor');
      await rotor.seePlayIndicator(PlayIndicator.playing);
    });

    testWidgets('from Search with the keyboard up', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.go(<String>['Music', 'Search']);
      await rotor.seeScreen('Search');
      await tester.enterText(find.byType(EditableText), 'ra');
      await keyboardUp(tester);

      await rotor.holdMenu();

      await rotor.seeScreen('Rotor');
    });
  });

  testWidgets('offline, the center button tries again, but not at once', (
    WidgetTester tester,
  ) async {
    final RotorRobot rotor = await RotorRobot.install(
      tester,
      prepare: (FakeSpotify spotify) => spotify.online = false,
    );
    int loads() => rotor.spotify.requests
        .where((String request) => request.startsWith('GET me/tracks'))
        .length;
    await rotor.go(<String>['Music', 'Songs']);
    await rotor.see('Could not reach Spotify.');
    rotor.spotify.online = true;

    // Moments after the failure, it says "Loading…" briefly and asks nothing.
    await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
    await rotor.see('Loading…');
    await rotor.see(ListScreen.retryHint);
    expect(loads(), 0);

    await tester.pump(const Duration(seconds: 2));
    await rotor.center();
    await rotor.waitUntil('the songs', () => rotor.highlighted != null);
    expect(loads(), greaterThan(0));
    expect(find.text(ListScreen.retryHint), findsNothing);
  });

  for (final bool keyboard in <bool>[true, false]) {
    testWidgets('offline, the center button tries a search again with the '
        'keyboard ${keyboard ? 'up' : 'down'}', (WidgetTester tester) async {
      final RotorRobot rotor = await RotorRobot.install(
        tester,
        prepare: (FakeSpotify spotify) => spotify.online = false,
      );
      await rotor.go(<String>['Music', 'Search']);
      await rotor.seeScreen('Search');
      await tester.enterText(find.byType(EditableText), 'marlow');
      if (keyboard) {
        await keyboardUp(tester);
      } else {
        FocusManager.instance.primaryFocus?.unfocus();
      }
      await rotor.see('Could not reach Spotify.');
      await rotor.see(ListScreen.retryHint);

      // Both lines show whole, above the keyboard.
      final double bottom =
          (tester.view.physicalSize.height - tester.view.viewInsets.bottom) /
          tester.view.devicePixelRatio;
      for (final Key line in <Key>[
        SearchScreen.statusKey,
        ListScreen.retryHintKey,
      ]) {
        final RenderParagraph text = tester.renderObject(find.byKey(line));
        expect(
          text.getMaxIntrinsicWidth(double.infinity),
          lessThanOrEqualTo(text.size.width + 1),
        );
        expect(tester.getRect(find.byKey(line)).bottom, lessThan(bottom));
      }

      rotor.spotify.online = true;
      await tester.pump(const Duration(seconds: 2));
      await rotor.center();
      await rotor.see('All Songs');
      expect(find.text(ListScreen.retryHint), findsNothing);
    });
  }

  group("The artist's row in a song's options", () {
    /// The artist the first song of [album] credits.
    Json artistOf(RotorRobot rotor, String album) =>
        (rotor.spotify.catalog.albumSongs[album]!.first['artists']!
                    as List<Object?>)
                .single!
            as Json;

    /// Removes the artist called [name] and adds them back, from the options
    /// of what [screen] has highlighted or plays.
    Future<void> changeArtist(
      RotorRobot rotor,
      Json artist, {
      required String song,
      required String screen,
    }) async {
      final String name = nameOf(artist);
      final String uri = FakeCatalog.uriOf(artist);
      await rotor.holdCenter();
      await rotor.see('Remove Artist');
      expect(rotor.highlighted, 'Get Info');
      expect(rotor.rowTitles.last, 'Remove Artist');
      await rotor.choose('Remove Artist');
      await rotor.seeScreen('Remove Artist?');
      expect(rotor.highlighted, 'Cancel');
      await rotor.see("You'll stop following $name in Spotify.");
      await rotor.center();
      await rotor.seeScreen(song);
      expect(rotor.spotify.isSaved(uri), isTrue);

      await rotor.choose('Remove Artist');
      await rotor.seeScreen('Remove Artist?');
      await rotor.choose('Remove Artist');
      await rotor.see('Artist Removed');
      await rotor.seeScreen(screen);
      expect(rotor.spotify.isSaved(uri), isFalse);

      // Adding asks nothing, and the song itself never changes.
      await rotor.holdCenter();
      await rotor.choose('Add Artist');
      await rotor.see('Artist Added');
      await rotor.seeScreen(screen);
      expect(rotor.spotify.isSaved(uri), isTrue);
      for (final String method in <String>['PUT', 'DELETE']) {
        expect(
          rotor.spotify.requests.where(
            (String line) => line == '$method me/library',
          ),
          hasLength(1),
          reason: method,
        );
      }
    }

    testWidgets('on a song row removes the artist, if sure, and adds them '
        'back', (WidgetTester tester) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final Json song = rotor.spotify.catalog.albumSongs['album3']!.first;
      final String album = nameOf(song['album']);
      await rotor.go(<String>['Music', 'Albums', album]);
      await rotor.highlight(nameOf(song));
      await changeArtist(
        rotor,
        artistOf(rotor, 'album3'),
        song: nameOf(song),
        screen: album,
      );
    });

    testWidgets('on Now Playing does the same for the song playing', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final Json song = rotor.spotify.catalog.albumSongs['album3']!.first;
      await rotor.go(<String>[
        'Music',
        'Albums',
        nameOf(song['album']),
        nameOf(song),
      ]);
      await rotor.seeNowPlaying(nameOf(song));
      await changeArtist(
        rotor,
        artistOf(rotor, 'album3'),
        song: nameOf(song),
        screen: 'Now Playing',
      );
      await rotor.seeNowPlaying(nameOf(song));
    });

    testWidgets('lets one of several artists be picked, and only then checks '
        'them', (WidgetTester tester) async {
      const List<String> credited = <String>[
        'The Paper Lanterns',
        'Vector Gardens',
      ];
      final RotorRobot rotor = await RotorRobot.install(
        tester,
        prepare: (FakeSpotify spotify) {
          spotify.catalog.albumSongs['album1']!.first['artists'] = <Json>[
            for (final Json artist in spotify.catalog.artists.values)
              if (credited.contains(nameOf(artist))) artist,
          ];
        },
      );
      final Json song = rotor.spotify.catalog.albumSongs['album1']!.first;
      final String picked = FakeCatalog.uriOf(
        rotor.spotify.catalog.artists.values.firstWhere(
          (Json artist) => nameOf(artist) == credited.last,
        ),
      );
      await rotor.go(<String>['Music', 'Albums', nameOf(song['album'])]);
      await rotor.highlight(nameOf(song));

      await rotor.holdCenter();
      await rotor.see('Remove from Library');
      final int checks = rotor.spotify.libraryChecks;
      await rotor.choose('Artists in Library');
      await rotor.seeScreen('Add or Remove');
      expect(rotor.rowTitles, credited);
      expect(rotor.spotify.libraryChecks, checks);

      await rotor.choose(credited.last);
      await rotor.seeScreen(credited.last);
      await rotor.choose('Remove from Library');
      await rotor.seeScreen('Remove from Library?');
      await rotor.choose('Remove from Library');
      await rotor.see('Removed from Library');
      await rotor.seeScreen('Add or Remove');
      expect(rotor.spotify.isSaved(picked), isFalse);

      await rotor.menu();
      await rotor.seeScreen(nameOf(song['album']));
    });

    testWidgets('offline on Now Playing, one Try Again finds out about the '
        'song and the artist', (WidgetTester tester) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final Json song = rotor.spotify.catalog.albumSongs['album3']!.first;
      await rotor.go(<String>[
        'Music',
        'Albums',
        nameOf(song['album']),
        nameOf(song),
      ]);
      await rotor.seeNowPlaying(nameOf(song));
      // The player only names the artist, and the song isn't among the first
      // liked songs, which load ahead, so Rotor has to look it up.
      rotor.spotify.online = false;
      await rotor.holdCenter();
      await rotor.see('Try Again');
      await rotor.waitUntil(
        "the artist's row to give up",
        () => rotor.rowTitles.last == 'Artist',
      );
      final List<String> rows = rotor.rowTitles;
      expect(rows.where((String row) => row == 'Try Again'), hasLength(1));
      expect(rows.indexOf('Try Again'), 1);

      await rotor.highlight('Try Again');
      rotor.spotify.online = true;
      await rotor.center();
      await rotor.see('Remove from Library');
      await rotor.see('Remove Artist');
      expect(rotor.rowTitles, hasLength(rows.length));
      expect(rotor.highlighted, 'Remove from Library');
    });
  });

  group("An artist's options", () {
    const String name = 'The Paper Lanterns';

    String uriOf(RotorRobot rotor) => FakeCatalog.uriOf(
      rotor.spotify.catalog.artists.values.firstWhere(
        (Json artist) => FakeCatalog.nameOf(artist) == name,
      ),
    );

    testWidgets('in Artists remove them, if sure, and they leave the list', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final String uri = uriOf(rotor);
      await rotor.go(<String>['Music', 'Artists']);
      await rotor.highlight(name);

      await rotor.holdCenter();
      await rotor.seeScreen(name);
      await rotor.see('Remove from Library');
      expect(rotor.highlighted, 'Get Info');
      await rotor.choose('Remove from Library');
      await rotor.seeScreen('Remove from Library?');
      expect(rotor.highlighted, 'Cancel');
      await rotor.see("You'll stop following $name in Spotify.");
      await rotor.center();
      await rotor.seeScreen(name);
      expect(rotor.spotify.isSaved(uri), isTrue);

      await rotor.choose('Remove from Library');
      await rotor.choose('Remove from Library');
      await rotor.see('Removed from Library');
      await rotor.seeScreen('Artists');
      expect(rotor.spotify.isSaved(uri), isFalse);
      expect(rotor.rowTitles, isNot(contains(name)));
    });

    testWidgets('open from their own menu, and add them back', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final String uri = uriOf(rotor);
      await rotor.go(<String>['Music', 'Artists', name]);
      await rotor.highlight('All Albums');
      rotor.spotify.removeElsewhere(uri);

      await rotor.holdCenter();
      // Adding asks nothing.
      await rotor.choose('Add to Library');
      await rotor.see('Added to Library');
      await rotor.waitUntil(
        "the artist's menu",
        () => rotor.rowTitles.contains('All Albums'),
      );
      expect(rotor.spotify.isSaved(uri), isTrue);

      await rotor.holdCenter();
      await rotor.choose('Get Info');
      await rotor.see('Followed');
      await rotor.see('Yes');
    });

    testWidgets('ask for the permission a login lacks, and change nothing '
        'by themselves', (WidgetTester tester) async {
      final RotorRobot rotor = await RotorRobot.install(
        tester,
        without: <String>{'user-follow-modify'},
      );
      final String uri = uriOf(rotor);
      await rotor.go(<String>['Music', 'Artists']);
      await rotor.highlight(name);
      await rotor.holdCenter();

      await rotor.choose('Remove from Library');
      await rotor.seeScreen('Artists');
      expect(rotor.rowTitles, <String>[
        PermissionPrompt.logInAgainTitle,
        PermissionPrompt.notNowTitle,
      ]);
      await rotor.choose(PermissionPrompt.notNowTitle);
      await rotor.seeScreen(name);

      await rotor.choose('Remove from Library');
      await rotor.choose(PermissionPrompt.logInAgainTitle);
      await rotor.seeScreen(name);
      await rotor.see('Remove from Library');
      expect(rotor.spotify.isSaved(uri), isTrue);

      await rotor.choose('Remove from Library');
      await rotor.seeScreen('Remove from Library?');
      await rotor.choose('Remove from Library');
      await rotor.see('Removed from Library');
      expect(rotor.spotify.isSaved(uri), isFalse);
    });
  });

  group('a feature that needs a new permission', () {
    const String reason =
        'This feature needs a permission that your Spotify login lacks. '
        'Log in again to allow it.';

    /// Opens the app with a login that lacks a permission, and asks for it
    /// as a feature would, from the screen that shows.
    Future<(RotorRobot, List<bool>)> ask(
      WidgetTester tester, {
      bool largeText = false,
    }) async {
      final RotorRobot rotor = await RotorRobot.install(
        tester,
        without: <String>{'streaming'},
      );
      await rotor.choose('Settings');
      if (largeText) {
        await rotor.choose('Large Text');
      }
      final BuildContext screen = tester.element(find.byType(ListScreen));
      final List<bool> answers = <bool>[];
      unawaited(
        PermissionPrompt.ensure(
          screen,
          account: SpotifyScope.maybeOf(screen)!.account,
          scopes: const <String>{'streaming'},
          title: 'Permission',
          reason: reason,
        ).then(answers.add),
      );
      await rotor.seeScreen('Permission');
      expect(rotor.rowTitles, <String>[
        PermissionPrompt.logInAgainTitle,
        PermissionPrompt.notNowTitle,
      ]);
      return (rotor, answers);
    }

    /// The text below the rows, which must be on the screen as a whole.
    String note(WidgetTester tester) {
      final Finder text = find.byKey(ListScreen.noteKey);
      expect(
        tester.getRect(text).bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(ListScreen)).bottom + 1),
      );
      return tester.widget<Text>(text).data!;
    }

    testWidgets('goes on after a new login', (WidgetTester tester) async {
      final (RotorRobot rotor, List<bool> answers) = await ask(tester);
      expect(note(tester), reason);

      await rotor.center();

      await rotor.seeScreen('Settings');
      expect(answers, <bool>[true]);
    });

    testWidgets('keeps the old login when the new one is cancelled', (
      WidgetTester tester,
    ) async {
      final (RotorRobot rotor, List<bool> answers) = await ask(tester);
      rotor.host.loginFailure = 'CANCELED';
      await rotor.center();
      await rotor.waitUntil(
        'the message',
        () => note(tester).startsWith('Login was cancelled.'),
      );
      expect(answers, isEmpty);

      await rotor.choose(PermissionPrompt.notNowTitle);
      await rotor.seeScreen('Settings');
      expect(answers, <bool>[false]);
      await rotor.home();
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio']);
    });

    for (final bool largeText in <bool>[false, true]) {
      testWidgets(
        'shows a long error whole${largeText ? ' with Large Text' : ''}',
        (WidgetTester tester) async {
          final (RotorRobot rotor, _) = await ask(tester, largeText: largeText);
          rotor.host.loginFailure =
              'The page could not be opened because the network connection '
              'was lost while it loaded, and trying again did not help';
          await rotor.center();
          await rotor.waitUntil(
            'the message',
            () => note(tester).startsWith('Could not open the Spotify login'),
          );
          expect(note(tester), endsWith(reason));
        },
      );
    }
  });

  group('a song\'s options', () {
    testWidgets('show whole on a small screen with Large Text', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.go(<String>['Settings', 'Large Text']);
      await rotor.home();
      await useSmallScreen(tester);
      // The album and the artist with the longest names.
      await rotor.go(<String>[
        'Music',
        'Artists',
        'Dr. Hollis Wren and the Extraordinarily Long Band Name',
        'All Songs',
      ]);
      await rotor.waitUntil('the songs', () => rotor.rowTitles.length > 1);
      await rotor.holdCenter();
      await rotor.see('Remove from Library');
      expectWhole(tester, 'Remove from Library');
      expectWhole(tester, 'Go to Album');
      await rotor.menu();
      await rotor.home();

      // From Liked Songs, with the way to the artist too.
      final Json song = rotor.spotify.catalog.albumSongs['album9']!.first;
      await rotor.go(<String>['Music', 'Songs']);
      await rotor.highlight(nameOf(song));
      await rotor.holdCenter();
      await rotor.see('Remove from Library');
      await rotor.see('Remove Artist');
      for (final String row in <String>[
        'Get Info',
        'Remove from Library',
        LibraryOptions.upNextTitle,
        'Go to Album',
        'Go to Artist',
        'Remove Artist',
      ]) {
        expectWhole(tester, row);
      }
    });

    testWidgets('lead from a playlist to its album and its artist, and MENU '
        'comes back', (WidgetTester tester) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final Json song = rotor.spotify.catalog.playlistSongs['playlist1']![1];
      await rotor.go(<String>['Music', 'Playlists', 'Rainy Commute']);
      await rotor.highlight(nameOf(song));

      await rotor.holdCenter();
      await rotor.choose('Go to Album');
      await rotor.seeScreen(nameOf(song['album']));
      await rotor.see(nameOf(song));
      await rotor.menu();
      await rotor.seeScreen('Rainy Commute');
      expect(rotor.highlighted, nameOf(song));

      await rotor.holdCenter();
      await rotor.choose('Go to Artist');
      await rotor.seeScreen(nameOf((song['artists']! as List<Object?>).single));
      await rotor.see('All Albums');
      await rotor.menu();
      await rotor.seeScreen('Rainy Commute');
      expect(rotor.highlighted, nameOf(song));
    });

    testWidgets('on Now Playing, let one of several artists be picked', (
      WidgetTester tester,
    ) async {
      const List<String> credited = <String>[
        'The Paper Lanterns',
        'Vector Gardens',
      ];
      final RotorRobot rotor = await RotorRobot.install(
        tester,
        prepare: (FakeSpotify spotify) {
          final Json song = spotify.catalog.albumSongs['album1']!.first;
          song['artists'] = <Json>[
            for (final Json artist in spotify.catalog.artists.values)
              if (credited.contains(nameOf(artist))) artist,
          ];
        },
      );
      final Json song = rotor.spotify.catalog.albumSongs['album1']!.first;
      await rotor.go(<String>['Music', 'Albums', nameOf(song['album'])]);
      await rotor.choose(nameOf(song));
      await rotor.seeNowPlaying(nameOf(song));

      await rotor.holdCenter();
      await rotor.choose('Go to Artist');
      await rotor.seeScreen('Artists');
      expect(rotor.rowTitles, credited);
      await rotor.choose('Vector Gardens');
      await rotor.seeScreen('Vector Gardens');

      await rotor.menu();
      await rotor.seeScreen('Artists');
      await rotor.menu();
      await rotor.seeScreen('Now Playing');
    });

    testWidgets('offline, Try Again keeps its place and works once back '
        'online', (WidgetTester tester) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.go(<String>['Music', 'Liked Songs']);
      await rotor.waitUntil('the songs', () => rotor.highlighted != null);
      rotor.spotify.online = false;
      await rotor.holdCenter();
      await rotor.see('Try Again');
      await rotor.waitUntil(
        "the artist's row to settle",
        () => rotor.rowTitles.last != 'Checking Artist…',
      );
      final List<String> rows = rotor.rowTitles;
      expect(rows.take(5), <String>[
        'Get Info',
        'Try Again',
        LibraryOptions.upNextTitle,
        'Go to Album',
        'Go to Artist',
      ]);
      // Known already if the followed artists loaded before.
      expect(rows.last, anyOf('Remove Artist', 'Artist'));

      await rotor.highlight('Try Again');
      rotor.spotify.online = true;
      await rotor.center();
      await rotor.see('Remove from Library');
      expect(rotor.rowTitles.indexOf('Remove from Library'), 1);
      expect(rotor.highlighted, 'Remove from Library');
    });
  });

  group('long names on Now Playing', () {
    const String title =
        'The Night We Counted Every Streetlight Between the Harbour and Home, '
        'Then Counted Them Again';
    const String artist = 'The Extraordinarily Patient Lighthouse Orchestra';
    const String album = 'Letters Never Sent From the Far End of the Pier';

    ScrollingNamesState names(WidgetTester tester) =>
        tester.state(find.byType(ScrollingNames));

    /// Plays a song with these names and opens Now Playing.
    Future<RotorRobot> playSong(
      WidgetTester tester, {
      String title = title,
      String artist = artist,
      String album = album,
      bool synced = true,
      Future<void> Function(RotorRobot rotor)? before,
    }) async {
      final RotorRobot rotor = await RotorRobot.install(
        tester,
        prepare: (FakeSpotify spotify) {
          final Json song = spotify.catalog.albumSongs['album1']!.first;
          song['name'] = title;
          (song['album']! as Json)['name'] = album;
          song['artists'] = <Json>[
            <String, Object?>{
              ...spotify.catalog.artists['artist1']!,
              'name': artist,
            },
          ];
          spotify.lrclib.add(song, synced: synced);
        },
      );
      await before?.call(rotor);
      await rotor.go(<String>['Music', 'Albums', album]);
      await rotor.choose(title);
      await rotor.seeNowPlaying(title);
      return rotor;
    }

    /// Waits until [name] scrolls, then until it's back.
    Future<void> scrollsBy(
      WidgetTester tester,
      RotorRobot rotor,
      String name,
    ) async {
      await rotor.waitUntil(
        '"$name" to scroll',
        () => names(tester).scrolling == name,
      );
      final Rect line = tester.getRect(find.byType(ScrollingNames));
      final Rect screen = tester.getRect(find.byType(NowPlayingScreen));
      expect(line.top, greaterThanOrEqualTo(screen.top));
      expect(line.bottom, lessThanOrEqualTo(screen.bottom));
      await rotor.waitUntil(
        '"$name" to stop',
        () => names(tester).scrolling != name,
        patience: const Duration(seconds: 40),
      );
      expect(tester.getRect(find.byType(ScrollingNames)), line);
      // The others wait their turn.
      expect(names(tester).scrolling, isNull);
    }

    testWidgets('scroll by, one after the other', (WidgetTester tester) async {
      final RotorRobot rotor = await playSong(tester);
      await scrollsBy(tester, rotor, title);
      await scrollsBy(tester, rotor, artist);
      await scrollsBy(tester, rotor, album);

      // Back on Now Playing, they start over.
      await rotor.menu();
      expect(find.byType(ScrollingNames), findsNothing);
      await rotor.home();
      await rotor.choose('Now Playing');
      await rotor.waitUntil(
        'the title to scroll',
        () => names(tester).scrolling == title,
      );
    });

    testWidgets('scroll on a small screen with Large Text', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await playSong(
        tester,
        before: (RotorRobot rotor) async {
          await rotor.go(<String>['Settings', 'Large Text']);
          await rotor.home();
          await useSmallScreen(tester);
        },
      );
      await scrollsBy(tester, rotor, title);
      await scrollsBy(tester, rotor, artist);
      expect(tester.takeException(), isNull);
    });

    testWidgets('scroll in Arabic, and with an emoji', (
      WidgetTester tester,
    ) async {
      const String arabic =
          'الليلة التي عددنا فيها كل مصابيح الشارع بين الميناء والبيت ثم '
          'عددناها مرة أخرى حتى الصباح';
      const String emoji =
          'An Orchestra of Lighthouses, Foghorns and One Guitar 🎸';
      final RotorRobot rotor = await playSong(
        tester,
        title: arabic,
        artist: emoji,
        album: 'Pier',
      );
      await scrollsBy(tester, rotor, arabic);
      await scrollsBy(tester, rotor, emoji);
    });

    testWidgets('stand still while synced lyrics show', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await playSong(tester);
      await rotor.waitUntil(
        'the title to scroll',
        () => names(tester).scrolling == title,
      );
      await rotor.showPanel(NowPlayingPanel.lyrics);
      await rotor.see(FakeLrclib.line(title, 1));

      // Longer than the names would wait to scroll.
      final Stopwatch watch = Stopwatch()..start();
      while (watch.elapsed < ScrollingNames.startDelay * 2) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(names(tester).scrolling, isNull);
        expect(names(tester).isWaiting, isFalse);
      }

      await rotor.center();
      await rotor.panelSettles();
      expect(find.byType(LyricsPanel), findsNothing);
      await scrollsBy(tester, rotor, title);
    });

    testWidgets('scroll over lyrics without times, on a small screen', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await playSong(
        tester,
        synced: false,
        before: (RotorRobot rotor) async {
          await useSmallScreen(tester);
        },
      );
      await rotor.showPanel(NowPlayingPanel.lyrics);
      await rotor.see(LyricsPanel.unsyncedLabel);
      await scrollsBy(tester, rotor, title);
      await scrollsBy(tester, rotor, artist);
      expect(
        tester.getRect(find.byType(ScrollingNames)).bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(LyricsPanel)).top),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('lyrics:', () {
    /// The songs of the album the journeys play.
    List<Json> album(FakeSpotify spotify) =>
        spotify.catalog.albumSongs['album3']!;

    /// Installs the app and plays song [index] of the album. [prepare] gives
    /// its songs lyrics; by default, all have some with times.
    Future<RotorRobot> play(
      WidgetTester tester, {
      int index = 0,
      void Function(FakeSpotify spotify)? prepare,
    }) async {
      final RotorRobot rotor = await RotorRobot.install(
        tester,
        prepare:
            prepare ??
            (FakeSpotify spotify) => album(spotify).forEach(spotify.lrclib.add),
      );
      final String song = FakeCatalog.nameOf(album(rotor.spotify)[index]);
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio', song]);
      await rotor.seeNowPlaying(song);
      return rotor;
    }

    /// The line highlighted, or null.
    String? highlighted(WidgetTester tester) {
      final Finder line = find.descendant(
        of: find.byKey(LyricsPanel.currentLineKey),
        matching: find.byType(Text),
      );
      return line.evaluate().isEmpty ? null : tester.widget<Text>(line).data;
    }

    String lineNow(RotorRobot rotor) => FakeLrclib.line(
      rotor.player.currentName!,
      FakeLrclib.numberAt(rotor.player.position),
    );

    /// Waits until the line Spotify is at is highlighted, and in view.
    Future<void> seeInTime(RotorRobot rotor) => rotor.waitUntil(
      'the line being sung',
      () => highlighted(rotor.tester) == lineNow(rotor),
      patience: const Duration(seconds: 6),
    );

    Future<String?> saved() =>
        SharedPreferencesAsync().getString(SharedPreferencesLyricsStore.key);

    testWidgets('the lines follow the song', (WidgetTester tester) async {
      final RotorRobot rotor = await play(tester);
      await rotor.showPanel(NowPlayingPanel.lyrics);
      await seeInTime(rotor);

      // How far each line is from when the player gets to it.
      int off = 0;
      for (int i = 0; i < 3; i++) {
        final String? before = highlighted(tester);
        await rotor.waitUntil(
          'the next line',
          () => highlighted(tester) != before,
        );
        final Duration position = rotor.player.position;
        final int number = FakeLrclib.numberAt(
          position + const Duration(seconds: 1),
        );
        expect(
          highlighted(tester),
          FakeLrclib.line(rotor.player.currentName!, number),
        );
        final int apart =
            (position - FakeLrclib.startOf(number)).inMilliseconds;
        off = apart.abs() > off ? apart.abs() : off;
      }
      debugPrint('Lines changed within $off ms of the made-up player.');
      expect(off, lessThan(500));

      // A pause holds the line, and a resume moves on from it.
      await rotor.playPause();
      await rotor.seePlayIndicator(PlayIndicator.paused);
      final String? held = highlighted(tester);
      await tester.pump(FakeLrclib.lineLength + const Duration(seconds: 1));
      expect(highlighted(tester), held);
      await rotor.playPause();
      await rotor.seePlayIndicator(PlayIndicator.playing);
      await seeInTime(rotor);

      // Seeks made elsewhere, ahead and back.
      for (final int seconds in <int>[120, 20]) {
        rotor.player.seek(Duration(seconds: seconds));
        await seeInTime(rotor);
      }
    });

    testWidgets('the wheel scrubs, and the lines follow', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await play(tester);
      await rotor.showPanel(NowPlayingPanel.lyrics);
      await seeInTime(rotor);
      await rotor.turn(12);
      await rotor.center();
      await rotor.waitUntil(
        'the seek',
        () => rotor.player.position >= const Duration(seconds: 55),
      );
      await seeInTime(rotor);
      expect(find.byType(LyricsPanel), findsOneWidget);
    });

    testWidgets('center switches them, and they stay on until it does', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await play(tester);
      expect(find.byType(LyricsPanel), findsNothing);
      await rotor.showPanel(NowPlayingPanel.lyrics);
      await seeInTime(rotor);
      expect(rotor.title, NowPlayingScreen.title);
      await rotor.see('Kitchen Radio');

      // MENU leaves at once, and they're on again on return.
      await rotor.menu();
      await rotor.seeScreen('Kitchen Radio');
      await rotor.home();
      await rotor.go(<String>[NowPlayingScreen.title]);
      await seeInTime(rotor);
      await rotor.relaunch();
      await rotor.go(<String>[NowPlayingScreen.title]);
      await rotor.waitUntil(
        'the lyrics',
        () => find.byType(LyricsPanel).evaluate().isNotEmpty,
      );
      await rotor.center();
      await rotor.panelSettles();
      expect(find.byType(LyricsPanel), findsNothing);
    });

    testWidgets('holding center opens the library options and comes back', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await play(tester);
      await rotor.showPanel(NowPlayingPanel.lyrics);
      await seeInTime(rotor);
      await rotor.holdCenter();
      await rotor.see('Get Info');
      await rotor.menu();
      await seeInTime(rotor);
    });

    testWidgets('each song shows its own lyrics, looked up once', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await play(tester);
      final FakeLrclib lrclib = rotor.spotify.lrclib;
      expect(lrclib.requests, isEmpty);
      await rotor.showPanel(NowPlayingPanel.lyrics);
      await seeInTime(rotor);

      // The end of a song.
      rotor.player.skipToEnd();
      await rotor.seeNowPlaying(FakeCatalog.nameOf(album(rotor.spotify)[1]));
      await seeInTime(rotor);
      expect(lrclib.requests, hasLength(2));

      // Skipping past songs looks up only the one it stops at.
      for (int i = 0; i < 3; i++) {
        await rotor.next();
      }
      await rotor.seeNowPlaying(FakeCatalog.nameOf(album(rotor.spotify)[4]));
      await seeInTime(rotor);
      expect(lrclib.requests, hasLength(3));

      // What was sent, whole.
      for (final request in lrclib.requests) {
        expect(request.url.queryParameters.keys.toSet(), <String>{
          'track_name',
          'artist_name',
          'album_name',
          'duration',
        });
        expect(request.headers, <String, String>{
          'User-Agent': LrclibSource.userAgent,
        });
      }
    });

    testWidgets('a song without lines says why', (WidgetTester tester) async {
      final RotorRobot rotor = await play(
        tester,
        prepare: (FakeSpotify spotify) {
          final List<Json> songs = album(spotify);
          spotify.lrclib
            ..add(songs[1], instrumental: true)
            ..add(songs[2], synced: false)
            ..add(songs[3], album: 'Another Pressing');
        },
      );
      await rotor.showPanel(NowPlayingPanel.lyrics);
      await rotor.see(LyricsPanel.noLyricsMessage);

      await rotor.next();
      await rotor.see(LyricsPanel.instrumentalMessage);

      await rotor.next();
      await rotor.see(FakeLrclib.line(rotor.player.currentName!, 1));
      await rotor.see(LyricsPanel.unsyncedLabel);
      await rotor.turn(8);
      final LyricsPanelState view = tester.state(find.byType(LyricsPanel));
      expect(view.offset, greaterThan(0));
      expect(highlighted(tester), isNull);

      // Found without the album.
      await rotor.next();
      await seeInTime(rotor);
    });

    testWidgets('an episode has no lyrics, and still skips within itself', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      const String episode = 'Episode 3: The Turnstile';
      await rotor.go(<String>['Podcasts', 'The Lost Umbrella', episode]);
      await rotor.seeNowPlaying(episode);
      await rotor.showPanel(NowPlayingPanel.lyrics);
      await rotor.see(LyricsPanel.episodeMessage);
      expect(rotor.spotify.lrclib.requests, isEmpty);

      await rotor.next();
      await rotor.waitUntil(
        'the skip',
        () => rotor.player.position >= const Duration(seconds: 30),
      );
      expect(rotor.player.currentName, episode);
    });

    /// Switches the panel through Up Next and off, and back to the lyrics.
    Future<void> allRound(RotorRobot rotor) async {
      for (int i = 0; i < NowPlayingPanel.values.length; i++) {
        await rotor.center();
      }
    }

    testWidgets('a failure says why, and switching them on tries again', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await play(tester);
      final FakeLrclib lrclib = rotor.spotify.lrclib;
      await rotor.showPanel(NowPlayingPanel.upNext);
      rotor.spotify.online = false;
      await rotor.showPanel(NowPlayingPanel.lyrics);
      await rotor.see(LyricsFailure.unreachable.message);
      rotor.spotify.online = true;
      lrclib.failWith = 500;
      await allRound(rotor);
      await rotor.see(LyricsFailure.failed.message);
      lrclib.failWith = null;
      await allRound(rotor);
      await seeInTime(rotor);
    });

    testWidgets('the lines catch up after leaving the app', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await play(tester);
      await rotor.showPanel(NowPlayingPanel.lyrics);
      await seeInTime(rotor);
      await rotor.leave();
      await Future<void>.delayed(const Duration(seconds: 9));
      await rotor.comeBack();
      await seeInTime(rotor);

      // Another song started meanwhile.
      await rotor.leave();
      rotor.player.next();
      await Future<void>.delayed(const Duration(seconds: 3));
      await rotor.comeBack();
      await rotor.seeNowPlaying(FakeCatalog.nameOf(album(rotor.spotify)[1]));
      await seeInTime(rotor);
    });

    testWidgets('lyrics are kept across launches until logout', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await play(tester);
      await rotor.showPanel(NowPlayingPanel.lyrics);
      await seeInTime(rotor);
      expect(await saved(), isNotNull);

      await rotor.relaunch();
      // The app connects again with the next command.
      final String song = FakeCatalog.nameOf(album(rotor.spotify).first);
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio', song]);
      await rotor.seeNowPlaying(song);
      // The panel is as it was left.
      await seeInTime(rotor);
      expect(rotor.spotify.lrclib.requests, hasLength(1));

      await rotor.logInAgain();
      await tester.pump(const Duration(milliseconds: 200));
      expect(await saved(), isNull);
    });

    testWidgets('Large Text', (WidgetTester tester) async {
      final RotorRobot rotor = await RotorRobot.install(
        tester,
        prepare: (FakeSpotify spotify) =>
            album(spotify).forEach(spotify.lrclib.add),
      );
      await rotor.go(<String>['Settings', 'Large Text']);
      await rotor.home();
      final String song = FakeCatalog.nameOf(album(rotor.spotify).first);
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio', song]);
      await rotor.seeNowPlaying(song);
      await rotor.showPanel(NowPlayingPanel.lyrics);
      rotor.player.seek(const Duration(seconds: 60));
      await seeInTime(rotor);
      expect(tester.takeException(), isNull);
    });
  });

  group('Up Next:', () {
    const String read = 'GET me/player/queue';

    int reads(RotorRobot rotor) => rotor.spotify.requests
        .where((String request) => request == read)
        .length;

    /// What the made-up player plays after the current song.
    List<String> following(RotorRobot rotor) => <String>[
      for (final String uri in rotor.player.upcoming.skip(1))
        nameOf(rotor.spotify.catalog.tracks[uri]),
    ];

    /// Waits until the rows are the songs that follow: every one, or as many
    /// as fit in the panel.
    Future<void> seeFollowing(RotorRobot rotor) =>
        rotor.waitUntil('the songs that follow', () {
          final Finder panel = find.byType(UpNextPanel);
          final List<String> rows = rotor.rowTitles;
          if (panel.evaluate().isEmpty || rows.isEmpty) {
            return false;
          }
          final int fit =
              rotor.tester.getSize(panel).height ~/
              rotor.tester.getSize(find.byType(ListRow).first).height;
          final List<String> songs = following(rotor);
          return listEquals(rows, songs.take(fit).toList());
        });

    Future<void> seePanel(RotorRobot rotor) => rotor.waitUntil(
      'Up Next',
      () => find.byType(UpNextPanel).evaluate().isNotEmpty,
    );

    /// Installs the app, plays song [index] of an album and opens Up Next.
    Future<RotorRobot> open(WidgetTester tester, {int index = 1}) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      final List<String> songs = names(
        rotor.spotify.catalog.albumSongs['album3']!,
      );
      await rotor.go(<String>[
        'Music',
        'Albums',
        'Kitchen Radio',
        songs[index],
      ]);
      await rotor.seeNowPlaying(songs[index]);
      expect(reads(rotor), 0);
      await rotor.showPanel(NowPlayingPanel.upNext);
      await seePanel(rotor);
      return rotor;
    }

    testWidgets('lists what follows, and keeps up as songs end', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await open(tester);
      await seeFollowing(rotor);
      expect(reads(rotor), 1);

      expect(rotor.highlighted, isNull);
      await rotor.turn(4);
      final String? song = rotor.highlighted;
      expect(song, following(rotor)[3]);
      final String ended = rotor.player.currentName!;
      rotor.player.next();
      await rotor.waitUntil(
        'the next song',
        () => rotor.player.currentName != ended && rotor.highlighted == song,
      );
      await seeFollowing(rotor);

      // Starting the song over changes nothing.
      rotor.player.seek(const Duration(seconds: 40));
      await rotor.previous();
      await tester.pump(const Duration(seconds: 2));
      await seeFollowing(rotor);
      expect(reads(rotor), 2);

      await rotor.center();
      await rotor.seeScreen(NowPlayingScreen.title);
    });

    testWidgets('shows the shuffled order, and another list played elsewhere', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.go(<String>['Shuffle Songs']);
      await rotor.seeScreen(NowPlayingScreen.title);
      await rotor.waitUntil('a song', () => !rotor.player.paused);
      await rotor.see(rotor.player.currentName!);
      await rotor.showPanel(NowPlayingPanel.upNext);
      await seeFollowing(rotor);

      rotor.player.start(<String>[
        for (final Json song in rotor.spotify.catalog.albumSongs['album1']!)
          FakeCatalog.uriOf(song),
      ]);
      await seeFollowing(rotor);
    });

    testWidgets('the last song has nothing after it', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await open(tester, index: 10);
      await rotor.see(UpNextSource.emptyMessage);
      await rotor.center();
      await rotor.seeScreen(NowPlayingScreen.title);
    });

    testWidgets('an answer that comes after the song ended isn\'t shown', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      rotor.spotify.answerLate(read, const Duration(seconds: 2));
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio']);
      await rotor.waitUntil('the songs', () => rotor.rowTitles.length > 1);
      await rotor.center();
      await rotor.seeScreen(NowPlayingScreen.title);
      await rotor.showPanel(NowPlayingPanel.upNext);
      await seePanel(rotor);
      rotor.player.next();
      await seeFollowing(rotor);
      await tester.pump(const Duration(seconds: 3));
      await seeFollowing(rotor);
    });

    testWidgets(
      'a failure shows, center goes on, and opening it again tries again',
      (WidgetTester tester) async {
        final RotorRobot rotor = await RotorRobot.install(tester);
        await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio']);
        await rotor.waitUntil('the songs', () => rotor.rowTitles.length > 1);
        await rotor.center();
        await rotor.seeScreen(NowPlayingScreen.title);
        // The first is tried again by itself.
        rotor.spotify.failNext(read, 500, times: 2);
        await rotor.showPanel(NowPlayingPanel.upNext);
        await rotor.waitUntil(
          'the message',
          () => rotor.screenText().contains('HTTP 500'),
        );
        await rotor.showPanel(NowPlayingPanel.lyrics);
        await rotor.showPanel(NowPlayingPanel.upNext);
        await seeFollowing(rotor);
      },
    );

    testWidgets('quick presses go through every panel while it loads', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio']);
      await rotor.waitUntil('the songs', () => rotor.rowTitles.length > 1);
      await rotor.center();
      await rotor.seeScreen(NowPlayingScreen.title);
      final String song = rotor.player.currentName!;

      // As many presses as there are choices close the panel again.
      rotor.spotify.answerLate(read, const Duration(seconds: 2));
      await rotor.centerQuickly(NowPlayingPanel.values.length);
      await rotor.seeScreen(NowPlayingScreen.title);
      await rotor.see(song);
      // The answer comes after the panel has closed, and changes nothing.
      await tester.pump(const Duration(seconds: 3));
      expect(rotor.title, NowPlayingScreen.title);
      expect(rotor.player.currentName, song);
      expect(rotor.player.paused, isFalse);

      // Once round and on to Up Next, with both answers late.
      rotor.spotify
        ..answerLate(read, const Duration(seconds: 2))
        ..answerLate(read, const Duration(seconds: 2));
      await rotor.centerQuickly(NowPlayingPanel.values.length + 1);
      await seePanel(rotor);
      await seeFollowing(rotor);
      await tester.pump(const Duration(seconds: 3));
      await seeFollowing(rotor);
      expect(reads(rotor), 3);
      expect(rotor.player.currentName, song);
    });

    testWidgets('a song added from its options plays next', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await open(tester);
      await seeFollowing(rotor);
      await rotor.turn(4);
      final String song = rotor.highlighted!;
      expect(following(rotor)[3], song);
      await rotor.holdCenter();
      await rotor.choose(LibraryOptions.upNextTitle);
      await rotor.see(LibraryOptions.addedToUpNextTitle);
      await rotor.seeScreen(NowPlayingScreen.title);
      await rotor.waitUntil(
        'the song',
        () => rotor.rowTitles.isNotEmpty && following(rotor).first == song,
      );
      await seeFollowing(rotor);

      rotor.player.skipToEnd();
      await rotor.seeNowPlaying(song);
      await seeFollowing(rotor);
    });

    testWidgets('with nothing playing, adding a song says so', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio']);
      await rotor.waitUntil('the songs', () => rotor.rowTitles.length > 1);
      await rotor.holdCenter();
      await rotor.choose(LibraryOptions.upNextTitle);
      await rotor.see(const SpotifyNothingPlaying().message);
    });

    testWidgets('fits a small screen with Large Text and long names', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.go(<String>['Settings', 'Large Text']);
      await rotor.home();
      await useSmallScreen(tester);
      final Json song = rotor.spotify.catalog.albumSongs['album9']!.first;
      await rotor.go(<String>['Music', 'Albums', nameOf(song['album'])]);
      await rotor.waitUntil('the songs', () => rotor.rowTitles.length > 1);
      await rotor.center();
      await rotor.seeNowPlaying(nameOf(song));
      await rotor.showPanel(NowPlayingPanel.upNext);
      await seePanel(rotor);
      await seeFollowing(rotor);
      // Every row is on the screen as a whole, above the dots.
      expect(
        tester.getRect(find.byType(ListRow).last).bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(PageDots)).top + 1),
      );
      for (final String title in rotor.rowTitles) {
        expect(tester.getSize(find.text(title)).width, greaterThan(40));
      }

      // The first row's options.
      await rotor.turn(1);
      await rotor.holdCenter();
      await rotor.see('Remove from Library');
      for (final String row in <String>[
        'Get Info',
        'Remove from Library',
        LibraryOptions.upNextTitle,
        'Go to Album',
        'Go to Artist',
      ]) {
        expectWhole(tester, row);
      }
      await rotor.menu();
      await seePanel(rotor);
    });

    testWidgets('the row fits a small screen with Large Text', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.go(<String>['Settings', 'Large Text']);
      await rotor.home();
      usePhone(tester, narrowPhone);
      await tester.pump();
      final String song = nameOf(
        rotor.spotify.catalog.albumSongs['album3']!.first,
      );
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio', song]);
      await rotor.seeNowPlaying(song);
      await rotor.holdCenter();
      await rotor.choose(LibraryOptions.upNextTitle);
      await rotor.see(LibraryOptions.addedToUpNextTitle);
      await rotor.seeScreen(NowPlayingScreen.title);
      expect(tester.takeException(), isNull);
    });

    /// How many commands so far started a song or skipped to one.
    int starts(RotorRobot rotor) =>
        rotor.spotify.webPlays.length +
        rotor.spotify.remoteCalls
            .where(
              (String call) =>
                  call.startsWith('play') || call.startsWith('skip'),
            )
            .length;

    /// Chooses the row [down] below the first, and checks that it starts in
    /// one command and that the rest of the rows follow.
    Future<void> play(RotorRobot rotor, int down) async {
      // Spotify lists the next 20.
      final List<String> after = following(rotor)
          .take(20)
          .skip(down + 1)
          .toList();
      // The first turn highlights the first row.
      await rotor.turn(down + 1);
      final String song = rotor.highlighted!;
      final int before = starts(rotor);
      await rotor.center();
      await rotor.seeNowPlaying(song);
      expect(following(rotor).take(after.length), after);
      expect(rotor.player.paused, isFalse);
      await rotor.tester.pump(const Duration(seconds: 2));
      expect(rotor.player.currentName, song);
      expect(starts(rotor), before + 1);
    }

    testWidgets('plays a song of an album further on, and the rest', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await open(tester);
      await seeFollowing(rotor);
      final int left = following(rotor).length;
      await play(rotor, 5);
      expect(following(rotor), hasLength(left - 6));
      expect(rotor.player.contextUri, endsWith(':album3'));
    });

    testWidgets('songs queued elsewhere play once, whichever is chosen', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await open(tester);
      await seeFollowing(rotor);
      final List<String> album = following(rotor);
      final List<Json> others = rotor.spotify.catalog.albumSongs['album1']!;
      for (final Json song in others.take(3)) {
        rotor.player.add(FakeCatalog.uriOf(song));
      }
      final List<String> queued = names(others.take(3).toList());
      await rotor.showPanel(NowPlayingPanel.none);
      await rotor.showPanel(NowPlayingPanel.upNext);
      await seeFollowing(rotor);
      expect(rotor.rowTitles.take(3), queued);

      // Below them: they come right after it.
      await rotor.turn(5);
      expect(rotor.highlighted, album[1]);
      int before = starts(rotor);
      await rotor.center();
      await rotor.seeNowPlaying(album[1]);
      expect(starts(rotor), before + 1);
      expect(following(rotor), <String>[...queued, ...album.skip(2)]);
      await seeFollowing(rotor);
      await rotor.seeNoMore(UpNextSource.startingDetail);
      await rotor.waitUntil('no highlight', () => rotor.highlighted == null);

      // One of them: those before it are passed.
      await rotor.turn(2);
      expect(rotor.highlighted, queued[1]);
      before = starts(rotor);
      await rotor.center();
      await rotor.seeNowPlaying(queued[1]);
      expect(starts(rotor), before + 2);
      expect(following(rotor), <String>[queued[2], ...album.skip(2)]);
      await seeFollowing(rotor);
    });

    /// Opens Up Next in the shuffled songs.
    Future<RotorRobot> openShuffled(WidgetTester tester) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      await rotor.go(<String>['Shuffle Songs']);
      await rotor.seeScreen(NowPlayingScreen.title);
      await rotor.waitUntil('a song', () => !rotor.player.paused);
      await rotor.see(rotor.player.currentName!);
      await rotor.showPanel(NowPlayingPanel.upNext);
      await seeFollowing(rotor);
      return rotor;
    }

    testWidgets('plays a shuffled song further on, and keeps the order', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await openShuffled(tester);
      await play(rotor, 5);
      await seeFollowing(rotor);
      // And from the list that plays now.
      await play(rotor, 3);
    });

    /// Chooses a shuffled song while the player is slow to tell.
    Future<(RotorRobot, String, List<String>)> startSlowly(
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await openShuffled(tester);
      await rotor.turn(7);
      final String song = rotor.highlighted!;
      final List<String> after = following(rotor).take(20).skip(7).toList();
      rotor.spotify.reportDelay = const Duration(milliseconds: 1500);
      final int before = starts(rotor);
      await rotor.center();
      await rotor.waitUntil('the command', () => starts(rotor) > before);
      return (rotor, song, after);
    }

    testWidgets('⏯ while a song starts pauses, and nothing plays again', (
      WidgetTester tester,
    ) async {
      final (RotorRobot rotor, String song, List<String> after) =
          await startSlowly(tester);
      final int sent = starts(rotor);
      await rotor.playPause();
      await tester.pump(const Duration(seconds: 4));
      expect(starts(rotor), sent);
      expect(rotor.player.paused, isTrue);

      await rotor.playPause();
      await rotor.waitUntil('music', () => !rotor.player.paused);
      await rotor.seeNowPlaying(song);
      expect(following(rotor).take(after.length), after);
    });

    testWidgets('leaving the app while a song starts sends nothing more', (
      WidgetTester tester,
    ) async {
      final (RotorRobot rotor, String song, List<String> after) =
          await startSlowly(tester);
      await rotor.leave();
      final int sent = starts(rotor);
      await Future<void>.delayed(const Duration(seconds: 4));
      expect(starts(rotor), sent);
      await rotor.comeBack();
      await seePanel(rotor);
      await rotor.seeNowPlaying(song);
      await rotor.seeNoMore(UpNextSource.startingDetail);
      expect(following(rotor).take(after.length), after);
      await seeFollowing(rotor);
      expect(starts(rotor), sent);
    });

    testWidgets('a highlighted song can be left without playing it', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await open(tester);
      await seeFollowing(rotor);
      final String playing = rotor.player.currentName!;
      await rotor.turn(8);
      expect(rotor.highlighted, following(rotor)[7]);
      await rotor.menu();
      await rotor.seeScreen(NowPlayingScreen.title);
      expect(rotor.highlighted, isNull);
      await seeFollowing(rotor);

      await rotor.turn(1);
      expect(rotor.highlighted, following(rotor).first);
      await rotor.turn(-1);
      expect(rotor.highlighted, isNull);
      await rotor.center();
      await rotor.panelSettles();
      expect(find.byType(UpNextPanel), findsNothing);
      await rotor.turn(1);
      await rotor.menu();
      await rotor.seeScreen(NowPlayingScreen.title);
      await rotor.menu();
      await rotor.seeScreen('Kitchen Radio');
      expect(rotor.player.currentName, playing);
    });

    testWidgets('two quick presses on the first row play it once', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await open(tester);
      await seeFollowing(rotor);
      await rotor.turn(1);
      final String song = rotor.highlighted!;
      final List<String> after = following(rotor).sublist(1);
      await rotor.centerQuickly(2);
      await rotor.seeNowPlaying(song);
      await tester.pump(const Duration(seconds: 2));
      expect(rotor.player.currentName, song);
      expect(following(rotor), after);
      await seePanel(rotor);
      await seeFollowing(rotor);
    });

    testWidgets('a press just as the highlight goes switches nothing', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await open(tester);
      await seeFollowing(rotor);
      final String playing = rotor.player.currentName!;
      await rotor.turn(2);
      await rotor.waitUntil(
        'the highlight to go',
        () => rotor.highlighted == null,
      );
      await rotor.centerQuickly(1);
      await tester.pump(UpNextPanel.pressRest);
      await seePanel(rotor);
      expect(rotor.player.currentName, playing);

      await rotor.center();
      await rotor.panelSettles();
      expect(find.byType(UpNextPanel), findsNothing);
      expect(rotor.player.currentName, playing);
    });
  });

  group('Artists and Album:', () {
    final Finder panel = find.byType(ArtistsAndAlbumPanel);

    /// How often the app asked Spotify about a single song.
    int lookups(RotorRobot rotor) => rotor.spotify.requests
        .where((String request) => request.startsWith('GET tracks/'))
        .length;

    /// Plays the first song of an album, by two artists, and opens the panel.
    Future<(RotorRobot, Json)> open(WidgetTester tester) async {
      final RotorRobot rotor = await RotorRobot.install(
        tester,
        prepare: (FakeSpotify spotify) {
          final Json song = spotify.catalog.albumSongs['album3']!.first;
          final Object? own = (song['artists']! as List<Object?>).first;
          song['artists'] = <Object?>[
            own,
            spotify.catalog.artists.values.firstWhere(
              (Json artist) => nameOf(artist) != nameOf(own),
            ),
          ];
        },
      );
      final Json song = rotor.spotify.catalog.albumSongs['album3']!.first;
      await rotor.go(<String>[
        'Music',
        'Albums',
        'Kitchen Radio',
        nameOf(song),
      ]);
      await rotor.seeNowPlaying(nameOf(song));
      await rotor.showPanel(NowPlayingPanel.artistsAndAlbum);
      return (rotor, song);
    }

    List<String> rowsOf(Json song) => <String>[
      ...(song['artists']! as List<Object?>).map(nameOf),
      'Kitchen Radio',
    ];

    testWidgets('open each of them, and MENU comes back to the panel', (
      WidgetTester tester,
    ) async {
      final (RotorRobot rotor, Json song) = await open(tester);
      final List<String> rows = rowsOf(song);
      expect(rows, hasLength(3));
      await rotor.waitUntil(
        'every artist and the album',
        () => listEquals(rotor.rowTitles, rows),
      );
      expect(rotor.highlighted, isNull);
      expect(lookups(rotor), lessThanOrEqualTo(1));

      for (final (int index, String row) in rows.indexed) {
        await rotor.turn(index + 1);
        expect(rotor.highlighted, row);
        await rotor.center();
        await rotor.seeScreen(row);
        await rotor.menu();
        await rotor.seeScreen(NowPlayingScreen.title);
        expect(panel, findsOneWidget);
        await rotor.waitUntil('no highlight', () => rotor.highlighted == null);
        await tester.pump(PanelRows.pressRest);
      }

      // Without a highlight, center goes on.
      await rotor.center();
      await rotor.panelSettles();
      expect(panel, findsNothing);
      await rotor.seeScreen(NowPlayingScreen.title);
    });

    testWidgets('follow the song, and holding center keeps its options', (
      WidgetTester tester,
    ) async {
      final (RotorRobot rotor, _) = await open(tester);
      await rotor.next();
      final Json next = rotor.spotify.catalog.albumSongs['album3']![1];
      await rotor.seeNowPlaying(nameOf(next));
      await rotor.waitUntil(
        'the next song\'s artists and album',
        () => listEquals(rotor.rowTitles, rowsOf(next)),
      );
      await rotor.turn(1);
      await rotor.holdCenter();
      await rotor.seeScreen(nameOf(next));
      await rotor.see('Go to Album');
      await rotor.see('Go to Artist');
      await rotor.menu();
      await rotor.seeScreen(NowPlayingScreen.title);
      expect(panel, findsOneWidget);
    });

    testWidgets('offline, a press says why, and a later one opens it', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await RotorRobot.install(
        tester,
        // Not among the liked songs, so it has to be looked up.
        prepare: (FakeSpotify spotify) =>
            spotify.catalog.savedSongs.removeWhere(
              (Json saved) =>
                  nameOf(saved['track']) ==
                  nameOf(spotify.catalog.albumSongs['album3']!.first),
            ),
      );
      final Json song = rotor.spotify.catalog.albumSongs['album3']!.first;
      await rotor.go(<String>[
        'Music',
        'Albums',
        'Kitchen Radio',
        nameOf(song),
      ]);
      await rotor.seeNowPlaying(nameOf(song));
      rotor.spotify.online = false;
      await rotor.showPanel(NowPlayingPanel.artistsAndAlbum);
      await rotor.turn(rotor.rowTitles.length);
      expect(rotor.highlighted, 'Kitchen Radio');
      await rotor.center();
      await rotor.see('Could not reach Spotify.');
      expect(rotor.title, NowPlayingScreen.title);

      rotor.spotify.online = true;
      expect(rotor.highlighted, 'Kitchen Radio');
      await rotor.center();
      await rotor.seeScreen('Kitchen Radio');
    });

    testWidgets('are left out for an episode', (WidgetTester tester) async {
      final RotorRobot rotor = await RotorRobot.install(tester);
      const String episode = 'Episode 3: The Turnstile';
      await rotor.go(<String>['Podcasts', 'The Lost Umbrella', episode]);
      await rotor.seeNowPlaying(episode);
      for (int i = 0; i < NowPlayingPanel.values.length; i++) {
        await rotor.center();
        expect(panel, findsNothing);
      }
    });
  });
}
