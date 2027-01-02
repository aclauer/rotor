import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/device_layout.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/album_art.dart';
import 'package:rotor/src/now_playing/now_playing_menu.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/now_playing/shuffle_icon.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/playback_message.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/screens/screen_route.dart';

import '../support/fake_art.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';
import '../support/wheel.dart';

const PlayerState _song = PlayerState(
  trackUri: 'spotify:track:drive',
  trackName: 'Midnight Drive',
  artistName: 'The Placeholders',
  albumName: 'Night Routes',
  imageRef: 'spotify:image:drive',
  position: Duration(minutes: 1, seconds: 24),
  duration: Duration(minutes: 3, seconds: 22),
  isPaused: true,
);

/// [_song], changed.
PlayerState _songWith({
  String trackUri = 'spotify:track:drive',
  String trackName = 'Midnight Drive',
  Duration position = const Duration(minutes: 1, seconds: 24),
  bool paused = true,
  bool canSeek = true,
  bool? isShuffling,
}) => PlayerState(
  trackUri: trackUri,
  trackName: trackName,
  artistName: _song.artistName,
  albumName: _song.albumName,
  imageRef: _song.imageRef,
  position: position,
  duration: _song.duration,
  isPaused: paused,
  canSeek: canSeek,
  isShuffling: isShuffling,
);

/// A podcast episode, as App Remote reports one: the show as the artist.
const PlayerState _episode = PlayerState(
  trackUri: 'spotify:episode:flaky',
  trackName: 'Episode 120: Flaky Tests',
  artistName: 'The Fixture Hour',
  albumName: 'The Fixture Hour',
  imageRef: 'spotify:image:fixture',
  position: Duration(minutes: 25, seconds: 30),
  duration: Duration(hours: 1, minutes: 2, seconds: 3),
  isPaused: true,
  isEpisode: true,
);

/// No track loaded, as Spotify reports it.
const PlayerState _nothing = PlayerState(
  trackUri: '',
  trackName: '',
  artistName: '',
  albumName: '',
  position: Duration.zero,
  duration: Duration.zero,
  isPaused: true,
);

String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar)).title;

List<String> _rows(WidgetTester tester) => tester
    .widgetList<ListRow>(find.byType(ListRow))
    .map((ListRow row) => row.item.title)
    .toList();

NowPlayingScreenState _screen(WidgetTester tester) =>
    tester.state<NowPlayingScreenState>(find.byType(NowPlayingScreen));

String _text(WidgetTester tester, Key key) =>
    tester.widget<Text>(find.byKey(key)).data!;

String _elapsed(WidgetTester tester) =>
    _text(tester, NowPlayingScreen.elapsedKey);

String _remaining(WidgetTester tester) =>
    _text(tester, NowPlayingScreen.remainingKey);

/// Lets a route slide in or out. Now Playing keeps animating while a track
/// plays, so it can't settle.
Future<void> _slide(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(ScreenRoute.duration + const Duration(milliseconds: 50));
}

/// Presses the center button on a screen that may not settle.
Future<void> _center(WidgetTester tester) async {
  await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
  await _slide(tester);
}

Future<void> _press(WidgetTester tester, double degrees) async {
  await tester.tapAt(wheelPoint(tester, degrees));
  await tester.pump();
}

/// A small PNG for the cover, made with the engine.
Future<Uint8List> _fakeArt(WidgetTester tester) =>
    fakeArt(tester, ringRadius: 14 / 64, ringWidth: 2);

