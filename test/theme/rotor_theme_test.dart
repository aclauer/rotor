import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/theme/rotor_theme.dart';

const Color _red = Color(0xFFFF0000);
const Gradient _redGradient = LinearGradient(colors: <Color>[_red, _red]);
const TextStyle _redText = TextStyle(color: _red);

/// One copyWith call per field, each changing only that field.
final Map<String, RotorTheme Function(RotorTheme)> _singleFieldChanges =
    <String, RotorTheme Function(RotorTheme)>{
      'bodyGradient': (RotorTheme t) => t.copyWith(bodyGradient: _redGradient),
      'bodyBorderColor': (RotorTheme t) => t.copyWith(bodyBorderColor: _red),
      'bodyBorderWidth': (RotorTheme t) => t.copyWith(bodyBorderWidth: 9),
      'bodyRadius': (RotorTheme t) => t.copyWith(bodyRadius: 9),
      'bezelColor': (RotorTheme t) => t.copyWith(bezelColor: _red),
      'bezelRadius': (RotorTheme t) => t.copyWith(bezelRadius: 9),
      'screenBorderColor': (RotorTheme t) =>
          t.copyWith(screenBorderColor: _red),
      'screenBackground': (RotorTheme t) => t.copyWith(screenBackground: _red),
      'screenRadius': (RotorTheme t) => t.copyWith(screenRadius: 9),
      'titleBarGradient': (RotorTheme t) =>
          t.copyWith(titleBarGradient: _redGradient),
      'titleBarDividerColor': (RotorTheme t) =>
          t.copyWith(titleBarDividerColor: _red),
      'titleBarHeight': (RotorTheme t) => t.copyWith(titleBarHeight: 9),
      'titleTextStyle': (RotorTheme t) => t.copyWith(titleTextStyle: _redText),
      'statusIconColor': (RotorTheme t) => t.copyWith(statusIconColor: _red),
      'batteryFillColor': (RotorTheme t) => t.copyWith(batteryFillColor: _red),
      'listRowHeight': (RotorTheme t) => t.copyWith(listRowHeight: 9),
      'listTextStyle': (RotorTheme t) => t.copyWith(listTextStyle: _redText),
      'listSelectedTextStyle': (RotorTheme t) =>
          t.copyWith(listSelectedTextStyle: _redText),
      'listDetailTextStyle': (RotorTheme t) =>
          t.copyWith(listDetailTextStyle: _redText),
      'selectionGradient': (RotorTheme t) =>
          t.copyWith(selectionGradient: _redGradient),
      'selectionForegroundColor': (RotorTheme t) =>
          t.copyWith(selectionForegroundColor: _red),
      'nowPlayingTitleStyle': (RotorTheme t) =>
          t.copyWith(nowPlayingTitleStyle: _redText),
      'nowPlayingArtistStyle': (RotorTheme t) =>
          t.copyWith(nowPlayingArtistStyle: _redText),
      'nowPlayingAlbumStyle': (RotorTheme t) =>
          t.copyWith(nowPlayingAlbumStyle: _redText),
      'progressBarHeight': (RotorTheme t) => t.copyWith(progressBarHeight: 9),
      'progressBarRadius': (RotorTheme t) => t.copyWith(progressBarRadius: 9),
      'progressTrackColor': (RotorTheme t) =>
          t.copyWith(progressTrackColor: _red),
      'progressTrackBorderColor': (RotorTheme t) =>
          t.copyWith(progressTrackBorderColor: _red),
      'progressFillGradient': (RotorTheme t) =>
          t.copyWith(progressFillGradient: _redGradient),
      'progressTimeTextStyle': (RotorTheme t) =>
          t.copyWith(progressTimeTextStyle: _redText),
      'wheelGradient': (RotorTheme t) =>
          t.copyWith(wheelGradient: _redGradient),
      'wheelBorderColor': (RotorTheme t) => t.copyWith(wheelBorderColor: _red),
      'wheelBorderWidth': (RotorTheme t) => t.copyWith(wheelBorderWidth: 9),
      'wheelLabelStyle': (RotorTheme t) =>
          t.copyWith(wheelLabelStyle: _redText),
      'wheelIconColor': (RotorTheme t) => t.copyWith(wheelIconColor: _red),
      'centerButtonGradient': (RotorTheme t) =>
          t.copyWith(centerButtonGradient: _redGradient),
      'centerButtonBorderColor': (RotorTheme t) =>
          t.copyWith(centerButtonBorderColor: _red),
    };

