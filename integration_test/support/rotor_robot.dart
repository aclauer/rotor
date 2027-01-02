import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/status_icons.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/screens/side_slide.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test/support/wheel.dart' show wheelPoint;
import 'fake_platform.dart';
import 'fake_player.dart';
import 'fake_spotify.dart';
import 'fake_web_page.dart';

/// Uses the app the way a person does: turns the wheel, presses its
/// buttons and reads the screen.
///
/// The app runs in real time, and a playing song keeps drawing frames, so
/// nothing here waits for the app to go idle. Each step waits until the
/// screen shows what it should, for up to [patience].
class RotorRobot {
  RotorRobot._(this.tester) {
    host = FakeSpotifyHost(
      (MethodChannel channel, ChannelHandler handler) => tester
          .binding
          .defaultBinaryMessenger
          .setMockMethodCallHandler(channel, handler),
    );
    host.intercept(
      const MethodChannel('rotor/now_playing_activity'),
      host.fromThisLaunch(_activity),
    );
    host.intercept(
      const MethodChannel('rotor/background_keepalive'),
      host.fromThisLaunch((MethodCall call) async {
        keepaliveRuns = call.method == 'start';
        _checkBesidePage();
        return keepaliveRuns;
      }),
    );
    host.page.onLoad = _checkBesidePage;
  }

  /// Installs the app afresh and opens it, logged in unless [loggedIn] is
  /// false, with the permissions [scope], or all of them but [without]. With
  /// [playsInRotor], Settings → Play in Rotor is on, and with null it was
  /// never changed. [prepare] can change the
  /// made-up Spotify before the app starts.
  static Future<RotorRobot> install(
    WidgetTester tester, {
    bool loggedIn = true,
    String? scope,
    Set<String> without = const <String>{},
    bool? playsInRotor = false,
    void Function(FakeSpotify spotify)? prepare,
  }) async {
    FakeSpotifyHost.checkDevice();
    await SharedPreferencesAsync().clear();
    if (playsInRotor != null) {
      await SharedPreferencesAsync().setBool(
        BoolSetting.playInRotor.key,
        playsInRotor,
      );
    }
    await (loggedIn
        ? FakeSpotifyHost.saveLogin(scope: scope, without: without)
        : FakeSpotifyHost.clearLogin());
    final RotorRobot rotor = RotorRobot._(tester);
    addTearDown(rotor._close);
    prepare?.call(rotor.spotify);
    await rotor._open();
    return rotor;
  }

  Future<void> _close() async {
    await host.settle();
    host.close();
  }

  final WidgetTester tester;
  late final FakeSpotifyHost host;

  /// The Live Activity's last content, or null while none shows.
  Map<Object?, Object?>? activity;
  bool keepaliveRuns = false;

  /// Whether the Live Activity is the little player for music in Rotor.
  bool get showsCard => activity?['playsHere'] == true;

  /// Each time the keepalive, or the Live Activity for the Spotify app, ran
  /// while the web player's page was loaded, which must never happen.
  final List<String> ranBesidePage = <String>[];

  void _checkBesidePage() {
    final bool forSpotifyApp = activity != null && !showsCard;
    if (page.isLoaded && (keepaliveRuns || forSpotifyApp)) {
      ranBesidePage.add('keepalive: $keepaliveRuns, activity: $activity');
    }
  }

  FakeSpotify get spotify => host.spotify;
  FakePlayer get player => spotify.player;
  FakeWebPage get page => host.page;

  static const Duration patience = Duration(seconds: 20);

  /// How long to rest after each press and turn, for someone watching.
  static const Duration _pace = Duration(
    milliseconds: int.fromEnvironment('PACE_MS'),
  );

  /// Answers like `NowPlayingActivityBridge.swift`.
  Future<Object?> _activity(MethodCall call) async {
    final Map<Object?, Object?>? arguments =
        call.arguments as Map<Object?, Object?>?;
    switch (call.method) {
      case 'start':
        activity = arguments;
        _checkBesidePage();
        return true;
      case 'update' || 'check':
        if (activity == null) {
          return 'ended';
        }
        activity = arguments ?? activity;
        _checkBesidePage();
        return 'showing';
      case 'setCover':
        return activity != null &&
            activity!['imageId'] == arguments!['imageId'];
      case 'end':
        activity = null;
        return null;
      default:
        throw MissingPluginException();
    }
  }

