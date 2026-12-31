import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/menu/menu_tree.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/about_menu.dart';
import 'package:rotor/src/settings/device_back.dart';
import 'package:rotor/src/settings/engraving_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_settings_store.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar)).title;

List<ListRow> _rows(WidgetTester tester) =>
    tester.widgetList<ListRow>(find.byType(ListRow)).toList();

Map<String, String?> _details(WidgetTester tester) => <String, String?>{
  for (final ListRow row in _rows(tester)) row.item.title: row.item.detail,
};

SpotifyArtist _artist(int i) =>
    SpotifyArtist(id: 'a$i', uri: 'spotify:artist:a$i', name: 'Artist $i');

SpotifyTrack _track(int i) => SpotifyTrack(
  id: 't$i',
  uri: 'spotify:track:t$i',
  name: 'Song $i',
  duration: const Duration(minutes: 3),
  artists: <SpotifyArtist>[_artist(0)],
);

FakeSpotifyLibrary _library() => FakeSpotifyLibrary(
  savedTrackList: <SpotifyTrack>[for (int i = 0; i < 1234; i++) _track(i)],
  savedAlbumList: <SpotifyAlbum>[
    for (int i = 0; i < 3; i++)
      SpotifyAlbum(
        id: 'al$i',
        uri: 'spotify:album:al$i',
        name: 'Album $i',
        artists: <SpotifyArtist>[_artist(0)],
      ),
  ],
  artistList: <SpotifyArtist>[for (int i = 0; i < 4; i++) _artist(i)],
  playlistList: <SpotifyPlaylist>[
    for (int i = 0; i < 2; i++)
      SpotifyPlaylist(
        id: 'p$i',
        uri: 'spotify:playlist:p$i',
        name: 'Playlist $i',
        ownerId: 'me',
      ),
  ],
  showList: <SpotifyShow>[
    SpotifyShow(id: 's0', uri: 'spotify:show:s0', name: 'Show'),
  ],
);

