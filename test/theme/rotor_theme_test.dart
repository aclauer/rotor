import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/theme/rotor_theme.dart';

const Color _red = Color(0xFFFF0000);
const Gradient _redGradient = LinearGradient(colors: <Color>[_red, _red]);
const TextStyle _redText = TextStyle(color: _red);

/// The number of tokens in [RotorTheme]. Update it, and add a case to
/// [_fieldChanges], when adding a token.
const int _tokenCount = 44;

typedef _FieldChange = ({
  String name,
  RotorTheme Function(RotorTheme) change,
  Object Function(RotorTheme) read,
  Object value,
  RotorTheme Function(RotorTheme) reset,
});

/// One case per field: change only that field, read it back, and set it back
/// to its Classic value.
final List<_FieldChange> _fieldChanges = <_FieldChange>[
  (
    name: 'backdropColor',
    change: (RotorTheme t) => t.copyWith(backdropColor: _red),
    read: (RotorTheme t) => t.backdropColor,
    value: _red,
    reset: (RotorTheme t) =>
        t.copyWith(backdropColor: RotorTheme.classic.backdropColor),
  ),
  (
    name: 'bodyGradient',
    change: (RotorTheme t) => t.copyWith(bodyGradient: _redGradient),
    read: (RotorTheme t) => t.bodyGradient,
    value: _redGradient,
    reset: (RotorTheme t) =>
        t.copyWith(bodyGradient: RotorTheme.classic.bodyGradient),
  ),
  (
    name: 'bodyBorderColor',
    change: (RotorTheme t) => t.copyWith(bodyBorderColor: _red),
    read: (RotorTheme t) => t.bodyBorderColor,
    value: _red,
    reset: (RotorTheme t) =>
        t.copyWith(bodyBorderColor: RotorTheme.classic.bodyBorderColor),
  ),
  (
    name: 'bodyBorderWidth',
    change: (RotorTheme t) => t.copyWith(bodyBorderWidth: 9),
    read: (RotorTheme t) => t.bodyBorderWidth,
    value: 9.0,
    reset: (RotorTheme t) =>
        t.copyWith(bodyBorderWidth: RotorTheme.classic.bodyBorderWidth),
  ),
  (
    name: 'bodyRadius',
    change: (RotorTheme t) => t.copyWith(bodyRadius: 9),
    read: (RotorTheme t) => t.bodyRadius,
    value: 9.0,
    reset: (RotorTheme t) =>
        t.copyWith(bodyRadius: RotorTheme.classic.bodyRadius),
  ),
  (
    name: 'bezelWidth',
    change: (RotorTheme t) => t.copyWith(bezelWidth: 9),
    read: (RotorTheme t) => t.bezelWidth,
    value: 9.0,
    reset: (RotorTheme t) =>
        t.copyWith(bezelWidth: RotorTheme.classic.bezelWidth),
  ),
  (
    name: 'screenBorderWidth',
    change: (RotorTheme t) => t.copyWith(screenBorderWidth: 9),
    read: (RotorTheme t) => t.screenBorderWidth,
    value: 9.0,
    reset: (RotorTheme t) =>
        t.copyWith(screenBorderWidth: RotorTheme.classic.screenBorderWidth),
  ),
  (
    name: 'bezelColor',
    change: (RotorTheme t) => t.copyWith(bezelColor: _red),
    read: (RotorTheme t) => t.bezelColor,
    value: _red,
    reset: (RotorTheme t) =>
        t.copyWith(bezelColor: RotorTheme.classic.bezelColor),
  ),
  (
    name: 'bezelRadius',
    change: (RotorTheme t) => t.copyWith(bezelRadius: 9),
    read: (RotorTheme t) => t.bezelRadius,
    value: 9.0,
    reset: (RotorTheme t) =>
        t.copyWith(bezelRadius: RotorTheme.classic.bezelRadius),
  ),
  (
    name: 'screenBorderColor',
    change: (RotorTheme t) => t.copyWith(screenBorderColor: _red),
    read: (RotorTheme t) => t.screenBorderColor,
    value: _red,
    reset: (RotorTheme t) =>
        t.copyWith(screenBorderColor: RotorTheme.classic.screenBorderColor),
  ),
  (
    name: 'screenBorderRadius',
    change: (RotorTheme t) => t.copyWith(screenBorderRadius: 9),
    read: (RotorTheme t) => t.screenBorderRadius,
    value: 9.0,
    reset: (RotorTheme t) =>
        t.copyWith(screenBorderRadius: RotorTheme.classic.screenBorderRadius),
  ),
  (
    name: 'screenBackground',
    change: (RotorTheme t) => t.copyWith(screenBackground: _red),
    read: (RotorTheme t) => t.screenBackground,
    value: _red,
    reset: (RotorTheme t) =>
        t.copyWith(screenBackground: RotorTheme.classic.screenBackground),
  ),
  (
    name: 'screenRadius',
    change: (RotorTheme t) => t.copyWith(screenRadius: 9),
    read: (RotorTheme t) => t.screenRadius,
    value: 9.0,
    reset: (RotorTheme t) =>
        t.copyWith(screenRadius: RotorTheme.classic.screenRadius),
  ),
  (
    name: 'titleBarGradient',
    change: (RotorTheme t) => t.copyWith(titleBarGradient: _redGradient),
    read: (RotorTheme t) => t.titleBarGradient,
    value: _redGradient,
    reset: (RotorTheme t) =>
        t.copyWith(titleBarGradient: RotorTheme.classic.titleBarGradient),
  ),
  (
    name: 'titleBarDividerColor',
    change: (RotorTheme t) => t.copyWith(titleBarDividerColor: _red),
    read: (RotorTheme t) => t.titleBarDividerColor,
    value: _red,
    reset: (RotorTheme t) => t.copyWith(
      titleBarDividerColor: RotorTheme.classic.titleBarDividerColor,
    ),
  ),
  (
    name: 'titleBarHeight',
    change: (RotorTheme t) => t.copyWith(titleBarHeight: 9),
    read: (RotorTheme t) => t.titleBarHeight,
    value: 9.0,
    reset: (RotorTheme t) =>
        t.copyWith(titleBarHeight: RotorTheme.classic.titleBarHeight),
  ),
  (
    name: 'titleTextStyle',
    change: (RotorTheme t) => t.copyWith(titleTextStyle: _redText),
    read: (RotorTheme t) => t.titleTextStyle,
    value: _redText,
    reset: (RotorTheme t) =>
        t.copyWith(titleTextStyle: RotorTheme.classic.titleTextStyle),
  ),
  (
    name: 'titleHintTextStyle',
    change: (RotorTheme t) => t.copyWith(titleHintTextStyle: _redText),
    read: (RotorTheme t) => t.titleHintTextStyle,
    value: _redText,
    reset: (RotorTheme t) =>
        t.copyWith(titleHintTextStyle: RotorTheme.classic.titleHintTextStyle),
  ),
  (
    name: 'statusIconColor',
    change: (RotorTheme t) => t.copyWith(statusIconColor: _red),
    read: (RotorTheme t) => t.statusIconColor,
    value: _red,
    reset: (RotorTheme t) =>
        t.copyWith(statusIconColor: RotorTheme.classic.statusIconColor),
  ),
  (
    name: 'batteryFillColor',
    change: (RotorTheme t) => t.copyWith(batteryFillColor: _red),
    read: (RotorTheme t) => t.batteryFillColor,
    value: _red,
    reset: (RotorTheme t) =>
        t.copyWith(batteryFillColor: RotorTheme.classic.batteryFillColor),
  ),
  (
    name: 'listRowHeight',
    change: (RotorTheme t) => t.copyWith(listRowHeight: 9),
    read: (RotorTheme t) => t.listRowHeight,
    value: 9.0,
    reset: (RotorTheme t) =>
        t.copyWith(listRowHeight: RotorTheme.classic.listRowHeight),
  ),
  (
    name: 'listTextStyle',
    change: (RotorTheme t) => t.copyWith(listTextStyle: _redText),
    read: (RotorTheme t) => t.listTextStyle,
    value: _redText,
    reset: (RotorTheme t) =>
        t.copyWith(listTextStyle: RotorTheme.classic.listTextStyle),
  ),
  (
    name: 'listSelectedTextStyle',
    change: (RotorTheme t) => t.copyWith(listSelectedTextStyle: _redText),
    read: (RotorTheme t) => t.listSelectedTextStyle,
    value: _redText,
    reset: (RotorTheme t) => t.copyWith(
      listSelectedTextStyle: RotorTheme.classic.listSelectedTextStyle,
    ),
  ),
  (
    name: 'listDetailTextStyle',
    change: (RotorTheme t) => t.copyWith(listDetailTextStyle: _redText),
    read: (RotorTheme t) => t.listDetailTextStyle,
    value: _redText,
    reset: (RotorTheme t) =>
        t.copyWith(listDetailTextStyle: RotorTheme.classic.listDetailTextStyle),
  ),
  (
    name: 'selectionGradient',
    change: (RotorTheme t) => t.copyWith(selectionGradient: _redGradient),
    read: (RotorTheme t) => t.selectionGradient,
    value: _redGradient,
    reset: (RotorTheme t) =>
        t.copyWith(selectionGradient: RotorTheme.classic.selectionGradient),
  ),
  (
    name: 'selectionForegroundColor',
    change: (RotorTheme t) => t.copyWith(selectionForegroundColor: _red),
    read: (RotorTheme t) => t.selectionForegroundColor,
    value: _red,
    reset: (RotorTheme t) => t.copyWith(
      selectionForegroundColor: RotorTheme.classic.selectionForegroundColor,
    ),
  ),
  (
    name: 'nowPlayingTitleStyle',
    change: (RotorTheme t) => t.copyWith(nowPlayingTitleStyle: _redText),
    read: (RotorTheme t) => t.nowPlayingTitleStyle,
    value: _redText,
    reset: (RotorTheme t) => t.copyWith(
      nowPlayingTitleStyle: RotorTheme.classic.nowPlayingTitleStyle,
    ),
  ),
  (
    name: 'nowPlayingArtistStyle',
    change: (RotorTheme t) => t.copyWith(nowPlayingArtistStyle: _redText),
    read: (RotorTheme t) => t.nowPlayingArtistStyle,
    value: _redText,
    reset: (RotorTheme t) => t.copyWith(
      nowPlayingArtistStyle: RotorTheme.classic.nowPlayingArtistStyle,
    ),
  ),
  (
    name: 'nowPlayingAlbumStyle',
    change: (RotorTheme t) => t.copyWith(nowPlayingAlbumStyle: _redText),
    read: (RotorTheme t) => t.nowPlayingAlbumStyle,
    value: _redText,
    reset: (RotorTheme t) => t.copyWith(
      nowPlayingAlbumStyle: RotorTheme.classic.nowPlayingAlbumStyle,
    ),
  ),
  (
    name: 'progressBarHeight',
    change: (RotorTheme t) => t.copyWith(progressBarHeight: 9),
    read: (RotorTheme t) => t.progressBarHeight,
    value: 9.0,
    reset: (RotorTheme t) =>
        t.copyWith(progressBarHeight: RotorTheme.classic.progressBarHeight),
  ),
  (
    name: 'progressBarRadius',
    change: (RotorTheme t) => t.copyWith(progressBarRadius: 9),
    read: (RotorTheme t) => t.progressBarRadius,
    value: 9.0,
    reset: (RotorTheme t) =>
        t.copyWith(progressBarRadius: RotorTheme.classic.progressBarRadius),
  ),
  (
    name: 'progressTrackColor',
    change: (RotorTheme t) => t.copyWith(progressTrackColor: _red),
    read: (RotorTheme t) => t.progressTrackColor,
    value: _red,
    reset: (RotorTheme t) =>
        t.copyWith(progressTrackColor: RotorTheme.classic.progressTrackColor),
  ),
  (
    name: 'progressTrackBorderColor',
    change: (RotorTheme t) => t.copyWith(progressTrackBorderColor: _red),
    read: (RotorTheme t) => t.progressTrackBorderColor,
    value: _red,
    reset: (RotorTheme t) => t.copyWith(
      progressTrackBorderColor: RotorTheme.classic.progressTrackBorderColor,
    ),
  ),
  (
    name: 'progressFillGradient',
    change: (RotorTheme t) => t.copyWith(progressFillGradient: _redGradient),
    read: (RotorTheme t) => t.progressFillGradient,
    value: _redGradient,
    reset: (RotorTheme t) => t.copyWith(
      progressFillGradient: RotorTheme.classic.progressFillGradient,
    ),
  ),
  (
    name: 'progressTimeTextStyle',
    change: (RotorTheme t) => t.copyWith(progressTimeTextStyle: _redText),
    read: (RotorTheme t) => t.progressTimeTextStyle,
    value: _redText,
    reset: (RotorTheme t) => t.copyWith(
      progressTimeTextStyle: RotorTheme.classic.progressTimeTextStyle,
    ),
  ),
  (
    name: 'chartBarGradient',
    change: (RotorTheme t) => t.copyWith(chartBarGradient: _redGradient),
    read: (RotorTheme t) => t.chartBarGradient,
    value: _redGradient,
    reset: (RotorTheme t) =>
        t.copyWith(chartBarGradient: RotorTheme.classic.chartBarGradient),
  ),
  (
    name: 'clockTimeTextStyle',
    change: (RotorTheme t) => t.copyWith(clockTimeTextStyle: _redText),
    read: (RotorTheme t) => t.clockTimeTextStyle,
    value: _redText,
    reset: (RotorTheme t) =>
        t.copyWith(clockTimeTextStyle: RotorTheme.classic.clockTimeTextStyle),
  ),
  (
    name: 'clockDateTextStyle',
    change: (RotorTheme t) => t.copyWith(clockDateTextStyle: _redText),
    read: (RotorTheme t) => t.clockDateTextStyle,
    value: _redText,
    reset: (RotorTheme t) =>
        t.copyWith(clockDateTextStyle: RotorTheme.classic.clockDateTextStyle),
  ),
  (
    name: 'wheelGradient',
    change: (RotorTheme t) => t.copyWith(wheelGradient: _redGradient),
    read: (RotorTheme t) => t.wheelGradient,
    value: _redGradient,
    reset: (RotorTheme t) =>
        t.copyWith(wheelGradient: RotorTheme.classic.wheelGradient),
  ),
  (
    name: 'wheelBorderColor',
    change: (RotorTheme t) => t.copyWith(wheelBorderColor: _red),
    read: (RotorTheme t) => t.wheelBorderColor,
    value: _red,
    reset: (RotorTheme t) =>
        t.copyWith(wheelBorderColor: RotorTheme.classic.wheelBorderColor),
  ),
  (
    name: 'wheelBorderWidth',
    change: (RotorTheme t) => t.copyWith(wheelBorderWidth: 9),
    read: (RotorTheme t) => t.wheelBorderWidth,
    value: 9.0,
    reset: (RotorTheme t) =>
        t.copyWith(wheelBorderWidth: RotorTheme.classic.wheelBorderWidth),
  ),
  (
    name: 'wheelLabelStyle',
    change: (RotorTheme t) => t.copyWith(wheelLabelStyle: _redText),
    read: (RotorTheme t) => t.wheelLabelStyle,
    value: _redText,
    reset: (RotorTheme t) =>
        t.copyWith(wheelLabelStyle: RotorTheme.classic.wheelLabelStyle),
  ),
  (
    name: 'wheelIconColor',
    change: (RotorTheme t) => t.copyWith(wheelIconColor: _red),
    read: (RotorTheme t) => t.wheelIconColor,
    value: _red,
    reset: (RotorTheme t) =>
        t.copyWith(wheelIconColor: RotorTheme.classic.wheelIconColor),
  ),
  (
    name: 'centerButtonGradient',
    change: (RotorTheme t) => t.copyWith(centerButtonGradient: _redGradient),
    read: (RotorTheme t) => t.centerButtonGradient,
    value: _redGradient,
    reset: (RotorTheme t) => t.copyWith(
      centerButtonGradient: RotorTheme.classic.centerButtonGradient,
    ),
  ),
  (
    name: 'centerButtonBorderColor',
    change: (RotorTheme t) => t.copyWith(centerButtonBorderColor: _red),
    read: (RotorTheme t) => t.centerButtonBorderColor,
    value: _red,
    reset: (RotorTheme t) => t.copyWith(
      centerButtonBorderColor: RotorTheme.classic.centerButtonBorderColor,
    ),
  ),
];

