import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/extras/stopwatch.dart';
import 'package:rotor/src/extras/stopwatch_screen.dart';
import 'package:rotor/src/menu/menu_tree.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';

import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/fake_settings_store.dart';
import '../support/phones.dart';
import '../support/wheel.dart';

const PlayerState _song = PlayerState(
  trackUri: 'spotify:track:drive',
  trackName: 'Midnight Drive',
  artistName: 'The Placeholders',
  albumName: 'Night Routes',
  position: Duration(minutes: 1),
  duration: Duration(minutes: 3),
  isPaused: false,
);

String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar)).title;

String _time(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(StopwatchScreen.timeKey)).data!;

List<LapRow> _laps(WidgetTester tester) =>
    tester.widgetList<LapRow>(find.byType(LapRow)).toList();

List<ListRow> _rows(WidgetTester tester) =>
    tester.widgetList<ListRow>(find.byType(ListRow)).toList();

/// Lets a pressed button's action and the slide finish, without waiting
/// for a running stopwatch to settle, which it never does.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _press(WidgetTester tester, Offset at) async {
  await tester.tapAt(at);
  await _settle(tester);
}

Future<void> _center(WidgetTester tester) =>
    _press(tester, tester.getCenter(find.byType(ClickWheel)));

Future<void> _next(WidgetTester tester) =>
    _press(tester, wheelPoint(tester, 0, fraction: 0.85));

Future<void> _menu(WidgetTester tester) =>
    _press(tester, wheelPoint(tester, -90, fraction: 0.85));

Future<void> _hold(WidgetTester tester) async {
  final TestGesture gesture = await tester.startGesture(
    tester.getCenter(find.byType(ClickWheel)),
  );
  await tester.pump(ClickWheel.defaultHoldDuration);
  await gesture.up();
  await _settle(tester);
}

