import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/backlight.dart';
import 'package:rotor/src/device/device_frame.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/menu/menu_tree.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';

import '../support/fake_click_sound.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/fake_settings_store.dart';
import '../support/phones.dart';
import '../support/wheel.dart';

const Duration _ten = Duration(seconds: 10);
const Duration _tick = Duration(milliseconds: 1);

void main() {
  group('Backlight', () {
    test('stays lit without a timeout', () {
      fakeAsync((FakeAsync async) {
        final Backlight backlight = Backlight();
        async.elapse(const Duration(hours: 1));
        expect(backlight.isLit, isTrue);
        backlight.dispose();
      });
    });

    test('dims after the timeout without input, and notifies', () {
      fakeAsync((FakeAsync async) {
        final Backlight backlight = Backlight(_ten);
        int notified = 0;
        backlight.addListener(() => notified++);

        async.elapse(_ten - _tick);
        expect(backlight.isLit, isTrue);
        async.elapse(_tick);
        expect(backlight.isLit, isFalse);
        expect(notified, 1);
        backlight.dispose();
      });
    });

    test('input starts the time again', () {
      fakeAsync((FakeAsync async) {
        final Backlight backlight = Backlight(_ten);
        async.elapse(const Duration(seconds: 8));
        expect(backlight.accepts(), isTrue);
        async.elapse(const Duration(seconds: 8));
        expect(backlight.isLit, isTrue);
        async.elapse(const Duration(seconds: 2));
        expect(backlight.isLit, isFalse);
        backlight.dispose();
      });
    });

    test('never dims while a finger is down', () {
      fakeAsync((FakeAsync async) {
        final Backlight backlight = Backlight(_ten);
        backlight.pointerDown(1);
        async.elapse(const Duration(minutes: 5));
        expect(backlight.isLit, isTrue);

        backlight.pointerUp(1);
        async.elapse(_ten);
        expect(backlight.isLit, isFalse);
        backlight.dispose();
      });
    });

    test(
      'a touch on a dim screen wakes it and is swallowed until it lifts',
      () {
        fakeAsync((FakeAsync async) {
          final Backlight backlight = Backlight(_ten);
          async.elapse(_ten);
          expect(backlight.isLit, isFalse);

          backlight.pointerDown(1);
          expect(backlight.isLit, isTrue);
          expect(backlight.isSwallowing, isTrue);
          expect(backlight.accepts(), isFalse);
          // A second finger joins the swallowed touch.
          backlight.pointerDown(2);
          backlight.pointerUp(1);
          async.flushMicrotasks();
          expect(backlight.accepts(), isFalse);

          backlight.pointerUp(2);
          // Input handled while the lift is still being delivered is ignored.
          expect(backlight.accepts(), isFalse);
          async.flushMicrotasks();
          expect(backlight.isSwallowing, isFalse);

          // The next touch acts.
          backlight.pointerDown(3);
          expect(backlight.accepts(), isTrue);
          backlight.pointerUp(3);
          backlight.dispose();
        });
      },
    );

    test('input that is not a touch wakes a dim screen without acting', () {
      fakeAsync((FakeAsync async) {
        final Backlight backlight = Backlight(_ten);
        async.elapse(_ten);

        expect(backlight.accepts(), isFalse);
        expect(backlight.isLit, isTrue);
        expect(backlight.accepts(), isTrue);
        backlight.dispose();
      });
    });

    test('reset forgets a touch that never ended', () {
      fakeAsync((FakeAsync async) {
        final Backlight backlight = Backlight(_ten);
        async.elapse(_ten);
        // A swallowed touch whose lift never arrives.
        backlight.pointerDown(1);
        expect(backlight.accepts(), isFalse);

        backlight.reset();

        expect(backlight.isLit, isTrue);
        expect(backlight.isSwallowing, isFalse);
        expect(backlight.accepts(), isTrue);
        // The time runs again, since no finger is down.
        async.elapse(_ten);
        expect(backlight.isLit, isFalse);
        backlight.dispose();
      });
    });

    test('a down with an ID still tracked starts over', () {
      fakeAsync((FakeAsync async) {
        final Backlight backlight = Backlight(_ten);
        async.elapse(_ten);
        backlight.pointerDown(1);
        expect(backlight.isSwallowing, isTrue);

        // The lift was lost; the same ID lands again on a lit screen.
        backlight.pointerDown(1);
        expect(backlight.isSwallowing, isFalse);
        backlight.pointerUp(1);
        async.elapse(_ten);
        expect(backlight.isLit, isFalse);
        backlight.dispose();
      });
    });

    test('turning the timer off forgets the fingers', () {
      fakeAsync((FakeAsync async) {
        final Backlight backlight = Backlight(_ten);
        async.elapse(_ten);
        backlight
          ..pointerDown(1)
          ..timeout = null;
        expect(backlight.isSwallowing, isFalse);
        expect(backlight.accepts(), isTrue);
        backlight.dispose();
      });
    });

    test('keepLit holds the light, and the time starts when it ends', () {
      fakeAsync((FakeAsync async) {
        final Backlight backlight = Backlight(_ten);
        async.elapse(_ten);
        backlight.keepLit = true;
        expect(backlight.isLit, isTrue);
        async.elapse(const Duration(minutes: 5));
        expect(backlight.isLit, isTrue);

        backlight.keepLit = false;
        async.elapse(_ten - _tick);
        expect(backlight.isLit, isTrue);
        async.elapse(_tick);
        expect(backlight.isLit, isFalse);
        backlight.dispose();
      });
    });

    test('a new timeout counts from now, and none lights the screen', () {
      fakeAsync((FakeAsync async) {
        final Backlight backlight = Backlight(_ten);
        async.elapse(const Duration(seconds: 8));
        backlight.timeout = const Duration(seconds: 30);
        async.elapse(const Duration(seconds: 29));
        expect(backlight.isLit, isTrue);
        async.elapse(const Duration(seconds: 1));
        expect(backlight.isLit, isFalse);

        backlight.timeout = null;
        expect(backlight.isLit, isTrue);
        async.elapse(const Duration(hours: 1));
        expect(backlight.isLit, isTrue);
        backlight.dispose();
      });
    });
  });

  group('in the app', () {
    late FakeSettingsStore store;
    late FakeHaptics haptics;
    late FakeClickSound sound;
    late FakePlayback playback;

    setUp(() {
      store = FakeSettingsStore();
    });

    Future<void> launch(WidgetTester tester) async {
      usePhone(tester, iPhone17Pro);
      haptics = FakeHaptics();
      sound = FakeClickSound();
      playback = FakePlayback();
      await tester.pumpWidget(
        RotorApp(
          haptics: haptics,
          clickSound: sound,
          playback: playback,
          settings: RotorSettings(store),
        ),
      );
      await tester.pumpAndSettle();
    }

    String title(WidgetTester tester) =>
        tester.widget<TitleBar>(find.byType(TitleBar)).title;

    int selected(WidgetTester tester) =>
        tester.state<ListScreenState>(find.byType(ListScreen)).selectedIndex;

    double shade(WidgetTester tester) => tester
        .widget<AnimatedOpacity>(find.byKey(BacklightShade.shadeKey))
        .opacity;

    Future<void> dim(WidgetTester tester) async {
      await tester.pump(_ten);
      await tester.pumpAndSettle();
      expect(shade(tester), BacklightShade.dimOpacity);
    }

    testWidgets('Always On never dims', (WidgetTester tester) async {
      await launch(tester);
      await tester.pump(const Duration(hours: 1));
      expect(shade(tester), 0);
    });

    testWidgets('dims the screen only, after the chosen time', (
      WidgetTester tester,
    ) async {
      store.strings['backlight'] = '10_seconds';
      await launch(tester);
      await tester.pump(const Duration(seconds: 9));
      expect(shade(tester), 0);

      await dim(tester);

      // The shade covers the screen, not the device body or the wheel.
      final Rect screen = tester.getRect(find.byType(ScreenFrame));
      final Rect covered = tester.getRect(find.byKey(BacklightShade.shadeKey));
      expect(screen.contains(covered.topLeft), isTrue);
      expect(screen.contains(covered.bottomRight - const Offset(1, 1)), isTrue);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the first turn only wakes, with no step or tick', (
      WidgetTester tester,
    ) async {
      store.strings['backlight'] = '10_seconds';
      await launch(tester);
      await dim(tester);

      await turnWheel(tester, 2);

      expect(shade(tester), 0);
      expect(selected(tester), 0);
      expect(haptics.ticks, 0);
      expect(sound.plays, 0);

      // The next turn moves as usual.
      await turnWheel(tester, 2);
      expect(selected(tester), 2);
      expect(haptics.ticks, 2);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the first press only wakes', (WidgetTester tester) async {
      store.strings['backlight'] = '10_seconds';
      await launch(tester);
      await dim(tester);

      await pressCenter(tester);
      expect(title(tester), 'Rotor');

      await pressCenter(tester);
      expect(title(tester), 'Music');

      await dim(tester);
      await pressMenu(tester);
      expect(title(tester), 'Music');
      await pressMenu(tester);
      expect(title(tester), 'Rotor');

      await dim(tester);
      await tester.tapAt(wheelPoint(tester, 90));
      await tester.pumpAndSettle();
      expect(playback.commands, isEmpty);
      await tester.tapAt(wheelPoint(tester, 90));
      await tester.pumpAndSettle();
      expect(playback.commands, <Object>['playPause']);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a hold on a dim screen only wakes', (
      WidgetTester tester,
    ) async {
      store.strings['backlight'] = '10_seconds';
      await launch(tester);
      await dim(tester);

      await holdCenter(tester);

      expect(title(tester), 'Rotor');
      expect(haptics.ticks, 0);

      // MENU too, a screen down.
      await pressCenter(tester);
      final String opened = title(tester);
      expect(opened, isNot('Rotor'));
      await dim(tester);
      final int ticks = haptics.ticks;
      await holdMenu(tester);
      expect(title(tester), opened);
      expect(haptics.ticks, ticks);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a touch on the screen lights it', (WidgetTester tester) async {
      store.strings['backlight'] = '10_seconds';
      await launch(tester);
      await dim(tester);

      await tester.tapAt(tester.getCenter(find.byType(ScreenFrame)));
      await tester.pump();

      expect(shade(tester), 0);
      expect(title(tester), 'Rotor');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('leaving the app forgets a touch that never ended', (
      WidgetTester tester,
    ) async {
      store.strings['backlight'] = '10_seconds';
      await launch(tester);
      await dim(tester);
      // A swallowed touch whose lift never arrives.
      await tester.startGesture(wheelPoint(tester, 0));
      await tester.pump();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      // The wheel's own Select acts again, as a screen reader's tap shows.
      tester
          .widget<Semantics>(
            find.byWidgetPredicate(
              (Widget w) => w is Semantics && w.properties.label == 'Select',
            ),
          )
          .properties
          .onTap!();
      await tester.pumpAndSettle();
      expect(title(tester), 'Music');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('coming back to the app lights the screen', (
      WidgetTester tester,
    ) async {
      store.strings['backlight'] = '10_seconds';
      await launch(tester);
      await dim(tester);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      expect(shade(tester), 0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('input keeps the screen lit', (WidgetTester tester) async {
      store.strings['backlight'] = '10_seconds';
      await launch(tester);
      for (int i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 8));
        await turnWheel(tester, 1);
        await turnWheel(tester, -1);
      }
      expect(shade(tester), 0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Settings → Backlight picks the time, which applies at once', (
      WidgetTester tester,
    ) async {
      await launch(tester);
      final int settingsRow = MenuTree.mainItems.indexWhere(
        (ListItem item) => item.title == 'Settings',
      );
      await turnWheel(tester, settingsRow);
      await pressCenter(tester);
      final int backlightRow = MenuTree.settings.items!.indexWhere(
        (ListItem item) => item.title == 'Backlight',
      );
      await turnWheel(tester, backlightRow);
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('Backlight'),
            matching: find.byType(ListRow),
          ),
          matching: find.text('Always On'),
        ),
        findsOneWidget,
      );
      await pressCenter(tester);

      expect(title(tester), 'Backlight');
      expect(
        tester
            .widgetList<ListRow>(find.byType(ListRow))
            .map((ListRow row) => row.item.title),
        <String>['Always On', '10 Seconds', '30 Seconds', '1 Minute'],
      );
      // The highlight and the check start on the current choice.
      expect(selected(tester), 0);
      expect(find.byKey(ListRow.checkMarkKey), findsOneWidget);

      await turnWheel(tester, 1);
      final int ticks = haptics.ticks;
      await pressCenter(tester);

      expect(store.strings['backlight'], '10_seconds');
      expect(haptics.ticks, ticks + 1);
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('10 Seconds'),
            matching: find.byType(ListRow),
          ),
          matching: find.byKey(ListRow.checkMarkKey),
        ),
        findsOneWidget,
      );

      await dim(tester);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a saved choice opens with the highlight on it', (
      WidgetTester tester,
    ) async {
      store.strings['backlight'] = '1_minute';
      await launch(tester);
      final int settingsRow = MenuTree.mainItems.indexWhere(
        (ListItem item) => item.title == 'Settings',
      );
      await turnWheel(tester, settingsRow);
      await pressCenter(tester);
      final int backlightRow = MenuTree.settings.items!.indexWhere(
        (ListItem item) => item.title == 'Backlight',
      );
      await turnWheel(tester, backlightRow);
      await pressCenter(tester);

      expect(title(tester), 'Backlight');
      expect(selected(tester), 3);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
