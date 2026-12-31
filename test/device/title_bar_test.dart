import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/battery/battery.dart';
import 'package:rotor/src/battery/plugin_battery_source.dart';
import 'package:rotor/src/device/device_frame.dart';
import 'package:rotor/src/device/status_icons.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/settings/settings_store.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

import '../support/fake_battery.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/fake_settings_store.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';

PlayerState _player({
  String trackUri = 'spotify:track:a',
  bool paused = false,
}) => PlayerState(
  trackUri: trackUri,
  trackName: 'A',
  artistName: 'B',
  albumName: 'C',
  position: Duration.zero,
  duration: const Duration(minutes: 3),
  isPaused: paused,
);

const String _longTitle =
    'A Very Long Playlist Name That Never Fits In The Title Bar, '
    'Not Even On The Largest Phone Or An Unfolded Foldable';

Widget _app({
  Playback? playback,
  BatterySource? battery,
  String title = 'Rotor',
  String? longTitle,
  SettingsStore? settings,
}) => RotorApp(
  haptics: FakeHaptics(),
  playback: playback,
  battery: battery,
  settings: settings == null ? null : RotorSettings(settings),
  root: ListSpec(title: title, longTitle: longTitle, items: const <ListItem>[]),
);

Finder get _indicator => find.byKey(TitleBar.playIndicatorKey);
Finder get _battery => find.byKey(TitleBar.batteryKey);

PlayIndicator? _shown(WidgetTester tester) {
  if (_indicator.evaluate().isEmpty) {
    return null;
  }
  final CustomPaint paint = tester.widget(_indicator);
  return (paint.painter! as PlayIndicatorPainter).indicator;
}

BatteryPainter _batteryPainter(WidgetTester tester) =>
    tester.widget<CustomPaint>(_battery).painter! as BatteryPainter;

