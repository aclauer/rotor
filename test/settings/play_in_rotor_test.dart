import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/menu/menu_tree.dart';
import 'package:rotor/src/now_playing/now_playing_menu.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/playback_message.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/settings/play_in_rotor.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_profile.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/fake_settings_store.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

const PlayRequest _song = PlayRequest.track('spotify:track:a');
const PlayRequest _episode = PlayRequest.track('spotify:episode:e');

String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar).last).title;

void main() {
  late FakeSpotifyAuth auth;
  late RotorSpotify spotify;
  late RotorSettings settings;
  late FakePlayback playback;
  late SpotifyProfile profile;

  // Only there is a player.
  final TestVariant<Object?> onIOS = TargetPlatformVariant.only(
    TargetPlatform.iOS,
  );

  /// Opens a menu with the setting, a song and an episode.
  Future<void> launch(
    WidgetTester tester, {
    Set<String> scopes = const <String>{'user-library-read'},
    bool isOn = false,
    bool loggedIn = true,
  }) async {
    usePhone(tester, iPhone17Pro);
    auth = FakeSpotifyAuth(loggedIn: loggedIn)..scopes = scopes;
    profile = fakeProfile;
    spotify = fakeSpotify(auth: auth, loadProfile: () async => profile);
    settings = RotorSettings(FakeSettingsStore())
      ..set(BoolSetting.playInRotor, isOn);
    playback = FakePlayback();
    ListItem plays(String title, PlayRequest request) => ListItem(
      title: title,
      onSelect: (BuildContext context) =>
          unawaited(playAndOpenNowPlaying(context, request)),
    );
    await tester.pumpWidget(
      RotorApp(
        haptics: FakeHaptics(),
        spotify: spotify,
        settings: settings,
        playback: playback,
        root: ListSpec.source(
          title: 'Test',
          // Shown here whatever the build.
          source: (_) => StaticListSource(<ListItem>[
            ListItem(
              title: PlayInRotor.row.title,
              toggles: PlayInRotor.row.toggles,
              beforeTurningOn: PlayInRotor.row.beforeTurningOn,
            ),
            plays('Song', _song),
            plays('Episode', _episode),
          ]),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  bool isOn() => settings[BoolSetting.playInRotor];

  group('the setting', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('is last in Settings, and on until it is turned off', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final ListItem row = MenuTree.settings.items!.last;
      expect(row.title, PlayInRotor.title);
      expect(row.hidden, isFalse);
      final FakeSettingsStore store = FakeSettingsStore();
      settings = RotorSettings(store);
      expect(PlayInRotor.isOnIn(settings), isTrue);

      settings.set(BoolSetting.playInRotor, false);
      expect(PlayInRotor.isOnIn(RotorSettings(store)), isFalse);
    });

    test('has a toggle for the lock screen with it', () {
      ListItem card() => MenuTree.settings.items!.singleWhere(
        (ListItem item) => item.toggles == BoolSetting.lockScreenCard,
      );
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(card().title, 'Lock Screen Card');
      expect(card().hidden, isFalse);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(card().hidden, isTrue);
    });

    test('is hidden and off where there is no player', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(MenuTree.settings.items!.last.hidden, isTrue);
      expect(PlayInRotor.isOnIn(RotorSettings(FakeSettingsStore())), isFalse);
    });
  });

  testWidgets(
    variant: onIOS,
    'turns on and off with a login that has the permissions',
    (WidgetTester tester) async {
      await launch(tester, scopes: PlayInRotor.scopes);
      await pressCenter(tester);
      expect(isOn(), isTrue);
      await pressCenter(tester);
      expect(isOn(), isFalse);
      expect(auth.logInCalls, 0);
    },
  );

  testWidgets(variant: onIOS, 'turns on without a login', (
    WidgetTester tester,
  ) async {
    await launch(tester, loggedIn: false);
    await pressCenter(tester);
    expect(isOn(), isTrue);
  });

  testWidgets(
    variant: onIOS,
    'asks for a login first, and stays off after Not Now',
    (WidgetTester tester) async {
      await launch(tester);
      await pressCenter(tester);
      await tester.pumpAndSettle();
      expect(_title(tester), PlayInRotor.title);
      await turnWheel(tester, 1);
      await pressCenter(tester);
      await tester.pumpAndSettle();
      expect(isOn(), isFalse);

      await pressCenter(tester);
      await tester.pumpAndSettle();
      auth.scopes = PlayInRotor.scopes;
      await pressCenter(tester);
      await tester.pumpAndSettle();
      expect(_title(tester), 'Test');
      expect(isOn(), isTrue);
    },
  );

  group('playing a song with a login that lacks a permission', () {
    Future<void> playSong(WidgetTester tester) async {
      await launch(tester, isOn: true);
      await turnWheel(tester, 1);
      await pressCenter(tester);
      await tester.pumpAndSettle();
      expect(_title(tester), PlayInRotor.title);
      expect(playback.commands, isEmpty);
    }

    testWidgets(variant: onIOS, 'asks, and plays after the login', (
      WidgetTester tester,
    ) async {
      await playSong(tester);
      auth.scopes = PlayInRotor.scopes;
      await pressCenter(tester);
      await tester.pumpAndSettle();
      expect(playback.requests, <PlayRequest>[_song]);
    });

    testWidgets(variant: onIOS, 'going back plays nothing, and it asks again', (
      WidgetTester tester,
    ) async {
      await playSong(tester);
      await pressMenu(tester);
      await tester.pumpAndSettle();
      expect(_title(tester), 'Test');
      expect(playback.commands, isEmpty);
      await pressCenter(tester);
      await tester.pumpAndSettle();
      expect(_title(tester), PlayInRotor.title);
    });

    testWidgets(variant: onIOS, 'says so when another account logged in', (
      WidgetTester tester,
    ) async {
      await playSong(tester);
      auth.scopes = PlayInRotor.scopes;
      profile = const SpotifyProfile(id: 'someone-else');
      await pressCenter(tester);
      await tester.pumpAndSettle();
      expect(playback.commands, isEmpty);
      expect(find.text(PlayInRotor.otherAccountMessage), findsOneWidget);
      await tester.pump(PlaybackMessage.defaultDuration);
    });

    testWidgets(
      variant: onIOS,
      'plays anyway after Not Now, and asks no more',
      (WidgetTester tester) async {
        await playSong(tester);
        await turnWheel(tester, 1);
        await pressCenter(tester);
        await tester.pumpAndSettle();
        expect(playback.requests, <PlayRequest>[_song]);

        await pressMenu(tester);
        await tester.pumpAndSettle();
        await pressCenter(tester);
        await tester.pumpAndSettle();
        expect(playback.requests, <PlayRequest>[_song, _song]);
        expect(auth.logInCalls, 0);
      },
    );
  });

  testWidgets(variant: onIOS, 'an episode never asks', (
    WidgetTester tester,
  ) async {
    await launch(tester, isOn: true);
    await turnWheel(tester, 2);
    await pressCenter(tester);
    await tester.pumpAndSettle();
    expect(playback.requests, <PlayRequest>[_episode]);
  });
}
