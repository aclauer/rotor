import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/backlight.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/now_playing/scrolling_names.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';

import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/phones.dart';
import '../support/wheel.dart';

const TextStyle _style = TextStyle(fontSize: 10);
const String _title = 'A Title That Goes On and On Past the End of the Line';
const String _artist = 'An Orchestra With a Very Long Name Indeed';

class _Above extends StatelessWidget {
  const _Above({required this.child, this.below});

  final Widget child;
  final Widget? below;

  @override
  Widget build(BuildContext context) =>
      Column(mainAxisSize: MainAxisSize.min, children: <Widget>[child, ?below]);
}

/// Counts how often it paints.
class _PaintCounter extends CustomPainter {
  int paints = 0;

  @override
  void paint(Canvas canvas, Size size) => paints++;

  @override
  bool shouldRepaint(_PaintCounter oldDelegate) => false;
}

ScrollingNamesState _state(WidgetTester tester) =>
    tester.state(find.byType(ScrollingNames));

void main() {
  late Backlight backlight;

  setUp(() => backlight = Backlight());
  tearDown(() => backlight.dispose());

  /// Shows [names] in a box [width] points wide, with [below] under them.
  Future<void> show(
    WidgetTester tester,
    List<String> names, {
    MediaQueryData media = const MediaQueryData(),
    bool visible = true,
    bool still = false,
    int titleLines = 1,
    double width = 200,
    TextStyle style = _style,
    Widget? below,
  }) => tester.pumpWidget(
    MediaQuery(
      data: media,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: BacklightScope(
          backlight: backlight,
          child: TickerMode(
            enabled: visible,
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: _Above(
                  below: below,
                  child: ScrollingNames(
                    still: still,
                    names: <ScrollingName>[
                      for (final (int i, String name) in names.indexed)
                        ScrollingName(
                          name,
                          style,
                          maxLines: i == 0 ? titleLines : 1,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  /// Lets the name that moves come round.
  Future<void> finishScroll(WidgetTester tester) async {
    // The first frame starts the clock of the animation.
    await tester.pump();
    await tester.pump(const Duration(minutes: 1));
    await tester.pump();
  }

  testWidgets('names that fit cost nothing', (WidgetTester tester) async {
    await show(tester, <String>['Short', 'Name']);

    expect(_state(tester).isWaiting, isFalse);
    expect(tester.hasRunningAnimations, isFalse);
    await tester.pump(const Duration(minutes: 1));
    expect(_state(tester).scrolling, isNull);
  });

  testWidgets('long names scroll by once each, one at a time, then rest', (
    WidgetTester tester,
  ) async {
    await show(tester, <String>[_title, 'Short', _artist]);
    final Size size = tester.getSize(find.byType(ScrollingNames));
    expect(tester.hasRunningAnimations, isFalse);
    await tester.pump(
      ScrollingNames.startDelay - const Duration(milliseconds: 1),
    );
    expect(_state(tester).scrolling, isNull);

    await tester.pump(const Duration(milliseconds: 1));
    expect(_state(tester).scrolling, _title);
    // It moves to the left, at the same speed whatever its length.
    await tester.pump();
    final double before = tester.getTopLeft(find.text(_title).at(1)).dx;
    await tester.pump(const Duration(seconds: 2));
    final double after = tester.getTopLeft(find.text(_title).at(1)).dx;
    expect(before - after, closeTo(ScrollingNames.speed * 2, 1));
    // The lines keep their place.
    expect(tester.getSize(find.byType(ScrollingNames)), size);

    await finishScroll(tester);
    expect(_state(tester).scrolling, isNull);
    expect(tester.hasRunningAnimations, isFalse);
    await tester.pump(ScrollingNames.betweenNames);
    expect(_state(tester).scrolling, _artist);

    await finishScroll(tester);
    await tester.pump(ScrollingNames.betweenNames);
    expect(_state(tester).scrolling, isNull);
    expect(tester.hasRunningAnimations, isFalse);
    await tester.pump(ScrollingNames.rest - ScrollingNames.betweenNames);
    expect(_state(tester).scrolling, _title);
  });

  testWidgets('a title that fits on two lines wraps instead', (
    WidgetTester tester,
  ) async {
    const String twoLines = 'A Title of Two Lines Here';
    await show(tester, <String>[twoLines], titleLines: 2);

    expect(_state(tester).isWaiting, isFalse);
    expect(tester.getSize(find.text(twoLines)).height, 20);
  });

  testWidgets('new names start over, and the same ones go on', (
    WidgetTester tester,
  ) async {
    await show(tester, <String>[_title]);
    await tester.pump(ScrollingNames.startDelay);
    expect(_state(tester).scrolling, _title);

    await show(tester, <String>[_title]);
    expect(_state(tester).scrolling, _title);

    await show(tester, <String>[_artist]);
    expect(_state(tester).scrolling, isNull);
    await tester.pump(ScrollingNames.startDelay);
    expect(_state(tester).scrolling, _artist);

    await show(tester, <String>['Short']);
    expect(_state(tester).isWaiting, isFalse);
    expect(tester.hasRunningAnimations, isFalse);
  });

  group('nothing moves or waits while', () {
    /// Checks that [stop] ends a scroll and [resume] starts it over.
    Future<void> check(
      WidgetTester tester, {
      required Future<void> Function() stop,
      required Future<void> Function() resume,
    }) async {
      await show(tester, <String>[_title]);
      await tester.pump(ScrollingNames.startDelay);
      expect(_state(tester).scrolling, _title);

      await stop();
      await tester.pump();
      expect(_state(tester).scrolling, isNull);
      expect(_state(tester).isWaiting, isFalse);

      await resume();
      await tester.pump();
      expect(_state(tester).scrolling, isNull);
      await tester.pump(ScrollingNames.startDelay);
      expect(_state(tester).scrolling, _title);
    }

    testWidgets(
      'another screen covers it',
      (WidgetTester tester) => check(
        tester,
        stop: () => show(tester, <String>[_title], visible: false),
        resume: () => show(tester, <String>[_title]),
      ),
    );

    testWidgets(
      'they are asked to stand still',
      (WidgetTester tester) => check(
        tester,
        stop: () => show(tester, <String>[_title], still: true),
        resume: () => show(tester, <String>[_title]),
      ),
    );

    testWidgets('the screen is dimmed', (WidgetTester tester) async {
      await check(
        tester,
        stop: () async {
          backlight.timeout = const Duration(milliseconds: 1);
          await tester.pump(const Duration(milliseconds: 1));
          expect(backlight.isLit, isFalse);
        },
        resume: () async => backlight.timeout = null,
      );
    });

    testWidgets('the app is in the background', (WidgetTester tester) async {
      void enter(List<AppLifecycleState> states) =>
          states.forEach(tester.binding.handleAppLifecycleStateChanged);
      await check(
        tester,
        stop: () async => enter(<AppLifecycleState>[
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]),
        resume: () async => enter(<AppLifecycleState>[
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]),
      );
    });

    for (final (String name, MediaQueryData media)
        in <(String, MediaQueryData)>[
          ('Reduce Motion is on', const MediaQueryData(reduceMotion: true)),
          ('animations are off', const MediaQueryData(disableAnimations: true)),
          (
            'a screen reader is on',
            const MediaQueryData(accessibleNavigation: true),
          ),
        ]) {
      testWidgets(name, (WidgetTester tester) async {
        await show(tester, <String>[_title], media: media, titleLines: 2);

        expect(_state(tester).isWaiting, isFalse);
        final Text text = tester.widget(find.text(_title));
        expect(text.overflow, TextOverflow.ellipsis);
        // As many lines as it had before names scrolled.
        expect(text.maxLines, 2);
      });
    }
  });

  testWidgets('a name written from right to left moves to the right', (
    WidgetTester tester,
  ) async {
    const String name = 'اسم طويل جدا لا يتسع له السطر الواحد في الشاشة أبدا';
    await show(tester, <String>[name]);
    // It rests from its right edge on.
    expect(
      tester.widget<Text>(find.text(name)).textDirection,
      TextDirection.rtl,
    );
    await tester.pump(ScrollingNames.startDelay);
    await tester.pump();
    expect(_state(tester).scrolling, name);

    Rect shown() => tester.getRect(find.text(name).at(1));
    expect(shown().right, closeTo(200, 0.5));
    final double before = shown().right;
    await tester.pump(const Duration(seconds: 1));
    expect(shown().right - before, closeTo(ScrollingNames.speed, 1));
    // The name comes round from the left.
    expect(
      tester.getRect(find.text(name).at(2)).right,
      closeTo(shown().left - ScrollingNames.loopGap, 0.5),
    );
  });

  testWidgets('mixed names go by their first letter, and stay in place', (
    WidgetTester tester,
  ) async {
    const Map<String, TextDirection> names = <String, TextDirection>{
      'Habibi (حبيبي)': TextDirection.ltr,
      'ليلة (Live)': TextDirection.rtl,
      'Album · فرقة المصابيح': TextDirection.ltr,
      'ليلة (Live at Cairo Opera House)': TextDirection.rtl,
    };
    await show(tester, names.keys.toList());
    for (final MapEntry<String, TextDirection>(key: name, value: direction)
        in names.entries) {
      final Text text = tester.widget(find.text(name));
      expect(text.textDirection, direction, reason: name);
    }
    // One that fits keeps to the left.
    expect(
      tester.widget<Text>(find.text('ليلة (Live)')).textAlign,
      TextAlign.left,
    );
  });

  testWidgets('an emoji late in a name moves no line', (
    WidgetTester tester,
  ) async {
    const String name = 'A Title That Goes On and On Past the End 🎸';
    await show(tester, <String>[name, 'Short']);
    final Offset below = tester.getTopLeft(find.text('Short'));

    await tester.pump(ScrollingNames.startDelay);
    await tester.pump(const Duration(seconds: 1));

    expect(_state(tester).scrolling, name);
    expect(tester.getTopLeft(find.text('Short')), below);
    // The height comes from the style alone, whatever the characters need.
    for (final Text text in tester.widgetList<Text>(find.text(name))) {
      expect(text.strutStyle?.forceStrutHeight, isTrue);
    }
  });

  testWidgets('a new width or a larger text is measured again', (
    WidgetTester tester,
  ) async {
    await show(tester, <String>[_artist], width: 600);
    expect(_state(tester).isWaiting, isFalse);

    await show(tester, <String>[_artist]);
    expect(_state(tester).isWaiting, isTrue);
    await tester.pump(ScrollingNames.startDelay);
    expect(_state(tester).scrolling, _artist);
    await show(tester, <String>[_artist], width: 600);
    expect(_state(tester).scrolling, isNull);
    expect(_state(tester).isWaiting, isFalse);

    await show(
      tester,
      <String>[_artist],
      width: 600,
      style: _style.copyWith(fontSize: 20),
    );
    expect(_state(tester).isWaiting, isTrue);
  });

  testWidgets('only the name that moves paints', (WidgetTester tester) async {
    final _PaintCounter counter = _PaintCounter();
    await show(tester, <String>[
      _title,
    ], below: CustomPaint(painter: counter, size: const Size(10, 10)));
    await tester.pump(ScrollingNames.startDelay);
    await tester.pump();
    final int before = counter.paints;

    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(_state(tester).scrolling, _title);
    expect(counter.paints, before);
  });

  testWidgets('a screen reader reads the whole name once, still or moving', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await show(tester, <String>[_title]);
    expect(find.bySemanticsLabel(_title), findsOneWidget);

    await tester.pump(ScrollingNames.startDelay);
    await tester.pump(const Duration(seconds: 1));
    expect(_state(tester).scrolling, _title);
    expect(find.semantics.byLabel(_title), findsOne);
    semantics.dispose();
  });

  testWidgets('Now Playing scrolls a long name, and stops under another '
      'screen', (WidgetTester tester) async {
    usePhone(tester, iPhone17Pro);
    final FakePlayback playback = FakePlayback();
    await tester.pumpWidget(
      RotorApp(haptics: FakeHaptics(), playback: playback),
    );
    playback.report(
      const PlayerState(
        trackUri: 'spotify:track:long',
        trackName: 'Short',
        artistName: _artist,
        albumName: 'Album',
        position: Duration.zero,
        duration: Duration(minutes: 3),
        isPaused: true,
      ),
    );
    await tester.pumpAndSettle();
    await turnWheel(tester, 6);
    await pressCenter(tester);
    expect(find.byType(NowPlayingScreen), findsOneWidget);

    await tester.pump(ScrollingNames.startDelay);
    expect(_state(tester).scrolling, _artist);

    await pressMenu(tester);
    expect(find.byType(ScrollingNames), findsNothing);
    expect(tester.hasRunningAnimations, isFalse);
  });
}