  /// Presses a button of the lock screen card or the home screen widget, by
  /// its name in `HomeWidgetCommand`.
  Future<void> pressOutside(String button) =>
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'rotor/home_widget',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('command', button),
        ),
        null,
      );

  Future<void> _open() async {
    // The test binding forgets the state between tests, and the app only
    // refreshes and loads ahead in the foreground.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await host.launch();
    await seeScreen('Rotor');
  }

  /// Quits the app and opens it again. Spotify keeps playing.
  Future<void> relaunch() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await host.settle();
    // Quitting ends both. Only now does the app say nothing more about them.
    activity = null;
    keepaliveRuns = false;
    await _open();
  }

  /// Ends the login and logs in again, wherever the app is, as when Spotify
  /// ends it while a screen is open.
  Future<void> logInAgain() async {
    final SpotifyAccount account = SpotifyScope.maybeOf(
      tester.element(find.byType(TitleBar)),
    )!.account;
    await account.logOut();
    await account.logIn();
    await tester.pump();
  }

  /// Leaves the app, as to the Home Screen.
  Future<void> leave() async {
    for (final AppLifecycleState state in <AppLifecycleState>[
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    // The bridge lets go of Spotify in the background, unless the keepalive
    // holds the connection.
    if (!keepaliveRuns) {
      spotify.dropConnection();
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }

  /// Comes back to the app after [leave].
  Future<void> comeBack() async {
    for (final AppLifecycleState state in <AppLifecycleState>[
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
  }

  // ---- Reading the screen ----

  /// Waits until [condition] holds, and fails with [what] and the screen's
  /// text if it doesn't.
  Future<void> waitUntil(
    String what,
    bool Function() condition, {
    Duration patience = patience,
  }) async {
    final Stopwatch waited = Stopwatch()..start();
    while (!condition()) {
      if (waited.elapsed > patience) {
        fail('Waited for $what, but the screen shows: ${screenText()}');
      }
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  /// All the text on screen, for failure messages.
  String screenText() => tester
      .widgetList<Text>(find.byType(Text))
      .map((Text text) => text.data ?? '')
      .join(' | ');

  /// Whether one screen shows, rather than two sliding past each other.
  bool get _isStill => find.byType(TitleBar).evaluate().length == 1;

  String get title => tester.widget<TitleBar>(find.byType(TitleBar)).title;

  Future<void> seeScreen(String title) =>
      waitUntil('the screen "$title"', () => _isStill && this.title == title);

  Future<void> see(String text) =>
      waitUntil('"$text"', () => find.text(text).evaluate().isNotEmpty);

  Future<void> seeNoMore(String text) =>
      waitUntil('"$text" to go', () => find.text(text).evaluate().isEmpty);

  Iterable<ListRow> get _rows =>
      tester.widgetList<ListRow>(find.byType(ListRow));

  /// The titles of the rows in view, top to bottom.
  List<String> get rowTitles => <String>[
    for (final ListRow row in _rows) row.item.title,
  ];

  ListRow? get _highlighted {
    for (final ListRow row in _rows) {
      if (row.selected) {
        return row;
      }
    }
    return null;
  }

  String? get highlighted => _highlighted?.item.title;

  /// The gray text of the row called [title].
  String? detailOf(String title) {
    final ListRow row = _rows.firstWhere(
      (ListRow row) => row.item.title == title,
    );
    final Iterable<Text> texts = tester.widgetList<Text>(
      find.descendant(of: find.byWidget(row), matching: find.byType(Text)),
    );
    return texts.length < 2 ? null : texts.last.data;
  }

  /// The play state in the title bar, or null while nothing is loaded.
  PlayIndicator? get playIndicator {
    final Finder icon = find.byKey(TitleBar.playIndicatorKey);
    return icon.evaluate().isEmpty
        ? null
        : (tester.widget<CustomPaint>(icon).painter! as PlayIndicatorPainter)
              .indicator;
  }

  Future<void> seePlayIndicator(PlayIndicator? indicator) => waitUntil(
    'the title bar to show $indicator',
    () => _isStill && playIndicator == indicator,
  );

  /// The elapsed time on Now Playing.
  Duration get elapsed => _time(NowPlayingScreen.elapsedKey);

  /// The time left on Now Playing.
  Duration get remaining => _time(NowPlayingScreen.remainingKey);

  Duration _time(Key key) {
    final List<int> parts = tester
        .widget<Text>(find.byKey(key))
        .data!
        .replaceFirst('-', '')
        .split(':')
        .map(int.parse)
        .toList();
    return Duration(
      seconds: parts.fold(0, (int total, int part) => total * 60 + part),
    );
  }

  /// Waits until Now Playing shows [song] as the one Spotify plays.
  Future<void> seeNowPlaying(String song) async {
    await seeScreen(NowPlayingScreen.title);
    await waitUntil(
      'Spotify to play "$song"',
      () => player.currentName == song,
    );
    await see(song);
  }

  // ---- The wheel ----

  /// Turns the wheel by [steps] steps, clockwise when positive, at a
  /// relaxed speed.
  Future<void> turn(int steps) async {
    final TestGesture finger = await tester.startGesture(wheelPoint(tester, 0));
    // A first stretch gets past the touch slop, and is turned back.
    for (final int degrees in <int>[
      for (int i = 1; i <= steps.abs(); i++) i * 15 * steps.sign,
    ]) {
      await finger.moveTo(wheelPoint(tester, degrees - 7.0 * steps.sign));
      await finger.moveTo(wheelPoint(tester, degrees + 4.0 * steps.sign));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await finger.up();
    await tester.pump(_pace);
  }

  Future<void> _press(Offset at) async {
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 50));
    await waitUntil('the screen to settle', () => _isStill);
    await tester.pump(_pace);
  }

  Future<void> center() => _press(tester.getCenter(find.byType(ClickWheel)));

  /// Presses the center button on Now Playing until its panel shows [panel].
  Future<void> showPanel(NowPlayingPanel panel) async {
    NowPlayingPanel shown() => tester
        .state<NowPlayingScreenState>(find.byType(NowPlayingScreen))
        .panel;
    for (int i = 0; i < NowPlayingPanel.values.length; i++) {
      if (shown() == panel) {
        break;
      }
      await center();
    }
    expect(shown(), panel);
    await panelSettles();
  }

  /// Waits until the panels of Now Playing have slid to their places.
  Future<void> panelSettles() async {
    await tester.pump();
    await tester.pump(SideSlide.duration * 1.5);
    await tester.pump();
  }

  /// Presses the center button [times] in a row, without waiting for what it
  /// opens.
  Future<void> centerQuickly(int times) async {
    for (int i = 0; i < times; i++) {
      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> menu() => _press(wheelPoint(tester, -90));
  Future<void> next() => _press(wheelPoint(tester, 0));
  Future<void> playPause() => _press(wheelPoint(tester, 90));
  Future<void> previous() => _press(wheelPoint(tester, 180));

  Future<void> holdCenter() => _hold(tester.getCenter(find.byType(ClickWheel)));
  Future<void> holdMenu() => _hold(wheelPoint(tester, -90));

  Future<void> _hold(Offset at) async {
    final TestGesture finger = await tester.startGesture(at);
    await tester.pump(
      ClickWheel.defaultHoldDuration + const Duration(milliseconds: 100),
    );
    await finger.up();
    await tester.pump(const Duration(milliseconds: 50));
    await waitUntil('the screen to settle', () => _isStill);
    await tester.pump(_pace);
  }

  /// Turns the wheel until the row called [row] is highlighted, looking
  /// down the list and then up.
  Future<void> highlight(String row) async {
    await waitUntil('a list', () => _isStill && highlighted != null);
    for (final int direction in <int>[1, -1]) {
      String? before;
      ListRow? last;
      int stuck = 0;
      while (highlighted != row && stuck < 25) {
        before = highlighted;
        last = _highlighted;
        final int at = rowTitles.indexOf(row);
        // Straight to a row in view, else on by a screenful, which leaves
        // every row passed in view.
        final int steps = at < 0
            ? direction * (rowTitles.length - 1).clamp(1, 10)
            : at - rowTitles.indexOf(highlighted!);
        await turn(steps == 0 ? direction : steps);
        final bool moved =
            highlighted != before || !identical(_highlighted?.item, last?.item);
        // At the end of the list, more rows may still be loading.
        stuck = moved ? 0 : stuck + 1;
        if (!moved) {
          await tester.pump(const Duration(milliseconds: 40));
        }
      }
      if (highlighted == row) {
        return;
      }
    }
    fail('No row "$row" on "$title": ${screenText()}');
  }

  /// Highlights the row called [row] and presses the center button.
  Future<void> choose(String row) async {
    await highlight(row);
    await center();
  }

  /// Chooses the row at [index] of a numbered list, and answers its song.
  Future<String> chooseRanked(int index) async {
    await waitUntil(
      'the songs',
      () => rowTitles.firstOrNull?.startsWith('1. ') ?? false,
    );
    final String row = rowTitles[index];
    await choose(row);
    return row.substring(row.indexOf(' ') + 1);
  }

  /// From the main menu, opens each of [path] in turn.
  Future<void> go(List<String> path) async {
    for (final String row in path) {
      await choose(row);
    }
  }

  /// Presses MENU until the main menu shows.
  Future<void> home() async {
    for (int i = 0; i < 12 && title != 'Rotor'; i++) {
      await menu();
    }
    await seeScreen('Rotor');
  }
}
