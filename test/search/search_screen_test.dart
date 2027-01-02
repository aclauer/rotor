import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/backlight.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/menu/menu_tree.dart';
import 'package:rotor/src/navigation/wheel_router.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/search/search_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/settings/settings_store.dart';
import 'package:rotor/src/similar/song_name.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';
import 'fake_search.dart';

String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar).last).title;

SearchScreenState _search(WidgetTester tester) =>
    tester.state<SearchScreenState>(find.byType(SearchScreen));

List<ListRow> _rows(WidgetTester tester) =>
    tester.widgetList<ListRow>(find.byType(ListRow)).toList();

List<String> _titles(WidgetTester tester) =>
    _rows(tester).map((ListRow row) => row.item.title).toList();

List<String?> _details(WidgetTester tester) =>
    _rows(tester).map((ListRow row) => row.item.detail).toList();

final Finder _placeholder = find.descendant(
  of: find.byKey(SearchScreen.fieldKey),
  matching: find.text(SearchScreen.placeholder),
);

String? _status(WidgetTester tester) {
  final Finder status = find.byKey(SearchScreen.statusKey);
  return status.evaluate().isEmpty ? null : tester.widget<Text>(status).data;
}

final SpotifyArtist _mockers = SpotifyArtist(
  id: 'art1',
  uri: 'spotify:artist:art1',
  name: 'The Mockers',
);

final SpotifyAlbum _album = SpotifyAlbum(
  id: 'alb1',
  uri: 'spotify:album:alb1',
  name: 'Mock Album',
  artists: <SpotifyArtist>[_mockers],
);

final SpotifyPlaylist _own = SpotifyPlaylist(
  id: 'own',
  uri: 'spotify:playlist:own',
  name: 'Mock Mix',
  ownerId: 'me',
  totalItems: 1,
);

final SpotifyPlaylist _followed = SpotifyPlaylist(
  id: 'followed',
  uri: 'spotify:playlist:followed',
  name: 'Mock Hits',
  ownerId: 'spotify',
);

/// The album the songs of [_catalog] are from.
final SpotifyAlbum _songsAlbum = SpotifyAlbum(
  id: 'alb9',
  uri: 'spotify:album:alb9',
  name: 'Collected Songs',
);

/// The [i]th song of [_songsAlbum].
SpotifyTrack _songOfAlbum(int i) => SpotifyTrack(
  id: 'Mock Song $i',
  uri: 'spotify:track:Mock Song $i',
  name: 'Mock Song $i',
  duration: const Duration(minutes: 3),
  artists: <SpotifyArtist>[
    SpotifyArtist(id: 'Singer', uri: 'spotify:artist:Singer', name: 'Singer'),
  ],
  album: _songsAlbum,
  discNumber: 1,
  trackNumber: i,
);

/// What playing the [i]th song of [_songsAlbum] asks for.
PlayRequest _playsInAlbum(int i) => PlayRequest.inContext(
  contextUri: 'spotify:album:alb9',
  trackUri: 'spotify:track:Mock Song $i',
  index: i - 1,
  isIndexCertain: false,
  trackName: 'Mock Song $i',
  similarTo: SongName(title: 'Mock Song $i', artists: const <String>['Singer']),
);

FakeSpotifySearch _catalog() => FakeSpotifySearch(
  tracks: <SpotifyTrack>[for (int i = 1; i <= 25; i++) _songOfAlbum(i)],
  albums: <SpotifyAlbum>[_album],
  artists: <SpotifyArtist>[_mockers],
  playlists: <SpotifyPlaylist>[_own, _followed],
);

FakeSpotifyLibrary _library() => FakeSpotifyLibrary(
  albumTrackLists: <String, List<SpotifyTrack>>{
    'alb1': <SpotifyTrack>[fakeTrack('Album Track', artist: 'The Mockers')],
  },
  artistAlbumLists: <String, List<SpotifyAlbum>>{
    'art1': <SpotifyAlbum>[_album],
  },
  playlistItems: <String, List<SpotifyTrack>>{
    'own': <SpotifyTrack>[fakeTrack('Mix Track', artist: 'Mixer')],
  },
);

/// The title of a list of results for "mock".
const String _mockResults = '\u201Cmock\u201D';

/// The rows of a search for "mock".
const List<String> _mockRows = <String>[
  'Mock Song 1',
  'Mock Song 2',
  'Mock Song 3',
  'All Songs',
  'Mock Album',
  'The Mockers',
  'Mock Mix',
  'Mock Hits',
];

/// Where the row for all of the songs is in [_mockRows].
final int _allSongs = _mockRows.indexOf('All Songs');

/// Index of Search in Music.
final int _searchRow = MenuTree.musicItems.indexWhere(
  (ListItem item) => item.title == 'Search',
);

