import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/menu/menu_tree.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/clock_screen.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

import '../support/fake_haptics.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';
import '../support/wheel.dart';

// The times below have a narrow no-break space (U+202F) before AM and PM,
// as in the locale data.

/// Monday, November 30, 2026, 9:41:30 in the morning.
final DateTime _monday = DateTime(2026, 11, 30, 9, 41, 30);

/// A clock that starts at [start] and moves with the test's fake time, so
/// pumping a minute moves it a minute.
DateTime Function() _fakeClock(WidgetTester tester, DateTime start) {
  final DateTime origin = tester.binding.clock.now();
  return () => start.add(tester.binding.clock.now().difference(origin));
}

/// The title of the screen on top.
String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar)).title;

/// The text of the [Text] widgets on the clock screen, in order: the time,
/// then the date.
List<String> _clockText(WidgetTester tester) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.descendant(
          of: find.byType(ClockScreen),
          matching: find.byType(FittedBox),
        ),
        matching: find.byType(Text),
      ),
    )
    .map((Text text) => text.data!)
    .toList();

/// Opens [spec] as the first screen.
Future<FakeHaptics> _open(WidgetTester tester, ClockSpec spec) async {
  usePhone(tester, iPhone17Pro);
  final FakeHaptics haptics = FakeHaptics();
  await tester.pumpWidget(RotorApp(root: spec, haptics: haptics));
  return haptics;
}

/// Sets the phone's locale and 24-hour setting until the test ends.
void _usePhoneSettings(WidgetTester tester, {Locale? locale, bool? use24Hour}) {
  if (locale != null) {
    tester.platformDispatcher.localeTestValue = locale;
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
  }
  if (use24Hour != null) {
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = use24Hour;
    addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
  }
}

