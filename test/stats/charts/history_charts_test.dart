import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/history/history_store.dart';
import 'package:rotor/src/history/listening_history.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/settings/settings_store.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';
import 'package:rotor/src/stats/charts/chart_data.dart';
import 'package:rotor/src/stats/charts/chart_screen.dart';
import 'package:rotor/src/stats/charts/chart_source.dart';
import 'package:rotor/src/stats/charts/chart_views.dart';
import 'package:rotor/src/stats/charts/history_chart_math.dart';
import 'package:rotor/src/stats/charts/stats_charts.dart';
import 'package:rotor/src/stats/stats_menu.dart';

import '../../spotify/fakes.dart';
import '../../support/fake_haptics.dart';
import '../../support/fake_playback.dart';
import '../../support/fake_spotify_stats.dart';
import '../../support/golden_comparator.dart';
import '../../support/phones.dart';
import '../../support/spotify.dart';
import '../../support/wheel.dart';

String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar)).title;

ChartScreenState _chart(WidgetTester tester) =>
    tester.state<ChartScreenState>(find.byType(ChartScreen));

String _span(WidgetTester tester) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.byKey(ChartScreen.spanKey),
        matching: find.byType(Text),
      ),
    )
    .map((Text text) => text.data)
    .join(' ');

String _caption(WidgetTester tester) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.byKey(ChartScreen.captionKey),
        matching: find.byType(Text),
      ),
    )
    .map((Text text) => text.data)
    .join();

String _message(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(ChartScreen.messageKey)).data!;

// Times are built in the device's time zone, so the labels are the same
// wherever the tests run. Thursday, December 10, 2026, noon.
final DateTime _now = DateTime(2026, 12, 10, 12);

SpotifyPlay _play(String name, DateTime local) =>
    SpotifyPlay(track: fakeTrack(name), playedAt: local.toUtc());

/// Made-up plays, newest first as Spotify sends them. Songs are 3 minutes
/// long.
List<SpotifyPlay> _plays() => <SpotifyPlay>[
  _play('Night Drive', DateTime(2026, 12, 10, 8, 6)),
  _play('Morning', DateTime(2026, 12, 10, 8, 3)),
  _play('Night Drive', DateTime(2026, 12, 9, 22, 15)),
  _play('Echo', DateTime(2026, 12, 9, 22, 12)),
  _play('Night Drive', DateTime(2026, 12, 9, 22, 9)),
  _play('Echo', DateTime(2026, 12, 9, 22, 6)),
  _play('Night Drive', DateTime(2026, 12, 9, 22, 3)),
  _play('Monday Song', DateTime(2026, 12, 7, 12, 3)),
];

/// The saved history of [fakeProfile] with [plays].
String _saved(List<SpotifyPlay> plays) => ListeningHistory.encode(
  fakeProfile.id,
  plays.map(HistoryPlay.fromSpotify).toList(),
);

const List<String> _historyCharts = <String>[
  'Time of Day',
  'By Day',
  'Listening Time',
  'Sessions',
  'On Repeat',
];

