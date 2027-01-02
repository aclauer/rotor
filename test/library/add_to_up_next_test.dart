import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_options.dart';
import 'package:rotor/src/library/song_links.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_queue.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

void main() {
  late FakeQueuePlayer player;
  late FakeSpotifyLibrary library;

  List<String> titles(WidgetTester tester) => tester
      .widgetList<ListRow>(find.byType(ListRow))
      .map((ListRow row) => row.item.title)
      .toList();

  String title(WidgetTester tester) =>
      tester.widget<TitleBar>(find.byType(TitleBar).last).title;

  /// Opens the options for the item [uri] on a list called "List".
  Future<void> start(
    WidgetTester tester, {
    String uri = 'spotify:track:Amber',
    bool withQueue = true,
    Phone phone = iPhone17Pro,
    RotorSettings? settings,
  }) async {
    usePhone(tester, phone);
    player = FakeQueuePlayer(fakeTrack('Now'), <SpotifyTrack?>[]);
    library = FakeSpotifyLibrary(savedTrackList: <SpotifyTrack>[]);
    await tester.pumpWidget(
      RotorApp(
        haptics: FakeHaptics(),
        playback: player,
        settings: settings,
        spotify: fakeSpotify(
          library: library,
          auth: FakeSpotifyAuth(loggedIn: true)
            ..scopes = const <String>{SpotifyLibrary.followModifyScope},
          queue: withQueue ? player : null,
        ),
        root: ListSpec(
          title: 'List',
          items: <ListItem>[
            ListItem(
              title: 'Amber',
              onHold: LibraryOptions.onHold(
                uri: uri,
                title: 'Amber',
                info: SongInfo(fakeTrack('Amber')),
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await holdCenter(tester);
  }

  /// Presses the center button on Add to Up Next, [times] times at once.
  Future<void> add(WidgetTester tester, {int times = 1}) async {
    if (tester
            .state<ListScreenState>(find.byType(ListScreen).last)
            .selectedIndex ==
        0) {
      await turnWheel(tester, 2);
    }
    for (int i = 0; i < times; i++) {
      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
      await tester.pump();
    }
  }

  testWidgets('a song is added, which shows, and the screen goes back', (
    WidgetTester tester,
  ) async {
    await start(tester);
    expect(titles(tester), <String>[
      GetInfo.title,
      LibraryOptions.addTitle,
      LibraryOptions.upNextTitle,
      SongLinks.albumTitle,
      SongLinks.artistTitle,
      'Add Artist',
    ]);
    await add(tester);
    await tester.pump();
    expect(player.added, <String>['spotify:track:Amber']);
    expect(titles(tester), <String>[LibraryOptions.addedToUpNextTitle]);
    expect(library.libraryChanges, isEmpty);

    await tester.pump(LibraryOptions.confirmationDuration);
    await tester.pumpAndSettle();
    expect(title(tester), 'List');
  });

  testWidgets('pressing again while Spotify is slow adds it once', (
    WidgetTester tester,
  ) async {
    await start(tester);
    final Completer<void> gate = player.addGate = Completer<void>();
    await add(tester, times: 3);
    expect(find.text(ListScreen.loadingMessage), findsOneWidget);
    // The other rows wait too.
    await turnWheel(tester, -1);
    await pressCenter(tester);
    expect(library.libraryChanges, isEmpty);
    await turnWheel(tester, 2);
    await pressCenter(tester);
    expect(title(tester), 'Amber');

    // Nor does leaving and coming back add it twice.
    await pressMenu(tester);
    await holdCenter(tester);
    await add(tester);
    expect(player.added, hasLength(1));

    gate.complete();
    await tester.pump();
    await tester.pump();
    expect(titles(tester), <String>[LibraryOptions.addedToUpNextTitle]);
    await tester.pump(LibraryOptions.confirmationDuration);
    await tester.pumpAndSettle();
    expect(player.added, hasLength(1));
  });

  testWidgets('a failure says why, and the row tries again', (
    WidgetTester tester,
  ) async {
    await start(tester);
    for (final SpotifyApiException error in <SpotifyApiException>[
      const SpotifyNothingPlaying(),
      const SpotifyPremiumRequired(),
      const SpotifyOutcomeUnknown('Look first.'),
    ]) {
      player.addError = error;
      await add(tester);
      await tester.pump();
      expect(find.text(error.message), findsOneWidget);
      expect(titles(tester), hasLength(6));
    }
    player.addError = null;
    await add(tester);
    await tester.pump();
    expect(titles(tester), <String>[LibraryOptions.addedToUpNextTitle]);
    await tester.pump(LibraryOptions.confirmationDuration);
  });

  testWidgets('its message goes when the artist row is used', (
    WidgetTester tester,
  ) async {
    await start(tester);
    player.addError = const SpotifyNothingPlaying();
    await add(tester);
    await tester.pump();
    expect(find.text(const SpotifyNothingPlaying().message), findsOneWidget);

    library.errors['addToLibrary'] = const SpotifyApiUnreachable('offline');
    await turnWheel(tester, 3);
    await pressCenter(tester);
    await tester.pump();
    expect(find.text(const SpotifyNothingPlaying().message), findsNothing);
    expect(find.text('offline'), findsOneWidget);
  });

  testWidgets('every row fits a narrow phone with Large Text', (
    WidgetTester tester,
  ) async {
    final RotorSettings settings = RotorSettings.inMemory()
      ..toggle(BoolSetting.largeText);
    addTearDown(settings.dispose);
    await start(tester, phone: narrowPhone, settings: settings);
    expect(tester.takeException(), isNull);
    expect(titles(tester), hasLength(6));
    final RenderParagraph text = tester.renderObject(
      find.descendant(
        of: find.text(LibraryOptions.upNextTitle),
        matching: find.byType(RichText),
      ),
    );
    expect(text.didExceedMaxLines, isFalse);
  });

  testWidgets('leaving meanwhile is fine', (WidgetTester tester) async {
    await start(tester);
    final Completer<void> gate = player.addGate = Completer<void>();
    await add(tester);
    await pressMenu(tester);
    gate.complete();
    await tester.pump(const Duration(seconds: 2));
    expect(title(tester), 'List');
    expect(tester.takeException(), isNull);
  });

  testWidgets('only songs have the row, and only where there is a queue', (
    WidgetTester tester,
  ) async {
    await start(tester, uri: 'spotify:album:amber');
    expect(titles(tester), isNot(contains(LibraryOptions.upNextTitle)));
  });

  testWidgets('without a queue there is no row', (WidgetTester tester) async {
    await start(tester, withQueue: false);
    expect(titles(tester), isNot(contains(LibraryOptions.upNextTitle)));
  });
}
