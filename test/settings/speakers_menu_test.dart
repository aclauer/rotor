import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/menu/menu_tree.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/speakers_menu.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_devices.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_spotify_devices.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar)).title;

int _selected(WidgetTester tester) =>
    tester.state<ListScreenState>(find.byType(ListScreen)).selectedIndex;

List<ListItem> _items(WidgetTester tester) => tester
    .widgetList<ListRow>(find.byType(ListRow))
    .map((ListRow row) => row.item)
    .toList();

List<String> _titles(WidgetTester tester) =>
    _items(tester).map((ListItem item) => item.title).toList();

/// The titles of the rows with a check mark.
List<String> _checked(WidgetTester tester) =>
    _items(tester)
        .where((ListItem item) => item.checked)
        .map((ListItem i) => i.title)
        .toList();

String? _status(WidgetTester tester) {
  final Finder status = find.byKey(ListScreen.statusKey);
  return status.evaluate().isEmpty ? null : tester.widget<Text>(status).data;
}

const SpotifyDevice _phone = SpotifyDevice(
  id: 'phone',
  name: 'Test Phone',
  type: 'Smartphone',
  isActive: true,
);
const SpotifyDevice _kitchen = SpotifyDevice(
  id: 'kitchen',
  name: 'Kitchen',
  type: 'Speaker',
);
const SpotifyDevice _desk = SpotifyDevice(
  id: 'desk',
  name: 'Desk',
  type: 'Computer',
);
const SpotifyDevice _restricted = SpotifyDevice(
  id: 'car',
  name: 'Car',
  type: 'Automobile',
  isRestricted: true,
);
const SpotifyDevice _noId = SpotifyDevice(id: null, name: 'Den TV', type: 'TV');