void main() {
  late FakeHaptics haptics;
  late FakeSpotifyStats stats;
  late MemoryHistoryStore store;
  late DateTime now;
  // While set, the profile loads when it completes.
  Completer<void>? profileGate;
  late RotorSpotify spotify;

  setUp(() {
    haptics = FakeHaptics();
    stats = FakeSpotifyStats(plays: _plays());
    store = MemoryHistoryStore(_saved(_plays()));
    now = _now;
    profileGate = null;
  });

  int indexOf(String title) =>
      StatsCharts.all.indexWhere((StatsChart chart) => chart.title == title);

  /// Starts the app, opens Main → Stats → Charts, and runs [before], such
  /// as a refresh, before opening the chart called [title].
  Future<void> openChart(
    WidgetTester tester,
    String title, {
    Phone phone = iPhone17Pro,
    double devicePixelRatio = 3,
    RotorSettings? settings,
    FutureOr<void> Function()? before,
  }) async {
    usePhone(tester, phone, devicePixelRatio: devicePixelRatio);
    spotify = fakeSpotify(
      stats: stats,
      historyStore: store,
      clock: () => now,
      loadProfile: () async {
        await profileGate?.future;
        return fakeProfile;
      },
    );
    await tester.pumpWidget(
      RotorApp(
        haptics: haptics,
        playback: FakePlayback(),
        settings: settings,
        spotify: spotify,
      ),
    );
    await tester.pumpAndSettle();
    await turnWheel(tester, 2);
    await pressCenter(tester);
    await turnWheel(tester, StatsMenu.items.length - 1);
    await pressCenter(tester);
    expect(_title(tester), 'Charts');
    await before?.call();
    await turnWheel(tester, indexOf(title));
    await pressCenter(tester);
    await tester.pumpAndSettle();
    expect(_title(tester), title);
  }

  test('the history charts follow the Spotify charts', () {
    expect(
      StatsCharts.all
          .skip(StatsCharts.all.length - _historyCharts.length)
          .map((StatsChart chart) => chart.title),
      _historyCharts,
    );
    for (final String title in _historyCharts) {
      final StatsChart chart = StatsCharts.all[indexOf(title)];
      expect(chart.usesRange, isFalse, reason: title);
      expect(chart.span, 'Last 7 Days', reason: title);
    }
  });

  testWidgets('each history chart shows the kept plays', (
    WidgetTester tester,
  ) async {
    await openChart(tester, 'Time of Day');
    expect(_span(tester), 'Last 7 Days 8 of 12');

    final List<String> captions = <String>[];
    for (int i = 0; i < _historyCharts.length; i++) {
      expect(_title(tester), _historyCharts[i]);
      captions.add(_caption(tester));
      await turnWheel(tester, 1);
    }
    expect(captions, <String>[
      'Most at 10 PM: 5 songs',
      'Most yesterday: 5 songs',
      'Most yesterday: 15 min',
      'Longest: 15 min, Yesterday 10:00 PM',
      'Night Drive: 4 plays',
    ]);
    // A chart covers the kept history without asking Spotify again.
    expect(stats.loads, isEmpty);
  });

  testWidgets('the wheel moves through the history charts and stops at the '
      'last; the center button does nothing', (WidgetTester tester) async {
    await openChart(tester, 'Library Growth');
    final int before = haptics.ticks;

    await turnWheel(tester, 1);
    expect(_title(tester), 'Time of Day');
    expect(haptics.ticks, before + 1);

    await pressCenter(tester);
    expect(_chart(tester).range, SpotifyTimeRange.shortTerm);
    expect(_span(tester), 'Last 7 Days 8 of 12');
    expect(haptics.ticks, before + 1);

    await turnWheel(tester, 10);
    expect(_title(tester), 'On Repeat');
    expect(_span(tester), 'Last 7 Days 12 of 12');
    final int atEnd = haptics.ticks;
    await turnWheel(tester, 1);
    expect(_title(tester), 'On Repeat');
    expect(haptics.ticks, atEnd);

    await turnWheel(tester, -4);
    expect(_title(tester), 'Time of Day');
    await pressMenu(tester);
    expect(_title(tester), 'Charts');
  });

  test('a history chart is worked out again at each local midnight, and '
      'stops when disposed', () async {
    DateTime clock = _now;
    final ListeningHistory history = ListeningHistory(
      fetch: ({DateTime? after}) async => const <SpotifyPlay>[],
      store: MemoryHistoryStore(),
      clock: () => clock,
    );
    final List<Duration> waits = <Duration>[];
    final List<void Function()> callbacks = <void Function()>[];
    final List<Timer> timers = <Timer>[];
    final List<DateTime> builds = <DateTime>[];
    final ChartSource source = ChartSource.history(
      history,
      (List<HistoryPlay> plays, DateTime now) {
        builds.add(now);
        return ChartData.empty('none');
      },
      timer: (Duration wait, void Function() callback) {
        waits.add(wait);
        callbacks.add(callback);
        final Timer timer = Timer(const Duration(days: 365), () {});
        timers.add(timer);
        return timer;
      },
    );
    await Future<void>.delayed(Duration.zero);

    // Noon: midnight is 12 hours away, and a second past it.
    expect(waits.single, const Duration(hours: 12, seconds: 1));
    final int before = builds.length;

    clock = DateTime(2026, 12, 11, 0, 0, 1);
    callbacks.single();

    expect(builds.length, before + 1);
    expect(builds.last, clock);
    expect(waits.last, const Duration(hours: 24));

    source.dispose();
    expect(timers.last.isActive, isFalse);
    for (final Timer timer in timers) {
      timer.cancel();
    }
  });

  testWidgets('an open chart names the days again at midnight', (
    WidgetTester tester,
  ) async {
    await openChart(tester, 'By Day');
    expect(_caption(tester), 'Most yesterday: 5 songs');

    now = DateTime(2026, 12, 11, 0, 0, 2);
    await tester.pump(const Duration(hours: 12, seconds: 2));

    expect(_caption(tester), 'Most on Wednesday: 5 songs');
  });

  for (final int hour in <int>[0, 23]) {
    testWidgets('the busiest hour’s value stays inside the chart at '
        '${HistoryChartMath.hourLabel(hour)}', (WidgetTester tester) async {
      store = MemoryHistoryStore(
        _saved(<SpotifyPlay>[
          for (int i = 0; i < 12; i++)
            _play('Song $i', DateTime(2026, 12, 9, hour, 50 - i * 4)),
        ]),
      );
      await openChart(tester, 'Time of Day', phone: narrowPhone);

      final Rect chart = tester.getRect(find.byType(ChartView));
      final Rect value = tester.getRect(find.text('12'));
      expect(value.left, greaterThanOrEqualTo(chart.left));
      expect(value.right, lessThanOrEqualTo(chart.right));
    });
  }

  testWidgets('a chart updates when the history refreshes', (
    WidgetTester tester,
  ) async {
    await openChart(tester, 'On Repeat');
    expect(_caption(tester), 'Night Drive: 4 plays');

    stats.plays = <SpotifyPlay>[
      _play('Echo', DateTime(2026, 12, 10, 11, 50)),
      _play('Echo', DateTime(2026, 12, 10, 11, 40)),
      _play('Echo', DateTime(2026, 12, 10, 11, 30)),
      ...stats.plays,
    ];
    await spotify.history.refresh();
    await tester.pumpAndSettle();

    expect(_caption(tester), 'Echo: 5 plays');
  });

  testWidgets('with no plays, every history chart says so', (
    WidgetTester tester,
  ) async {
    store = MemoryHistoryStore(_saved(const <SpotifyPlay>[]));
    await openChart(tester, 'Time of Day');

    for (int i = 0; i < _historyCharts.length; i++) {
      expect(_message(tester), 'No songs played this week');
      expect(find.byKey(ChartScreen.captionKey), findsNothing);
      await turnWheel(tester, 1);
    }
  });

  testWidgets('On Repeat says so when no song played twice', (
    WidgetTester tester,
  ) async {
    store = MemoryHistoryStore(
      _saved(<SpotifyPlay>[_play('Once', DateTime(2026, 12, 10, 9))]),
    );
    await openChart(tester, 'On Repeat');

    expect(_message(tester), 'No songs played more than once');
  });

  testWidgets('shows Loading… while the history refreshes, then the chart', (
    WidgetTester tester,
  ) async {
    store = MemoryHistoryStore();
    final Completer<void> gate = Completer<void>();
    stats.gate = gate;
    await openChart(
      tester,
      'By Day',
      before: () {
        unawaited(spotify.history.refresh());
      },
    );

    expect(_message(tester), ListScreen.loadingMessage);

    gate.complete();
    await tester.pumpAndSettle();

    expect(_caption(tester), 'Most yesterday: 5 songs');
  });

  testWidgets('shows Loading… while waiting for the user, then the chart', (
    WidgetTester tester,
  ) async {
    final Completer<void> gate = Completer<void>();
    profileGate = gate;
    await openChart(tester, 'By Day');

    expect(_message(tester), ListScreen.loadingMessage);

    gate.complete();
    await tester.pumpAndSettle();

    expect(_caption(tester), 'Most yesterday: 5 songs');
  });

  testWidgets('a failed refresh with nothing kept shows its error, and '
      'reopening the chart tries again', (WidgetTester tester) async {
    store = MemoryHistoryStore();
    stats.error = const SpotifyApiUnreachable('No connection to Spotify.');
    await openChart(
      tester,
      'Sessions',
      before: () => spotify.history.refresh(),
    );

    expect(_message(tester), 'No connection to Spotify.');
    expect(stats.loads, hasLength(1));

    // Within the retry gap, reopening doesn't ask again.
    await pressMenu(tester);
    await pressCenter(tester);
    await tester.pumpAndSettle();
    expect(stats.loads, hasLength(1));

    stats.error = null;
    now = now.add(const Duration(seconds: 5));
    await pressMenu(tester);
    await pressCenter(tester);
    await tester.pumpAndSettle();

    expect(stats.loads, hasLength(2));
    expect(_caption(tester), 'Longest: 15 min, Yesterday 10:00 PM');
  });

  testWidgets('a failed refresh keeps showing the kept plays', (
    WidgetTester tester,
  ) async {
    stats.error = const SpotifyApiUnreachable('No connection to Spotify.');
    await openChart(
      tester,
      'Time of Day',
      before: () => spotify.history.refresh(),
    );

    expect(_caption(tester), 'Most at 10 PM: 5 songs');
  });

  testWidgets('another user sees none of the kept plays', (
    WidgetTester tester,
  ) async {
    store = MemoryHistoryStore(
      ListeningHistory.encode(
        'someone else',
        _plays().map(HistoryPlay.fromSpotify).toList(),
      ),
    );
    stats.plays = const <SpotifyPlay>[];
    await openChart(
      tester,
      'On Repeat',
      before: () => spotify.history.refresh(),
    );

    expect(_message(tester), 'No songs played this week');
  });

  testWidgets('a screen reader reads every column of Time of Day', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await openChart(tester, 'Time of Day');

    expect(
      find.bySemanticsLabel(
        RegExp(
          r'^Time of Day, Last 7 Days\. 12 AM: 0, 1 AM: 0, .*'
          r'8 AM: 2, .*10 PM: 5, 11 PM: 0\. Most at 10 PM: 5 songs$',
        ),
      ),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Last 7 Days'), findsNothing);
    semantics.dispose();
  });

  testWidgets('Time of Day labels every 6 hours and shows only the busiest '
      'hour’s value', (WidgetTester tester) async {
    await openChart(tester, 'Time of Day', phone: narrowPhone);

    for (final String label in <String>['12 AM', '6 AM', '12 PM', '6 PM']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('3 AM'), findsNothing);
    expect(find.text('5'), findsOneWidget);
    expect(find.text('0'), findsNothing);
  });

  for (final String title in _historyCharts) {
    testWidgets('$title fits a narrow phone with Large Text and a large '
        'system text size', (WidgetTester tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openChart(
        tester,
        title,
        phone: narrowPhone,
        settings: RotorSettings(
          MemorySettingsStore(<String, bool>{'large_text': true}),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byKey(ChartScreen.captionKey), findsOneWidget);
      // The chart's text ignores the system size.
      final Iterable<Text> texts = tester.widgetList<Text>(
        find.descendant(
          of: find.byType(ChartView),
          matching: find.byType(Text),
        ),
      );
      expect(texts, isNotEmpty);
      for (final Text text in texts) {
        expect(text.textScaler, TextScaler.noScaling);
      }
    });
  }

  group('golden', () {
    useThresholdGoldenComparator();

    testWidgets(
      'Classic Time of Day on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await openChart(tester, 'Time of Day', devicePixelRatio: 2);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/time_of_day_iphone_17_pro_402x874.png'),
        );
      },
    );

    testWidgets(
      'Classic Sessions on a small phone',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await openChart(
          tester,
          'Sessions',
          phone: smallPhone,
          devicePixelRatio: 2,
        );

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/sessions_small_375x667.png'),
        );
      },
    );
  });
}