LinearGradient _vertical(Color top, Color bottom) => LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: <Color>[top, bottom],
);

TextStyle _text(double size, FontWeight weight, Color color) => TextStyle(
  fontFamily: RotorFonts.sourceSans3,
  fontSize: size,
  fontWeight: weight,
  color: color,
);

/// Checks that [actual] is [_text] of [size] (to rounding) and the rest.
void _expectText(
  TextStyle actual,
  double size,
  FontWeight weight,
  Color color,
) {
  expect(actual.fontSize, closeTo(size, 1e-9));
  expect(actual.copyWith(fontSize: size), _text(size, weight, color));
}

void main() {
  const RotorTheme classic = RotorTheme.classic;

  group('RotorTheme equality', () {
    test('equal themes are == and share a hash code', () {
      final RotorTheme copy = classic.copyWith();

      expect(identical(copy, classic), isFalse);
      expect(copy, classic);
      expect(copy.hashCode, classic.hashCode);
    });

    test('is not equal to other types', () {
      expect(classic == Object(), isFalse);
    });

    test('every token has a copyWith case', () {
      expect(_fieldChanges.length, _tokenCount);
      expect(
        _fieldChanges.map((_FieldChange c) => c.name).toSet().length,
        _tokenCount,
      );
    });

    for (final _FieldChange c in _fieldChanges) {
      test('copyWith replaces only ${c.name}', () {
        final RotorTheme changed = c.change(classic);

        expect(c.read(changed), c.value);
        expect(changed, isNot(classic));
        expect(c.change(classic), changed);
        expect(c.change(classic).hashCode, changed.hashCode);
        // Setting the field back gives Classic again, so no other field moved.
        expect(c.reset(changed), classic);
        expect(c.reset(changed).hashCode, classic.hashCode);
      });
    }
  });

  group('RotorTheme.classic', () {
    test('matches the Classic mockup', () {
      const Color text = Color(0xFF111111);
      const Color secondary = Color(0xFF6B6B6B);
      const Color white = Color(0xFFFFFFFF);
      const Color wheelLabel = Color(0xFF9B9BA1);
      final LinearGradient selection = _vertical(
        const Color(0xFF5AA6F0),
        const Color(0xFF1F6FD1),
      );

      // Body
      expect(classic.backdropColor, const Color(0xFFF4F4F6));
      expect(classic.bodyGradient, _vertical(white, const Color(0xFFE6E6E8)));
      expect(classic.bodyBorderColor, const Color(0xFFC9C9CC));
      expect(classic.bodyBorderWidth, 1.5);
      expect(classic.bodyRadius, 34);

      // Bezel and screen
      expect(classic.bezelColor, const Color(0xFFD8D8DB));
      expect(classic.bezelRadius, 7);
      expect(classic.bezelWidth, 4);
      expect(classic.screenBorderColor, const Color(0xFF0D0D0D));
      expect(classic.screenBorderRadius, 5);
      expect(classic.screenBorderWidth, 1);
      expect(classic.screenBackground, white);
      expect(classic.screenRadius, 4);

      // Title bar
      expect(
        classic.titleBarGradient,
        _vertical(const Color(0xFFF4F4F6), const Color(0xFFD9DBE0)),
      );
      expect(classic.titleBarDividerColor, const Color(0xFFE3E3E6));
      // The title bar and list text are 1.1 times the hardware's
      // proportions (see RotorTheme.textScale).
      expect(RotorTheme.textScale, 1.1);
      // The heights are the hardware's, times textScale, in whole points.
      for (final (double height, double hardware) in <(double, double)>[
        (classic.titleBarHeight, 20),
        (classic.listRowHeight, 22),
      ]) {
        expect(height, (hardware * RotorTheme.textScale).roundToDouble());
      }
      expect(classic.titleBarHeight, 22);
      _expectText(classic.titleTextStyle, 12.65, FontWeight.w600, text);
      _expectText(
        classic.titleHintTextStyle,
        12.65,
        FontWeight.w400,
        const Color(0xFF555558),
      );
      expect(classic.statusIconColor, text);
      expect(classic.batteryFillColor, const Color(0xFF4CC25A));

      // Lists and selection
      expect(classic.listRowHeight, 24);
      _expectText(classic.listTextStyle, 13.2, FontWeight.w400, text);
      _expectText(classic.listSelectedTextStyle, 13.2, FontWeight.w600, white);
      _expectText(
        classic.listDetailTextStyle,
        11.55,
        FontWeight.w400,
        secondary,
      );
      expect(classic.selectionGradient, selection);
      expect(classic.selectionForegroundColor, white);

      // Now Playing
      _expectText(classic.nowPlayingTitleStyle, 14.3, FontWeight.w700, text);
      _expectText(classic.nowPlayingArtistStyle, 12.65, FontWeight.w400, text);
      _expectText(
        classic.nowPlayingAlbumStyle,
        12.1,
        FontWeight.w400,
        secondary,
      );

      // Progress bar
      expect(classic.progressBarHeight, 8);
      expect(classic.progressBarRadius, 2);
      expect(classic.progressTrackColor, const Color(0xFFE3E3E6));
      expect(classic.progressTrackBorderColor, const Color(0x666B6B6B));
      expect(classic.progressFillGradient, selection);
      _expectText(
        classic.progressTimeTextStyle,
        11,
        FontWeight.w400,
        secondary,
      );

      // Clock
      expect(
        classic.clockTimeTextStyle,
        _text(44, FontWeight.w600, text).copyWith(
          fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
        ),
      );
      expect(classic.clockDateTextStyle, _text(13, FontWeight.w400, secondary));

      // Click wheel and center button
      expect(
        classic.wheelGradient,
        _vertical(const Color(0xFFF7F7F8), const Color(0xFFE4E4E7)),
      );
      expect(classic.wheelBorderColor, const Color(0xFFCFCFD3));
      expect(classic.wheelBorderWidth, 1.5);
      expect(
        classic.wheelLabelStyle,
        _text(13, FontWeight.w700, wheelLabel).copyWith(letterSpacing: 1),
      );
      expect(classic.wheelIconColor, wheelLabel);
      expect(
        classic.centerButtonGradient,
        _vertical(white, const Color(0xFFECECEF)),
      );
      expect(classic.centerButtonBorderColor, const Color(0xFFCFCFD3));
    });
  });

  group('RotorTheme diagnostics', () {
    test('lists every token', () {
      final DiagnosticPropertiesBuilder builder = DiagnosticPropertiesBuilder();
      classic.debugFillProperties(builder);

      final List<String?> names = builder.properties
          .map((DiagnosticsNode p) => p.name)
          .toList();
      expect(names, hasLength(_tokenCount));
      expect(names, containsAll(_fieldChanges.map((_FieldChange c) => c.name)));
    });

    test('shows values in toString', () {
      expect(classic.toString(), contains('bodyRadius: 34.0'));
    });
  });
  group('RotorThemeScope', () {
    testWidgets('RotorTheme.of returns the nearest theme', (
      WidgetTester tester,
    ) async {
      final RotorTheme custom = classic.copyWith(bezelColor: _red);
      RotorTheme? found;

      await tester.pumpWidget(
        RotorThemeScope(
          theme: classic,
          child: RotorThemeScope(
            theme: custom,
            child: Builder(
              builder: (BuildContext context) {
                found = RotorTheme.of(context);
                return const SizedBox();
              },
            ),
          ),
        ),
      );

      expect(found, custom);
    });

    testWidgets('RotorTheme.of falls back to Classic without a scope', (
      WidgetTester tester,
    ) async {
      RotorTheme? found;
      RotorTheme? maybe = classic;

      await tester.pumpWidget(
        Builder(
          builder: (BuildContext context) {
            found = RotorTheme.of(context);
            maybe = RotorTheme.maybeOf(context);
            return const SizedBox();
          },
        ),
      );

      expect(found, classic);
      expect(maybe, isNull);
    });

    testWidgets('rebuilds dependents only when the theme changes', (
      WidgetTester tester,
    ) async {
      int builds = 0;
      final Widget dependent = Builder(
        builder: (BuildContext context) {
          RotorTheme.of(context);
          builds++;
          return const SizedBox();
        },
      );

      await tester.pumpWidget(
        RotorThemeScope(theme: classic, child: dependent),
      );
      await tester.pumpWidget(
        RotorThemeScope(theme: classic.copyWith(), child: dependent),
      );
      expect(builds, 1);

      await tester.pumpWidget(
        RotorThemeScope(
          theme: classic.copyWith(bezelColor: _red),
          child: dependent,
        ),
      );
      expect(builds, 2);
    });
  });

  group('RotorTheme.largeText', () {
    const RotorTheme classic = RotorTheme.classic;
    final RotorTheme large = classic.largeText();

    test(
      'grows the list, title bar and Now Playing text by largeTextScale',
      () {
        // Large Text is 1.3 times the hardware's proportions.
        expect(RotorTheme.largeTextScale, closeTo(1.3 / 1.1, 1e-9));
        final List<(TextStyle, TextStyle)> grown = <(TextStyle, TextStyle)>[
          (classic.titleTextStyle, large.titleTextStyle),
          (classic.titleHintTextStyle, large.titleHintTextStyle),
          (classic.listTextStyle, large.listTextStyle),
          (classic.listSelectedTextStyle, large.listSelectedTextStyle),
          (classic.listDetailTextStyle, large.listDetailTextStyle),
          (classic.nowPlayingTitleStyle, large.nowPlayingTitleStyle),
          (classic.nowPlayingArtistStyle, large.nowPlayingArtistStyle),
          (classic.nowPlayingAlbumStyle, large.nowPlayingAlbumStyle),
          (classic.progressTimeTextStyle, large.progressTimeTextStyle),
        ];
        for (final (TextStyle before, TextStyle after) in grown) {
          expect(
            after.fontSize,
            closeTo(before.fontSize! * RotorTheme.largeTextScale, 1e-9),
          );
          expect(after.fontSize, greaterThan(before.fontSize! * 1.15));
          // Only the size changes.
          expect(after.copyWith(fontSize: before.fontSize), before);
        }
      },
    );

    test('grows the row and title bar heights to whole points', () {
      expect(large.listRowHeight, 28); // 24 x 1.18 = 28.4
      expect(large.titleBarHeight, 26); // 22 x 1.18 = 26.0
      expect(large.listRowHeight, greaterThan(large.listTextStyle.fontSize!));
    });

    test("is 1.3 times the hardware's text sizes", () {
      for (final (TextStyle style, double hardware) in <(TextStyle, double)>[
        (large.listTextStyle, 12),
        (large.listSelectedTextStyle, 12),
        (large.titleTextStyle, 11.5),
        (large.titleHintTextStyle, 11.5),
        (large.listDetailTextStyle, 10.5),
        (large.nowPlayingTitleStyle, 13),
        (large.nowPlayingArtistStyle, 11.5),
        (large.nowPlayingAlbumStyle, 11),
        (large.progressTimeTextStyle, 10),
      ]) {
        expect(style.fontSize, closeTo(hardware * 1.3, 1e-9));
      }
    });

    test('leaves the wheel, the clock and the rest alone', () {
      expect(
        large.copyWith(
          titleBarHeight: classic.titleBarHeight,
          titleTextStyle: classic.titleTextStyle,
          titleHintTextStyle: classic.titleHintTextStyle,
          listRowHeight: classic.listRowHeight,
          listTextStyle: classic.listTextStyle,
          listSelectedTextStyle: classic.listSelectedTextStyle,
          listDetailTextStyle: classic.listDetailTextStyle,
          nowPlayingTitleStyle: classic.nowPlayingTitleStyle,
          nowPlayingArtistStyle: classic.nowPlayingArtistStyle,
          nowPlayingAlbumStyle: classic.nowPlayingAlbumStyle,
          progressTimeTextStyle: classic.progressTimeTextStyle,
        ),
        classic,
      );
      expect(large.wheelLabelStyle, classic.wheelLabelStyle);
      expect(large.clockTimeTextStyle, classic.clockTimeTextStyle);
    });

    test('takes another scale, and is equal each time', () {
      expect(classic.largeText(scale: 2).listRowHeight, 48);
      expect(
        classic.largeText(scale: 2).listTextStyle.fontSize,
        closeTo(26.4, 1e-9),
      );
      expect(classic.largeText(), large);
      expect(classic.largeText(scale: 1), classic);
    });
  });
}