void main() {
  group('play indicator', () {
    testWidgets('a title goes by its first letter', (
      WidgetTester tester,
    ) async {
      usePhone(tester, iPhone17Pro);
      for (final (String title, String? long, TextDirection direction)
          in <(String, String?, TextDirection)>[
            ('Habibi (حبيبي)', null, TextDirection.ltr),
            ('ليلة (Live at Cairo Opera House)', null, TextDirection.rtl),
            ('Album', 'Album · فرقة', TextDirection.ltr),
          ]) {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(_app(title: title, longTitle: long));
        final Text shown = tester.widget(find.text(long ?? title));
        expect(shown.textDirection, direction, reason: title);
      }
    });

    testWidgets('follows the player state', (WidgetTester tester) async {
      final FakePlayback playback = FakePlayback();
      await tester.pumpWidget(_app(playback: playback));
      expect(_shown(tester), isNull, reason: 'nothing known yet');

      playback.report(_player());
      await tester.pump();
      expect(_shown(tester), PlayIndicator.playing);
      expect(find.bySemanticsLabel('Playing'), findsOneWidget);

      playback.report(_player(paused: true));
      await tester.pump();
      expect(_shown(tester), PlayIndicator.paused);
      expect(find.bySemanticsLabel('Paused'), findsOneWidget);

      playback.report(_player(trackUri: ''));
      await tester.pump();
      expect(_shown(tester), isNull, reason: 'no track loaded');
    });

    testWidgets('stays after a disconnect, as what was last known', (
      WidgetTester tester,
    ) async {
      final FakePlayback playback = FakePlayback();
      await tester.pumpWidget(_app(playback: playback));
      playback
        ..report(_player())
        ..setConnection(PlaybackConnection.disconnected);
      await tester.pump();
      expect(_shown(tester), PlayIndicator.playing);
    });

    testWidgets('shows nothing without playback', (WidgetTester tester) async {
      await tester.pumpWidget(_app());
      expect(_indicator, findsNothing);
    });

    testWidgets('is drawn in statusIconColor on the left', (
      WidgetTester tester,
    ) async {
      usePhone(tester, iPhone17Pro);
      final FakePlayback playback = FakePlayback()..report(_player());
      await tester.pumpWidget(_app(playback: playback));
      final CustomPaint paint = tester.widget(_indicator);
      expect(
        (paint.painter! as PlayIndicatorPainter).color,
        RotorTheme.classic.statusIconColor,
      );
      final Rect screen = tester.getRect(find.byType(ScreenFrame));
      final Rect bar = tester.getRect(find.byType(TitleBar));
      final Rect icon = tester.getRect(_indicator);
      expect(icon.size, kPlayIndicatorSize);
      expect(icon.left - bar.left, TitleBar.playIndicatorInset);
      expect(icon.center.dy, closeTo(bar.center.dy, 0.01));
      expect(screen.expandToInclude(icon), screen);
    });

    test('playIndicatorFor', () {
      expect(playIndicatorFor(const PlaybackState()), isNull);
      expect(
        playIndicatorFor(PlaybackState(player: _player())),
        PlayIndicator.playing,
      );
      expect(
        playIndicatorFor(PlaybackState(player: _player(paused: true))),
        PlayIndicator.paused,
      );
      expect(
        playIndicatorFor(PlaybackState(player: _player(trackUri: ''))),
        isNull,
      );
    });

    test('the glyphs fill their box', () {
      const Offset center = Offset(10, 10);
      final Rect box = Rect.fromCenter(center: center, width: 6, height: 8);
      for (final PlayIndicator indicator in PlayIndicator.values) {
        final Path path = playIndicatorPath(indicator, center: center);
        expect(path.getBounds(), box, reason: '$indicator');
      }
      final Path pause = playIndicatorPath(
        PlayIndicator.paused,
        center: center,
      );
      expect(pause.contains(center), isFalse, reason: 'a gap between bars');
      expect(
        playIndicatorPath(
          PlayIndicator.playing,
          center: center,
        ).contains(center),
        isTrue,
      );
    });
  });

  group('battery', () {
    testWidgets('shows the level from the source', (WidgetTester tester) async {
      final FakeBatterySource source = FakeBatterySource(
        const BatteryReading(level: 73),
      );
      await tester.pumpWidget(_app(battery: source));
      await tester.pump();

      final BatteryPainter painter = _batteryPainter(tester);
      expect(painter.level, 73);
      expect(painter.charging, isFalse);
      expect(painter.outlineColor, RotorTheme.classic.statusIconColor);
      expect(painter.fillColor, RotorTheme.classic.batteryFillColor);
      expect(find.bySemanticsLabel('Battery 73%'), findsOneWidget);

      source
        ..reading = const BatteryReading(level: 72, charging: true)
        ..announceChange();
      await tester.pump();
      await tester.pump();
      expect(_batteryPainter(tester).level, 72);
      expect(_batteryPainter(tester).charging, isTrue);
      expect(find.bySemanticsLabel('Battery 72%, charging'), findsOneWidget);
    });

    testWidgets('is hidden where the phone reports no battery', (
      WidgetTester tester,
    ) async {
      final FakeBatterySource source = FakeBatterySource();
      await tester.pumpWidget(_app(battery: source));
      await tester.pump();
      expect(source.reads, 1);
      expect(_battery, findsNothing);
    });

    testWidgets('sits on the right, inside the screen', (
      WidgetTester tester,
    ) async {
      usePhone(tester, iPhone17Pro);
      await tester.pumpWidget(
        _app(battery: FakeBatterySource(const BatteryReading(level: 50))),
      );
      await tester.pump();
      final Rect bar = tester.getRect(find.byType(TitleBar));
      final Rect icon = tester.getRect(_battery);
      expect(icon.size, kBatteryIconSize);
      expect(bar.right - icon.right, TitleBar.batteryInset);
      expect(icon.center.dy, closeTo(bar.center.dy, 0.01));
    });

    test('the fill follows the level', () {
      expect(batteryFill(Offset.zero, 100), const Rect.fromLTWH(2, 2, 15, 5));
      expect(batteryFill(Offset.zero, 0).width, 0);
      expect(batteryFill(Offset.zero, 40).width, closeTo(6, 1e-9));
      expect(batteryFill(Offset.zero, 120).width, 15);
      // Inside the outline's stroke, which is half a point either side of
      // the outline.
      final Rect inside = batteryOutline(Offset.zero).outerRect.deflate(1);
      expect(inside.expandToInclude(batteryFill(Offset.zero, 100)), inside);
      // The bolt sits within the icon.
      expect(
        (Offset.zero & kBatteryIconSize).expandToInclude(
          batteryBoltPath(Offset.zero).getBounds(),
        ),
        Offset.zero & kBatteryIconSize,
      );
    });

    test('painters repaint only on a change', () {
      const BatteryPainter a = BatteryPainter(
        level: 50,
        charging: false,
        outlineColor: Color(0xFF000000),
        fillColor: Color(0xFF00FF00),
      );
      expect(a.shouldRepaint(a), isFalse);
      expect(
        const BatteryPainter(
          level: 51,
          charging: false,
          outlineColor: Color(0xFF000000),
          fillColor: Color(0xFF00FF00),
        ).shouldRepaint(a),
        isTrue,
      );
    });
  });

  group('BatteryMonitor', () {
    testWidgets('reads on start, on changes and every minute', (
      WidgetTester tester,
    ) async {
      final FakeBatterySource source = FakeBatterySource(
        const BatteryReading(level: 90),
      );
      final BatteryMonitor monitor = BatteryMonitor(source)..start();
      addTearDown(monitor.dispose);
      await tester.pump();
      expect(source.reads, 1);
      expect(monitor.value, const BatteryReading(level: 90));

      source.reading = const BatteryReading(level: 85);
      await tester.pump(const Duration(seconds: 59));
      expect(source.reads, 1);
      await tester.pump(const Duration(seconds: 1));
      expect(source.reads, 2);
      expect(monitor.value, const BatteryReading(level: 85));

      source
        ..reading = const BatteryReading(level: 85, charging: true)
        ..announceChange();
      await tester.pump();
      expect(source.reads, 3);
      expect(monitor.value!.charging, isTrue);

      await tester.pump(const Duration(seconds: 60));
      expect(source.reads, 4);
    });

    testWidgets('reads when the app comes back', (WidgetTester tester) async {
      final FakeBatterySource source = FakeBatterySource(
        const BatteryReading(level: 90),
      );
      final BatteryMonitor monitor = BatteryMonitor(source)..start();
      addTearDown(monitor.dispose);
      await tester.pump();
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
        ..handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(source.reads, 1);
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(source.reads, 2);
    });

    testWidgets('stops the timer while the app is hidden', (
      WidgetTester tester,
    ) async {
      final FakeBatterySource source = FakeBatterySource(
        const BatteryReading(level: 90),
      );
      final BatteryMonitor monitor = BatteryMonitor(source)..start();
      addTearDown(monitor.dispose);
      await tester.pump();
      expect(monitor.isTimerRunning, isTrue);

      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
        ..handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(monitor.isTimerRunning, isFalse);
      await tester.pump(const Duration(minutes: 10));
      expect(source.reads, 1, reason: 'no reads in the background');

      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(monitor.isTimerRunning, isTrue);
      await tester.pump();
      expect(source.reads, 2, reason: 'one read on resume');
      await tester.pump(const Duration(seconds: 60));
      expect(source.reads, 3, reason: 'the timer runs again');
    });

    testWidgets('a slow read never replaces a newer one', (
      WidgetTester tester,
    ) async {
      final FakeBatterySource source = FakeBatterySource(
        const BatteryReading(level: 40),
      )..gate = Completer<void>();
      final Completer<void> first = source.gate!;
      final BatteryMonitor monitor = BatteryMonitor(source)..start();
      addTearDown(monitor.dispose);

      source
        ..gate = null
        ..reading = const BatteryReading(level: 39);
      await monitor.refresh();
      expect(monitor.value, const BatteryReading(level: 39));
      first.complete();
      await tester.pump();
      expect(monitor.value, const BatteryReading(level: 39));
    });

    testWidgets('notifies only on a change and stops when disposed', (
      WidgetTester tester,
    ) async {
      final FakeBatterySource source = FakeBatterySource(
        const BatteryReading(level: 60),
      );
      final BatteryMonitor monitor = BatteryMonitor(source)..start();
      int notified = 0;
      monitor.addListener(() => notified++);
      await tester.pump();
      await monitor.refresh();
      expect(notified, 1);

      monitor.dispose();
      await tester.pump(const Duration(minutes: 5));
      expect(source.reads, 2);
    });
  });

  group('PluginBatterySource', () {
    const MethodChannel channel = MethodChannel(
      'dev.fluttercommunity.plus/battery',
    );

    void answer(int level, String state) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            return switch (call.method) {
              'getBatteryLevel' => level,
              'getBatteryState' => state,
              _ => null,
            };
          });
    }

    tearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    test('reads the level and whether it is on the charger', () async {
      answer(64, 'discharging');
      expect(
        await PluginBatterySource().read(),
        const BatteryReading(level: 64),
      );
      for (final String state in <String>[
        'charging',
        'full',
        'connected_not_charging',
      ]) {
        answer(80, state);
        expect(
          await PluginBatterySource().read(),
          const BatteryReading(level: 80, charging: true),
          reason: state,
        );
      }
    });

    test('gives null where there is no battery', () async {
      answer(-1, 'unknown');
      expect(await PluginBatterySource().read(), isNull);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            throw PlatformException(code: 'UNAVAILABLE');
          });
      expect(await PluginBatterySource().read(), isNull);
    });

    test('gives null without the plugin', () async {
      expect(await PluginBatterySource().read(), isNull);
    });
  });

  group('layout', () {
    for (final Phone phone in <Phone>[narrowPhone, iPhone17Pro, largePhone]) {
      testWidgets('${phone.name}: the title stays centered between the icons', (
        WidgetTester tester,
      ) async {
        usePhone(tester, phone);
        final FakePlayback playback = FakePlayback()..report(_player());
        await tester.pumpWidget(
          _app(
            playback: playback,
            battery: FakeBatterySource(
              const BatteryReading(level: 100, charging: true),
            ),
            title: _longTitle,
          ),
        );
        await tester.pump();

        final Rect bar = tester.getRect(find.byType(TitleBar));
        final Finder titleFinder = find.text(_longTitle);
        final Rect title = tester.getRect(titleFinder);
        final Rect indicator = tester.getRect(_indicator);
        final Rect battery = tester.getRect(_battery);

        expect(title.center.dx, closeTo(bar.center.dx, 0.5));
        expect(title.left, greaterThan(indicator.right));
        expect(title.right, lessThan(battery.left));
        final RenderParagraph text = tester.renderObject(titleFinder);
        expect(text.didExceedMaxLines, isTrue, reason: 'it ellipsizes');
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a fuller title shows only when it fits whole', (
      WidgetTester tester,
    ) async {
      usePhone(tester, narrowPhone);
      final FakeSettingsStore store = FakeSettingsStore();
      RotorSettings(store).set(BoolSetting.largeText, true);

      await tester.pumpWidget(
        _app(title: 'Songs', longTitle: 'Abc · Songs', settings: store),
      );
      expect(find.text('Abc · Songs'), findsOneWidget);
      expect(
        tester
            .renderObject<RenderParagraph>(find.text('Abc · Songs'))
            .didExceedMaxLines,
        isFalse,
      );

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        _app(title: 'Songs', longTitle: '$_longTitle · Songs', settings: store),
      );
      expect(find.text('Songs'), findsOneWidget);
      expect(find.text('$_longTitle · Songs'), findsNothing);
    });

    testWidgets('a short title is centered whether the icons show or not', (
      WidgetTester tester,
    ) async {
      usePhone(tester, narrowPhone);
      final FakePlayback playback = FakePlayback();
      await tester.pumpWidget(
        _app(
          playback: playback,
          battery: FakeBatterySource(const BatteryReading(level: 20)),
        ),
      );
      final Rect before = tester.getRect(find.text('Rotor'));
      playback.report(_player());
      await tester.pump();
      expect(_indicator, findsOneWidget);
      expect(_battery, findsOneWidget);
      expect(tester.getRect(find.text('Rotor')), before);
      expect(
        before.center.dx,
        closeTo(tester.getRect(find.byType(TitleBar)).center.dx, 0.5),
      );
    });
  });

  group('golden', () {
    useThresholdGoldenComparator();

    testWidgets(
      'Title bar paused and charging',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        // The window is just the bar, so the golden is the whole view at
        // 4x. A boundary inside the view would be captured at 1x.
        tester.view
          ..physicalSize = const Size(160, 20) * 4
          ..devicePixelRatio = 4;
        addTearDown(tester.view.reset);
        final FakePlayback playback = FakePlayback()
          ..report(_player(paused: true));
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: RotorThemeScope(
              theme: RotorTheme.classic,
              child: PlaybackScope(
                playback: playback,
                child: BatteryScope(
                  battery: ValueNotifier<BatteryReading?>(
                    const BatteryReading(level: 73, charging: true),
                  ),
                  child: const TitleBar(title: 'Music'),
                ),
              ),
            ),
          ),
        );

        await expectLater(
          find.byType(TitleBar),
          matchesGoldenFile('goldens/title_bar_paused_charging.png'),
        );
      },
    );
  });
}
