import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/history/history_store.dart';
import 'package:rotor/src/history/listening_history.dart';
import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_profile.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';
import 'package:rotor/src/stats/history_menu.dart';
import 'package:rotor/src/stats/stats_menu.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/fake_spotify_stats.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar)).title;

int _selected(WidgetTester tester) =>
    tester.state<ListScreenState>(find.byType(ListScreen)).selectedIndex;

List<ListRow> _rows(WidgetTester tester) =>
    tester.widgetList<ListRow>(find.byType(ListRow)).toList();

List<String> _titles(WidgetTester tester) =>
    _rows(tester).map((ListRow row) => row.item.title).toList();

List<String?> _details(WidgetTester tester) =>
    _rows(tester).map((ListRow row) => row.item.detail).toList();

// Times are built in the device's time zone, so the labels are the same
// wherever the tests run. Wednesday, December 9, 2026, 10 PM.
final DateTime _now = DateTime(2026, 12, 9, 22);

SpotifyPlay _play(
  String name,
  DateTime local, {
  String artist = 'Test Artist',
}) => SpotifyPlay(
  track: fakeTrack(name, artist: artist),
  playedAt: local.toUtc(),
);

void main() {
  late FakeHaptics haptics;
  late FakePlayback playback;
  late FakeSpotifyStats stats;
  late MemoryHistoryStore store;
  late DateTime now;
  RotorSpotify? spotify;
  // While set, the profile loads when it completes.
  Completer<void>? profileGate;
  late SpotifyProfile profile;
  // How many profile loads fail before one works.
  late int profileFailures;
  late FakeSpotifyAuth auth;

  setUp(() {
    haptics = FakeHaptics();
    playback = FakePlayback();
    store = MemoryHistoryStore();
    now = _now;
    spotify = null;
    profileGate = null;
    profile = fakeProfile;
    profileFailures = 0;
    auth = FakeSpotifyAuth(loggedIn: true);
    stats = FakeSpotifyStats(
      // Newest first, as Spotify sends them. Songs are 3 minutes long.
      plays: <SpotifyPlay>[
        _play(
          'Night Two',
          DateTime(2026, 12, 9, 21, 2),
          artist: 'Mock Orchestra',
        ),
        _play('Night One', DateTime(2026, 12, 9, 20, 40)),
        _play('Morning', DateTime(2026, 12, 9, 8, 3)),
        _play('Late Show', DateTime(2026, 12, 8, 23, 50)),
        _play('Monday Song', DateTime(2026, 12, 7, 12)),
      ],
    );
  });

  Future<void> openHistory(WidgetTester tester) async {
    usePhone(tester, iPhone17Pro);
    final SpotifyAccount account = SpotifyAccount(
      auth: auth,
      loadProfile: () async {
        await profileGate?.future;
        if (profileFailures > 0) {
          profileFailures--;
          throw const SpotifyApiUnreachable('offline');
        }
        return profile;
      },
    );
    unawaited(account.start());
    spotify = RotorSpotify(
      account: account,
      library: FakeSpotifyLibrary(),
      stats: stats,
      historyStore: store,
      clock: () => now,
    );
    await tester.pumpWidget(
      RotorApp(haptics: haptics, playback: playback, spotify: spotify),
    );
    await tester.pumpAndSettle();
    // Main → Stats → History.
    await turnWheel(tester, 2);
    await pressCenter(tester);
    await turnWheel(tester, 3);
    await pressCenter(tester);
    await tester.pumpAndSettle();
    expect(_title(tester), 'History');
  }

  Future<void> open(WidgetTester tester, int index) async {
    await turnWheel(tester, index - _selected(tester));
    await pressCenter(tester);
    await tester.pumpAndSettle();
  }

  test('History is in Stats', () {
    expect(
      StatsMenu.items.map((ListItem item) => item.opens),
      contains(same(HistoryMenu.history)),
    );
  });

  testWidgets('lists the days with plays, newest first, with song counts', (
    WidgetTester tester,
  ) async {
    await openHistory(tester);

    expect(stats.loads, <String>['recentlyPlayed']);
    expect(_titles(tester), <String>['Today', 'Yesterday', 'Monday, Dec 7']);
    expect(_details(tester), <String>['3 songs', '1 song', '1 song']);
  });

  testWidgets('a day lists its sessions, newest first, by their times', (
    WidgetTester tester,
  ) async {
    await openHistory(tester);
    await open(tester, 0);

    expect(_title(tester), 'Today');
    expect(_titles(tester), <String>['8:37 PM – 9:02 PM', '8:00 AM – 8:03 AM']);
    expect(_details(tester), <String>['2 songs', '1 song']);
  });

  testWidgets('a session lists its songs in play order with the artists', (
    WidgetTester tester,
  ) async {
    await openHistory(tester);
    await open(tester, 0);
    await open(tester, 0);

    expect(_title(tester), '8:37 PM – 9:02 PM');
    expect(_titles(tester), <String>['Night One', 'Night Two']);
    expect(_details(tester), <String>['Test Artist', 'Mock Orchestra']);
    expect(
      _rows(tester).map((ListRow row) => row.item.showsChevron),
      everyElement(isFalse),
    );
  });

  testWidgets('selecting a song plays the session in order from it', (
    WidgetTester tester,
  ) async {
    await openHistory(tester);
    await open(tester, 0);
    await open(tester, 0);

    await open(tester, 1);

    expect(playback.requests, <PlayRequest>[
      const PlayRequest.trackList(<String>[
        'spotify:track:Night One',
        'spotify:track:Night Two',
      ], index: 1),
    ]);
    expect(_title(tester), 'Now Playing');
  });

  testWidgets('opening History again adds the plays since the last', (
    WidgetTester tester,
  ) async {
    await openHistory(tester);
    final DateTime newest = DateTime(2026, 12, 9, 21, 2).toUtc();
    stats.plays = <SpotifyPlay>[
      _play('Encore', DateTime(2026, 12, 9, 21, 40)),
      ...stats.plays,
    ];

    await pressMenu(tester);
    await pressCenter(tester);
    await tester.pumpAndSettle();

    expect(
      stats.loads.last,
      'recentlyPlayed after ${newest.millisecondsSinceEpoch}',
    );
    expect(_details(tester).first, '4 songs');
  });

  testWidgets('keeps plays Spotify no longer returns', (
    WidgetTester tester,
  ) async {
    await openHistory(tester);
    stats.plays = const <SpotifyPlay>[];

    await pressMenu(tester);
    await pressCenter(tester);
    await tester.pumpAndSettle();

    expect(_titles(tester), hasLength(3));
  });

  testWidgets('shows the saved history while Spotify answers', (
    WidgetTester tester,
  ) async {
    store.document = ListeningHistory.encode('me', <HistoryPlay>[
      HistoryPlay.fromSpotify(_play('Saved', DateTime(2026, 12, 9, 9))),
    ]);
    stats.gate = Completer<void>();

    await openHistory(tester);

    expect(_titles(tester), <String>['Today']);
    expect(find.text(ListScreen.loadingMessage), findsOneWidget);
    stats.gate!.complete();
    await tester.pumpAndSettle();
    // Only the plays after the saved one are asked for.
    expect(_details(tester).first, '3 songs');
  });

  testWidgets('with no plays, says so', (WidgetTester tester) async {
    stats.plays = const <SpotifyPlay>[];

    await openHistory(tester);

    expect(_rows(tester), isEmpty);
    expect(find.text(HistoryMenu.emptyMessage), findsOneWidget);
  });

  testWidgets('a failed first load shows the Spotify message and retries', (
    WidgetTester tester,
  ) async {
    stats.error = const SpotifyApiUnreachable('No connection to Spotify.');

    await openHistory(tester);

    expect(find.text('No connection to Spotify.'), findsOneWidget);
    expect(stats.loads, hasLength(1));

    stats.error = null;
    now = now.add(const Duration(seconds: 5));
    await turnWheel(tester, 1);
    await tester.pumpAndSettle();

    expect(stats.loads, hasLength(2));
    expect(_titles(tester).first, 'Today');
  });

  testWidgets('the center button retries a failed first load', (
    WidgetTester tester,
  ) async {
    stats.error = const SpotifyApiUnreachable('No connection to Spotify.');
    await openHistory(tester);
    expect(find.text(ListScreen.retryHint), findsOneWidget);
    stats.error = null;

    await pressCenter(tester);
    await tester.pump(BriefLoading.briefly);
    expect(stats.loads, hasLength(1));

    now = now.add(const Duration(seconds: 2));
    await pressCenter(tester);
    await tester.pumpAndSettle();
    expect(stats.loads, hasLength(2));
    expect(_titles(tester).first, 'Today');
  });

  testWidgets('a used-up quota is waited for, and offers no retry', (
    WidgetTester tester,
  ) async {
    stats.error = const SpotifyQuotaExceeded();
    await openHistory(tester);
    expect(find.text(ListScreen.retryHint), findsNothing);
    stats.error = null;

    now = now.add(const Duration(seconds: 59));
    await turnWheel(tester, 1);
    expect(stats.loads, hasLength(1));

    now = now.add(const Duration(seconds: 1));
    await turnWheel(tester, 1);
    await tester.pumpAndSettle();
    expect(stats.loads, hasLength(2));
  });

  testWidgets('days before the last 7 are not shown', (
    WidgetTester tester,
  ) async {
    // Monday the 14th: the last 7 days start at midnight on the 8th.
    now = DateTime(2026, 12, 14, 12, 30);

    await openHistory(tester);

    expect(_titles(tester), <String>['Wednesday, Dec 9', 'Tuesday, Dec 8']);
  });

  testWidgets('a failed refresh shows its message below the kept days', (
    WidgetTester tester,
  ) async {
    await openHistory(tester);
    stats.error = const SpotifyApiUnreachable('No connection to Spotify.');

    await pressMenu(tester);
    await pressCenter(tester);
    await tester.pumpAndSettle();

    expect(_titles(tester), hasLength(3));
    expect(find.text('No connection to Spotify.'), findsOneWidget);
  });

  testWidgets('the days are named again at midnight', (
    WidgetTester tester,
  ) async {
    await openHistory(tester);
    expect(_titles(tester).first, 'Today');

    // 10 PM: the next day starts in 2 hours.
    now = DateTime(2026, 12, 10, 0, 0, 5);
    await tester.pump(const Duration(hours: 2, seconds: 2));

    expect(_titles(tester), <String>[
      'Yesterday',
      'Tuesday, Dec 8',
      'Monday, Dec 7',
    ]);
  });

  testWidgets('waits for the profile before showing or fetching plays', (
    WidgetTester tester,
  ) async {
    store.document = ListeningHistory.encode('me', <HistoryPlay>[
      HistoryPlay.fromSpotify(_play('Saved', DateTime(2026, 12, 9, 9))),
    ]);
    profileGate = Completer<void>();

    await openHistory(tester);

    expect(_rows(tester), isEmpty);
    expect(stats.loads, isEmpty);

    profileGate!.complete();
    await tester.pumpAndSettle();

    expect(stats.loads, hasLength(1));
    expect(_titles(tester).first, 'Today');
  });

  Future<void> logOutAndIn(WidgetTester tester, SpotifyProfile next) async {
    await spotify!.account.logOut();
    await tester.pumpAndSettle();
    profile = next;
    await spotify!.account.logIn();
    await tester.pumpAndSettle();
  }

  testWidgets('logging out and back in as the same user keeps the history', (
    WidgetTester tester,
  ) async {
    await openHistory(tester);
    final String saved = store.document!;
    stats.plays = const <SpotifyPlay>[];

    await logOutAndIn(tester, fakeProfile);
    await pressMenu(tester);
    await open(tester, 3);

    expect(_title(tester), 'History');
    expect(_titles(tester), <String>['Today', 'Yesterday', 'Monday, Dec 7']);
    expect(ListeningHistory.decode(store.document!).$1, 'me');
    expect(ListeningHistory.decode(store.document!).$2, hasLength(5));
    expect(saved, isNotEmpty);
  });

  testWidgets('another user sees none of the history', (
    WidgetTester tester,
  ) async {
    await openHistory(tester);
    stats.plays = const <SpotifyPlay>[];

    await logOutAndIn(
      tester,
      const SpotifyProfile(id: 'other', displayName: 'Other Listener'),
    );
    await pressMenu(tester);
    await open(tester, 3);

    expect(_title(tester), 'History');
    expect(_rows(tester), isEmpty);
    expect(find.text(HistoryMenu.emptyMessage), findsOneWidget);
    expect(ListeningHistory.decode(store.document!).$1, 'other');
  });

  testWidgets('a profile that fails to load shows a message, then retries', (
    WidgetTester tester,
  ) async {
    // Fails at startup and when History asks again, as offline.
    profileFailures = 2;

    await openHistory(tester);

    expect(find.text(HistoryUserUnavailable.message), findsOneWidget);
    expect(stats.loads, isEmpty);

    now = now.add(const Duration(seconds: 5));
    await turnWheel(tester, 1);
    await tester.pumpAndSettle();

    expect(stats.loads, hasLength(1));
    expect(_titles(tester).first, 'Today');
  });
}