void main() {
  late FakePlayback playback;
  late FakeHaptics haptics;
  late FakeSettingsStore store;

  /// Opens Extras → Stopwatch.
  Future<void> start(WidgetTester tester) async {
    usePhone(tester, iPhone17Pro);
    playback = FakePlayback();
    haptics = FakeHaptics();
    await tester.pumpWidget(
      RotorApp(
        root: MenuTree.stopwatch,
        playback: playback,
        haptics: haptics,
        settings: RotorSettings(store),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openTimer(WidgetTester tester) async {
    await start(tester);
    expect(_rows(tester).map((ListRow row) => row.item.title), <String>[
      'Timer',
      'Logs',
    ]);
    await pressCenter(tester);
    expect(_title(tester), 'Stopwatch');
  }

  setUp(() => store = FakeSettingsStore());

  testWidgets('Extras lists the Stopwatch, with a Timer and Logs', (
    WidgetTester tester,
  ) async {
    usePhone(tester, iPhone17Pro);
    await tester.pumpWidget(const RotorApp(root: MenuTree.extras));
    await turnWheel(tester, 1);
    await pressCenter(tester);
    expect(_title(tester), 'Stopwatch');
    expect(_rows(tester).map((ListRow row) => row.item.title), <String>[
      'Timer',
      'Logs',
    ]);
  });

  testWidgets('the center button starts and pauses the time', (
    WidgetTester tester,
  ) async {
    await openTimer(tester);
    expect(_time(tester), '00:00.00');

    await _center(tester);
    await tester.pump(const Duration(seconds: 1, milliseconds: 200));
    // The time from the start, less the press's own settling.
    expect(_time(tester), '00:01.50');

    await _center(tester);
    final String paused = _time(tester);
    await tester.pump(const Duration(seconds: 5));
    expect(_time(tester), paused);
    await pressMenu(tester);
  });

  testWidgets('⏭ records laps with the song playing, newest first', (
    WidgetTester tester,
  ) async {
    await openTimer(tester);
    await _center(tester);
    await tester.pump(const Duration(seconds: 2));

    playback.report(_song);
    await _next(tester);
    expect(playback.commands, isEmpty, reason: 'A lap, not a skip.');
    await tester.pump(const Duration(seconds: 3));
    playback.report(
      const PlayerState(
        trackUri: 'spotify:track:paused',
        trackName: 'Paused Song',
        artistName: '',
        albumName: '',
        position: Duration.zero,
        duration: Duration(minutes: 3),
        isPaused: true,
      ),
    );
    await _next(tester);

    final List<LapRow> laps = _laps(tester);
    expect(laps.map((LapRow row) => row.number), <int>[2, 1]);
    expect(laps[1].lap.song, 'Midnight Drive');
    expect(laps[0].lap.song, isNull, reason: 'Nothing was playing.');
    expect(laps[0].lap.total, laps[1].lap.total + laps[0].lap.split);
    expect(find.text('Midnight Drive \u00B7 The Placeholders'), findsOneWidget);
    expect(find.text(StopwatchScreen.noSong), findsOneWidget);
    expect(find.byKey(StopwatchScreen.currentLapKey), findsOneWidget);

    // Paused, ⏭ still belongs to the stopwatch: no lap and no skip.
    await _center(tester);
    await _next(tester);
    expect(playback.commands, isEmpty);
    expect(_laps(tester), hasLength(2));

    // Reset, ⏭ skips as on every screen.
    await _hold(tester);
    await _next(tester);
    expect(playback.commands, <Object>['next']);
  });

  testWidgets('the lap stores the artist and shows it with the song', (
    WidgetTester tester,
  ) async {
    await openTimer(tester);
    await _center(tester);
    playback.report(_song);
    await _next(tester);
    expect(_laps(tester).single.lap.artist, 'The Placeholders');
    expect(find.text('Midnight Drive \u00B7 The Placeholders'), findsOneWidget);
    await _center(tester);
  });

  testWidgets('shows the ⏭ Lap caption until the first lap', (
    WidgetTester tester,
  ) async {
    await openTimer(tester);
    expect(find.byKey(StopwatchScreen.hintKey), findsOneWidget);
    // The ⏭ is painted like the wheel's icon, never as a text glyph that
    // could show as an emoji.
    expect(
      find.descendant(
        of: find.byKey(StopwatchScreen.hintKey),
        matching: find.byType(NextIcon),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('⏭'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(StopwatchScreen.hintKey),
        matching: find.text(StopwatchScreen.lapHint),
      ),
      findsOneWidget,
    );
    await _center(tester);
    expect(find.byKey(StopwatchScreen.hintKey), findsOneWidget);
    await _next(tester);
    expect(find.byKey(StopwatchScreen.hintKey), findsNothing);
    expect(find.byKey(StopwatchScreen.currentLapKey), findsOneWidget);
    await _center(tester);
  });

  testWidgets('the wheel value says the state, whole seconds and laps', (
    WidgetTester tester,
  ) async {
    await openTimer(tester);
    WheelSemanticsValue? value() =>
        tester.widget<ClickWheel>(find.byType(ClickWheel)).semanticsValue;
    expect(value()?.value, 'Stopped, 0 seconds');
    await _center(tester);
    await tester.pump(const Duration(minutes: 1, seconds: 2));
    await tester.pump();
    await _next(tester);
    await _next(tester);
    await _next(tester);
    await tester.pump();
    expect(value()?.value, 'Running, 1 minute 2 seconds, 3 laps');
    await _center(tester);
    await tester.pump();
    expect(value()?.value, startsWith('Paused, 1 minute'));
  });

  testWidgets('the time is left out of the semantics tree', (
    WidgetTester tester,
  ) async {
    await openTimer(tester);
    expect(
      find.ancestor(
        of: find.byKey(StopwatchScreen.timeKey),
        matching: find.byType(ExcludeSemantics),
      ),
      findsWidgets,
    );
  });

  testWidgets('keeps running after MENU, and counts the time away', (
    WidgetTester tester,
  ) async {
    await openTimer(tester);
    await _center(tester);
    await _menu(tester);
    expect(_title(tester), 'Stopwatch');
    expect(find.byType(StopwatchScreen), findsNothing);

    await tester.pump(const Duration(minutes: 2));
    await _center(tester);
    expect(_time(tester), startsWith('02:0'));
    expect(
      RotorStopwatch.maybeOf(tester.element(find.byType(StopwatchScreen)))!
          .isRunning,
      isTrue,
    );
    await _center(tester);
  });

  testWidgets('holding the center while paused resets and logs the laps', (
    WidgetTester tester,
  ) async {
    await openTimer(tester);
    await _center(tester);
    await tester.pump(const Duration(seconds: 4));
    playback.report(_song);
    await _next(tester);

    // Running, a hold does nothing, and letting go isn't a press.
    await _hold(tester);
    expect(_laps(tester), hasLength(1));
    final String running = _time(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(_time(tester), isNot(running));

    await _center(tester);
    final String paused = _time(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(_time(tester), paused);

    await _hold(tester);
    expect(_time(tester), '00:00.00');
    expect(_laps(tester), isEmpty);
    expect(store.strings, contains(RotorSettings.stopwatchLogsKey));

    await pressMenu(tester);
    await turnWheel(tester, 1);
    await pressCenter(tester);
    expect(_title(tester), 'Logs');
    expect(
      _rows(tester).map((ListRow row) => row.item.title).last,
      StopwatchLogs.clearTitle,
    );
    final ListRow log = _rows(tester).first;
    expect(log.item.detail, paused);

    await pressCenter(tester);
    // The time after the last lap is saved as a last lap, with the song
    // playing at the reset, so the laps add up to the total.
    expect(_rows(tester).map((ListRow row) => row.item.title), <String>[
      'Total',
      '1. Midnight Drive \u00B7 The Placeholders',
      '2. Midnight Drive \u00B7 The Placeholders',
    ]);
    expect(_rows(tester).first.item.detail, paused);
  });

  testWidgets('a session is titled with its date and start time', (
    WidgetTester tester,
  ) async {
    await withClock(Clock.fixed(DateTime(2026, 12, 10, 7, 52)), () async {
      await openTimer(tester);
      await _center(tester);
      await _next(tester);
      await _center(tester);
      await _hold(tester);
      await pressMenu(tester);
      await turnWheel(tester, 1);
      await pressCenter(tester);
      expect(_rows(tester).first.item.title, matches(r'^Dec 10, 7:52\sAM$'));

      await pressCenter(tester);
      expect(_title(tester), matches(r'^Dec 10, 7:52\sAM$'));
    });
  });

  testWidgets('Clear Logs asks first, with Cancel first, then clears', (
    WidgetTester tester,
  ) async {
    await openTimer(tester);
    for (int i = 0; i < 2; i++) {
      await _center(tester);
      await tester.pump(const Duration(seconds: 2));
      await _next(tester);
      await _center(tester);
      await _hold(tester);
    }
    await pressMenu(tester);
    await turnWheel(tester, 1);
    await pressCenter(tester);
    expect(_rows(tester), hasLength(3));
    expect(_rows(tester).last.item.title, StopwatchLogs.clearTitle);

    // Cancel is highlighted first: a press keeps the logs.
    await turnWheel(tester, 2);
    await pressCenter(tester);
    expect(_title(tester), StopwatchLogs.confirmClearTitle);
    expect(_rows(tester).map((ListRow row) => row.item.title), <String>[
      StopwatchLogs.cancelTitle,
      StopwatchLogs.clearTitle,
    ]);
    await pressCenter(tester);
    expect(_title(tester), 'Logs');
    expect(_rows(tester), hasLength(3));

    // MENU cancels too.
    await pressCenter(tester);
    await pressMenu(tester);
    expect(_title(tester), 'Logs');
    expect(_rows(tester), hasLength(3));

    await pressCenter(tester);
    await turnWheel(tester, 1);
    await pressCenter(tester);
    expect(_title(tester), 'Logs');
    expect(_rows(tester), isEmpty);
    expect(find.text(StopwatchLogs.emptyMessage), findsOneWidget);
    expect(store.strings, isNot(contains(RotorSettings.stopwatchLogsKey)));
  });

  testWidgets('says Paused above the time while paused, nothing otherwise', (
    WidgetTester tester,
  ) async {
    await openTimer(tester);
    expect(find.byKey(StopwatchScreen.stateKey), findsNothing);
    await _center(tester);
    expect(find.byKey(StopwatchScreen.stateKey), findsNothing);
    await _center(tester);
    expect(find.text(StopwatchScreen.pausedLabel), findsOneWidget);
    final double timeTop = tester
        .getTopLeft(find.byKey(StopwatchScreen.timeKey))
        .dy;
    expect(
      tester.getBottomLeft(find.byKey(StopwatchScreen.stateKey)).dy,
      lessThanOrEqualTo(timeTop),
    );
    await _center(tester);
    expect(find.byKey(StopwatchScreen.stateKey), findsNothing);
    // The time doesn't move as the line comes and goes.
    expect(tester.getTopLeft(find.byKey(StopwatchScreen.timeKey)).dy, timeTop);
    await _center(tester);
    await _hold(tester);
    expect(find.byKey(StopwatchScreen.stateKey), findsNothing);
  });

  testWidgets('Logs says when there are none', (WidgetTester tester) async {
    await start(tester);
    await turnWheel(tester, 1);
    await pressCenter(tester);
    expect(find.text(StopwatchLogs.emptyMessage), findsOneWidget);
  });

  testWidgets('the wheel scrolls laps that do not fit', (
    WidgetTester tester,
  ) async {
    await openTimer(tester);
    await _center(tester);
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 1));
      await _next(tester);
    }
    await _center(tester);
    final StopwatchScreenState screen = tester.state(
      find.byType(StopwatchScreen),
    );
    final int shown = _laps(tester).length;
    expect(shown, lessThan(12));
    expect(_laps(tester).first.number, 12);
    final int ticks = haptics.ticks;

    await turnWheel(tester, 1, settle: false);
    await _settle(tester);
    expect(screen.firstLapInView, 1);
    expect(_laps(tester).first.number, 11);
    expect(haptics.ticks, ticks + 1);

    await turnWheel(tester, 20, settle: false);
    await _settle(tester);
    expect(_laps(tester).last.number, 1);
    expect(_laps(tester), hasLength(shown));

    await turnWheel(tester, -40, settle: false);
    await _settle(tester);
    expect(screen.firstLapInView, 0);
  });

  testWidgets('steps with laps that fit do nothing and do not tick', (
    WidgetTester tester,
  ) async {
    await openTimer(tester);
    final int ticks = haptics.ticks;
    await turnWheel(tester, 3);
    expect(haptics.ticks, ticks);
  });
}
