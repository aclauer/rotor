import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_options.dart';
import 'package:rotor/src/library/shuffle_list.dart';
import 'package:rotor/src/library/smart_playlists.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/playback_message.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/hold_hint.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar)).title;

int _selected(WidgetTester tester) =>
    tester.state<ListScreenState>(find.byType(ListScreen).last).selectedIndex;

List<String> _titles(WidgetTester tester) => tester
    .widgetList<ListRow>(find.byType(ListRow))
    .map((ListRow row) => row.item.title)
    .toList();

final SpotifyArtist _artist = SpotifyArtist(
  id: 'art1',
  uri: 'spotify:artist:art1',
  name: 'The Fakes',
);

SpotifyAlbum _album(String id, String name, {int? songs}) => SpotifyAlbum(
  id: id,
  uri: 'spotify:album:$id',
  name: name,
  artists: <SpotifyArtist>[_artist],
  totalTracks: songs,
);

SpotifyPlaylist _playlist(
  String id,
  String name, {
  String owner = 'me',
  int? songs,
}) => SpotifyPlaylist(
  totalItems: songs,
  id: id,
  uri: 'spotify:playlist:$id',
  name: name,
  ownerId: owner,
);

List<SpotifyTrack> _songs(int count) => <SpotifyTrack>[
  for (int i = 1; i <= count; i++) fakeTrack('Song $i', artist: 'The Fakes'),
];

FakeSpotifyLibrary _library({int pageSize = 50}) => FakeSpotifyLibrary(
  pageSize: pageSize,
  savedAlbumList: <SpotifyAlbum>[
    _album('three', 'Three Songs'),
    _album('one', 'One Song', songs: 1),
    _album('none', 'No Song'),
  ],
  albumTrackLists: <String, List<SpotifyTrack>>{
    'three': _songs(3),
    'one': _songs(1),
    'none': const <SpotifyTrack>[],
  },
  artistList: <SpotifyArtist>[_artist],
  artistAlbumLists: <String, List<SpotifyAlbum>>{
    'art1': <SpotifyAlbum>[_album('unsaved', 'Unsaved', songs: 9)],
  },
  playlistList: <SpotifyPlaylist>[
    _playlist('mine', 'Mine'),
    _playlist('theirs', 'Theirs', owner: 'someone'),
    _playlist('short', 'Short', songs: 1),
    // It has more songs than when the playlists loaded.
    _playlist('grown', 'Grown', songs: 1),
    _playlist('empty', 'Their Empty', owner: 'someone', songs: 0),
  ],
  playlistItems: <String, List<SpotifyTrack>>{
    'mine': _songs(3),
    'grown': _songs(3),
  },
  showList: <SpotifyShow>[
    SpotifyShow(id: 'show', uri: 'spotify:show:show', name: 'A Show'),
  ],
  showEpisodeLists: <String, List<SpotifyTrack>>{'show': _songs(2)},
);

/// A [ListSource] that shows what it's told to.
class _Rows extends ValueNotifier<ListRows> implements ListSource {
  _Rows(super.value);

  int requested = 0;

  @override
  void request(int count) => requested = count;
}

const List<ListItem> _two = <ListItem>[
  ListItem(title: 'One'),
  ListItem(title: 'Two'),
];

