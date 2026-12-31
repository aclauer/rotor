import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/shuffle_list.dart';
import 'package:rotor/src/library/smart_playlists.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/playback_message.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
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

SpotifyAlbum _album(String id, String name) => SpotifyAlbum(
  id: id,
  uri: 'spotify:album:$id',
  name: name,
  artists: <SpotifyArtist>[_artist],
);

SpotifyPlaylist _playlist(String id, String name, {String owner = 'me'}) =>
    SpotifyPlaylist(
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
    _album('one', 'One Song'),
    _album('none', 'No Song'),
  ],
  albumTrackLists: <String, List<SpotifyTrack>>{
    'three': _songs(3),
    'one': _songs(1),
    'none': const <SpotifyTrack>[],
  },
  artistList: <SpotifyArtist>[_artist],
  playlistList: <SpotifyPlaylist>[
    _playlist('mine', 'Mine'),
    _playlist('theirs', 'Theirs', owner: 'someone'),
  ],
  playlistItems: <String, List<SpotifyTrack>>{'mine': _songs(3)},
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
  }) async {
    usePhone(tester, iPhone17Pro, devicePixelRatio: devicePixelRatio);
    playback = FakePlayback();
    library = from ?? _library();
    spotify = fakeSpotify(library: library, clock: () => now);
    await tester.pumpWidget(
      RotorApp(haptics: FakeHaptics(), playback: playback, spotify: spotify),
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
      expect(_selected(tester), 0);
      expect(find.byKey(ListRow.playMarkerKey), findsOneWidget);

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

  testWidgets('holding a smart playlist opens it, as a press does', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await go(tester, <String>['Music', 'Playlists']);
    await holdCenter(tester);
    expect(_title(tester), SmartPlaylists.recentlyAddedTitle);
    expect(_titles(tester), isEmpty);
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
      );
      addTearDown(source.dispose);
    }

    List<String> titles() =>
        source.value.items.map((ListItem item) => item.title).toList();

    test('keeps the state of the rows below', () async {
      final Object error = Exception('later page');
      await build(ListRows(items: _two, error: error, errorMessage: 'No'));
      expect(titles(), <String>['Shuffle', 'One', 'Two']);
      expect(source.value.error, error);
      expect(source.value.errorMessage, 'No');

      rows.value = const ListRows(emptyMessage: 'No songs');
      expect(titles(), isEmpty);
      expect(source.value.emptyMessage, 'No songs');

      source.request(7);
      expect(rows.requested, 7);
    });

    test('shows above one row only while more load, and then stays', () async {
      await build(ListRows(items: _two.sublist(0, 1)));
      expect(titles(), <String>['One']);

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
