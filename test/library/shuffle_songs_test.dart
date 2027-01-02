import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/menu/menu_tree.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/playback_message.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_profile.dart';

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

List<String> _titles(WidgetTester tester) => tester
    .widgetList<ListRow>(find.byType(ListRow))
    .map((ListRow row) => row.item.title)
    .toList();

/// A [Random] whose [nextInt] always picks [index].
class _FixedRandom implements Random {
  _FixedRandom(this.index);

  final int index;

  @override
  int nextInt(int max) => index;

  @override
  bool nextBool() => false;

  @override
  double nextDouble() => 0;
}

final List<SpotifyTrack> _liked = <SpotifyTrack>[
  fakeTrack('Zebra', artist: 'Zed'),
  fakeTrack('apple', artist: 'Ann'),
  fakeTrack('Mango', artist: 'Max'),
];

void main() {
  late FakeSpotifyAuth auth;
  late FakePlayback playback;

  /// Where Shuffle Songs is on the main menu.
  final int shuffleRow = MenuTree.mainItems.indexWhere(
    (ListItem item) => item.title == SpotifyMenus.shuffleSongsTitle,
  );

  Future<void> start(
    WidgetTester tester, {
    bool loggedIn = true,
    bool withSpotify = true,
    Future<SpotifyProfile> Function()? loadProfile,
  }) async {
    usePhone(tester, iPhone17Pro);
    auth = FakeSpotifyAuth(loggedIn: loggedIn);
    playback = FakePlayback();
    await tester.pumpWidget(
      RotorApp(
        haptics: FakeHaptics(),
        playback: playback,
        spotify: withSpotify
            ? fakeSpotify(
                auth: auth,
                library: FakeSpotifyLibrary(savedTrackList: _liked),
                loadProfile: loadProfile,
              )
            : null,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, int index) async {
    await turnWheel(tester, index - _selected(tester));
    await pressCenter(tester);
  }

  /// Lets Now Playing stop waiting for the start.
  Future<void> finish(WidgetTester tester) =>
      tester.pump(NowPlayingScreen.startWait);

  tearDown(() => SpotifyMenus.random = Random());

  testWidgets('shuffle-plays the liked songs, then opens Now Playing', (
    WidgetTester tester,
  ) async {
    await start(tester);

    await open(tester, shuffleRow);

    expect(playback.requests, <PlayRequest>[
      PlayRequest.shuffle(
        SpotifyMenus.likedSongsUri(fakeProfile.id),
        alternativeContextUri: SpotifyMenus.likedSongsAlternativeUri,
      ),
    ]);
    expect(_title(tester), 'Now Playing');

    // MENU goes back to the main menu, with Shuffle Songs highlighted.
    await finish(tester);
    await pressMenu(tester);
    expect(_title(tester), 'Rotor');
    expect(_selected(tester), shuffleRow);
  });

  testWidgets('a second press while it starts doesn\'t start it again', (
    WidgetTester tester,
  ) async {
    await start(tester);
    // Loaded, so each press draws a fallback track of its own.
    await open(tester, 0);
    await open(tester, 5);
    await pressMenu(tester);
    await pressMenu(tester);
    playback.playGate = Completer<void>();
    SpotifyMenus.random = _FixedRandom(0);
    await open(tester, shuffleRow);
    SpotifyMenus.random = _FixedRandom(1);
    await pressCenter(tester);
    expect(playback.requests, hasLength(1));

    playback.playGate!.complete();
    await tester.pumpAndSettle();
    expect(_title(tester), 'Now Playing');
    await finish(tester);
    await pressMenu(tester);
    expect(_title(tester), 'Rotor');
  });

  testWidgets('picks a random loaded liked song as the fallback', (
    WidgetTester tester,
  ) async {
    await start(tester);
    // Music → Liked Songs loads them.
    await open(tester, 0);
    await open(tester, 5);
    expect(_title(tester), 'Liked Songs');
    await pressMenu(tester);
    await pressMenu(tester);
    SpotifyMenus.random = _FixedRandom(2);

    await open(tester, shuffleRow);

    final PlayShuffled request = playback.requests.single as PlayShuffled;
    expect(request.fallbackTrackUri, _liked[2].uri);
    expect(request.contextUri, SpotifyMenus.likedSongsUri(fakeProfile.id));
    expect(request.queue, isNotNull);
    await finish(tester);
  });

  testWidgets('without the profile, plays the collection by its other name', (
    WidgetTester tester,
  ) async {
    await start(tester, loadProfile: () async => throw Exception('offline'));

    await open(tester, shuffleRow);

    expect(playback.requests, <PlayRequest>[
      const PlayRequest.shuffle(SpotifyMenus.likedSongsAlternativeUri),
    ]);
    expect(_title(tester), 'Now Playing');
    await finish(tester);
  });

  testWidgets('a failure stays on the main menu and shows the error', (
    WidgetTester tester,
  ) async {
    await start(tester);
    playback.error = const PremiumRequired();

    await open(tester, shuffleRow);

    expect(playback.requests, hasLength(1));
    expect(_title(tester), 'Rotor');
    expect(_selected(tester), shuffleRow);
    expect(find.text('Playing needs Spotify Premium.'), findsOneWidget);
    await tester.pump(PlaybackMessage.defaultDuration);
  });

  group('logged out', () {
    testWidgets('opens the login, then shuffles from there', (
      WidgetTester tester,
    ) async {
      await start(tester, loggedIn: false);

      await open(tester, shuffleRow);

      expect(_title(tester), SpotifyMenus.shuffleSongsTitle);
      expect(_titles(tester), <String>[SpotifyMenus.logInTitle]);
      expect(playback.requests, isEmpty);

      await pressCenter(tester);
      expect(auth.logInCalls, 1);
      expect(_titles(tester), <String>[SpotifyMenus.shuffleSongsTitle]);
      expect(find.byKey(ListRow.playMarkerKey), findsOneWidget);

      await pressCenter(tester);
      expect(playback.requests.single, isA<PlayShuffled>());
      expect(_title(tester), 'Now Playing');
      await finish(tester);

      // MENU goes back through the Shuffle Songs screen.
      await pressMenu(tester);
      expect(_title(tester), SpotifyMenus.shuffleSongsTitle);
      await pressMenu(tester);
      expect(_title(tester), 'Rotor');
    });

    testWidgets('without Spotify, offers only the login and plays nothing', (
      WidgetTester tester,
    ) async {
      await start(tester, withSpotify: false);

      await open(tester, shuffleRow);
      await pressCenter(tester);

      expect(_title(tester), SpotifyMenus.shuffleSongsTitle);
      expect(_titles(tester), <String>[SpotifyMenus.logInTitle]);
      expect(playback.requests, isEmpty);
    });
  });
}