void main() {
  late FakeSettingsStore store;
  final Future<String> Function() platformVersion = AboutMenu.readVersion;

  setUp(() {
    store = FakeSettingsStore();
    AboutMenu.readVersion = () async => '0.1.0 (1)';
  });

  tearDown(() => AboutMenu.readVersion = platformVersion);

  group('serial number', () {
    test('is made once in the iPod format, and kept', () {
      final RotorSettings settings = RotorSettings(store);
      expect(settings.serialNumber, isNull);
      expect(store.strings, isNot(contains(RotorSettings.serialNumberKey)));
      final String serial = settings.ensureSerialNumber();
      expect(RotorSettings.isSerialNumber(serial), isTrue);
      expect(serial, hasLength(11));
      expect(settings.serialNumber, serial);
      expect(settings.ensureSerialNumber(), serial);
      expect(store.strings[RotorSettings.serialNumberKey], serial);
      expect(RotorSettings(store).serialNumber, serial);
    });

    test('a saved value that is not a serial is made again', () {
      store.strings[RotorSettings.serialNumberKey] = 'nope';
      expect(RotorSettings(store).serialNumber, isNull);
      final String serial = RotorSettings(store).ensureSerialNumber();
      expect(RotorSettings.isSerialNumber(serial), isTrue);
      expect(store.strings[RotorSettings.serialNumberKey], serial);
    });

    test('uses capitals and digits without I and O', () {
      final Random random = Random(7);
      for (int i = 0; i < 200; i++) {
        final String serial = RotorSettings.makeSerialNumber(random);
        expect(RotorSettings.isSerialNumber(serial), isTrue, reason: serial);
        expect(serial, isNot(matches(RegExp('[IO]'))));
      }
    });
  });

  group('engraving', () {
    test('is empty until set, then saved and read after a relaunch', () {
      final RotorSettings settings = RotorSettings(store);
      expect(settings.engraving, <String>['', '']);
      expect(settings.isEngraved, isFalse);
      int changes = 0;
      settings
        ..addListener(() => changes++)
        ..setEngraving(<String>['  Hello ', 'World']);
      expect(settings.engraving, <String>['Hello', 'World']);
      expect(changes, 1);
      settings.setEngraving(<String>['Hello', 'World']);
      expect(changes, 1, reason: 'Nothing changed.');
      expect(RotorSettings(store).engraving, <String>['Hello', 'World']);
    });

    test('cuts long lines and extra lines', () {
      final RotorSettings settings = RotorSettings(store)
        ..setEngraving(<String>['x' * 40, 'two', 'three']);
      expect(settings.engraving, <String>[
        'x' * RotorSettings.engravingLineLength,
        'two',
      ]);
    });

    test('clearing it removes what was saved', () {
      final RotorSettings settings = RotorSettings(store)
        ..setEngraving(<String>['A', ''])
        ..setEngraving(<String>['', ' ']);
      expect(settings.isEngraved, isFalse);
      expect(store.strings, isNot(contains(RotorSettings.engravingKey)));
    });
  });

  group('About', () {
    Future<void> openAbout(WidgetTester tester, {bool loggedIn = true}) async {
      usePhone(tester, iPhone17Pro);
      await tester.pumpWidget(
        RotorApp(
          root: MenuTree.settings,
          haptics: FakeHaptics(),
          settings: RotorSettings(store),
          spotify: fakeSpotify(
            auth: FakeSpotifyAuth(loggedIn: loggedIn),
            library: _library(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(_rows(tester).first.item.title, 'About');
      await pressCenter(tester);
      expect(_title(tester), 'About');
    }

    testWidgets('shows the library counts, capacity, version and serial', (
      WidgetTester tester,
    ) async {
      await openAbout(tester);
      final String? serial = RotorSettings(store).serialNumber;
      expect(serial, isNotNull);
      expect(_details(tester), <String, String?>{
        'Songs': '1,234',
        'Albums': '3',
        'Artists': '4',
        'Playlists': '2',
        'Podcasts': '1',
        'Capacity': AboutMenu.capacity,
        'Version': '0.1.0 (1)',
        'Serial': serial,
      });
      // Only Serial opens something.
      for (final ListRow row in _rows(tester)) {
        expect(row.item.showsChevron, row.item.title == 'Serial');
      }
    });

    testWidgets('logged out, the counts are unknown', (
      WidgetTester tester,
    ) async {
      await openAbout(tester, loggedIn: false);
      final Map<String, String?> details = _details(tester);
      for (final String title in AboutMenu.titles.take(5)) {
        expect(details[title], AboutMenu.unknown, reason: title);
      }
      expect(details['Version'], '0.1.0 (1)');
    });

    testWidgets('shows Loading until the version is read', (
      WidgetTester tester,
    ) async {
      final Completer<String> version = Completer<String>();
      AboutMenu.readVersion = () => version.future;
      await openAbout(tester);
      expect(_details(tester)['Version'], AboutMenu.loading);
      version.complete('2.0.0 (9)');
      await tester.pumpAndSettle();
      expect(_details(tester)['Version'], '2.0.0 (9)');
    });

    testWidgets('a version that cannot be read is unknown', (
      WidgetTester tester,
    ) async {
      AboutMenu.readVersion = () async => throw PlatformException(code: 'x');
      await openAbout(tester);
      expect(_details(tester)['Version'], AboutMenu.unknown);
    });

    testWidgets('holding center on Version opens the experiments', (
      WidgetTester tester,
    ) async {
      await openAbout(tester);
      await turnWheel(tester, AboutMenu.titles.indexOf('Version'));
      await holdCenter(tester);
      expect(_details(tester).keys, <String>['Pause to Skip']);
      await pressCenter(tester);
      expect(RotorSettings(store)[BoolSetting.pausesToSkip], isTrue);
    });

    testWidgets('the center on Serial shows the back, and center returns', (
      WidgetTester tester,
    ) async {
      RotorSettings(store).setEngraving(<String>['Property of', 'Sam']);
      await openAbout(tester);
      await turnWheel(tester, AboutMenu.titles.indexOf('Serial'));
      await pressCenter(tester);
      expect(find.byKey(DeviceBackScreen.surfaceKey), findsOneWidget);
      expect(find.text('Property of'), findsOneWidget);
      expect(find.text('Sam'), findsOneWidget);
      expect(
        find.text('Serial No. ${RotorSettings(store).serialNumber}'),
        findsOneWidget,
      );
      expect(
        find.ancestor(
          of: find.byKey(DeviceBackScreen.surfaceKey),
          matching: find.byType(FadeTransition),
        ),
        findsWidgets,
      );

      await pressCenter(tester);
      expect(find.byKey(DeviceBackScreen.surfaceKey), findsNothing);
      expect(_title(tester), 'About');

      await pressCenter(tester);
      await pressMenu(tester);
      expect(_title(tester), 'About');
    });
  });

  group('Engraving', () {
    Future<RotorSettings> openEngraving(
      WidgetTester tester, {
      Phone phone = iPhone17Pro,
    }) async {
      usePhone(tester, phone);
      final RotorSettings settings = RotorSettings(store);
      await tester.pumpWidget(
        RotorApp(
          root: MenuTree.settings,
          haptics: FakeHaptics(),
          settings: settings,
        ),
      );
      await tester.pumpAndSettle();
      final int row = MenuTree.settings.items!.indexWhere(
        (ListItem item) => item.title == EngravingScreen.title,
      );
      await turnWheel(tester, row);
      await pressCenter(tester);
      expect(_title(tester), 'Engraving');
      return settings;
    }

    String? hint(WidgetTester tester) => tester
        .widgetList<Text>(find.byKey(EngravingScreen.hintKey))
        .firstOrNull
        ?.data;

    testWidgets('types two lines and saves them', (WidgetTester tester) async {
      final RotorSettings settings = await openEngraving(tester);
      final EngravingScreenState screen = tester.state(
        find.byType(EngravingScreen),
      );
      expect(screen.currentLine, 0);
      expect(find.text('Line 1'), findsOneWidget);

      await tester.enterText(
        find.descendant(
          of: find.byKey(EngravingScreen.fieldKey(0)),
          matching: find.byType(EditableText),
        ),
        'Property of',
      );
      await pressCenter(tester);
      expect(screen.currentLine, 1);
      await tester.enterText(
        find.descendant(
          of: find.byKey(EngravingScreen.fieldKey(1)),
          matching: find.byType(EditableText),
        ),
        'Sam',
      );
      await tester.pumpAndSettle();
      expect(settings.engraving, <String>['Property of', 'Sam']);
      expect(store.strings[RotorSettings.engravingKey], 'Property of\nSam');

      // Back up the wheel, to the first line.
      await turnWheel(tester, -1);
      expect(screen.currentLine, 0);

      await pressMenu(tester);
      expect(_title(tester), 'Settings');
    });

    testWidgets('a line holds at most the line length', (
      WidgetTester tester,
    ) async {
      final RotorSettings settings = await openEngraving(tester);
      await tester.enterText(
        find.descendant(
          of: find.byKey(EngravingScreen.fieldKey(0)),
          matching: find.byType(EditableText),
        ),
        'y' * 40,
      );
      await tester.pumpAndSettle();
      expect(settings.engraving.first, 'y' * RotorSettings.engravingLineLength);
    });

    testWidgets('shows how full each line is and what center does', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      await openEngraving(tester);
      const int most = RotorSettings.engravingLineLength;
      String lineLabel() => tester
          .getSemantics(
            find
                .descendant(
                  of: find.byKey(EngravingScreen.fieldKey(0)),
                  matching: find.byType(EditableText),
                )
                .first,
          )
          .label;
      expect(find.text('0/$most'), findsNWidgets(2));
      expect(hint(tester), 'Center: next line');
      expect(
        lineLabel(),
        allOf(contains('Line 1'), contains('0 of $most characters')),
      );

      await tester.enterText(
        find.descendant(
          of: find.byKey(EngravingScreen.fieldKey(0)),
          matching: find.byType(EditableText),
        ),
        'Property of',
      );
      await tester.pumpAndSettle();
      expect(find.text('11/$most'), findsOneWidget);
      expect(find.text('0/$most'), findsOneWidget);
      expect(lineLabel(), contains('11 of $most characters'));
      semantics.dispose();
    });

    testWidgets('the hint shows only for a press that does something', (
      WidgetTester tester,
    ) async {
      await openEngraving(tester);
      expect(hint(tester), 'Center: next line');

      await pressCenter(tester);
      expect(hint(tester), 'Center: done');

      // Stops typing, and another press would do nothing.
      await pressCenter(tester);
      expect(
        tester
            .state<EditableTextState>(find.byType(EditableText).last)
            .widget
            .focusNode
            .hasFocus,
        isFalse,
      );
      expect(hint(tester), isNull);

      await turnWheel(tester, -1);
      expect(hint(tester), 'Center: next line');
    });

    testWidgets('no hint while the phone\'s keyboard is up', (
      WidgetTester tester,
    ) async {
      await openEngraving(tester);
      tester.view.viewInsets = FakeViewPadding(
        bottom: 300 * tester.view.devicePixelRatio,
      );
      await tester.pumpAndSettle();
      expect(hint(tester), isNull);

      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(hint(tester), 'Center: next line');
    });

    testWidgets('full lines and the hint fit a narrow phone with Large Text', (
      WidgetTester tester,
    ) async {
      final String full = 'W' * RotorSettings.engravingLineLength;
      final RotorSettings settings = RotorSettings(store)
        ..set(BoolSetting.largeText, true)
        ..setEngraving(<String>[full, full]);
      await openEngraving(tester, phone: narrowPhone);
      expect(settings.engraving, <String>[full, full]);
      expect(tester.takeException(), isNull);

      final Rect hint = tester.getRect(find.byKey(EngravingScreen.hintKey));
      final Rect screen = tester.getRect(find.byType(EngravingScreen));
      expect(hint.bottom, lessThanOrEqualTo(screen.bottom));
      // The count sits beside the text, not over it.
      final Finder field = find.byKey(EngravingScreen.fieldKey(0));
      final Rect text = tester.getRect(
        find.descendant(of: field, matching: find.byType(EditableText)),
      );
      final Rect count = tester.getRect(
        find.descendant(
          of: field,
          matching: find.text(EngravingScreen.count(full)),
        ),
      );
      expect(text.right, lessThanOrEqualTo(count.left));
      expect(count.right, lessThan(tester.getRect(field).right));
    });

    testWidgets('opens with the saved lines', (WidgetTester tester) async {
      RotorSettings(store).setEngraving(<String>['Hi', '']);
      await openEngraving(tester);
      expect(find.text('Hi'), findsOneWidget);
      expect(find.text('Line 2'), findsOneWidget);
    });
  });

  group('golden', () {
    useThresholdGoldenComparator();

    testWidgets(
      'the back of the device with an engraving',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        usePhone(tester, iPhone17Pro, devicePixelRatio: 2);
        await tester.pumpWidget(
          const Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: SizedBox(
                width: 300,
                height: 225,
                child: DeviceBack(
                  engraving: <String>['Property of', 'Sam'],
                  serialNumber: '8K6151EXV9M',
                ),
              ),
            ),
          ),
        );
        await expectLater(
          find.byType(DeviceBack),
          matchesGoldenFile('goldens/device_back_300x225.png'),
        );
      },
    );
  });
}