void main() {
  late FakeSpotifyDevices devices;
  late FakeSpotifyAuth auth;
  // The fake time: the check after a move reads it.
  late DateTime now;

  setUp(() {
    auth = FakeSpotifyAuth(loggedIn: true);
    now = DateTime.utc(2026, 12, 10, 12);
    devices = FakeSpotifyDevices(
      devices: <SpotifyDevice>[_phone, _kitchen, _desk, _restricted, _noId],
    );
  });

  /// Starts the app with a fake Spotify and opens Settings → Speakers.
  Future<void> openSpeakers(
    WidgetTester tester, {
    Phone phone = iPhone17Pro,
    double devicePixelRatio = 3,
  }) async {
    usePhone(tester, phone, devicePixelRatio: devicePixelRatio);
    await tester.pumpWidget(
      RotorApp(
        haptics: FakeHaptics(),
        spotify: fakeSpotify(auth: auth, devices: devices, clock: () => now),
      ),
    );
    await tester.pumpAndSettle();
    final int settings = MenuTree.mainItems.indexWhere(
      (ListItem item) => item.title == 'Settings',
    );
    await turnWheel(tester, settings);
    await pressCenter(tester);
    final int speakers = MenuTree.settings.items!
        .where((ListItem item) => !item.hidden)
        .toList()
        .indexWhere((ListItem item) => item.title == SpeakersMenu.title);
    await turnWheel(tester, speakers);
    await pressCenter(tester);
    expect(_title(tester), SpeakersMenu.title);
  }

  /// Highlights the row at [index] and presses the center button.
  Future<void> select(WidgetTester tester, int index) async {
    await turnWheel(tester, index - _selected(tester));
    await pressCenter(tester);
  }

  test('Speakers is in Settings, before Spotify', () {
    final List<String> titles = MenuTree.settings.items!
        .map((ListItem item) => item.title)
        .toList();
    expect(titles.indexOf('Speakers'), titles.indexOf('Spotify') - 1);
  });

  testWidgets('lists the devices with their type and checks the active one', (
    WidgetTester tester,
  ) async {
    await openSpeakers(tester);

    expect(_titles(tester), <String>[
      'Test Phone',
      'Kitchen',
      'Desk',
      'Car',
      'Den TV',
    ]);
    expect(_items(tester).map((ListItem item) => item.detail), <String?>[
      'Phone',
      'Speaker',
      'Computer',
      SpeakersMenu.unavailableDetail,
      SpeakersMenu.unavailableDetail,
    ]);
    expect(_checked(tester), <String>['Test Phone']);
    expect(
      _items(tester).map((ListItem item) => item.showsChevron),
      everyElement(isFalse),
    );
    expect(devices.loads, 1);
  });

  testWidgets('a screen reader hears which device is checked', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await openSpeakers(tester);

    final Object node = tester.getSemantics(
      find
          .ancestor(of: find.text('Test Phone'), matching: find.byType(ListRow))
          .first,
    );
    expect(node, isSemantics(hasCheckedState: true, isChecked: true));
    semantics.dispose();
  });

  testWidgets('selecting a device moves playback there and moves the check', (
    WidgetTester tester,
  ) async {
    devices.playing = true;
    await openSpeakers(tester);

    await select(tester, 1);

    expect(devices.transfers, <(String, bool)>[('kitchen', true)]);
    expect(_checked(tester), <String>['Kitchen']);
    expect(_title(tester), SpeakersMenu.title);
    expect(_status(tester), isNull);
  });

  testWidgets('with nothing playing, the move asks not to play', (
    WidgetTester tester,
  ) async {
    await openSpeakers(tester);

    await select(tester, 2);

    expect(devices.transfers, <(String, bool)>[('desk', false)]);
    expect(_checked(tester), <String>['Desk']);
  });

  testWidgets('the list shows Loading while a move runs', (
    WidgetTester tester,
  ) async {
    await openSpeakers(tester);
    final Completer<void> gate = devices.gate = Completer<void>();

    await select(tester, 1);
    expect(_status(tester), ListScreen.loadingMessage);
    expect(_checked(tester), <String>['Test Phone']);

    // A second selection while the first runs is ignored.
    await select(tester, 2);

    gate.complete();
    await tester.pumpAndSettle();
    expect(devices.transfers, <(String, bool)>[('kitchen', false)]);
    expect(_checked(tester), <String>['Kitchen']);
  });

  testWidgets('the active, restricted and ID-less devices do nothing', (
    WidgetTester tester,
  ) async {
    await openSpeakers(tester);

    for (final int index in <int>[0, 3, 4]) {
      await select(tester, index);
    }

    expect(devices.transfers, isEmpty);
    expect(_checked(tester), <String>['Test Phone']);
    expect(_title(tester), SpeakersMenu.title);
  });

  testWidgets('an active device without an ID still has the check', (
    WidgetTester tester,
  ) async {
    devices.list = <SpotifyDevice>[
      _kitchen,
      const SpotifyDevice(id: null, name: 'Den TV', isActive: true),
    ];
    await openSpeakers(tester);

    expect(_checked(tester), <String>['Den TV']);
  });

  testWidgets('opens with the highlight on the active device', (
    WidgetTester tester,
  ) async {
    devices.list = <SpotifyDevice>[_kitchen, _desk, _phone];
    await openSpeakers(tester);

    expect(_checked(tester), <String>['Test Phone']);
    expect(_selected(tester), 2);

    // The center button on it does nothing, as the active device.
    await pressCenter(tester);
    expect(devices.transfers, isEmpty);
  });

  testWidgets('with no active device, the list opens on a None row', (
    WidgetTester tester,
  ) async {
    devices.playing = true;
    devices.list = <SpotifyDevice>[_kitchen, _desk];
    await openSpeakers(tester);

    expect(_titles(tester), <String>[
      SpeakersMenu.noneTitle,
      'Kitchen',
      'Desk',
    ]);
    expect(_checked(tester), <String>[SpeakersMenu.noneTitle]);
    expect(_selected(tester), 0);

    // A press right away moves nothing.
    await pressCenter(tester);
    expect(devices.transfers, isEmpty);
    expect(_title(tester), SpeakersMenu.title);

    // Choosing a device moves the check; the None row stays, so the rows
    // don't shift under the highlight.
    await select(tester, 2);
    expect(devices.transfers, <(String, bool)>[('desk', true)]);
    expect(_titles(tester), <String>[
      SpeakersMenu.noneTitle,
      'Kitchen',
      'Desk',
    ]);
    expect(_checked(tester), <String>['Desk']);
    expect(_selected(tester), 2);

    // None does nothing once a device plays.
    await select(tester, 0);
    expect(devices.transfers, hasLength(1));
    expect(_checked(tester), <String>['Desk']);
  });

  testWidgets('no devices shows why', (WidgetTester tester) async {
    devices.list = <SpotifyDevice>[];
    await openSpeakers(tester);

    expect(_titles(tester), isEmpty);
    expect(_status(tester), SpeakersMenu.noSpeakersMessage);
  });

  testWidgets('the list loads again each time the screen opens', (
    WidgetTester tester,
  ) async {
    await openSpeakers(tester);
    devices.list = <SpotifyDevice>[_kitchen.copyWith(isActive: true)];

    await pressMenu(tester);
    expect(_title(tester), 'Settings');
    await pressCenter(tester);

    expect(devices.loads, 2);
    expect(_titles(tester), <String>['Kitchen']);
    expect(_checked(tester), <String>['Kitchen']);
  });

  testWidgets('right after a move, a reload keeps the check on that device', (
    WidgetTester tester,
  ) async {
    devices.reportsLate = true;
    await openSpeakers(tester);
    await select(tester, 1);
    expect(_checked(tester), <String>['Kitchen']);

    // Spotify still says the phone is active.
    now = now.add(const Duration(seconds: 9));
    await pressMenu(tester);
    await pressCenter(tester);
    expect(devices.loads, 2);
    expect(_checked(tester), <String>['Kitchen']);

    // After the grace period, Spotify's answer wins.
    now = now.add(const Duration(seconds: 2));
    await pressMenu(tester);
    await pressCenter(tester);
    expect(devices.loads, 3);
    expect(_checked(tester), <String>['Test Phone']);
  });

  testWidgets('a moved-to device that is no longer listed is ignored', (
    WidgetTester tester,
  ) async {
    devices.reportsLate = true;
    await openSpeakers(tester);
    await select(tester, 1);
    devices.list = <SpotifyDevice>[_phone, _desk];

    await pressMenu(tester);
    await pressCenter(tester);
    expect(_checked(tester), <String>['Test Phone']);
  });

  group('errors', () {
    final Map<String, (Exception, String)> cases =
        <String, (Exception, String)>{
          'Premium required': (
            const SpotifyPremiumRequired(),
            SpeakersMenu.premiumMessage,
          ),
          'not found': (
            const SpotifyApiNotFound(),
            SpeakersMenu.notFoundMessage,
          ),
          'network': (
            const SpotifyApiUnreachable('Could not reach Spotify.'),
            'Could not reach Spotify.',
          ),
          'forbidden': (
            const SpotifyApiForbidden(),
            const SpotifyApiForbidden().message,
          ),
        };

    for (final MapEntry<String, (Exception, String)> entry in cases.entries) {
      testWidgets('loading fails: ${entry.key}', (WidgetTester tester) async {
        devices.error = entry.value.$1;
        await openSpeakers(tester);

        expect(_titles(tester), isEmpty);
        expect(_status(tester), entry.value.$2);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a turn past the end after an error loads again', (
      WidgetTester tester,
    ) async {
      devices.error = const SpotifyApiUnreachable('Could not reach Spotify.');
      await openSpeakers(tester);
      devices.error = null;

      now = now.add(const Duration(seconds: 2));
      await turnWheel(tester, 1);

      expect(devices.loads, 2);
      expect(_titles(tester), hasLength(5));
      expect(_status(tester), isNull);
    });

    testWidgets('the center button loads again, but not moments later', (
      WidgetTester tester,
    ) async {
      devices.error = const SpotifyApiUnreachable('Could not reach Spotify.');
      await openSpeakers(tester);
      devices.error = null;

      for (int press = 0; press < 3; press++) {
        await pressCenter(tester);
        await tester.pump(RetryOffer.briefly);
      }
      expect(devices.loads, 1);
      expect(_status(tester), 'Could not reach Spotify.');

      now = now.add(const Duration(seconds: 2));
      await pressCenter(tester);
      expect(devices.loads, 2);
      expect(_titles(tester), hasLength(5));
    });

    testWidgets('a failed move keeps the rows and the check, with the error', (
      WidgetTester tester,
    ) async {
      devices.transferError = const SpotifyPremiumRequired();
      await openSpeakers(tester);

      await select(tester, 1);

      expect(_titles(tester), hasLength(5));
      expect(_checked(tester), <String>['Test Phone']);
      expect(_status(tester), SpeakersMenu.premiumMessage);
    });

    testWidgets('a device gone before the move says so', (
      WidgetTester tester,
    ) async {
      devices.transferError = const SpotifyApiNotFound();
      await openSpeakers(tester);

      await select(tester, 1);

      expect(_checked(tester), <String>['Test Phone']);
      expect(_status(tester), SpeakersMenu.notFoundMessage);
    });

    testWidgets('a login that ended shows the login row', (
      WidgetTester tester,
    ) async {
      final Completer<void> gate = devices.gate = Completer<void>();
      await openSpeakers(tester);
      // Spotify ends the login while the list loads.
      auth.loggedIn = false;
      devices.error = const SpotifySessionExpired();
      gate.complete();
      await tester.pumpAndSettle();

      expect(_titles(tester), <String>[SpotifyMenus.logInTitle]);
    });
  });

  testWidgets('a failure after the screen closed is still reported', (
    WidgetTester tester,
  ) async {
    final List<Object> reported = <Object>[];
    final Completer<void> gate = devices.gate = Completer<void>();
    final SpeakersSource source = SpeakersSource(
      devices,
      onError: reported.add,
    );
    source.dispose();
    devices.error = const SpotifySessionExpired();
    gate.complete();
    await tester.pump();

    expect(reported, <Object>[const SpotifySessionExpired()]);
  });

  testWidgets('without the devices client, Speakers says so', (
    WidgetTester tester,
  ) async {
    usePhone(tester, iPhone17Pro);
    final RotorSpotify spotify = fakeSpotify(auth: auth);
    await tester.pumpWidget(
      RotorApp(
        haptics: FakeHaptics(),
        root: const ListSpec.source(
          title: SpeakersMenu.title,
          source: SpeakersMenu.speakers,
        ),
        spotify: RotorSpotify(
          account: spotify.account,
          library: spotify.library,
          stats: spotify.stats,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(_status(tester), SpeakersMenu.unavailableMessage);
  });

  testWidgets('logged out, Speakers offers the login', (
    WidgetTester tester,
  ) async {
    auth.loggedIn = false;
    await openSpeakers(tester);

    expect(_titles(tester), <String>[SpotifyMenus.logInTitle]);
    expect(devices.loads, 0);
  });

  group('golden', () {
    useThresholdGoldenComparator();

    testWidgets(
      'Classic Speakers list on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await openSpeakers(tester, devicePixelRatio: 2);
        await turnWheel(tester, 1);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/speakers_iphone_17_pro_402x874.png'),
        );
      },
    );

    testWidgets(
      'Classic Speakers with no devices on a small phone',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        devices.list = <SpotifyDevice>[];
        await openSpeakers(tester, phone: smallPhone, devicePixelRatio: 2);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/speakers_empty_small_375x667.png'),
        );
      },
    );
  });
}