List<Color> _colors(Gradient gradient) => gradient.colors;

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

    for (final MapEntry<String, RotorTheme Function(RotorTheme)> change
        in _singleFieldChanges.entries) {
      test('copyWith replaces ${change.key} and breaks equality', () {
        final RotorTheme changed = change.value(classic);

        expect(changed, isNot(classic));
        // Changing the same field the same way gives an equal theme.
        expect(change.value(classic), changed);
        expect(change.value(classic).hashCode, changed.hashCode);
      });
    }

    test('copyWith changes only the given field', () {
      final RotorTheme changed = classic.copyWith(bezelColor: _red);

      expect(changed.bezelColor, _red);
      expect(changed.copyWith(bezelColor: classic.bezelColor), classic);
    });
  });

  group('RotorTheme.classic', () {
    test('matches the Classic mockup', () {
      expect(_colors(classic.bodyGradient), const <Color>[
        Color(0xFFFFFFFF),
        Color(0xFFE6E6E8),
      ]);
      expect(classic.bodyBorderColor, const Color(0xFFC9C9CC));
      expect(classic.bezelColor, const Color(0xFFD8D8DB));
      expect(classic.screenBackground, const Color(0xFFFFFFFF));
      expect(_colors(classic.titleBarGradient), const <Color>[
        Color(0xFFF4F4F6),
        Color(0xFFD9DBE0),
      ]);
      expect(classic.titleTextStyle.color, const Color(0xFF111111));
      expect(classic.listTextStyle.color, const Color(0xFF111111));
      expect(classic.listDetailTextStyle.color, const Color(0xFF6B6B6B));
      expect(_colors(classic.selectionGradient), const <Color>[
        Color(0xFF5AA6F0),
        Color(0xFF1F6FD1),
      ]);
      expect(classic.listSelectedTextStyle.color, const Color(0xFFFFFFFF));
      expect(classic.selectionForegroundColor, const Color(0xFFFFFFFF));
      expect(classic.progressTrackColor, const Color(0xFFE3E3E6));
      expect(_colors(classic.progressFillGradient), const <Color>[
        Color(0xFF5AA6F0),
        Color(0xFF1F6FD1),
      ]);
      expect(_colors(classic.wheelGradient), const <Color>[
        Color(0xFFF7F7F8),
        Color(0xFFE4E4E7),
      ]);
      expect(classic.wheelBorderColor, const Color(0xFFCFCFD3));
      expect(classic.wheelLabelStyle.color, const Color(0xFF9B9BA1));
      expect(classic.wheelIconColor, const Color(0xFF9B9BA1));
      expect(_colors(classic.centerButtonGradient), const <Color>[
        Color(0xFFFFFFFF),
        Color(0xFFECECEF),
      ]);
      expect(classic.listRowHeight, 22);
      expect(classic.titleBarHeight, 20);
    });

    test('gradients run from top to bottom', () {
      for (final Gradient gradient in <Gradient>[
        classic.bodyGradient,
        classic.titleBarGradient,
        classic.selectionGradient,
        classic.progressFillGradient,
        classic.wheelGradient,
        classic.centerButtonGradient,
      ]) {
        expect(gradient, isA<LinearGradient>());
        final LinearGradient linear = gradient as LinearGradient;
        expect(linear.begin, Alignment.topCenter);
        expect(linear.end, Alignment.bottomCenter);
      }
    });

    test('uses the bundled font for every text style', () {
      for (final TextStyle style in <TextStyle>[
        classic.titleTextStyle,
        classic.listTextStyle,
        classic.listSelectedTextStyle,
        classic.listDetailTextStyle,
        classic.nowPlayingTitleStyle,
        classic.nowPlayingArtistStyle,
        classic.nowPlayingAlbumStyle,
        classic.progressTimeTextStyle,
        classic.wheelLabelStyle,
      ]) {
        expect(style.fontFamily, RotorFonts.sourceSans3);
      }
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
}