void main() {
  late FakeHaptics haptics;
  late FakeSpotifyAuth auth;
  late FakeSpotifySearch search;
  late FakeSpotifyLibrary library;
  late RotorSpotify spotify;
  late DateTime now;
  late FakePlayback playback;

  /// Starts the app and opens Music → Search.
  Future<void> openSearch(
    WidgetTester tester, {
    bool loggedIn = true,
    Phone phone = iPhone17Pro,
    double devicePixelRatio = 3,
    FakeSpotifySearch? catalog,
    RotorSettings? settings,
  }) async {
    usePhone(tester, phone, devicePixelRatio: devicePixelRatio);
    haptics = FakeHaptics();
    auth = FakeSpotifyAuth(loggedIn: loggedIn);
    search = catalog ?? _catalog();
    library = _library();
    now = DateTime(2026, 11, 30);
    spotify = fakeSpotify(
      auth: auth,
      library: library,
      search: search,
      clock: () => now,
    );
    playback = FakePlayback();
    await tester.pumpWidget(
      RotorApp(
        haptics: haptics,
        spotify: spotify,
        playback: playback,
        settings: settings,
      ),
    );
    await tester.pumpAndSettle();
    // Music.
    await pressCenter(tester);
    await turnWheel(tester, _searchRow);
    await pressCenter(tester);
  }

  /// Types [text] and waits for the debounce, and until the center button
  /// takes the results.
  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(EditableText), text);
    await tester.pump(SearchScreen.debounce);
    await tester.pumpAndSettle();
    await tester.pump(SearchScreen.replacedPause);
  }

  /// Puts up a keyboard [height] points tall.
  void showKeyboard(WidgetTester tester, double height) {
    tester.view.viewInsets = FakeViewPadding(
      bottom: height * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetViewInsets);
  }

  group('backlight', () {
    double shade(WidgetTester tester) => tester
        .widget<AnimatedOpacity>(find.byKey(BacklightShade.shadeKey))
        .opacity;

    RotorSettings tenSeconds() => RotorSettings(
      MemorySettingsStore(const <String, bool>{}, <String, String>{
        'backlight': '10_seconds',
      }),
    );

    testWidgets('typing keeps the screen lit', (WidgetTester tester) async {
      await openSearch(tester, settings: tenSeconds());
      for (final String text in <String>['m', 'mo', 'moc']) {
        await tester.pump(const Duration(seconds: 8));
        await tester.enterText(find.byType(EditableText), text);
        await tester.pump();
      }
      expect(shade(tester), 0);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(shade(tester), BacklightShade.dimOpacity);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the screen stays lit while the keyboard is up', (
      WidgetTester tester,
    ) async {
      await openSearch(tester, settings: tenSeconds());
      showKeyboard(tester, 300);
      await tester.pump();
      await tester.pump(const Duration(minutes: 1));
      expect(shade(tester), 0);

      tester.view.resetViewInsets();
      await tester.pump();
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(shade(tester), BacklightShade.dimOpacity);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('opening', () {
    testWidgets('Music → Search opens with the field focused', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);

      expect(_title(tester), 'Search');
      expect(find.byKey(SearchScreen.fieldKey), findsOneWidget);
      expect(_placeholder, findsOneWidget);
      expect(_search(tester).isFieldFocused, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(_rows(tester), isEmpty);
      expect(_status(tester), isNull);
      expect(search.queries, isEmpty);
    });

    testWidgets('Search has a chevron in Music', (WidgetTester tester) async {
      expect(MenuTree.musicItems[_searchRow].showsChevron, isTrue);
    });

    testWidgets('logged out, it offers the login without a field', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      await spotify.account.logOut();
      await tester.pumpAndSettle();

      expect(_title(tester), 'Search');
      expect(find.byKey(SearchScreen.fieldKey), findsNothing);
      expect(_titles(tester), <String>[SpotifyMenus.logInTitle]);

      // The center button logs in, and the field comes back.
      await pressCenter(tester);
      expect(auth.logInCalls, 1);
      expect(find.byKey(SearchScreen.fieldKey), findsOneWidget);
      expect(_rows(tester), isEmpty);
    });
  });

  group('typing', () {
    testWidgets('searches once typing pauses', (WidgetTester tester) async {
      await openSearch(tester);

      await tester.enterText(find.byType(EditableText), 'mo');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(find.byType(EditableText), 'moc');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(find.byType(EditableText), 'mock');
      await tester.pump(
        SearchScreen.debounce - const Duration(milliseconds: 1),
      );
      expect(search.queries, isEmpty);
      expect(_search(tester).query, isEmpty);

      await tester.pump(const Duration(milliseconds: 1));
      await tester.pumpAndSettle();
      expect(search.queries, <String>['mock']);
      expect(_search(tester).query, 'mock');
    });

    testWidgets('needs at least two characters', (WidgetTester tester) async {
      await openSearch(tester);

      await type(tester, 'm');
      await type(tester, ' m ');
      await tester.pump(const Duration(seconds: 2));
      expect(search.queries, isEmpty);
      expect(_rows(tester), isEmpty);
      expect(_status(tester), isNull);

      await type(tester, 'mo');
      expect(search.queries, <String>['mo']);
      expect(_rows(tester), isNotEmpty);

      // Deleting back to one character clears the results at once.
      await tester.enterText(find.byType(EditableText), 'm');
      await tester.pump();
      expect(_rows(tester), isEmpty);
      expect(_placeholder, findsNothing);
    });

    testWidgets('the Search key searches at once and hides the keyboard', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      await tester.enterText(find.byType(EditableText), 'mock');

      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      expect(search.queries, <String>['mock']);
      expect(_search(tester).isFieldFocused, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);

      // The debounce doesn't search again.
      await tester.pump(const Duration(seconds: 1));
      expect(search.queries, <String>['mock']);
    });

    testWidgets('an older search finishing late never shows', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      search.gate = Completer<void>();
      await type(tester, 'mock');
      expect(search.queries, <String>['mock']);

      await type(tester, 'mix');
      expect(search.queries, <String>['mock', 'mix']);
      search.gate!.complete();
      await tester.pumpAndSettle();

      expect(_titles(tester), <String>['Mock Mix']);
      expect(_search(tester).query, 'mix');
    });

    testWidgets('waits while an input method composes', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      await tester.showKeyboard(find.byType(EditableText));

      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'mo',
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange(start: 0, end: 2),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(search.queries, isEmpty);

      // Committing the same text searches it.
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'mo',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      await tester.pump(SearchScreen.debounce);
      await tester.pumpAndSettle();
      expect(search.queries, <String>['mo']);

      // Moving the cursor doesn't search again.
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'mo',
          selection: TextSelection.collapsed(offset: 0),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(search.queries, <String>['mo']);
    });

    testWidgets('shows Loading… while searching', (WidgetTester tester) async {
      await openSearch(tester);
      search.gate = Completer<void>();

      await type(tester, 'mock');
      expect(_status(tester), ListScreen.loadingMessage);
      expect(_rows(tester), isEmpty);

      search.gate!.complete();
      await tester.pumpAndSettle();
      expect(_status(tester), isNull);
      expect(_rows(tester), isNotEmpty);
    });

    testWidgets('shows Loading… while typing waits to search', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      search.gate = Completer<void>();

      // Too short to search: nothing shows.
      await tester.enterText(find.byType(EditableText), 'm');
      await tester.pump();
      expect(_status(tester), isNull);

      // Long enough: Loading… from the first keystroke, through the
      // debounce and the search.
      await tester.enterText(find.byType(EditableText), 'mo');
      await tester.pump();
      expect(_status(tester), ListScreen.loadingMessage);
      await tester.pump(SearchScreen.debounce);
      expect(search.queries, <String>['mo']);
      expect(_status(tester), ListScreen.loadingMessage);

      search.gate!.complete();
      await tester.pumpAndSettle();
      expect(_status(tester), isNull);
      expect(_rows(tester), isNotEmpty);

      // A new query keeps the rows, with Loading… below, until it's
      // searched.
      search.gate = Completer<void>();
      await tester.enterText(find.byType(EditableText), 'mix');
      await tester.pump();
      expect(_rows(tester), isNotEmpty);
      expect(_status(tester), ListScreen.loadingMessage);

      // Shortening it below the minimum clears it.
      await tester.enterText(find.byType(EditableText), 'm');
      await tester.pump();
      expect(_status(tester), isNull);
      search.gate!.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('a query searched before shows at once from the cache', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      await type(tester, 'mock');
      await type(tester, 'mix');
      await type(tester, 'Mock ');

      expect(search.queries, <String>['mock', 'mix']);
      expect(_titles(tester), _mockRows);

      // Logging out and in again forgets it.
      await spotify.account.logOut();
      await spotify.account.logIn();
      await tester.pumpAndSettle();
      await type(tester, 'mock');
      // The field kept its text, so the new login searches it again.
      expect(search.queries, hasLength(3));
      expect(search.queries.last.toLowerCase(), 'mock');
    });
  });

  group('coming back', () {
    String fieldText(WidgetTester tester) =>
        tester.widget<EditableText>(find.byType(EditableText)).controller.text;

    testWidgets('Search opens again with the last search, keyboard down', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      showKeyboard(tester, 300);
      await type(tester, 'Mock ');
      // MENU hides the keyboard, then goes back.
      await pressMenu(tester);
      await pressMenu(tester);
      expect(_title(tester), 'Music');

      await pressCenter(tester);
      expect(_title(tester), 'Search');
      expect(fieldText(tester), 'Mock ');
      expect(_search(tester).query, 'Mock');
      expect(_search(tester).isFieldFocused, isFalse);
      expect(_search(tester).selectedIndex, 0);
      expect(_titles(tester), _mockRows);
      // From the cache: no new search.
      expect(search.queries, <String>['Mock']);

      // Tapping the field brings the keyboard back to change it.
      await tester.tap(find.byType(EditableText));
      await tester.pump();
      expect(_search(tester).isFieldFocused, isTrue);
    });

    testWidgets('text too short to search opens empty, with the keyboard', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      await type(tester, 'mock');
      await type(tester, 'm');
      await pressMenu(tester);

      await pressCenter(tester);
      expect(fieldText(tester), isEmpty);
      expect(_rows(tester), isEmpty);
      expect(_search(tester).isFieldFocused, isTrue);

      // Even if short or blank text was kept, it isn't restored.
      for (final String kept in <String>['m', '   ']) {
        await pressMenu(tester);
        spotify.searches!.lastText = kept;
        await pressCenter(tester);
        expect(fieldText(tester), isEmpty);
        expect(_search(tester).isFieldFocused, isTrue);
      }
    });

    testWidgets('only text that was searched comes back', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      await type(tester, 'mock');
      await tester.showKeyboard(find.byType(EditableText));

      // Text an input method is still composing isn't kept.
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'mix',
          selection: TextSelection.collapsed(offset: 3),
          composing: TextRange(start: 0, end: 3),
        ),
      );
      await tester.pump();
      expect(spotify.searches!.lastText, 'mock');

      // Nor is text typed but not searched yet.
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'mixer',
          selection: TextSelection.collapsed(offset: 5),
        ),
      );
      await tester.pump(SearchScreen.debounce ~/ 2);
      expect(spotify.searches!.lastText, 'mock');

      // Leaving before the search ran keeps the last one that did.
      await pressMenu(tester);
      expect(_title(tester), 'Music');
      expect(spotify.searches!.lastText, 'mock');
      await pressCenter(tester);
      expect(fieldText(tester), 'mock');
      expect(search.queries, <String>['mock']);
    });

    testWidgets('an emptied field opens empty, with the keyboard', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      await type(tester, 'mock');
      await type(tester, '');
      await pressMenu(tester);

      await pressCenter(tester);
      expect(fieldText(tester), isEmpty);
      expect(_rows(tester), isEmpty);
      expect(_search(tester).isFieldFocused, isTrue);
    });

    testWidgets('logging out forgets the last search', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      await type(tester, 'mock');
      await spotify.account.logOut();
      await spotify.account.logIn();
      await tester.pumpAndSettle();
      await pressMenu(tester);
      expect(_title(tester), 'Music');

      // The login reloaded Music, so the highlight is back at the top.
      await turnWheel(tester, _searchRow);
      await pressCenter(tester);
      expect(_title(tester), 'Search');
      expect(fieldText(tester), isEmpty);
      expect(_rows(tester), isEmpty);
    });
  });

  group('results', () {
    testWidgets('the first results of each kind, songs first, and a row for '
        'all of a kind with more', (WidgetTester tester) async {
      await openSearch(tester);

      await type(tester, 'mock');
      expect(_titles(tester), _mockRows);
      expect(_details(tester), <String>[
        'Singer',
        'Singer',
        'Singer',
        // 25 songs: one page of 10 loaded, with more to come.
        '10+',
        // The kinds share one list, so the others say what they are.
        'Album · The Mockers',
        'Artist',
        'Playlist',
        'Playlist',
      ]);
      // One request, as for the counts alone.
      expect(search.queries, <String>['mock']);
      expect(search.laterPages, isEmpty);
      expect(_rows(tester).first.selected, isTrue);

      // Kinds without results are left out.
      await type(tester, 'mix');
      expect(_titles(tester), <String>['Mock Mix']);
      expect(_details(tester), <String>['Playlist']);
    });

    testWidgets('a kind with one result more than it shows, shows it instead '
        'of a row for all of them', (WidgetTester tester) async {
      await openSearch(
        tester,
        catalog: FakeSpotifySearch(
          tracks: <SpotifyTrack>[
            for (int i = 1; i <= 4; i++) fakeTrack('Mock Song $i'),
          ],
          artists: <SpotifyArtist>[
            for (int i = 1; i <= 4; i++)
              SpotifyArtist(
                id: 'art$i',
                uri: 'spotify:artist:art$i',
                name: 'Mock Artist $i',
              ),
          ],
        ),
      );
      await type(tester, 'mock');
      expect(_titles(tester), <String>[
        'Mock Song 1',
        'Mock Song 2',
        'Mock Song 3',
        'Mock Song 4',
        'Mock Artist 1',
        'Mock Artist 2',
        'All Artists',
      ]);
      expect(_details(tester).last, '4');
    });

    testWidgets('the highlight stays on its row while results arrive', (
      WidgetTester tester,
    ) async {
      // Only every fifth song can play, so songs are topped up.
      await openSearch(
        tester,
        catalog: FakeSpotifySearch(
          tracks: <SpotifyTrack>[
            for (int i = 1; i <= 60; i++) fakeTrack('Mock Song $i'),
          ],
          albums: <SpotifyAlbum>[_album],
          skips: (Object? item) =>
              item is SpotifyTrack &&
              int.parse(item.name.split(' ').last) % 5 != 0,
        ),
      );
      search.laterGate = Completer<void>();
      await type(tester, 'mock');
      // The album waits: songs may still come before it.
      expect(_titles(tester), <String>['Mock Song 5', 'Mock Song 10']);
      expect(_status(tester), ListScreen.loadingMessage);
      await turnWheel(tester, 1);
      expect(_search(tester).selectedIndex, 1);

      search.laterGate!.complete();
      await tester.pumpAndSettle();
      expect(_titles(tester), <String>[
        'Mock Song 5',
        'Mock Song 10',
        'Mock Song 15',
        'All Songs',
        'Mock Album',
      ]);
      expect(_search(tester).selectedIndex, 1);
      expect(_rows(tester)[1].selected, isTrue);
    });

    testWidgets('a song plays on in its album, not with the other results', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      await type(tester, 'mock');
      await turnWheel(tester, 1);
      await pressCenter(tester);
      expect(_title(tester), 'Now Playing');
      expect(playback.requests, <PlayRequest>[_playsInAlbum(2)]);
    });

    testWidgets('holding the center button opens a result\'s options', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      showKeyboard(tester, 300);
      await type(tester, 'mock');
      await holdCenter(tester);
      expect(_title(tester), 'Mock Song 1');
      expect(_titles(tester).first, GetInfo.title);
      expect(playback.requests, isEmpty);
      await pressMenu(tester);
      expect(_title(tester), 'Search');
      expect(_search(tester).isFieldFocused, isFalse);

      // The row for all of the songs has none, so holding it is a press.
      await turnWheel(tester, _allSongs);
      await holdCenter(tester);
      expect(_title(tester), _mockResults);
    });

    testWidgets('the center button plays nothing while new text waits, nor '
        'right after its results replaced the rows', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      await type(tester, 'mock');

      // The rows are still those of the last search.
      await tester.enterText(find.byType(EditableText), 'mock song 2');
      await tester.pump();
      expect(_titles(tester).first, 'Mock Song 1');
      await pressCenter(tester);
      expect(_title(tester), 'Search');

      // The new ones just took their place.
      await tester.pump(SearchScreen.debounce);
      await tester.pumpAndSettle();
      expect(_titles(tester).first, 'Mock Song 2');
      await pressCenter(tester);
      expect(_title(tester), 'Search');
      expect(playback.requests, isEmpty);

      await tester.pump(SearchScreen.replacedPause);
      await pressCenter(tester);
      expect(_title(tester), 'Now Playing');
      expect(playback.requests, <PlayRequest>[_playsInAlbum(2)]);
    });

    testWidgets('results from the cache replace the rows the same way', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      await type(tester, 'mock song 2');
      await type(tester, 'mock');
      await tester.enterText(find.byType(EditableText), 'mock song 2');
      await tester.pump(SearchScreen.debounce);
      expect(search.queries, hasLength(2));
      expect(_titles(tester).first, 'Mock Song 2');
      await pressCenter(tester);
      expect(playback.requests, isEmpty);
      await tester.pump(SearchScreen.replacedPause);
      await pressCenter(tester);
      expect(playback.requests, hasLength(1));
    });

    testWidgets('more rows at the end do not hold the center button back', (
      WidgetTester tester,
    ) async {
      await openSearch(
        tester,
        catalog: FakeSpotifySearch(
          tracks: <SpotifyTrack>[
            for (int i = 1; i <= 60; i++) fakeTrack('Mock Song $i'),
          ],
          skips: (Object? item) =>
              item is SpotifyTrack &&
              int.parse(item.name.split(' ').last) % 5 != 0,
        ),
      );
      search.laterGate = Completer<void>();
      await type(tester, 'mock');
      search.laterGate!.complete();
      await tester.pumpAndSettle();
      await pressCenter(tester);
      expect(playback.requests, hasLength(1));
    });

    testWidgets('a kind that loads only on a retry comes last', (
      WidgetTester tester,
    ) async {
      // No song on the first page can play, and the next page fails.
      await openSearch(
        tester,
        catalog: FakeSpotifySearch(
          tracks: <SpotifyTrack>[
            for (int i = 1; i <= 12; i++) fakeTrack('Mock Song $i'),
          ],
          albums: <SpotifyAlbum>[_album],
          artists: <SpotifyArtist>[_mockers],
          skips: (Object? item) =>
              item is SpotifyTrack && int.parse(item.name.split(' ').last) < 11,
        ),
      );
      final Completer<void> later = search.laterGate = Completer<void>();
      await tester.enterText(find.byType(EditableText), 'mock');
      await tester.pump(SearchScreen.debounce);
      search.error = const SpotifyApiUnreachable('offline');
      later.complete();
      await tester.pumpAndSettle();
      expect(_titles(tester), <String>['Mock Album', 'The Mockers']);
      expect(_status(tester), 'offline');
      await turnWheel(tester, 1);

      search.error = null;
      now = now.add(const Duration(seconds: 3));
      await turnWheel(tester, 1);
      expect(_titles(tester), <String>[
        'Mock Album',
        'The Mockers',
        'Mock Song 11',
        'Mock Song 12',
      ]);
      expect(_search(tester).selectedIndex, 1);
      expect(_status(tester), isNull);
    });

    for (final bool largeText in <bool>[false, true]) {
      testWidgets('the songs and their row fit above the keyboard on a small '
          'phone${largeText ? ' with Large Text' : ''}', (
        WidgetTester tester,
      ) async {
        await openSearch(
          tester,
          phone: narrowPhone,
          settings: RotorSettings.inMemory()
            ..set(BoolSetting.largeText, largeText),
        );
        showKeyboard(tester, 216);
        await type(tester, 'mock');
        final Rect all = tester.getRect(find.text('All Songs'));
        expect(all.bottom, lessThanOrEqualTo(narrowPhone.size.height - 216));
      });
    }

    testWidgets('skipped results still count as more to come', (
      WidgetTester tester,
    ) async {
      // Every other song can't play, and one of the three artists can't be
      // shown: pages come back short, but Spotify has more songs.
      await openSearch(
        tester,
        catalog: FakeSpotifySearch(
          tracks: <SpotifyTrack>[
            for (int i = 1; i <= 25; i++) fakeTrack('Mock Song $i'),
          ],
          artists: <SpotifyArtist>[
            for (int i = 1; i <= 3; i++)
              SpotifyArtist(
                id: 'art$i',
                uri: 'spotify:artist:art$i',
                name: 'Mock Artist $i',
              ),
          ],
          skips: (Object? item) => switch (item) {
            SpotifyTrack(:final String name) => int.parse(
              name.split(' ').last,
            ).isOdd,
            SpotifyArtist(:final String name) => name.endsWith('2'),
            _ => false,
          },
        ),
      );

      await type(tester, 'mock');

      expect(_titles(tester), <String>[
        'Mock Song 2',
        'Mock Song 4',
        'Mock Song 6',
        'All Songs',
        'Mock Artist 1',
        'Mock Artist 3',
      ]);
      // A full page of songs, topped up from the next page, with more to
      // come; the artists are all in.
      expect(_details(tester)[3], '10+');
      expect(search.laterPages, <String, int>{'track': 1});

      // All Songs keeps paging past the short pages to the last song.
      await turnWheel(tester, 3);
      await pressCenter(tester);
      await turnWheel(tester, 20);
      expect(
        tester.state<ListScreenState>(find.byType(ListScreen)).selectedIndex,
        11,
      );
      expect(_titles(tester).last, 'Mock Song 24');
      await pressMenu(tester);
      expect(_details(tester)[3], '12');
      expect(_titles(tester), hasLength(6));
    });

    testWidgets('a kind being topped up shows no count until it is', (
      WidgetTester tester,
    ) async {
      // Only every fifth song can play.
      await openSearch(
        tester,
        catalog: FakeSpotifySearch(
          tracks: <SpotifyTrack>[
            for (int i = 1; i <= 60; i++) fakeTrack('Mock Song $i'),
          ],
          skips: (Object? item) =>
              item is SpotifyTrack &&
              int.parse(item.name.split(' ').last) % 5 != 0,
        ),
      );
      search.laterGate = Completer<void>();

      await type(tester, 'mock');

      // The first page had 2 songs: no "2+", and the screen says it's
      // loading.
      expect(_titles(tester), <String>['Mock Song 5', 'Mock Song 10']);
      expect(_status(tester), ListScreen.loadingMessage);

      search.laterGate!.complete();
      await tester.pumpAndSettle();

      // Three more pages, at most, topped it up to 8, with more to come.
      expect(search.laterPages, <String, int>{'track': 3});
      expect(_titles(tester).last, 'All Songs');
      expect(_details(tester).last, '8+');
      expect(_status(tester), isNull);
    });

    testWidgets('no results says so', (WidgetTester tester) async {
      await openSearch(tester);

      await type(tester, 'nothing like it');

      expect(_rows(tester), isEmpty);
      expect(_status(tester), SearchScreen.noResultsMessage);
    });

    testWidgets('All Songs lists every match, a page at a time', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      await type(tester, 'mock');

      await turnWheel(tester, _allSongs);
      await pressCenter(tester);
      expect(_title(tester), _mockResults);
      // The screen asks for a screenful past the highlight: 2 more pages.
      expect(search.laterPages['track'], 2);
      expect(_titles(tester).first, 'Mock Song 1');
      expect(_rows(tester).first.item.detail, 'Singer');

      await turnWheel(tester, 30);
      expect(
        tester.state<ListScreenState>(find.byType(ListScreen)).selectedIndex,
        24,
      );
      expect(search.laterPages['track'], 2);
      // The search screen now counts them all.
      await pressMenu(tester);
      expect(_title(tester), 'Search');
      expect(_details(tester)[_allSongs], '25');
      expect(_titles(tester), _mockRows);
      expect(_search(tester).selectedIndex, _allSongs);
      // No new search.
      expect(search.queries, <String>['mock']);

      // Selecting a song plays it as from the search screen, and opens Now
      // Playing.
      await pressCenter(tester);
      await pressCenter(tester);
      expect(_title(tester), 'Now Playing');
      expect(playback.requests, <PlayRequest>[_playsInAlbum(1)]);
    });

    testWidgets('an album opens its songs', (WidgetTester tester) async {
      await openSearch(tester);
      await type(tester, 'mock');
      await turnWheel(tester, _mockRows.indexOf('Mock Album'));
      await pressCenter(tester);
      expect(_title(tester), 'Mock Album');
      expect(_titles(tester), <String>['Album Track']);
    });

    testWidgets('an artist opens their albums', (WidgetTester tester) async {
      await openSearch(tester);
      await type(tester, 'mock');
      await turnWheel(tester, _mockRows.indexOf('The Mockers'));
      await pressCenter(tester);
      expect(_title(tester), 'The Mockers');
      await turnWheel(tester, 2);
      await pressCenter(tester);
      expect(_titles(tester), <String>['Mock Album']);
    });

    testWidgets('playlists open as they do in Playlists', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      await type(tester, 'mock');
      await turnWheel(tester, _mockRows.indexOf('Mock Mix'));
      await pressCenter(tester);
      expect(_titles(tester), <String>['Mix Track']);

      // A playlist Spotify won't share plays as a whole and opens Now
      // Playing.
      await pressMenu(tester);
      await turnWheel(tester, 1);
      await pressCenter(tester);
      expect(_title(tester), 'Now Playing');
      expect(playback.requests, <PlayRequest>[
        const PlayRequest.context('spotify:playlist:followed'),
      ]);
      expect(library.calls['playlistTracks'], 1);
    });
  });

  group('errors', () {
    testWidgets('show their message, and a later turn retries', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      search.error = const SpotifyApiUnreachable('Could not reach Spotify.');

      await type(tester, 'mock');
      expect(_status(tester), 'Could not reach Spotify.');
      expect(search.queries, hasLength(1));

      // Within the retry gap, a turn is ignored.
      await turnWheel(tester, 1);
      expect(search.queries, hasLength(1));
      expect(haptics.ticks, _searchRow);

      search.error = null;
      now = now.add(const Duration(seconds: 3));
      await turnWheel(tester, 1);
      expect(search.queries, hasLength(2));
      expect(_status(tester), isNull);
      expect(_titles(tester), _mockRows);
    });

    testWidgets('a turn while new text waits to be searched retries nothing', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      search.error = const SpotifyApiUnreachable('Could not reach Spotify.');
      await type(tester, 'mock');
      expect(search.queries, <String>['mock']);
      search.error = null;
      now = now.add(const Duration(seconds: 3));

      await tester.enterText(find.byType(EditableText), 'mix');
      await tester.pump();
      expect(_status(tester), ListScreen.loadingMessage);
      await turnWheel(tester, 1);
      expect(search.queries, <String>['mock']);

      // The new text is searched once the typing pauses.
      await tester.pump(SearchScreen.debounce);
      await tester.pumpAndSettle();
      expect(search.queries, <String>['mock', 'mix']);
    });

    testWidgets('a lost login shows the login row', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      search.error = const SpotifyApiUnauthorized();
      auth.loggedIn = false;

      await type(tester, 'mock');

      expect(_titles(tester), <String>[SpotifyMenus.logInTitle]);
      expect(find.byKey(SearchScreen.fieldKey), findsNothing);
    });
  });

  testWidgets('the center button retries a failed search', (
    WidgetTester tester,
  ) async {
    await openSearch(tester);
    search.error = const SpotifyApiUnreachable('Could not reach Spotify.');
    await type(tester, 'mock');
    expect(_status(tester), 'Could not reach Spotify.');
    expect(find.text(ListScreen.retryHint), findsOneWidget);

    search.error = null;
    now = now.add(const Duration(seconds: 3));
    // New text waiting to be searched isn't replaced by a retry.
    await tester.enterText(find.byType(EditableText), 'mocks');
    await tester.pump();
    expect(find.text(ListScreen.retryHint), findsNothing);
    await tester.enterText(find.byType(EditableText), 'mock');
    await tester.pump(SearchScreen.debounce);
    await tester.pumpAndSettle();

    await pressCenter(tester);
    expect(search.queries, <String>['mock', 'mock']);
    expect(find.text(ListScreen.retryHint), findsNothing);
    expect(_titles(tester), _mockRows);
  });

  testWidgets('the Search key retries the same search after an error', (
    WidgetTester tester,
  ) async {
    await openSearch(tester);
    search.error = const SpotifyApiUnreachable('Could not reach Spotify.');
    await type(tester, 'mock');
    expect(_status(tester), 'Could not reach Spotify.');

    search.error = null;
    now = now.add(const Duration(seconds: 3));
    await tester.showKeyboard(find.byType(EditableText));
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(search.queries, <String>['mock', 'mock']);
    expect(_status(tester), isNull);
    expect(_titles(tester), _mockRows);
  });

  group('screen readers', () {
    testWidgets('the field is labeled, once', (WidgetTester tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await openSearch(tester);

      final Object field = tester.getSemantics(find.byType(EditableText));
      expect(
        field,
        isSemantics(
          label: SearchScreen.placeholder,
          isTextField: true,
          isFocused: true,
          hasTapAction: true,
        ),
      );
      // The tap, the label and the field are one node.
      expect(
        tester.getSemantics(find.byKey(SearchScreen.fieldKey)),
        same(field),
      );
      // The placeholder isn't read on its own.
      expect(
        find.ancestor(
          of: _placeholder,
          matching: find.byType(ExcludeSemantics),
        ),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('the wheel reads the rows with their details', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      await type(tester, 'mock');
      await turnWheel(tester, _mockRows.indexOf('Mock Album'));

      final WheelSemanticsValue? value = WheelRouter.maybeOf(
        tester.element(find.byType(SearchScreen)),
      )?.semanticsValue;
      expect(value?.value, 'Mock Album, Album · The Mockers');
      expect(value?.decreased, 'All Songs, 10+');
      expect(value?.increased, 'The Mockers, Artist');
    });
  });

  group('wheel and keyboard', () {
    testWidgets('turning moves the highlight and hides the keyboard', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      await type(tester, 'mock');
      final int ticks = haptics.ticks;
      expect(_search(tester).isFieldFocused, isTrue);

      await turnWheel(tester, 2);

      expect(_search(tester).selectedIndex, 2);
      expect(haptics.ticks, ticks + 2);
      expect(_search(tester).isFieldFocused, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);

      // No tick past the ends.
      await turnWheel(tester, 9);
      expect(_search(tester).selectedIndex, _mockRows.length - 1);
      expect(haptics.ticks, ticks + _mockRows.length - 1);

      // Tapping the field brings the keyboard back, keeping the results.
      await tester.tap(find.byKey(SearchScreen.fieldKey));
      await tester.pumpAndSettle();
      expect(_search(tester).isFieldFocused, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(_search(tester).selectedIndex, _mockRows.length - 1);

      // A new query starts at the top.
      await type(tester, 'mock song');
      expect(_search(tester).selectedIndex, 0);
      expect(_titles(tester), _mockRows.take(4));
    });

    testWidgets('holding MENU leaves for the main menu with the keyboard '
        'up', (WidgetTester tester) async {
      await openSearch(tester);
      showKeyboard(tester, 300);
      expect(_search(tester).isFieldFocused, isTrue);

      await holdMenu(tester);

      expect(_title(tester), 'Rotor');
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('the center button opens a row with the keyboard up', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      showKeyboard(tester, 300);
      await type(tester, 'mock');
      expect(_search(tester).isFieldFocused, isTrue);

      await pressCenter(tester);

      expect(_title(tester), 'Now Playing');
      await pressMenu(tester);
      expect(_title(tester), 'Search');
      expect(_search(tester).isFieldFocused, isFalse);
      expect(_titles(tester), _mockRows);
    });

    testWidgets('MENU hides the keyboard first, then goes back', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      showKeyboard(tester, 300);
      await type(tester, 'mock');

      await pressMenu(tester);
      expect(_title(tester), 'Search');
      expect(_search(tester).isFieldFocused, isFalse);

      await pressMenu(tester);
      expect(_title(tester), 'Music');
    });

    testWidgets('the back gesture does the same as MENU', (
      WidgetTester tester,
    ) async {
      await openSearch(tester);
      showKeyboard(tester, 300);
      await tester.pump();

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_title(tester), 'Search');
      expect(_search(tester).isFieldFocused, isFalse);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_title(tester), 'Music');
    });

    testWidgets('without the on-screen keyboard, MENU goes straight back', (
      WidgetTester tester,
    ) async {
      // Focused, but with a hardware keyboard: nothing to hide.
      await openSearch(tester);
      expect(_search(tester).isFieldFocused, isTrue);

      await pressMenu(tester);
      expect(_title(tester), 'Music');
    });

    testWidgets('the keyboard never covers the rows', (
      WidgetTester tester,
    ) async {
      await openSearch(tester, phone: smallPhone);
      final Rect rows = tester.getRect(find.byKey(SearchScreen.rowsKey));
      final double rowHeight = RotorTheme.classic.listRowHeight;
      // A keyboard whose top is 3 rows and 5 points below the rows' top.
      final double keyboardTop = rows.top + 3 * rowHeight + 5;
      showKeyboard(tester, smallPhone.size.height - keyboardTop);
      await type(tester, 'mock');

      final Rect shown = tester.getRect(find.byKey(SearchScreen.rowsKey));
      expect(shown.bottom, lessThanOrEqualTo(keyboardTop));
      expect(shown.height, 3 * rowHeight);
      // The highlight scrolls within the rows above the keyboard.
      await turnWheel(tester, 3);
      final Rect last = tester.getRect(
        find.byWidgetPredicate((Widget w) => w is ListRow && w.selected),
      );
      expect(last.bottom, lessThanOrEqualTo(keyboardTop));
      expect(_search(tester).selectedIndex, 3);
    });
  });

  group('golden', () {
    useThresholdGoldenComparator();

    testWidgets(
      'Classic search results on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await openSearch(tester, devicePixelRatio: 2);
        await type(tester, 'mock');
        await turnWheel(tester, 1);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/search_results_iphone_17_pro_402x874.png'),
        );
      },
    );

    testWidgets(
      'Classic search songs on a small phone',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await openSearch(tester, phone: smallPhone, devicePixelRatio: 2);
        await type(tester, 'mock');
        await turnWheel(tester, _allSongs);
        await pressCenter(tester);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/search_songs_small_375x667.png'),
        );
      },
    );
  });
}