void main() {
  late FakePlayback playback;
  late FakeSpotifyLibrary library;
  late RotorSpotify spotify;
  DateTime now = DateTime(2026, 12, 31, 9);

  Future<void> start(
    WidgetTester tester, {
    FakeSpotifyLibrary? from,
    double devicePixelRatio = 3,
    RotorSettings? settings,
  }) async {
    usePhone(tester, iPhone17Pro, devicePixelRatio: devicePixelRatio);
    playback = FakePlayback();
    library = from ?? _library();
    spotify = fakeSpotify(library: library, clock: () => now);
    await tester.pumpWidget(
      RotorApp(
        haptics: FakeHaptics(),
        playback: playback,
        settings: settings,
        spotify: spotify,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> highlight(WidgetTester tester, String row) =>
      turnWheel(tester, _titles(tester).indexOf(row) - _selected(tester));

  /// Opens each of [path] in turn, from the main menu.
  Future<void> go(WidgetTester tester, List<String> path) async {
    for (final String row in path) {
      await highlight(tester, row);
      await pressCenter(tester);
    }
  }

  /// Lets Now Playing stop waiting for the start.
  Future<void> finish(WidgetTester tester) =>
      tester.pump(NowPlayingScreen.startWait);

  const Map<String, (List<String>, String)> kinds =
      <String, (List<String>, String)>{
        'an artist': (
          <String>['Music', 'Artists', 'The Fakes'],
          'spotify:artist:art1',
        ),
        'a playlist': (
          <String>['Music', 'Playlists', 'Mine'],
          'spotify:playlist:mine',
        ),
        'an album': (
          <String>['Music', 'Albums', 'Three Songs'],
          'spotify:album:three',
        ),
      };

  for (final MapEntry<String, (List<String>, String)>(
        key: kind,
        value: (List<String> path, String uri),
      )
      in kinds.entries) {
    testWidgets('the first row of $kind shuffles it', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await go(tester, path);
      expect(_titles(tester).first, ShuffleList.title);
      expect(find.byKey(ListRow.playMarkerKey), findsOneWidget);

      await highlight(tester, ShuffleList.title);
      await pressCenter(tester);
      expect(playback.requests, <PlayRequest>[PlayRequest.shuffle(uri)]);
      expect(_title(tester), 'Now Playing');

      await finish(tester);
      await pressMenu(tester);
      expect(_title(tester), path.last);
      expect(_selected(tester), 0);
    });
  }

  for (final (List<String> path, String uri) in <(List<String>, String)>[
    kinds['an artist']!,
    kinds['an album']!,
  ]) {
    testWidgets('holding ${path.last} offers to shuffle it', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await go(tester, path.sublist(0, 2));
      await highlight(tester, path.last);
      await holdCenter(tester);
      expect(_titles(tester).take(2), <String>[
        GetInfo.title,
        ShuffleList.title,
      ]);
      // A press right after the hold plays nothing.
      expect(_selected(tester), 0);

      await go(tester, <String>[ShuffleList.title]);
      expect(playback.requests, <PlayRequest>[PlayRequest.shuffle(uri)]);
      expect(_title(tester), 'Now Playing');

      // Back to the list, past the options.
      await finish(tester);
      await pressMenu(tester);
      expect(_title(tester), path[1]);
    });
  }

  for (final (String name, String uri) in <(String, String)>[
    ('Mine', 'spotify:playlist:mine'),
    // Spotify won't share its songs.
    ('Theirs', 'spotify:playlist:theirs'),
  ]) {
    testWidgets('holding the playlist $name offers only to shuffle it', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await go(tester, <String>['Music', 'Playlists']);
      await highlight(tester, name);
      await holdCenter(tester);
      expect(_title(tester), name);
      expect(_titles(tester), <String>[ShuffleList.title]);
      // The hold itself plays nothing, and nothing of it loads.
      expect(playback.requests, isEmpty);
      expect(library.calls['isInLibrary'], isNull);
      expect(library.calls['playlistTracks'], isNull);

      await pressCenter(tester);
      expect(playback.requests, <PlayRequest>[PlayRequest.shuffle(uri)]);
      expect(_title(tester), 'Now Playing');

      await finish(tester);
      await pressMenu(tester);
      expect(_title(tester), 'Playlists');
      expect(_titles(tester)[_selected(tester)], name);
    });
  }

  testWidgets('holding a playlist known to have one song opens it', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await go(tester, <String>['Music', 'Playlists']);
    await highlight(tester, 'Short');
    await holdCenter(tester);
    expect(_title(tester), 'Short');
    expect(_titles(tester), isNot(contains(ShuffleList.title)));
  });

  testWidgets('holding a playlist that is not shared and known to be empty is '
      'a press', (WidgetTester tester) async {
    await start(tester);
    await go(tester, <String>['Music', 'Playlists']);
    await highlight(tester, 'Their Empty');
    await holdCenter(tester);
    expect(playback.requests, <PlayRequest>[
      const PlayRequest.context('spotify:playlist:empty'),
    ]);
    await finish(tester);
  });

  testWidgets('logging out with a playlist\'s options open says so', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await go(tester, <String>['Music', 'Playlists']);
    await highlight(tester, 'Mine');
    await holdCenter(tester);
    await spotify.account.logOut();
    await tester.pumpAndSettle();

    expect(_title(tester), 'Mine');
    expect(_titles(tester), isEmpty);
    expect(find.text(const SpotifyNotLoggedIn().message), findsOneWidget);
    await pressCenter(tester);
    expect(playback.requests, isEmpty);
  });

  testWidgets('holding a smart playlist opens it, as a press does', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await go(tester, <String>['Music', 'Playlists']);
    await holdCenter(tester);
    expect(_title(tester), SmartPlaylists.recentlyAddedTitle);
    expect(_titles(tester), isEmpty);
  });

  for (final (List<String> path, String uri) in <(List<String>, String)>[
    kinds['an artist']!,
    kinds['an album']!,
    kinds['a playlist']!,
  ]) {
    testWidgets('holding Shuffle on ${path.last} opens its options, as the '
        'hint says', (WidgetTester tester) async {
      await start(tester, settings: RotorSettings.inMemory());
      await go(tester, path);
      await highlight(tester, ShuffleList.title);
      await tester.pump(HoldHint.rest);
      expect(find.text(HoldHint.text), findsOneWidget);

      await holdCenter(tester);
      expect(_title(tester), path.last);
      expect(_titles(tester).take(2), <String>[
        if (uri != 'spotify:playlist:mine') GetInfo.title,
        ShuffleList.title,
      ]);
      expect(playback.requests, isEmpty);

      // On the options' own row, too, a hold starts nothing.
      await highlight(tester, ShuffleList.title);
      await holdCenter(tester);
      expect(playback.requests, isEmpty);

      await pressCenter(tester);
      expect(playback.requests, <PlayRequest>[PlayRequest.shuffle(uri)]);
      await finish(tester);
      await pressMenu(tester);
      expect(_titles(tester).first, ShuffleList.title);
    });
  }

  testWidgets('holding Shuffle does nothing where there are no options', (
    WidgetTester tester,
  ) async {
    await start(tester, settings: RotorSettings.inMemory());
    await go(tester, <String>['Music', 'Playlists', 'Grown']);
    await highlight(tester, ShuffleList.title);
    await tester.pump(HoldHint.rest);
    expect(find.text(HoldHint.text), findsNothing);

    await holdCenter(tester);
    expect(_title(tester), 'Grown');
    expect(_titles(tester).first, ShuffleList.title);
    expect(playback.requests, isEmpty);
    // A press still shuffles.
    await pressCenter(tester);
    expect(playback.requests, hasLength(1));
    await finish(tester);
  });

  testWidgets('a failure stays on the options and shows the error', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await go(tester, <String>['Music', 'Artists']);
    await holdCenter(tester);
    playback.error = const PremiumRequired();
    await go(tester, <String>[ShuffleList.title]);

    expect(_title(tester), 'The Fakes');
    expect(find.text('Playing needs Spotify Premium.'), findsOneWidget);
    await tester.pump(PlaybackMessage.defaultDuration);
  });

  testWidgets('a failure stays on the list and shows the error', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await go(tester, kinds['an album']!.$1);
    await highlight(tester, ShuffleList.title);
    playback.error = const PlayRefused();
    await pressCenter(tester);

    expect(_title(tester), 'Three Songs');
    expect(_selected(tester), 0);
    expect(find.text(const PlayRefused().message), findsOneWidget);
    await tester.pump(PlaybackMessage.defaultDuration);
  });

  testWidgets('logging out takes the row off an open list', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await go(tester, kinds['an artist']!.$1);
    await highlight(tester, SpotifyMenus.allSongsTitle);
    await spotify.account.logOut();
    await tester.pumpAndSettle();

    expect(_title(tester), 'The Fakes');
    expect(_titles(tester).first, SpotifyMenus.albumsInLibraryTitle);
    expect(_selected(tester), 0);
  });

  testWidgets('narrow phone with Large Text: the row shows whole, and a '
      'screen reader hears that it plays', (WidgetTester tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await start(
      tester,
      settings: RotorSettings.inMemory()..set(BoolSetting.largeText, true),
    );
    usePhone(tester, narrowPhone);
    await tester.pumpAndSettle();
    await go(tester, kinds['an album']!.$1);
    await highlight(tester, ShuffleList.title);

    expect(tester.takeException(), isNull);
    final RenderParagraph drawn = tester.renderObject(
      find.descendant(
        of: find.text(ShuffleList.title),
        matching: find.byType(RichText),
      ),
    );
    expect(drawn.didExceedMaxLines, isFalse);
    final Rect row = tester.getRect(find.byType(ListRow).first);
    final Rect marker = tester.getRect(find.byKey(ListRow.playMarkerKey));
    expect(marker.right, lessThanOrEqualTo(row.right));
    expect(marker.height, lessThanOrEqualTo(row.height));
    expect(
      tester.widget<ClickWheel>(find.byType(ClickWheel)).semanticsValue,
      const WheelSemanticsValue(
        '${ShuffleList.title}, ${ListItem.playsHint}',
        increased: 'Song 1',
      ),
    );
    semantics.dispose();
  });

  testWidgets('a second press while it starts doesn\'t start it again', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await go(tester, kinds['an album']!.$1);
    await highlight(tester, ShuffleList.title);
    playback.playGate = Completer<void>();
    await pressCenter(tester);
    await pressCenter(tester);
    expect(playback.requests, hasLength(1));
    expect(_title(tester), 'Three Songs');

    playback.playGate!.complete();
    await tester.pumpAndSettle();
    expect(_title(tester), 'Now Playing');
    await finish(tester);
    await pressMenu(tester);
    // It opened once, and can start again afterwards.
    expect(_title(tester), 'Three Songs');
    await pressCenter(tester);
    expect(playback.requests, hasLength(2));
    await finish(tester);
  });

  testWidgets('something chosen in between lets it start again', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await go(tester, kinds['an album']!.$1);
    await highlight(tester, ShuffleList.title);
    playback.playGate = Completer<void>();
    await pressCenter(tester);
    await go(tester, <String>['Song 2', ShuffleList.title]);
    expect(playback.requests, hasLength(3));
    expect(playback.requests.last, isA<PlayShuffled>());
    playback.playGate!.complete();
    await tester.pumpAndSettle();
    await finish(tester);
  });

  group('beside a change to the library', () {
    /// Opens the options of the album, which isn't saved, from its artist.
    Future<void> openOptions(WidgetTester tester) async {
      await start(tester);
      await go(tester, <String>[
        ...kinds['an artist']!.$1,
        SpotifyMenus.allAlbumsTitle,
      ]);
      await highlight(tester, 'Unsaved');
      await holdCenter(tester);
      expect(_titles(tester), <String>[
        GetInfo.title,
        ShuffleList.title,
        LibraryOptions.addTitle,
      ]);
    }

    testWidgets('it does nothing, and a failed change says so', (
      WidgetTester tester,
    ) async {
      await openOptions(tester);
      final Completer<void> gate = library.gate = Completer<void>();
      library.errors['addToLibrary'] = const SpotifyApiFailed(500);
      await go(tester, <String>[LibraryOptions.addTitle, ShuffleList.title]);
      expect(playback.requests, isEmpty);

      gate.complete();
      await tester.pumpAndSettle();
      expect(_title(tester), 'Unsaved');
      expect(find.byKey(ListScreen.statusKey), findsOneWidget);

      await go(tester, <String>[ShuffleList.title]);
      expect(_title(tester), 'Now Playing');
      await finish(tester);
    });

    testWidgets('no change starts while it starts', (
      WidgetTester tester,
    ) async {
      await openOptions(tester);
      playback.playGate = Completer<void>();
      await go(tester, <String>[ShuffleList.title, LibraryOptions.addTitle]);
      expect(library.libraryChanges, isEmpty);

      playback.playGate!.complete();
      await tester.pumpAndSettle();
      expect(_title(tester), 'Now Playing');
      await finish(tester);
    });
  });

  testWidgets('an album known to have one song doesn\'t offer it', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await go(tester, <String>['Music', 'Albums']);
    await highlight(tester, 'One Song');
    await holdCenter(tester);
    expect(_titles(tester), <String>[
      GetInfo.title,
      LibraryOptions.removeTitle,
    ]);
  });

  for (final String kind in <String>['a playlist', 'an album']) {
    testWidgets('each song of $kind plays from its own place', (
      WidgetTester tester,
    ) async {
      final (List<String> path, String uri) = kinds[kind]!;
      await start(tester);
      await go(tester, path);
      for (int i = 0; i < 3; i++) {
        final String song = 'Song ${i + 1}';
        await go(tester, <String>[song]);
        expect(
          playback.requests.last,
          PlayRequest.inContext(
            contextUri: uri,
            trackUri: 'spotify:track:$song',
            index: i,
            trackName: song,
          ),
        );
        await pressMenu(tester);
        // The row it was opened from.
        expect(_selected(tester), i + 1);
      }
    });
  }

  group('the highlight starts', () {
    for (final String kind in <String>['a playlist', 'an album']) {
      testWidgets('on the first song of $kind, so a press plays it in order, '
          'with Shuffle in view above', (WidgetTester tester) async {
        final (List<String> path, String uri) = kinds[kind]!;
        await start(tester);
        await go(tester, path);
        expect(_titles(tester), <String>[
          ShuffleList.title,
          'Song 1',
          'Song 2',
          'Song 3',
        ]);
        expect(_selected(tester), 1);
        expect(
          tester.getRect(find.byType(ListRow).first).top,
          greaterThanOrEqualTo(tester.getRect(find.byType(TitleBar)).bottom),
        );

        await pressCenter(tester);
        expect(playback.requests, <PlayRequest>[
          PlayRequest.inContext(
            contextUri: uri,
            trackUri: 'spotify:track:Song 1',
            index: 0,
            trackName: 'Song 1',
          ),
        ]);
        await finish(tester);
      });
    }

    testWidgets('on Shuffle for an artist, whose other rows play nothing', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await go(tester, kinds['an artist']!.$1);
      expect(_selected(tester), 0);
    });

    testWidgets('on the first song once it loads, also after an error', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await go(tester, <String>['Music', 'Playlists']);
      await highlight(tester, 'Mine');
      library.gate = Completer<void>();
      library.errors['playlistTracks'] = const SpotifyApiFailed(500);
      await pressCenter(tester);
      // The wheel moves nothing while there are no rows.
      await turnWheel(tester, 2);
      library.gate!.complete();
      await tester.pumpAndSettle();
      expect(_titles(tester), isEmpty);

      library.errors.clear();
      now = now.add(const Duration(seconds: 2));
      await pressCenter(tester);
      expect(_titles(tester), hasLength(4));
      expect(_selected(tester), 1);
    });

    testWidgets(
      'once: pages that come later leave it where the user moved it',
      (WidgetTester tester) async {
        await start(
          tester,
          from: FakeSpotifyLibrary(
            pageSize: 30,
            savedAlbumList: <SpotifyAlbum>[_album('long', 'Long')],
            albumTrackLists: <String, List<SpotifyTrack>>{'long': _songs(90)},
          ),
        );
        await go(tester, <String>['Music', 'Albums', 'Long']);
        expect(_selected(tester), 1);
        for (final (int steps, int at) in <(int, int)>[(-1, 0), (14, 14)]) {
          final Completer<void> gate = library.gate = Completer<void>();
          final int loaded = library.pagesLoaded['albumTracks']!;
          await turnWheel(tester, steps);
          expect(_selected(tester), at);
          gate.complete();
          library.gate = null;
          await tester.pumpAndSettle();
          expect(_selected(tester), at);
          if (steps > 0) {
            expect(library.pagesLoaded['albumTracks'], greaterThan(loaded));
          }
        }
      },
    );

    testWidgets('over when a logout takes Shuffle off', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await go(tester, kinds['an album']!.$1);
      await highlight(tester, 'Song 3');
      await spotify.account.logOut();
      await tester.pumpAndSettle();
      expect(_titles(tester), isNot(contains(ShuffleList.title)));
      expect(_selected(tester), 0);
    });
  });

  testWidgets('one song, no song and podcasts have no Shuffle', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await go(tester, <String>['Music', 'Albums', 'One Song']);
    expect(_titles(tester), <String>['Song 1']);
    await pressMenu(tester);
    await go(tester, <String>['No Song']);
    expect(_titles(tester), isEmpty);
    await pressMenu(tester);
    await pressMenu(tester);
    await pressMenu(tester);
    await go(tester, <String>['Podcasts', 'A Show']);
    expect(_titles(tester), <String>['Song 1', 'Song 2']);
  });

  testWidgets('a list that loads or fails has no Shuffle until it has songs', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await go(tester, <String>['Music', 'Playlists']);
    await highlight(tester, 'Mine');
    library.gate = Completer<void>();
    library.errors['playlistTracks'] = const SpotifyApiFailed(500);
    await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
    await tester.pumpAndSettle();
    expect(_title(tester), 'Mine');
    expect(_titles(tester), isEmpty);

    library.gate!.complete();
    library.gate = null;
    await tester.pumpAndSettle();
    expect(_titles(tester), isEmpty);

    // The center button tries again rather than play.
    library.errors.clear();
    now = now.add(const Duration(seconds: 2));
    await pressCenter(tester);
    expect(playback.requests, isEmpty);
    await tester.pumpAndSettle();
    expect(_titles(tester), hasLength(4));
  });

  testWidgets('holding while a list loads never presses the row that comes '
      'in', (WidgetTester tester) async {
    await start(tester);
    await go(tester, <String>['Music', 'Playlists']);
    await highlight(tester, 'Mine');
    library.gate = Completer<void>();
    await pressCenter(tester);
    expect(_titles(tester), isEmpty);

    final TestGesture finger = await tester.startGesture(
      tester.getCenter(find.byType(ClickWheel)),
    );
    await tester.pump(ClickWheel.defaultHoldDuration);
    library.gate!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_titles(tester).first, ShuffleList.title);
    await finger.up();
    await tester.pumpAndSettle();

    expect(_title(tester), 'Mine');
    expect(playback.requests, isEmpty);
    // The next press counts.
    await pressCenter(tester);
    expect(playback.requests, hasLength(1));
    await finish(tester);
  });

  testWidgets('a slow press after an error still tries again', (
    WidgetTester tester,
  ) async {
    await start(tester);
    library.errors['playlistTracks'] = const SpotifyApiFailed(500);
    await go(tester, <String>['Music', 'Playlists', 'Mine']);
    expect(find.text(ListScreen.retryHint), findsOneWidget);

    library.errors.clear();
    now = now.add(const Duration(seconds: 2));
    await holdCenter(tester);
    expect(_titles(tester).first, ShuffleList.title);
    expect(playback.requests, isEmpty);
  });

  testWidgets('a playlist whose songs Spotify refuses has no Shuffle', (
    WidgetTester tester,
  ) async {
    await start(tester);
    library.errors['playlistTracks'] = const SpotifyPlaylistNotReadable();
    await go(tester, <String>['Music', 'Playlists', 'Mine']);
    expect(_titles(tester), isEmpty);
  });

  testWidgets('a long list keeps the highlight as pages load', (
    WidgetTester tester,
  ) async {
    await start(
      tester,
      from: FakeSpotifyLibrary(
        pageSize: 10,
        savedAlbumList: <SpotifyAlbum>[_album('long', 'Long')],
        albumTrackLists: <String, List<SpotifyTrack>>{'long': _songs(60)},
      ),
    );
    await go(tester, <String>['Music', 'Albums', 'Long']);
    for (int i = 0; i < 25; i++) {
      await turnWheel(tester, 1);
    }
    final int at = _selected(tester);
    expect(at, greaterThanOrEqualTo(25));
    await pressCenter(tester);
    final PlayInContext request = playback.requests.single as PlayInContext;
    expect(request.index, at - 1);
    expect(request.trackName, 'Song $at');
  });

  for (final (String name, List<String> path, bool holds)
      in <(String, List<String>, bool)>[
        ('artist', kinds['an artist']!.$1, false),
        ('playlist', kinds['a playlist']!.$1, false),
        ('album', kinds['an album']!.$1, false),
        ('album_options', kinds['an album']!.$1, true),
        ('playlist_options', kinds['a playlist']!.$1, true),
      ]) {
    testWidgets(
      'golden Shuffle, $name',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await start(tester, devicePixelRatio: 2);
        await go(tester, path.sublist(0, 2));
        await highlight(tester, path.last);
        await (holds ? holdCenter(tester) : pressCenter(tester));
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/shuffle_$name.png'),
        );
      },
    );
  }

  test('only artists, playlists and albums can be shuffled', () {
    expect(ShuffleList.canShuffle('spotify:artist:a'), isTrue);
    expect(ShuffleList.canShuffle('spotify:playlist:a'), isTrue);
    expect(ShuffleList.canShuffle('spotify:album:a'), isTrue);
    expect(ShuffleList.canShuffle('spotify:track:a'), isFalse);
    expect(ShuffleList.canShuffle('spotify:show:a'), isFalse);
    expect(ShuffleList.canShuffle('spotify:episode:a'), isFalse);
  });

  group('ShuffleListSource', () {
    late _Rows rows;
    late ShuffleListSource source;

    Future<void> build(ListRows value) async {
      spotify = fakeSpotify();
      await pumpEventQueue();
      rows = _Rows(value);
      source = ShuffleListSource(
        rows,
        ShuffleList.row('spotify:album:a'),
        account: spotify.account,
        startsBelow: true,
      );
      addTearDown(source.dispose);
    }

    List<String> titles() =>
        source.value.items.map((ListItem item) => item.title).toList();

    test('keeps the state of the rows below', () async {
      final Object error = Exception('later page');
      await build(ListRows(items: _two, error: error, errorMessage: 'No'));
      expect(titles(), <String>['Shuffle', 'One', 'Two']);
      expect(source.value.start, 1);
      // Kept by a list that sets the order of its rows.
      expect(source.value.inOrder(9).start, 1);
      expect(source.value.error, error);
      expect(source.value.errorMessage, 'No');

      rows.value = const ListRows(emptyMessage: 'No songs');
      expect(titles(), isEmpty);
      expect(source.value.start, 0);
      expect(source.value.emptyMessage, 'No songs');

      source.request(7);
      expect(rows.requested, 7);
    });

    test('shows above one row only while more load, and then stays', () async {
      await build(ListRows(items: _two.sublist(0, 1)));
      expect(titles(), <String>['One']);
      expect(source.value.start, 0);

      await build(ListRows(items: _two.sublist(0, 1), isLoading: true));
      expect(titles(), <String>['Shuffle', 'One']);
      rows.value = ListRows(items: _two.sublist(0, 1));
      expect(titles(), <String>['Shuffle', 'One']);
    });

    test('goes after a logout, with a new order', () async {
      await build(const ListRows(items: _two));
      final int order = source.value.order;
      rows.value = const ListRows(items: _two, isLoading: true);
      expect(source.value.order, order);

      await spotify.account.logOut();
      expect(titles(), <String>['One', 'Two']);
      expect(source.value.order, isNot(order));
    });
  });
}