void main() {
  late FakePlayback playback;
  late FakeHaptics haptics;

  Future<void> start(
    WidgetTester tester, {
    Phone phone = iPhone17Pro,
    double devicePixelRatio = 3,
    DeviceLayout layout = DeviceLayout.classic,
    ScreenSpec? root,
  }) async {
    usePhone(tester, phone, devicePixelRatio: devicePixelRatio);
    playback = FakePlayback();
    haptics = FakeHaptics();
    await tester.pumpWidget(
      root == null
          ? RotorApp(haptics: haptics, playback: playback, layout: layout)
          : RotorApp(
              haptics: haptics,
              playback: playback,
              layout: layout,
              root: root,
            ),
    );
    await tester.pumpAndSettle();
  }

  /// Reports [player] and opens Now Playing from the main menu.
  Future<void> open(WidgetTester tester, [PlayerState player = _song]) async {
    playback.report(player);
    await tester.pump();
    await turnWheel(tester, _rows(tester).length - 1);
    await _center(tester);
    expect(_title(tester), NowPlayingScreen.title);
  }

  group('the main menu', () {
    testWidgets('shows Now Playing only while a track is loaded', (
      WidgetTester tester,
    ) async {
      await start(tester);
      expect(_rows(tester), isNot(contains('Now Playing')));

      playback.report(_song);
      await tester.pump();
      expect(_rows(tester).last, 'Now Playing');

      // Still while paused, and after a disconnect, as last known.
      playback.setConnection(PlaybackConnection.disconnected);
      await tester.pump();
      expect(_rows(tester).last, 'Now Playing');

      playback.report(_nothing);
      await tester.pump();
      expect(_rows(tester), isNot(contains('Now Playing')));
    });

    testWidgets('Now Playing opens the screen, and MENU comes back', (
      WidgetTester tester,
    ) async {
      await start(tester);

      await open(tester);
      expect(find.text('Midnight Drive'), findsOneWidget);
      expect(find.text('The Placeholders'), findsOneWidget);
      expect(find.text('Night Routes'), findsOneWidget);

      await pressMenu(tester);
      expect(_title(tester), 'Rotor');
      expect(_rows(tester).last, 'Now Playing');
    });

    testWidgets('the highlight stays put when Now Playing goes', (
      WidgetTester tester,
    ) async {
      await start(tester);
      playback.report(_song);
      await tester.pump();
      await turnWheel(tester, 6);
      expect(
        tester.state<ListScreenState>(find.byType(ListScreen)).selectedIndex,
        6,
      );

      playback.report(_nothing);
      await tester.pump();

      // Back on the last row left.
      expect(
        tester.state<ListScreenState>(find.byType(ListScreen)).selectedIndex,
        5,
      );
    });
  });

  group('progress', () {
    testWidgets('shows the elapsed and remaining time', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester);

      expect(_elapsed(tester), '1:24');
      expect(_remaining(tester), '-1:58');
    });

    testWidgets('shows while shuffle is on, whoever changes it', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      await start(tester);
      await open(tester, _songWith(isShuffling: true));
      final Finder icon = find.byType(ShuffleIcon);
      // Only the playback state changes, as when it's changed elsewhere.
      for (final bool? isShuffling in <bool?>[true, false, true, null]) {
        playback.report(_songWith(isShuffling: isShuffling));
        await tester.pump();
        final bool isOn = isShuffling ?? false;
        expect(icon, isOn ? findsOneWidget : findsNothing);
        expect(
          find.bySemanticsLabel(ShuffleIcon.label),
          isOn ? findsOneWidget : findsNothing,
        );
      }
      semantics.dispose();
    });

    for (final Phone phone in <Phone>[narrowPhone, iPhone17Pro]) {
      testWidgets('keeps the shuffle icon between the times, and moves '
          'nothing for it, on a ${phone.name}', (WidgetTester tester) async {
        await start(tester, phone: phone);
        await open(tester, _songWith(isShuffling: false));
        final Finder art = find.byKey(NowPlayingScreen.artKey);
        final Finder bar = find.byKey(NowPlayingScreen.progressKey);
        final (Rect, Rect) before = (tester.getRect(art), tester.getRect(bar));
        playback.report(_songWith(isShuffling: true));
        await tester.pump();
        expect((tester.getRect(art), tester.getRect(bar)), before);
        final Rect icon = tester.getRect(find.byType(ShuffleIcon));
        final Rect times = tester.getRect(
          find.byKey(NowPlayingScreen.elapsedKey),
        );
        expect(icon.center.dx, moreOrLessEquals(before.$2.center.dx));
        expect(icon.top, greaterThanOrEqualTo(times.top));
        expect(icon.bottom, lessThanOrEqualTo(times.bottom));
      });
    }

    testWidgets('moves on between player states while playing', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester);

      playback.report(
        _songWith(position: const Duration(minutes: 1), paused: false),
      );
      await tester.pump();
      expect(_elapsed(tester), '1:00');

      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_elapsed(tester), '1:02');
      expect(_remaining(tester), '-2:20');
      expect(
        _screen(tester).position,
        const Duration(minutes: 1, seconds: 2, milliseconds: 100),
      );

      // A pause stops it.
      playback.report(
        _songWith(position: const Duration(minutes: 1, seconds: 30)),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      expect(_elapsed(tester), '1:30');
    });

    testWidgets('stops at the end of the track', (WidgetTester tester) async {
      await start(tester);
      await open(tester);
      playback.report(
        _songWith(
          position: const Duration(minutes: 3, seconds: 20),
          paused: false,
        ),
      );
      await tester.pump();

      await tester.pump(const Duration(seconds: 10));

      expect(_elapsed(tester), '3:22');
      expect(_remaining(tester), '-0:00');
      // Stop the ticker before the test ends.
      playback.report(_song);
      await tester.pump();
    });

    testWidgets('a new track starts over', (WidgetTester tester) async {
      await start(tester);
      await open(tester);

      playback.report(
        _songWith(
          trackUri: 'spotify:track:next',
          trackName: 'Paper Satellites',
          position: Duration.zero,
        ),
      );
      await tester.pump();

      expect(find.text('Paper Satellites'), findsOneWidget);
      expect(_elapsed(tester), '0:00');
      expect(_remaining(tester), '-3:22');
    });

    testWidgets('with no track, it says nothing is playing', (
      WidgetTester tester,
    ) async {
      await start(tester);
      unawaited(
        tester
            .state<NavigatorState>(find.byType(Navigator))
            .push(ScreenRoute<void>(const NowPlayingSpec())),
      );
      await tester.pumpAndSettle();

      expect(_title(tester), NowPlayingScreen.title);
      expect(find.text(NowPlayingScreen.emptyMessage), findsOneWidget);

      await turnWheel(tester, 3);
      expect(haptics.ticks, 0);
      expect(playback.seeks, isEmpty);

      // A track arrives.
      playback.report(_song);
      await tester.pump();
      expect(find.text('Midnight Drive'), findsOneWidget);
    });
  });

  group('scrubbing', () {
    testWidgets('each step scrubs with a tick, and the seek waits for a rest', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester);
      final int ticks = haptics.ticks;

      await turnWheel(tester, 3, settle: false);
      await tester.pump();

      expect(haptics.ticks, ticks + 3);
      expect(_screen(tester).isScrubbing, isTrue);
      expect(_elapsed(tester), '1:39');
      expect(playback.seeks, isEmpty);

      await tester.pump(NowPlayingScreen.seekDelay);
      expect(playback.seeks, <Duration>[
        const Duration(minutes: 1, seconds: 39),
      ]);

      await turnWheel(tester, -5, settle: false);
      await tester.pump(NowPlayingScreen.seekDelay);
      expect(haptics.ticks, ticks + 8);
      expect(_elapsed(tester), '1:14');
      expect(playback.seeks.last, const Duration(minutes: 1, seconds: 14));

      await tester.pump(NowPlayingScreen.scrubIdle);
      expect(_screen(tester).isScrubbing, isFalse);
      expect(playback.seeks, hasLength(2));
    });

    testWidgets('no tick past the start, or past a second before the end', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, _songWith(position: const Duration(seconds: 3)));
      haptics.ticks = 0;

      await turnWheel(tester, -1, settle: false);
      await tester.pump();
      expect(_elapsed(tester), '0:00');
      expect(haptics.ticks, 1);
      await turnWheel(tester, -2, settle: false);
      expect(haptics.ticks, 1);
      await tester.pump(NowPlayingScreen.scrubIdle);

      // Spotify moved near the end. It doesn't agree with the seek, so it
      // shows once the seek settles.
      playback.report(
        _songWith(position: const Duration(minutes: 3, seconds: 19)),
      );
      await tester.pump(NowPlayingScreen.seekSettle);
      expect(_elapsed(tester), '3:19');
      await turnWheel(tester, 1, settle: false);
      await tester.pump();
      // A second before the end, so Spotify doesn't skip to the next track.
      expect(_elapsed(tester), '3:21');
      expect(_remaining(tester), '-0:01');
      expect(haptics.ticks, 2);
      await turnWheel(tester, 1, settle: false);
      expect(haptics.ticks, 2);
      await tester.pump(NowPlayingScreen.scrubIdle);
    });

    testWidgets('a step forwards from the last second does nothing', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(
        tester,
        _songWith(
          position: const Duration(minutes: 3, seconds: 21, milliseconds: 500),
        ),
      );
      haptics.ticks = 0;

      await turnWheel(tester, 1, settle: false);
      await tester.pump(NowPlayingScreen.scrubIdle);

      expect(haptics.ticks, 0);
      expect(playback.seeks, isEmpty);
    });

    testWidgets('doesn\'t scrub while not connected', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester);
      playback.setConnection(PlaybackConnection.disconnected);
      await tester.pump();
      haptics.ticks = 0;

      await turnWheel(tester, 3, settle: false);
      await tester.pump(NowPlayingScreen.scrubIdle);

      expect(haptics.ticks, 0);
      expect(playback.seeks, isEmpty);
      expect(_elapsed(tester), '1:24');
    });

    testWidgets('a track Spotify won\'t seek in doesn\'t scrub', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, _songWith(canSeek: false));
      final int ticks = haptics.ticks;

      await turnWheel(tester, 3, settle: false);
      await tester.pump(NowPlayingScreen.scrubIdle);

      expect(haptics.ticks, ticks);
      expect(playback.seeks, isEmpty);
      expect(_elapsed(tester), '1:24');
    });

    testWidgets('the center button sends the scrub at once', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester);

      await turnWheel(tester, 2, settle: false);
      await _center(tester);

      expect(playback.seeks, <Duration>[
        const Duration(minutes: 1, seconds: 34),
      ]);
      expect(_screen(tester).isScrubbing, isFalse);
      // It's still Now Playing.
      expect(_title(tester), NowPlayingScreen.title);
    });

    testWidgets('shows the seek until Spotify reports, for a while', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester);

      await turnWheel(tester, 2, settle: false);
      await tester.pump(NowPlayingScreen.scrubIdle);
      // Spotify hasn't reported the seek yet.
      expect(_elapsed(tester), '1:34');

      // Spotify never reports it: back to its last state.
      await tester.pump(NowPlayingScreen.seekSettle);
      expect(_elapsed(tester), '1:24');

      await turnWheel(tester, 2, settle: false);
      await tester.pump(NowPlayingScreen.seekDelay);
      playback.report(
        _songWith(position: const Duration(minutes: 1, seconds: 33)),
      );
      await tester.pump();
      // Spotify's report wins.
      expect(_elapsed(tester), '1:33');
      await tester.pump(NowPlayingScreen.scrubIdle);
    });

    testWidgets('a state from before the seek doesn\'t move the bar back', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester);

      await turnWheel(tester, 4, settle: false);
      await tester.pump(NowPlayingScreen.seekDelay);
      expect(playback.seeks, <Duration>[
        const Duration(minutes: 1, seconds: 44),
      ]);

      // A late state with the old position, such as one from before the
      // seek ran.
      playback.report(_songWith());
      await tester.pump();
      expect(_elapsed(tester), '1:44');

      // Spotify's state agrees with the seek: it takes over.
      playback.report(
        _songWith(position: const Duration(minutes: 1, seconds: 43)),
      );
      await tester.pump();
      expect(_elapsed(tester), '1:43');
      // And keeps it after the settle time.
      await tester.pump(NowPlayingScreen.seekSettle);
      expect(_elapsed(tester), '1:43');
    });

    testWidgets('a new track drops a scrub not sent yet', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester);

      await turnWheel(tester, 2, settle: false);
      playback.report(
        _songWith(trackUri: 'spotify:track:next', position: Duration.zero),
      );
      await tester.pump(NowPlayingScreen.scrubIdle);

      expect(playback.seeks, isEmpty);
      expect(_screen(tester).isScrubbing, isFalse);
      expect(_elapsed(tester), '0:00');
    });

    testWidgets('MENU right after a scrub still seeks', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester);

      await turnWheel(tester, 1, settle: false);
      await pressMenu(tester);

      expect(_title(tester), 'Rotor');
      expect(playback.seeks, <Duration>[
        const Duration(minutes: 1, seconds: 29),
      ]);
    });

    testWidgets('a screen reader hears the time and the step', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester);

      final WheelSemanticsValue? value = tester
          .widget<ClickWheel>(find.byType(ClickWheel))
          .semanticsValue;
      expect(value?.value, '1:24 of 3:22');
      expect(value?.increased, '1:29 of 3:22');
      expect(value?.decreased, '1:19 of 3:22');
    });
  });

  group('an episode', () {
    PlayerState episodeWith({
      String artistName = 'The Fixture Hour',
      String albumName = 'The Fixture Hour',
      bool isEpisode = true,
    }) => PlayerState(
      trackUri: _episode.trackUri,
      trackName: _episode.trackName,
      artistName: artistName,
      albumName: albumName,
      position: _episode.position,
      duration: _episode.duration,
      isPaused: true,
      isEpisode: isEpisode,
    );

    test('shows the show in place of the artist, without repeating it', () {
      expect(NowPlayingScreen.labelsOf(_episode), (
        artist: 'The Fixture Hour',
        album: '',
      ));
      // Anything else App Remote names, such as a publisher, shows below.
      expect(
        NowPlayingScreen.labelsOf(episodeWith(albumName: 'Fixture Media')),
        (artist: 'The Fixture Hour', album: 'Fixture Media'),
      );
      // Without an artist, the album stands in for the show.
      expect(NowPlayingScreen.labelsOf(episodeWith(artistName: '')), (
        artist: 'The Fixture Hour',
        album: '',
      ));
      // A song keeps its artist and album, even when they match.
      expect(
        NowPlayingScreen.labelsOf(
          episodeWith(albumName: 'The Fixture Hour', isEpisode: false),
        ),
        (artist: 'The Fixture Hour', album: 'The Fixture Hour'),
      );
    });

    testWidgets('shows its title and show, and the times past an hour', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, _episode);

      expect(find.text('Episode 120: Flaky Tests'), findsOneWidget);
      expect(find.text('The Fixture Hour'), findsOneWidget);
      expect(_elapsed(tester), '25:30');
      expect(_remaining(tester), '-36:33');
    });

    testWidgets('scrubs a long episode in bigger steps', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, _episode);

      await turnWheel(tester, 2, settle: false);
      await tester.pump(NowPlayingScreen.seekDelay);

      // 1:02:03 in at most 120 steps: 32 s each.
      expect(playback.seeks, <Duration>[
        const Duration(minutes: 25, seconds: 30 + 64),
      ]);
      await tester.pump(NowPlayingScreen.scrubIdle);
    });

    PlayerState episodeAt(Duration position, {bool canSeek = true}) =>
        PlayerState(
          trackUri: _episode.trackUri,
          trackName: _episode.trackName,
          artistName: _episode.artistName,
          albumName: _episode.albumName,
          position: position,
          duration: _episode.duration,
          isPaused: true,
          isEpisode: true,
          canSeek: canSeek,
        );

    testWidgets('⏭ skips 30 s forward and ⏮ 15 s back, from the position '
        'shown', (WidgetTester tester) async {
      await start(tester);
      await open(tester, _episode);

      await _press(tester, 0);
      expect(playback.seeks, <Duration>[const Duration(minutes: 26)]);
      expect(_elapsed(tester), '26:00');

      // From the skip just sent, before Spotify reports it.
      await _press(tester, 0);
      await _press(tester, 180);
      expect(playback.seeks, <Duration>[
        const Duration(minutes: 26),
        const Duration(minutes: 26, seconds: 30),
        const Duration(minutes: 26, seconds: 15),
      ]);
      expect(_elapsed(tester), '26:15');
      // No track skips, and no scrub marker.
      expect(playback.commands.whereType<String>(), isEmpty);
      expect(_screen(tester).isScrubbing, isFalse);
      expect(_title(tester), NowPlayingScreen.title);
      await tester.pump(NowPlayingScreen.seekSettle);
    });

    testWidgets('⏮ stops at the start', (WidgetTester tester) async {
      await start(tester);
      await open(tester, episodeAt(const Duration(seconds: 10)));

      await _press(tester, 180);
      expect(playback.seeks, <Duration>[Duration.zero]);
      expect(_elapsed(tester), '0:00');

      // At the start it does nothing, and doesn't go to the previous track.
      await _press(tester, 180);
      expect(playback.seeks, <Duration>[Duration.zero]);
      expect(playback.commands.whereType<String>(), isEmpty);
      await tester.pump(NowPlayingScreen.seekSettle);
    });

    testWidgets('⏭ stops just before the end', (WidgetTester tester) async {
      final Duration nearEnd = _episode.duration - const Duration(seconds: 10);
      await start(tester);
      await open(tester, episodeAt(nearEnd));

      await _press(tester, 0);
      final Duration end = _episode.duration - NowPlayingScreen.scrubEndMargin;
      expect(playback.seeks, <Duration>[end]);

      // At the end it does nothing, and doesn't skip the episode.
      await _press(tester, 0);
      expect(playback.seeks, <Duration>[end]);
      expect(playback.commands.whereType<String>(), isEmpty);
      await tester.pump(NowPlayingScreen.seekSettle);
    });

    testWidgets('without the connection, ⏮ ⏭ do nothing for an episode', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, _episode);
      playback.setConnection(PlaybackConnection.disconnected);
      await tester.pump();

      await _press(tester, 0);
      await _press(tester, 180);

      expect(playback.seeks, isEmpty);
      expect(playback.commands, isEmpty);
      expect(_elapsed(tester), '25:30');
    });

    testWidgets('a screen reader names ⏮ ⏭ by the skip for an episode', (
      WidgetTester tester,
    ) async {
      await start(tester);
      ClickWheel wheel() => tester.widget<ClickWheel>(find.byType(ClickWheel));
      await open(tester);
      await tester.pump();
      expect(wheel().previousLabel, 'Previous');
      expect(wheel().nextLabel, 'Next');

      playback.report(_episode);
      await tester.pump();
      await tester.pump();

      expect(wheel().previousLabel, 'Back 15 seconds');
      expect(wheel().nextLabel, 'Forward 30 seconds');
    });

    testWidgets('an episode Spotify won\'t seek in skips tracks', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, episodeAt(_episode.position, canSeek: false));

      await _press(tester, 180);
      await _press(tester, 0);

      expect(playback.seeks, isEmpty);
      expect(playback.commands, <Object>['previous', 'next']);
    });

    testWidgets('off Now Playing, ⏮ ⏭ skip tracks for an episode too', (
      WidgetTester tester,
    ) async {
      await start(tester);
      playback.report(_episode);
      await tester.pump();

      await _press(tester, 180);
      await _press(tester, 0);

      expect(playback.seeks, isEmpty);
      expect(playback.commands, <Object>['previous', 'next']);
    });
  });

  testWidgets('⏯ ⏮ ⏭ work on Now Playing for a song', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await open(tester);

    await _press(tester, 90);
    await _press(tester, 180);
    await _press(tester, 0);

    expect(playback.commands, <Object>['playPause', 'previous', 'next']);
    expect(_title(tester), NowPlayingScreen.title);
  });

  group('cover art', () {
    testWidgets('shows the track\'s cover from the playback', (
      WidgetTester tester,
    ) async {
      await start(tester);
      playback.images[_song.imageRef!] = await _fakeArt(tester);

      await open(tester);

      // The main menu's art panel asks first, then Now Playing.
      expect(playback.imageRequests, <String>[
        _song.imageRef!,
        _song.imageRef!,
      ]);
      expect(find.byKey(AlbumArt.imageKey), findsOneWidget);
    });

    testWidgets('a missing cover shows a plain square', (
      WidgetTester tester,
    ) async {
      await start(tester);

      await open(tester);

      expect(find.byKey(NowPlayingScreen.artKey), findsOneWidget);
      expect(find.byKey(AlbumArt.imageKey), findsNothing);
    });

    testWidgets('a cover that failed is asked for again', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester);
      // The main menu's art panel and Now Playing.
      expect(playback.imageRequests, hasLength(2));
      playback.images[_song.imageRef!] = await _fakeArt(tester);

      playback.setConnection(PlaybackConnection.connected);
      playback.report(_songWith(position: const Duration(minutes: 2)));
      await tester.pump();
      await tester.pump();

      // Both again.
      expect(playback.imageRequests, hasLength(4));
      expect(find.byKey(AlbumArt.imageKey), findsOneWidget);
    });

    testWidgets('a new track keeps the old cover until the new one loads', (
      WidgetTester tester,
    ) async {
      await start(tester);
      playback.images[_song.imageRef!] = await _fakeArt(tester);
      await open(tester);
      final Completer<void> gate = Completer<void>();
      playback.imageGate = gate;

      playback.report(
        const PlayerState(
          trackUri: 'spotify:track:next',
          trackName: 'Next',
          artistName: 'Someone',
          albumName: 'Else',
          imageRef: 'spotify:image:next',
          position: Duration.zero,
          duration: Duration(minutes: 2),
          isPaused: true,
        ),
      );
      await tester.pump();
      expect(find.byKey(AlbumArt.imageKey), findsOneWidget);

      gate.complete();
      await tester.pump();
      await tester.pump();
      // The new one has none.
      expect(find.byKey(AlbumArt.imageKey), findsNothing);
    });

    testWidgets('isn\'t shown when the layout has no art panel', (
      WidgetTester tester,
    ) async {
      await start(
        tester,
        layout: DeviceLayout.classic.copyWith(showsArtPanel: false),
      );

      await open(tester);

      expect(find.byKey(NowPlayingScreen.artKey), findsNothing);
      expect(playback.imageRequests, isEmpty);
      expect(find.text('Midnight Drive'), findsOneWidget);
    });
  });

  group('after a selection', () {
    ListSpec songs() => ListSpec(
      title: 'Songs',
      items: <ListItem>[
        ListItem(
          title: 'Midnight Drive',
          onSelect: (BuildContext context) => unawaited(
            playAndOpenNowPlaying(
              context,
              const PlayRequest.track('spotify:track:drive'),
            ),
          ),
        ),
      ],
    );

    testWidgets('Now Playing opens once the play starts', (
      WidgetTester tester,
    ) async {
      await start(tester, root: songs());

      await _center(tester);

      expect(playback.requests, <PlayRequest>[
        const PlayRequest.track('spotify:track:drive'),
      ]);
      expect(_title(tester), NowPlayingScreen.title);

      await pressMenu(tester);
      expect(_title(tester), 'Songs');
    });

    testWidgets('shows nothing until Spotify reports the new track', (
      WidgetTester tester,
    ) async {
      await start(tester, root: songs());
      playback.report(
        _songWith(trackUri: 'spotify:track:before', trackName: 'Before'),
      );
      await tester.pump();

      await _center(tester);

      expect(_title(tester), NowPlayingScreen.title);
      expect(find.text('Before'), findsNothing);
      expect(find.text(NowPlayingScreen.emptyMessage), findsNothing);

      playback.report(_song);
      await tester.pump();
      expect(find.text('Midnight Drive'), findsOneWidget);
    });

    testWidgets('a shuffle shows whichever of its URIs Spotify reports', (
      WidgetTester tester,
    ) async {
      const PlayRequest shuffle = PlayRequest.shuffle(
        'spotify:user:me:collection',
        alternativeContextUri: 'spotify:collection:tracks',
        fallbackTrackUri: 'spotify:track:liked',
      );
      PlayerState liked({required String trackUri, String? contextUri}) =>
          PlayerState(
            trackUri: trackUri,
            trackName: 'Liked',
            artistName: _song.artistName,
            albumName: _song.albumName,
            position: Duration.zero,
            duration: _song.duration,
            isPaused: true,
            contextUri: contextUri,
          );
      await start(
        tester,
        root: ListSpec(
          title: 'Rotor',
          items: <ListItem>[
            ListItem(
              title: 'Shuffle Songs',
              onSelect: (BuildContext context) =>
                  unawaited(playAndOpenNowPlaying(context, shuffle)),
            ),
          ],
        ),
      );
      playback.report(
        _songWith(trackUri: 'spotify:track:before', trackName: 'Before'),
      );
      await tester.pump();

      await _center(tester);
      expect(find.text('Before'), findsNothing);

      // The collection by its other name: shown at once, without waiting
      // out the start wait.
      playback.report(
        liked(
          trackUri: 'spotify:track:random',
          contextUri: 'spotify:collection:tracks',
        ),
      );
      await tester.pump();
      expect(find.text('Liked'), findsOneWidget);

      // The fallback track, too.
      await pressMenu(tester);
      playback.report(
        _songWith(trackUri: 'spotify:track:before', trackName: 'Before'),
      );
      await tester.pump();
      await _center(tester);
      expect(find.text('Liked'), findsNothing);
      playback.report(liked(trackUri: 'spotify:track:liked'));
      await tester.pump();
      expect(find.text('Liked'), findsOneWidget);
    });

    testWidgets('the wheel doesn\'t scrub before the new track is reported', (
      WidgetTester tester,
    ) async {
      await start(tester, root: songs());
      playback.report(
        _songWith(trackUri: 'spotify:track:before', trackName: 'Before'),
      );
      await tester.pump();
      await _center(tester);
      haptics.ticks = 0;

      await turnWheel(tester, 3, settle: false);
      await tester.pump(NowPlayingScreen.scrubIdle);

      expect(haptics.ticks, 0);
      expect(playback.seeks, isEmpty);
      expect(
        tester.widget<ClickWheel>(find.byType(ClickWheel)).semanticsValue,
        isNull,
      );
    });

    testWidgets('shows what Spotify plays if the new track doesn\'t come', (
      WidgetTester tester,
    ) async {
      await start(tester, root: songs());
      playback.report(
        _songWith(trackUri: 'spotify:track:before', trackName: 'Before'),
      );
      await tester.pump();

      await _center(tester);
      expect(find.text('Before'), findsNothing);

      await tester.pump(NowPlayingScreen.startWait);
      expect(find.text('Before'), findsOneWidget);
    });

    testWidgets('a failed play stays on the list with the error', (
      WidgetTester tester,
    ) async {
      await start(tester, root: songs());
      playback.error = const PlayRefused();

      await _center(tester);

      expect(_title(tester), 'Songs');
      expect(find.text(const PlayRefused().message), findsOneWidget);
      await tester.pump(PlaybackMessage.defaultDuration);
    });

    testWidgets('doesn\'t open over a screen the user moved on to', (
      WidgetTester tester,
    ) async {
      final Completer<void> slow = Completer<void>();
      usePhone(tester, iPhone17Pro);
      playback = _SlowPlayback(slow.future);
      await tester.pumpWidget(
        RotorApp(haptics: FakeHaptics(), playback: playback, root: songs()),
      );
      await tester.pumpAndSettle();
      await _center(tester);

      unawaited(
        tester
            .state<NavigatorState>(find.byType(Navigator))
            .push(ScreenRoute<void>(const EmptySpec(title: 'Elsewhere'))),
      );
      await tester.pumpAndSettle();
      slow.complete();
      await tester.pumpAndSettle();

      expect(_title(tester), 'Elsewhere');
      expect(find.byType(NowPlayingScreen), findsNothing);
    });

    testWidgets('without playback, nothing happens', (
      WidgetTester tester,
    ) async {
      usePhone(tester, iPhone17Pro);
      await tester.pumpWidget(RotorApp(haptics: FakeHaptics(), root: songs()));
      await tester.pumpAndSettle();

      await _center(tester);

      expect(_title(tester), 'Songs');
    });
  });

  group('golden', () {
    useThresholdGoldenComparator();

    Future<void> showArt(WidgetTester tester) => decodeArt(tester);

    testWidgets(
      'Classic Now Playing on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await start(tester, devicePixelRatio: 2);
        final Uint8List art = await _fakeArt(tester);
        playback.images[_song.imageRef!] = art;
        await open(tester);
        await showArt(tester);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/now_playing_iphone_17_pro_402x874.png'),
        );
      },
    );

    testWidgets(
      'Classic Now Playing with shuffle on, on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await start(tester, devicePixelRatio: 2);
        final Uint8List art = await _fakeArt(tester);
        playback.images[_song.imageRef!] = art;
        await open(tester, _songWith(isShuffling: true));
        await showArt(tester);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile(
            'goldens/now_playing_shuffle_iphone_17_pro_402x874.png',
          ),
        );
      },
    );

    testWidgets(
      'Classic Now Playing of an episode on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await start(tester, devicePixelRatio: 2);
        final Uint8List art = await _fakeArt(tester);
        playback.images[_episode.imageRef!] = art;
        await open(tester, _episode);
        await showArt(tester);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile(
            'goldens/now_playing_episode_iphone_17_pro_402x874.png',
          ),
        );
      },
    );

    testWidgets(
      'Classic Now Playing scrubbing on a small phone',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await start(tester, phone: smallPhone, devicePixelRatio: 2);
        final Uint8List art = await _fakeArt(tester);
        playback.images[_song.imageRef!] = art;
        await open(tester);
        await showArt(tester);
        await turnWheel(tester, 4, settle: false);
        await tester.pump();

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/now_playing_scrubbing_small_375x667.png'),
        );
        await tester.pump(NowPlayingScreen.scrubIdle);
      },
    );
  });
}

/// A [FakePlayback] whose plays end only when [done] completes.
class _SlowPlayback extends FakePlayback {
  _SlowPlayback(this.done);

  final Future<void> done;

  @override
  Future<void> play(PlayRequest request) async {
    await super.play(request);
    await done;
  }
}
