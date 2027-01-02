import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/status_icons.dart';
import 'package:rotor/src/library/permission_prompt.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/rotor_playback.dart';
import 'package:rotor/src/search/search_screen.dart';
import 'package:rotor/src/settings/play_in_rotor.dart';
import 'package:rotor/src/spotify/spotify_config.dart';

import 'support/fake_catalog.dart';
import 'support/fake_spotify.dart';
import 'support/rotor_robot.dart';

/// Journeys with Settings → Play in Rotor on, over a made-up web page. Part
/// of `rotor_journeys.dart`.
void playInRotorJourneys() {
  String nameOf(Object? track) => FakeCatalog.nameOf(track! as Json);

  List<String> names(List<Json> songs) => songs.map(nameOf).toList();

  List<String> albumSongs(RotorRobot rotor, String id) =>
      names(rotor.spotify.catalog.albumSongs[id]!);

  List<String> likedSongs(RotorRobot rotor) => <String>[
    for (final Json saved in rotor.spotify.catalog.savedSongs)
      nameOf(saved['track']),
  ];

  /// Opens the app with the setting on and the Spotify app closed.
  Future<RotorRobot> install(
    WidgetTester tester, {
    String? scope,
    void Function(FakeSpotify spotify)? prepare,
  }) => RotorRobot.install(
    tester,
    playsInRotor: true,
    scope: scope,
    prepare: (FakeSpotify spotify) {
      spotify.running = false;
      prepare?.call(spotify);
    },
  );

  /// Checks that the music plays in Rotor, and that it never opened or
  /// reached for the Spotify app.
  void expectInRotor(RotorRobot rotor) {
    expect(rotor.page.isPlaying, isTrue);
    expect(rotor.spotify.appSwitches, 0);
    expect(rotor.spotify.remoteCalls, isEmpty);
    expect(rotor.spotify.webPlays, everyElement(startsWith('web-player-')));
    expect(rotor.keepaliveRuns, isFalse);
    // It starts a moment after the music.
    expect(rotor.activity, anyOf(isNull, containsPair('playsHere', true)));
    expect(rotor.ranBesidePage, isEmpty);
  }

  /// Waits until [song] has played in Rotor for a few seconds, so what
  /// happens then counts as while it plays.
  Future<void> letPlay(RotorRobot rotor, String song) async {
    await rotor.seeNowPlaying(song);
    await rotor.waitUntil(
      '$song to play for a while',
      () =>
          rotor.page.isPlaying &&
          rotor.player.position >= const Duration(seconds: 5),
    );
  }

  Future<String> playAlbumSong(RotorRobot rotor) async {
    final String song = albumSongs(rotor, 'album1')[1];
    await rotor.go(<String>['Music', 'Albums', 'Harbour Lights', song]);
    await rotor.seeNowPlaying(song);
    return song;
  }

  group('plays without the Spotify app:', () {
    /// Tests that [choose] starts the song it answers, or any song if it
    /// answers null, and that another one follows it.
    void menu(
      String description,
      Future<String?> Function(RotorRobot rotor) choose,
    ) => testWidgets(description, (WidgetTester tester) async {
      final RotorRobot rotor = await install(tester);
      final String? asked = await choose(rotor);
      await rotor.seeScreen('Now Playing');
      await rotor.waitUntil('music in Rotor', () => rotor.page.isPlaying);
      final String song = asked ?? rotor.player.currentName!;
      await rotor.seeNowPlaying(song);
      await rotor.seePlayIndicator(PlayIndicator.playing);
      expectInRotor(rotor);

      final int plays = rotor.spotify.webPlays.length;
      final String next = nameOf(
        rotor.spotify.catalog.tracks[rotor.player.upcoming[1]],
      );
      rotor.player.skipToEnd();
      await rotor.seeNowPlaying(next);
      expectInRotor(rotor);
      expect(rotor.spotify.webPlays, hasLength(plays));
    });

    menu('Songs', (RotorRobot rotor) async {
      final String song = (likedSongs(rotor)..sort())[3];
      await rotor.go(<String>['Music', 'Songs', song]);
      return song;
    });

    menu('Liked Songs', (RotorRobot rotor) async {
      final String song = likedSongs(rotor)[2];
      await rotor.go(<String>['Music', 'Liked Songs', song]);
      return song;
    });

    menu('Shuffle Songs', (RotorRobot rotor) async {
      await rotor.choose('Shuffle Songs');
      return null;
    });

    menu('Album of the Day', (RotorRobot rotor) async {
      await rotor.go(<String>['Music', 'Album of the Day']);
      await rotor.waitUntil('the album', () => rotor.highlighted != null);
      await rotor.center();
      return null;
    });

    menu('an album', (RotorRobot rotor) async {
      final String song = albumSongs(rotor, 'album3')[4];
      await rotor.go(<String>['Music', 'Albums', 'Kitchen Radio', song]);
      return song;
    });

    menu('an album of an artist', (RotorRobot rotor) async {
      final String song = albumSongs(rotor, 'album2').first;
      await rotor.go(<String>[
        'Music',
        'Artists',
        'The Paper Lanterns',
        SpotifyMenus.allAlbumsTitle,
        'Slow Tide',
        song,
      ]);
      return song;
    });

    menu('all songs of an artist', (RotorRobot rotor) async {
      final String song = albumSongs(rotor, 'album3')[1];
      await rotor.go(<String>[
        'Music',
        'Artists',
        'Marlow & Finch',
        SpotifyMenus.allSongsTitle,
        song,
      ]);
      return song;
    });

    menu('a playlist', (RotorRobot rotor) async {
      final String song = names(
        rotor.spotify.catalog.playlistSongs['playlist1']!,
      )[1];
      await rotor.go(<String>['Music', 'Playlists', 'Rainy Commute', song]);
      return song;
    });

    menu('a followed playlist, as a whole', (RotorRobot rotor) async {
      await rotor.go(<String>['Music', 'Playlists', 'Someone Else’s Mix']);
      return nameOf(rotor.spotify.catalog.playlistSongs['playlist3']!.first);
    });

    menu('Top 25', (RotorRobot rotor) async {
      await rotor.go(<String>['Music', 'Playlists', 'Top 25']);
      return rotor.chooseRanked(1);
    });

    menu('Top Tracks', (RotorRobot rotor) async {
      await rotor.go(<String>['Stats', 'Top Tracks', '4 Weeks']);
      return rotor.chooseRanked(1);
    });

    menu('Recently Played', (RotorRobot rotor) async {
      final String song = albumSongs(rotor, 'album1')[2];
      await rotor.go(<String>['Stats', 'Recently Played', song]);
      return song;
    });

    menu('History', (RotorRobot rotor) async {
      await rotor.go(<String>['Stats', 'History', 'Yesterday']);
      await rotor.seeScreen('Yesterday');
      await rotor.center();
      final String song = albumSongs(rotor, 'album3')[2];
      await rotor.waitUntil('the songs', () => rotor.rowTitles.contains(song));
      await rotor.choose(song);
      return song;
    });

    menu('Search', (RotorRobot rotor) async {
      await rotor.go(<String>['Music', 'Search']);
      await rotor.seeScreen('Search');
      await rotor.tester.enterText(find.byType(EditableText), 'marlow');
      await rotor.see('All Songs');
      await rotor.tester.pump(SearchScreen.replacedPause);
      await rotor.choose('All Songs');
      await rotor.waitUntil(
        'the songs',
        () => rotor.title != 'Search' && rotor.rowTitles.length > 2,
      );
      final String song = rotor.rowTitles[1];
      await rotor.choose(song);
      return song;
    });
  });

  testWidgets('a song further down in Up Next plays at once, also shuffled', (
    WidgetTester tester,
  ) async {
    final RotorRobot rotor = await install(tester);
    List<String> following() => <String>[
      for (final String uri in rotor.player.upcoming.skip(1))
        nameOf(rotor.spotify.catalog.tracks[uri]),
    ];

    Future<void> playFourth() async {
      await rotor.showPanel(NowPlayingPanel.upNext);
      await rotor.waitUntil(
        'the songs that follow',
        () =>
            rotor.rowTitles.length >= 4 &&
            listEquals(
              rotor.rowTitles,
              following().take(rotor.rowTitles.length).toList(),
            ),
      );
      final List<String> shown = following().take(20).toList();
      final int plays = rotor.spotify.webPlays.length;
      await rotor.turn(4);
      expect(rotor.highlighted, shown[3]);
      await rotor.center();
      await rotor.seeNowPlaying(shown[3]);
      await tester.pump(const Duration(seconds: 2));
      expect(rotor.player.currentName, shown[3]);
      expect(rotor.spotify.webPlays, hasLength(plays + 1));
      final List<String> after = shown.sublist(4);
      expect(following().take(after.length), after);
      expectInRotor(rotor);
    }

    await playAlbumSong(rotor);
    await playFourth();
    await rotor.home();
    final int plays = rotor.spotify.webPlays.length;
    await rotor.choose('Shuffle Songs');
    await rotor.seeScreen('Now Playing');
    await rotor.waitUntil(
      'a shuffled song',
      () => rotor.spotify.webPlays.length > plays,
    );
    await rotor.seeNowPlaying(rotor.player.currentName!);
    await playFourth();
  });

  testWidgets('the buttons and scrubbing control it', (
    WidgetTester tester,
  ) async {
    final RotorRobot rotor = await install(tester);
    final List<String> songs = albumSongs(rotor, 'album1');
    await playAlbumSong(rotor);
    await rotor.waitUntil(
      'the time to pass',
      () => rotor.elapsed >= const Duration(seconds: 1),
    );
    rotor.page.commands.clear();
    await rotor.playPause();
    await rotor.seePlayIndicator(PlayIndicator.paused);
    final Duration paused = rotor.player.position;
    await tester.pump(const Duration(milliseconds: 1500));
    expect(rotor.player.position, paused);

    // One seek follows the turn.
    await rotor.turn(6);
    await rotor.waitUntil(
      'the seek',
      () => rotor.player.position >= paused + const Duration(seconds: 29),
    );
    expect(
      (rotor.elapsed - rotor.player.position).abs(),
      lessThanOrEqualTo(const Duration(seconds: 1)),
    );
    await rotor.playPause();
    await rotor.seePlayIndicator(PlayIndicator.playing);
    expect(
      rotor.page.commands.map((String command) => command.split(' ').first),
      <String>['pause', 'seek', 'resume'],
    );

    await rotor.next();
    await rotor.seeNowPlaying(songs[2]);
    await rotor.previous();
    await rotor.seeNowPlaying(songs[1]);
    // Later in a song, Previous starts it over.
    await letPlay(rotor, songs[1]);
    await rotor.previous();
    await rotor.waitUntil(
      'the song to start over',
      () => rotor.player.position < const Duration(seconds: 3),
    );
    expect(rotor.player.currentName, songs[1]);
    expectInRotor(rotor);
  });

  testWidgets('an episode plays in the Spotify app, and a song after it in '
      'Rotor again', (WidgetTester tester) async {
    const String episode = 'A Very Short Atlas';
    final RotorRobot rotor = await install(tester);
    await playAlbumSong(rotor);
    expectInRotor(rotor);

    await rotor.home();
    await rotor.go(<String>['Podcasts', 'Two Minute Maps', episode]);
    await rotor.seeNowPlaying(episode);
    expect(rotor.spotify.appSwitches, 1);
    expect(rotor.page.isLoaded, isFalse);
    // As without the setting, the Live Activity shows it.
    await rotor.waitUntil('the keepalive', () => rotor.keepaliveRuns);
    await rotor.waitUntil(
      'the Live Activity',
      () => rotor.activity?['title'] == episode,
    );

    await rotor.home();
    final String song = await playAlbumSong(rotor);
    expect(rotor.page.isPlaying, isTrue);
    expect(rotor.player.currentName, song);
    expect(rotor.spotify.appSwitches, 1);
    expect(rotor.spotify.connected, isFalse);
    expect(rotor.keepaliveRuns, isFalse);
    await rotor.waitUntil(
      'the lock screen card',
      () => rotor.showsCard && rotor.activity?['title'] == song,
    );
    expect(rotor.ranBesidePage, isEmpty);
  });

  testWidgets('the lock screen card follows it, and its buttons control it', (
    WidgetTester tester,
  ) async {
    final RotorRobot rotor = await install(tester);
    final List<String> songs = albumSongs(rotor, 'album1');
    Future<void> seeCard(String song, {required bool isPaused}) =>
        rotor.waitUntil(
          'the card with $song, ${isPaused ? 'paused' : 'playing'}',
          () =>
              rotor.showsCard &&
              rotor.activity?['title'] == song &&
              rotor.activity?['isPaused'] == isPaused &&
              rotor.activity?['controlsEnabled'] == true,
        );
    await playAlbumSong(rotor);
    await seeCard(songs[1], isPaused: false);

    await rotor.pressOutside('playPause');
    await seeCard(songs[1], isPaused: true);
    expect(rotor.page.isPlaying, isFalse);
    await rotor.pressOutside('playPause');
    await seeCard(songs[1], isPaused: false);
    await rotor.pressOutside('next');
    await rotor.seeNowPlaying(songs[2]);
    await seeCard(songs[2], isPaused: false);
    await rotor.pressOutside('previous');
    await rotor.seeNowPlaying(songs[1]);
    await seeCard(songs[1], isPaused: false);
    expectInRotor(rotor);
  });

  group('a speaker', () {
    void playOnSpeaker(FakeSpotify spotify) {
      spotify.activeDevice = FakeSpotify.speakerId;
      spotify.player.start(<String>[
        for (final Json song in spotify.catalog.albumSongs['album3']!)
          FakeCatalog.uriOf(song),
      ], context: 'spotify:album:album3');
    }

    testWidgets('that is playing keeps the music, and has the buttons', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await install(tester, prepare: playOnSpeaker);
      await rotor.see('Now Playing');
      await rotor.playPause();
      await rotor.waitUntil('the pause', () => rotor.player.paused);
      expect(rotor.spotify.activeDevice, FakeSpotify.speakerId);
      await rotor.playPause();
      await rotor.waitUntil('the music', () => !rotor.player.paused);

      final String song = await playAlbumSong(rotor);
      expect(rotor.spotify.activeDevice, FakeSpotify.speakerId);
      expect(rotor.spotify.webPlays.last, FakeSpotify.speakerId);
      expect(rotor.player.currentName, song);
      await rotor.next();
      await rotor.seeNowPlaying(albumSongs(rotor, 'album1')[2]);
      expect(rotor.page.commands, isEmpty);
      expect(rotor.spotify.appSwitches, 0);
    });

    testWidgets('that takes over is followed', (WidgetTester tester) async {
      final RotorRobot rotor = await install(tester);
      await playAlbumSong(rotor);
      rotor.spotify.moveTo(FakeSpotify.speakerId);
      rotor.player.next();
      await rotor.seeNowPlaying(albumSongs(rotor, 'album1')[2]);
      await rotor.seePlayIndicator(PlayIndicator.playing);
      await rotor.playPause();
      await rotor.waitUntil('the pause', () => rotor.player.paused);
      expect(rotor.spotify.activeDevice, FakeSpotify.speakerId);
      expect(rotor.spotify.webPlays, hasLength(1));
    });
  });

  group('when iOS ends the page', () {
    testWidgets('while it plays, the song goes on in a new one', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await install(tester);
      final String song = await playAlbumSong(rotor);
      await letPlay(rotor, song);
      final Duration before = rotor.player.position;
      rotor.page.end();
      await rotor.waitUntil('music again', () => rotor.page.isPlaying);
      await rotor.seeNowPlaying(song);
      expect(rotor.page.loads, 2);
      expect(
        (rotor.player.position - before).abs(),
        lessThan(const Duration(seconds: 3)),
      );
      expectInRotor(rotor);
    });

    testWidgets('while paused, it stays paused until Play/Pause', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await install(tester);
      final String song = await playAlbumSong(rotor);
      await letPlay(rotor, song);
      await rotor.playPause();
      await rotor.seePlayIndicator(PlayIndicator.paused);
      final Duration paused = rotor.player.position;
      rotor.page.end();
      await rotor.waitUntil('a new page', () => rotor.page.isReady);
      await tester.pump(const Duration(seconds: 3));
      expect(rotor.page.loads, 2);
      expect(rotor.page.isPlaying, isFalse);
      expect(rotor.playIndicator, PlayIndicator.paused);

      await rotor.playPause();
      await rotor.waitUntil('music again', () => rotor.page.isPlaying);
      await rotor.seeNowPlaying(song);
      expect(rotor.player.position, greaterThanOrEqualTo(paused));
      expectInRotor(rotor);
    });

    testWidgets('in the background, it loads on the return and stays paused', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await install(tester);
      final String song = await playAlbumSong(rotor);
      await letPlay(rotor, song);
      await rotor.leave();
      rotor.page.end();
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(rotor.page.loads, 1);
      await rotor.comeBack();
      await rotor.waitUntil('a new page', () => rotor.page.isReady);
      await tester.pump(const Duration(seconds: 3));
      expect(rotor.page.loads, 2);
      expect(rotor.page.isPlaying, isFalse);
      await rotor.playPause();
      await rotor.waitUntil('music again', () => rotor.page.isPlaying);
      await rotor.seeNowPlaying(song);
      expectInRotor(rotor);
    });
  });

  group('when Spotify drops the player during a pause', () {
    /// Plays a song for a while and pauses it.
    Future<RotorRobot> playAndPause(WidgetTester tester) async {
      final RotorRobot rotor = await install(tester);
      final String song = await playAlbumSong(rotor);
      await letPlay(rotor, song);
      await rotor.playPause();
      await rotor.seePlayIndicator(PlayIndicator.paused);
      return rotor;
    }

    testWidgets('the next song plays in a new one, however often it is '
        'pressed', (WidgetTester tester) async {
      final RotorRobot rotor = await playAndPause(tester);
      rotor.page.drop();
      await rotor.menu();
      await rotor.seeScreen('Harbour Lights');
      final String first = albumSongs(rotor, 'album1')[2];
      final String last = albumSongs(rotor, 'album1')[3];
      await rotor.highlight(first);
      // Slow enough to press again meanwhile.
      rotor.spotify.latency = const Duration(milliseconds: 400);
      final Stopwatch waited = Stopwatch()..start();
      await rotor.center();
      await rotor.center();
      await rotor.turn(1);
      await rotor.center();
      await rotor.center();
      await rotor.seeNowPlaying(last);
      expect(waited.elapsed, lessThan(const Duration(seconds: 8)));
      expect(rotor.page.loads, 2);
      expectInRotor(rotor);
    });

    testWidgets('while away, a new one waits on the return, still paused', (
      WidgetTester tester,
    ) async {
      final RotorRobot rotor = await playAndPause(tester);
      final Duration paused = rotor.player.position;
      final int plays = rotor.spotify.webPlays.length;
      await rotor.leave();
      rotor.page.drop();
      await Future<void>.delayed(
        RotorPlayback.checksAfter + const Duration(seconds: 1),
      );
      await rotor.comeBack();
      await rotor.waitUntil('a new page', () => rotor.page.isReady);
      await tester.pump(const Duration(seconds: 2));
      expect(rotor.page.loads, 2);
      expect(rotor.playIndicator, PlayIndicator.paused);
      expect(rotor.spotify.webPlays, hasLength(plays));

      await rotor.playPause();
      await rotor.waitUntil('music again', () => rotor.page.isPlaying);
      expect(rotor.player.position, greaterThanOrEqualTo(paused));
      expect(rotor.page.loads, 2);
      expectInRotor(rotor);
    });
  });

  testWidgets('offline, songs play in the Spotify app, and in Rotor again '
      'after', (WidgetTester tester) async {
    final RotorRobot rotor = await install(tester);
    final String song = await playAlbumSong(rotor);
    await letPlay(rotor, song);
    rotor.page.goOffline();
    await rotor.menu();
    final String offline = albumSongs(rotor, 'album1')[2];
    await rotor.choose(offline);
    await rotor.seeNowPlaying(offline);
    expect(rotor.spotify.appSwitches, 1);
    expect(rotor.page.isLoaded, isFalse);

    rotor.spotify.online = true;
    await rotor.menu();
    final String online = albumSongs(rotor, 'album1')[3];
    await rotor.choose(online);
    await rotor.seeNowPlaying(online);
    await rotor.waitUntil('music in Rotor', () => rotor.page.isPlaying);
    expect(rotor.spotify.appSwitches, 1);
  });

  testWidgets('offline, Play/Pause shows an error and never opens the Spotify '
      'app', (WidgetTester tester) async {
    final RotorRobot rotor = await install(tester);
    final String song = await playAlbumSong(rotor);
    await letPlay(rotor, song);
    rotor.page.goOffline();
    await rotor.seePlayIndicator(PlayIndicator.playing);
    // Pauses what is left in the buffer, and then wants it back.
    await rotor.playPause();
    await rotor.playPause();
    await rotor.see(const ConnectionFailed().message);
    expect(rotor.spotify.appSwitches, 0);
    expect(rotor.spotify.remoteCalls, isEmpty);
  });

  testWidgets('logging out ends the music, and a new login plays again', (
    WidgetTester tester,
  ) async {
    final RotorRobot rotor = await install(tester);
    await playAlbumSong(rotor);
    await rotor.home();
    await rotor.go(<String>['Settings', 'Spotify', 'Log Out']);
    await rotor.seeScreen('Log Out?');
    await rotor.choose('Log Out');
    await rotor.see('Log In');
    await rotor.waitUntil('the page to go', () => !rotor.page.isLoaded);
    expect(rotor.player.paused, isTrue);

    // Nothing brings it back, or opens Spotify.
    final int loads = rotor.page.loads;
    await tester.pump(const Duration(seconds: 5));
    expect(rotor.page.loads, loads);
    expect(rotor.spotify.appSwitches, 0);

    await rotor.choose('Log In');
    await rotor.waitUntil('a new page', () => rotor.page.isReady);
    await rotor.home();
    await playAlbumSong(rotor);
    expectInRotor(rotor);
  });

  group('a login without the new permissions', () {
    final String oldScope = SpotifyScopes.all
        .where((String scope) => !PlayInRotor.scopes.contains(scope))
        .join(' ');

    Future<(RotorRobot, String)> chooseSong(WidgetTester tester) async {
      final RotorRobot rotor = await install(tester, scope: oldScope);
      final String song = albumSongs(rotor, 'album1')[1];
      await rotor.go(<String>['Music', 'Albums', 'Harbour Lights', song]);
      await rotor.seeScreen(PlayInRotor.title);
      expect(rotor.player.current, isNull);
      expect(rotor.page.loads, 0);
      return (rotor, song);
    }

    testWidgets('is asked for, and the song then plays in Rotor', (
      WidgetTester tester,
    ) async {
      final (RotorRobot rotor, String song) = await chooseSong(tester);
      await rotor.choose(PermissionPrompt.logInAgainTitle);
      await rotor.seeNowPlaying(song);
      expectInRotor(rotor);
    });

    testWidgets('with Not Now, plays in the Spotify app and asks no more', (
      WidgetTester tester,
    ) async {
      final (RotorRobot rotor, String song) = await chooseSong(tester);
      await rotor.choose(PermissionPrompt.notNowTitle);
      await rotor.seeNowPlaying(song);
      expect(rotor.spotify.appSwitches, 1);
      expect(rotor.page.loads, 0);
      await rotor.menu();
      final String next = albumSongs(rotor, 'album1')[3];
      await rotor.choose(next);
      await rotor.seeNowPlaying(next);
    });

    testWidgets('with MENU, plays nothing and asks again', (
      WidgetTester tester,
    ) async {
      final (RotorRobot rotor, _) = await chooseSong(tester);
      await rotor.menu();
      await rotor.seeScreen('Harbour Lights');
      await tester.pump(const Duration(seconds: 1));
      expect(rotor.player.current, isNull);
      expect(rotor.spotify.appSwitches, 0);
      await rotor.center();
      await rotor.seeScreen(PlayInRotor.title);
    });
  });

  testWidgets('the setting is on at first', (WidgetTester tester) async {
    final RotorRobot rotor = await RotorRobot.install(
      tester,
      playsInRotor: null,
    );
    await playAlbumSong(rotor);
    expect(rotor.page.isPlaying, isTrue);
    await rotor.home();
    await rotor.go(<String>['Settings']);
    await rotor.highlight(PlayInRotor.title);
    expect(rotor.detailOf(PlayInRotor.title), 'On');
  });

  testWidgets('a setting turned off stays off, and turns on and off', (
    WidgetTester tester,
  ) async {
    final RotorRobot rotor = await RotorRobot.install(tester);
    await playAlbumSong(rotor);
    await rotor.waitUntil('the keepalive', () => rotor.keepaliveRuns);
    expect(rotor.page.loads, 0);
    expect(rotor.spotify.connected, isTrue);

    await rotor.home();
    await rotor.go(<String>['Settings', PlayInRotor.title]);
    await rotor.waitUntil('the page', () => rotor.page.isReady);
    expect(rotor.detailOf(PlayInRotor.title), 'On');
    expect(rotor.keepaliveRuns, isFalse);
    expect(rotor.ranBesidePage, isEmpty);

    await rotor.home();
    await playAlbumSong(rotor);
    expect(rotor.page.isPlaying, isTrue);

    await rotor.home();
    await rotor.go(<String>['Settings', PlayInRotor.title]);
    await rotor.waitUntil('the page to go', () => !rotor.page.isLoaded);
    expect(rotor.detailOf(PlayInRotor.title), 'Off');
    expect(rotor.player.paused, isTrue);
  });
}