void main() {
  testWidgets('shows the time and date in the title bar "Clock"', (
    WidgetTester tester,
  ) async {
    await _open(tester, ClockSpec(now: () => _monday));

    expect(_title(tester), 'Clock');
    expect(_clockText(tester), <String>[
      '9:41\u202FAM',
      'Monday, November 30, 2026',
    ]);
  });

  testWidgets('uses the theme text styles', (WidgetTester tester) async {
    await _open(tester, ClockSpec(now: () => _monday));

    expect(
      tester.widget<Text>(find.text('9:41\u202FAM')).style,
      RotorTheme.classic.clockTimeTextStyle,
    );
    expect(
      tester.widget<Text>(find.text('Monday, November 30, 2026')).style,
      RotorTheme.classic.clockDateTextStyle,
    );
  });

  testWidgets('follows the phone 24-hour setting', (WidgetTester tester) async {
    _usePhoneSettings(tester, use24Hour: true);
    await _open(tester, ClockSpec(now: () => DateTime(2026, 11, 30, 21, 5)));

    expect(_clockText(tester).first, '21:05');
  });

  testWidgets('shows the afternoon in 12 hours', (WidgetTester tester) async {
    await _open(tester, ClockSpec(now: () => DateTime(2026, 11, 30, 21, 5)));

    expect(_clockText(tester).first, '9:05\u202FPM');
  });

  testWidgets('follows the phone locale', (WidgetTester tester) async {
    _usePhoneSettings(
      tester,
      locale: const Locale('de', 'DE'),
      use24Hour: true,
    );
    await _open(tester, ClockSpec(now: () => _monday));

    expect(_clockText(tester), <String>['09:41', 'Montag, 30. November 2026']);
  });

  testWidgets('uses 12 hours when asked, even where 24 is the default', (
    WidgetTester tester,
  ) async {
    _usePhoneSettings(
      tester,
      locale: const Locale('de', 'DE'),
      use24Hour: false,
    );
    await _open(tester, ClockSpec(now: () => DateTime(2026, 11, 30, 21, 5)));

    expect(_clockText(tester).first, '9:05\u202FPM');
  });

  testWidgets('puts the period first in 12-hour Japanese and Chinese', (
    WidgetTester tester,
  ) async {
    _usePhoneSettings(
      tester,
      locale: const Locale('ja', 'JP'),
      use24Hour: false,
    );
    await _open(tester, ClockSpec(now: () => DateTime(2026, 11, 30, 21, 5)));
    expect(_clockText(tester).first, '午後9:05');

    // Japanese counts 0 to 11 after noon.
    await _open(tester, ClockSpec(now: () => DateTime(2026, 11, 30, 12, 30)));
    expect(_clockText(tester).first, '午後0:30');

    _usePhoneSettings(tester, locale: const Locale('zh', 'CN'));
    await _open(tester, ClockSpec(now: () => DateTime(2026, 11, 30, 21, 5)));
    expect(_clockText(tester).first, '下午9:05');
  });

  testWidgets('redraws when the phone locale changes', (
    WidgetTester tester,
  ) async {
    await _open(tester, ClockSpec(now: () => _monday));
    expect(_clockText(tester).last, 'Monday, November 30, 2026');

    _usePhoneSettings(tester, locale: const Locale('fr', 'FR'));
    await tester.pump();

    expect(_clockText(tester).last, 'lundi 30 novembre 2026');
  });

  test('falls back to the language, then to US English', () {
    expect(clockLocale(const Locale('en', 'US')), 'en_US');
    expect(clockLocale(const Locale('de', 'CH')), 'de_CH');
    // intl has no Dutch for Germany, so Dutch it is.
    expect(clockLocale(const Locale('nl', 'DE')), 'nl');
    expect(clockLocale(const Locale('xx', 'YY')), 'en_US');
    // The script comes first: Serbian in Latin script, not Cyrillic.
    expect(
      clockLocale(
        const Locale.fromSubtags(
          languageCode: 'sr',
          scriptCode: 'Latn',
          countryCode: 'RS',
        ),
      ),
      'sr_Latn',
    );
  });

  testWidgets('updates at each minute boundary', (WidgetTester tester) async {
    await _open(tester, ClockSpec(now: _fakeClock(tester, _monday)));
    expect(_clockText(tester).first, '9:41\u202FAM');

    // 9:41:59.999: still 9:41.
    await tester.pump(const Duration(seconds: 29, milliseconds: 999));
    expect(_clockText(tester).first, '9:41\u202FAM');

    // 9:42:00.
    await tester.pump(const Duration(milliseconds: 1));
    expect(_clockText(tester).first, '9:42\u202FAM');

    await tester.pump(const Duration(minutes: 1));
    expect(_clockText(tester).first, '9:43\u202FAM');

    // Past midnight, the date changes too.
    await tester.pump(const Duration(hours: 14, minutes: 17));
    expect(_clockText(tester), <String>[
      '12:00\u202FAM',
      'Tuesday, December 1, 2026',
    ]);
  });

  testWidgets('catches up when the app comes back to the foreground', (
    WidgetTester tester,
  ) async {
    DateTime now = _monday;
    await _open(tester, ClockSpec(now: () => now));

    // Suspended for half an hour: the timer didn't run.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = DateTime(2026, 11, 30, 10, 12, 10);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(_clockText(tester).first, '10:12\u202FAM');

    // The next update comes at 10:13:00, 50 seconds later.
    now = DateTime(2026, 11, 30, 10, 13);
    await tester.pump(const Duration(seconds: 49));
    expect(_clockText(tester).first, '10:12\u202FAM');
    await tester.pump(const Duration(seconds: 1));
    expect(_clockText(tester).first, '10:13\u202FAM');
  });

  testWidgets('cancels its timer when it closes', (WidgetTester tester) async {
    await _open(tester, ClockSpec(now: _fakeClock(tester, _monday)));
    final ClockScreenState state = tester.state<ClockScreenState>(
      find.byType(ClockScreen),
    );
    expect(state.isTicking, isTrue);

    await tester.pumpWidget(const SizedBox());

    expect(state.mounted, isFalse);
    expect(state.isTicking, isFalse);
    // No timer left to fire.
    await tester.pump(const Duration(minutes: 5));
  });

  testWidgets('steps and the center button do nothing; MENU goes back', (
    WidgetTester tester,
  ) async {
    usePhone(tester, iPhone17Pro);
    final FakeHaptics haptics = FakeHaptics();
    await tester.pumpWidget(
      RotorApp(
        root: ListSpec(
          title: 'Extras',
          items: <ListItem>[
            ListItem(
              title: 'Clock',
              opens: ClockSpec(now: _fakeClock(tester, _monday)),
            ),
          ],
        ),
        haptics: haptics,
      ),
    );
    await pressCenter(tester);
    expect(_title(tester), 'Clock');
    final ClockScreenState state = tester.state<ClockScreenState>(
      find.byType(ClockScreen),
    );

    await turnWheel(tester, 3);
    await turnWheel(tester, -5);
    await pressCenter(tester);
    expect(_title(tester), 'Clock');
    expect(haptics.ticks, 0);

    await pressMenu(tester);
    expect(_title(tester), 'Extras');
    expect(find.byType(ListScreen), findsOneWidget);
    expect(find.byType(ClockScreen), findsNothing);
    expect(state.isTicking, isFalse);
  });

  testWidgets('Main, Extras, Clock opens the clock', (
    WidgetTester tester,
  ) async {
    usePhone(tester, iPhone17Pro);
    await tester.pumpWidget(RotorApp(haptics: FakeHaptics()));
    final int extras = MenuTree.main.items!.indexWhere(
      (ListItem item) => item.title == 'Extras',
    );
    await turnWheel(tester, extras);
    await pressCenter(tester);
    expect(_title(tester), 'Extras');

    await pressCenter(tester);

    expect(_title(tester), 'Clock');
    expect(find.byType(ClockScreen), findsOneWidget);
    expect(_clockText(tester), hasLength(2));
  });

  group('golden', () {
    useThresholdGoldenComparator();

    testWidgets(
      'Classic clock on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        usePhone(tester, iPhone17Pro, devicePixelRatio: 2);
        await tester.pumpWidget(
          RotorApp(
            root: ClockSpec(now: () => _monday),
            haptics: FakeHaptics(),
          ),
        );

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/clock_iphone_17_pro_402x874.png'),
        );
      },
    );

    testWidgets(
      'Classic clock with a long date on a narrow phone',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        usePhone(tester, narrowPhone, devicePixelRatio: 2);
        await tester.pumpWidget(
          RotorApp(
            root: ClockSpec(now: () => DateTime(2026, 9, 30, 12, 58)),
            haptics: FakeHaptics(),
          ),
        );

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/clock_narrow_320x568.png'),
        );
      },
    );
  });
}
