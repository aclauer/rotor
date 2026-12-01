import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/playback_message.dart';
import 'package:rotor/src/rotor_app.dart';

import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';
import '../support/wheel.dart';

String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar)).title;

Future<void> _press(WidgetTester tester, double degrees) async {
  await tester.tapAt(wheelPoint(tester, degrees));
  await tester.pump();
}

Future<void> _playPause(WidgetTester tester) => _press(tester, 90);
Future<void> _previous(WidgetTester tester) => _press(tester, 180);
Future<void> _next(WidgetTester tester) => _press(tester, 0);

void main() {
  late FakePlayback playback;

  Future<void> start(
    WidgetTester tester, {
    Phone phone = iPhone17Pro,
    double devicePixelRatio = 3,
  }) async {
    usePhone(tester, phone, devicePixelRatio: devicePixelRatio);
    playback = FakePlayback();
    await tester.pumpWidget(
      RotorApp(haptics: FakeHaptics(), playback: playback),
    );
    await tester.pumpAndSettle();
  }

  group('the wheel buttons', () {
    testWidgets('play/pause, previous and next control playback', (
      WidgetTester tester,
    ) async {
      await start(tester);

      await _playPause(tester);
      await _previous(tester);
      await _next(tester);

      expect(playback.commands, <Object>['playPause', 'previous', 'next']);
      expect(_title(tester), 'Rotor');
    });

    testWidgets('work on every screen', (WidgetTester tester) async {
      await start(tester);
      await pressCenter(tester);
      expect(_title(tester), 'Music');

      await _next(tester);

      expect(playback.commands, <Object>['next']);
      expect(_title(tester), 'Music');
    });

    testWidgets('do nothing without playback', (WidgetTester tester) async {
      usePhone(tester, iPhone17Pro);
      await tester.pumpWidget(RotorApp(haptics: FakeHaptics()));
      await tester.pumpAndSettle();

      await _playPause(tester);
      await _next(tester);

      expect(_title(tester), 'Rotor');
      expect(tester.takeException(), isNull);
    });
  });

  group('playback errors', () {
    testWidgets('show at the bottom of the screen for a while', (
      WidgetTester tester,
    ) async {
      await start(tester);
      playback.error = const SpotifyNotInstalled();

      await _playPause(tester);

      expect(find.text("Spotify isn't installed."), findsOneWidget);
      final Rect screen = tester.getRect(find.byType(PlaybackMessage));
      final Rect message = tester.getRect(
        find.text("Spotify isn't installed."),
      );
      expect(message.bottom, lessThanOrEqualTo(screen.bottom));
      expect(message.top, greaterThan(screen.center.dy));

      await tester.pump(PlaybackMessage.defaultDuration);
      expect(find.text("Spotify isn't installed."), findsNothing);
    });

    testWidgets('a new error replaces the one shown, and starts over', (
      WidgetTester tester,
    ) async {
      await start(tester);
      playback.error = const ConnectionFailed();
      await _next(tester);
      await tester.pump(const Duration(seconds: 3));

      playback.error = const PremiumRequired();
      await _next(tester);

      expect(find.text("Couldn't connect to Spotify."), findsNothing);
      expect(find.text('Playing needs Spotify Premium.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Playing needs Spotify Premium.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Playing needs Spotify Premium.'), findsNothing);
    });

    testWidgets('connecting shows a message until it ends', (
      WidgetTester tester,
    ) async {
      await start(tester);

      playback.setConnection(PlaybackConnection.connecting);
      await tester.pump();
      expect(find.text(PlaybackMessage.connectingMessage), findsOneWidget);

      // An error shows over it.
      playback.error = const ConnectionCancelled();
      await _next(tester);
      expect(find.text(PlaybackMessage.connectingMessage), findsNothing);
      expect(find.text("Spotify didn't connect."), findsOneWidget);

      playback.setConnection(PlaybackConnection.connected);
      await tester.pump(PlaybackMessage.defaultDuration);
      expect(find.text("Spotify didn't connect."), findsNothing);
      expect(find.text(PlaybackMessage.connectingMessage), findsNothing);
    });

    testWidgets('the wheel keeps working while one shows', (
      WidgetTester tester,
    ) async {
      await start(tester);
      playback.error = const PlaybackUnavailable();
      await _playPause(tester);

      await pressCenter(tester);

      expect(_title(tester), 'Music');
      await tester.pump(PlaybackMessage.defaultDuration);
    });
  });

  group('golden', () {
    useThresholdGoldenComparator();

    testWidgets(
      'Classic playback error on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await start(tester, devicePixelRatio: 2);
        playback.error = const SpotifyNotInstalled();
        await _playPause(tester);
        await tester.pumpAndSettle(const Duration(milliseconds: 100));

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/playback_error_iphone_17_pro_402x874.png'),
        );
        await tester.pump(PlaybackMessage.defaultDuration);
      },
    );
  });
}
