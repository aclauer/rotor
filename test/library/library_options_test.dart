import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rotor/src/art/item_art.dart';
import 'package:rotor/src/art/list_art_panel.dart';
import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_options.dart';
import 'package:rotor/src/library/permission_prompt.dart';
import 'package:rotor/src/library/shuffle_list.dart';
import 'package:rotor/src/library/song_artist_row.dart';
import 'package:rotor/src/library/song_links.dart';
import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';
import 'package:rotor/src/stats/stats_menu.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar).last).title;

int _selected(WidgetTester tester) =>
    tester.state<ListScreenState>(find.byType(ListScreen).last).selectedIndex;

List<String> _titles(WidgetTester tester) => tester
    .widgetList<ListRow>(find.byType(ListRow))
    .map((ListRow row) => row.item.title)
    .toList();

String? _status(WidgetTester tester) {
  final Finder status = find.byKey(ListScreen.statusKey);
  return status.evaluate().isEmpty ? null : tester.widget<Text>(status).data;
}

final SpotifyArtist _artist = SpotifyArtist(
  id: 'art1',
  uri: 'spotify:artist:art1',
  name: 'The Fakes',
);

final SpotifyAlbum _saved = SpotifyAlbum(
  id: 'alb1',
  uri: 'spotify:album:alb1',
  name: 'Stubs',
  artists: <SpotifyArtist>[_artist],
);

final SpotifyAlbum _unsaved = SpotifyAlbum(
  id: 'alb2',
  uri: 'spotify:album:alb2',
  name: 'Mocks',
  artists: <SpotifyArtist>[_artist],
);

final SpotifyTrack _episode = SpotifyTrack(
  id: 'ep1',
  uri: 'spotify:episode:ep1',
  name: 'Episode 1',
  duration: const Duration(minutes: 30),
  artists: <SpotifyArtist>[],
  isEpisode: true,
);

FakeSpotifyLibrary _library() => FakeSpotifyLibrary(
  savedTrackList: <SpotifyTrack>[
    fakeTrack('Zebra', artist: 'Zed'),
    fakeTrack('apple', artist: 'Ann'),
  ],
  savedAlbumList: <SpotifyAlbum>[_saved],
  albumTrackLists: <String, List<SpotifyTrack>>{
    'alb1': <SpotifyTrack>[fakeTrack('Mocked'), fakeTrack('apple')],
    'alb2': <SpotifyTrack>[fakeTrack('Unsaved')],
  },
  artistList: <SpotifyArtist>[_artist],
  // Can be added again after a removal.
  otherArtists: <SpotifyArtist>[_artist],
  artistAlbumLists: <String, List<SpotifyAlbum>>{
    'art1': <SpotifyAlbum>[_saved, _unsaved],
  },
);

void main() {
  late FakeHaptics haptics;
  late FakeSpotifyAuth auth;
  late FakeSpotifyLibrary library;
  late FakePlayback playback;

  Future<void> start(WidgetTester tester, {RotorSettings? settings}) async {
    usePhone(tester, iPhone17Pro);
    haptics = FakeHaptics();
    auth = FakeSpotifyAuth(loggedIn: true);
    library = _library();
    playback = FakePlayback();
    await tester.pumpWidget(
      RotorApp(
        haptics: haptics,
        playback: playback,
        settings: settings,
        spotify: fakeSpotify(auth: auth, library: library),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Highlights row [index] of the list on top.
  Future<void> highlight(WidgetTester tester, int index) =>
      turnWheel(tester, index - _selected(tester));

  /// Highlights row [index] of the list on top and presses the center
  /// button.
  Future<void> open(WidgetTester tester, int index) async {
    await highlight(tester, index);
    await pressCenter(tester);
  }

  // Music's rows.
  const int artists = 2;
  const int albums = 3;
  const int songs = 4;
  const int likedSongs = 5;

  // All Albums on an artist's screen, below Shuffle.
  const int allAlbums = 2;

  /// Selects the options' add or remove row, after Get Info.
  Future<void> change(WidgetTester tester) => open(tester, 1);

  /// The same for an album or an artist, whose options have Shuffle in
  /// between.
  Future<void> changeAfterShuffle(WidgetTester tester) => open(tester, 2);

  /// On the screen that asks before removing, checks that Cancel comes
  /// first and highlighted, then selects Remove from Library.
  Future<void> confirmRemove(WidgetTester tester) async {
    expect(_title(tester), LibraryOptions.confirmRemoveTitle);
    expect(_titles(tester), <String>[
      SpotifyMenus.cancelTitle,
      LibraryOptions.removeTitle,
    ]);
    expect(_selected(tester), 0);
    await open(tester, 1);
  }

  /// Lets the confirmation show and the screen go back.
  Future<void> confirm(WidgetTester tester) async {
    await tester.pump(LibraryOptions.confirmationDuration);
    await tester.pumpAndSettle();
  }

  testWidgets('holding a saved song offers to remove it, and removes it', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await open(tester, 0);
    await open(tester, songs);
    expect(_titles(tester), <String>['apple', 'Zebra']);
    final int ticks = haptics.ticks;

    await holdCenter(tester);

    // The hold ticks once and opens the options, titled with the song.
    expect(haptics.ticks, ticks + 1);
    expect(_title(tester), 'apple');
    expect(_titles(tester), <String>[
      GetInfo.title,
      LibraryOptions.removeTitle,
      SongLinks.albumTitle,
      SongLinks.artistTitle,
      SongArtistRow.addTitle,
    ]);
    // The hold didn't also play the song.
    expect(playback.requests, isEmpty);

    await change(tester);
    await confirmRemove(tester);
    expect(library.libraryChanges, <String>['-spotify:track:apple']);
    expect(_titles(tester), <String>[LibraryOptions.removedTitle]);

    await confirm(tester);
    expect(_title(tester), 'Songs');
    expect(_titles(tester), <String>['Zebra']);

    // Liked Songs shares the list.
    await pressMenu(tester);
    await open(tester, likedSongs);
    expect(_titles(tester), <String>['Zebra']);
  });

  testWidgets('holding an unsaved song offers to add it, and adds it', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await open(tester, 0);
    // Load Songs first, so it has to load again to show the new song.
    await open(tester, likedSongs);
    expect(_titles(tester), <String>['Zebra', 'apple']);
    await pressMenu(tester);
    await open(tester, artists);
    await open(tester, 0);
    await open(tester, allAlbums);
    await open(tester, 1);
    expect(_title(tester), 'Mocks');

    await holdCenter(tester);
    expect(_title(tester), 'Unsaved');
    expect(_titles(tester), <String>[
      GetInfo.title,
      LibraryOptions.addTitle,
      SongLinks.artistTitle,
      SongArtistRow.addTitle,
    ]);

    await change(tester);
    expect(_titles(tester), <String>[LibraryOptions.addedTitle]);
    await confirm(tester);
    expect(_title(tester), 'Mocks');
    expect(library.libraryChanges, <String>['+spotify:track:Unsaved']);

    await pressMenu(tester);
    await pressMenu(tester);
    await pressMenu(tester);
    await pressMenu(tester);
    await open(tester, likedSongs);
    expect(_titles(tester), <String>['Unsaved', 'Zebra', 'apple']);
  });

  testWidgets('a song added while Songs sorts by title shows in its place', (
    WidgetTester tester,
  ) async {
    await start(
      tester,
      settings: RotorSettings.inMemory()
        ..setSort(SortedList.songs, LibrarySort.title),
    );
    await open(tester, 0);
    await open(tester, songs);
    expect(_titles(tester), <String>['apple', 'Zebra']);
    await pressMenu(tester);
    await open(tester, artists);
    await open(tester, 0);
    await open(tester, allAlbums);
    await open(tester, 0);
    expect(_titles(tester), <String>[ShuffleList.title, 'Mocked', 'apple']);

    await highlight(tester, 1);
    await holdCenter(tester);
    expect(_titles(tester), <String>[
      GetInfo.title,
      LibraryOptions.addTitle,
      SongLinks.artistTitle,
      SongArtistRow.addTitle,
    ]);
    await change(tester);
    await confirm(tester);

    await pressMenu(tester);
    await pressMenu(tester);
    await pressMenu(tester);
    await pressMenu(tester);
    await open(tester, songs);
    expect(_titles(tester), <String>['apple', 'Mocked', 'Zebra']);
  });

  testWidgets('a song removed from sorted Songs leaves it at once', (
    WidgetTester tester,
  ) async {
    await start(
      tester,
      settings: RotorSettings.inMemory()
        ..setSort(SortedList.songs, LibrarySort.artist),
    );
    await open(tester, 0);
    await open(tester, songs);
    // By artist: Ann, Zed.
    expect(_titles(tester), <String>['apple', 'Zebra']);

    await highlight(tester, 1);
    await holdCenter(tester);
    await change(tester);
    await confirmRemove(tester);
    await confirm(tester);

    // The open list shows the new rows in its order without reopening.
    expect(_title(tester), 'Songs');
    expect(_titles(tester), <String>['apple']);
  });

  testWidgets('albums can be added and removed from their rows', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await open(tester, 0);
    await open(tester, albums);
    expect(_titles(tester), <String>['Stubs']);
    await pressMenu(tester);
    await open(tester, artists);
    await open(tester, 0);
    await open(tester, allAlbums);
    expect(_titles(tester), <String>['Stubs', 'Mocks']);

    await highlight(tester, 1);
    await holdCenter(tester);
    expect(_title(tester), 'Mocks');
    expect(_titles(tester), <String>[
      GetInfo.title,
      ShuffleList.title,
      LibraryOptions.addTitle,
    ]);
    await changeAfterShuffle(tester);
    await confirm(tester);

    await highlight(tester, 0);
    await holdCenter(tester);
    expect(_titles(tester), <String>[
      GetInfo.title,
      ShuffleList.title,
      LibraryOptions.removeTitle,
    ]);
    await changeAfterShuffle(tester);
    await confirmRemove(tester);
    await confirm(tester);

    expect(library.libraryChanges, <String>[
      '+spotify:album:alb2',
      '-spotify:album:alb1',
    ]);
    await pressMenu(tester);
    await pressMenu(tester);
    await pressMenu(tester);
    await open(tester, albums);
    expect(_titles(tester), <String>['Mocks']);
  });

  testWidgets('the options show the song\'s or album\'s art', (
    WidgetTester tester,
  ) async {
    const List<SpotifyImage> cover = <SpotifyImage>[
      SpotifyImage(url: 'https://i.scdn.co/image/cover', width: 300),
    ];
    const List<SpotifyImage> albumCover = <SpotifyImage>[
      SpotifyImage(url: 'https://i.scdn.co/image/album', width: 300),
    ];
    usePhone(tester, iPhone17Pro);
    await tester.pumpWidget(
      RotorApp(
        haptics: FakeHaptics(),
        playback: FakePlayback(),
        spotify: fakeSpotify(
          auth: FakeSpotifyAuth(loggedIn: true),
          library: FakeSpotifyLibrary(
            savedTrackList: <SpotifyTrack>[
              SpotifyTrack(
                id: 'covered',
                uri: 'spotify:track:covered',
                name: 'Covered',
                duration: const Duration(minutes: 3),
                artists: <SpotifyArtist>[_artist],
                images: cover,
              ),
            ],
            savedAlbumList: <SpotifyAlbum>[
              SpotifyAlbum(
                id: 'alb1',
                uri: 'spotify:album:alb1',
                name: 'Stubs',
                artists: <SpotifyArtist>[_artist],
                images: albumCover,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    List<SpotifyImage>? panelImages() {
      final ItemArt? art = tester
          .widget<ListArtPanel>(find.byType(ListArtPanel).last)
          .listArt;
      return art is SpotifyArt ? art.images : null;
    }

    await open(tester, 0);
    await open(tester, songs);
    await holdCenter(tester);
    expect(_title(tester), 'Covered');
    expect(panelImages(), cover);

    await pressMenu(tester);
    await pressMenu(tester);
    await open(tester, albums);
    await holdCenter(tester);
    expect(_title(tester), 'Stubs');
    expect(panelImages(), albumCover);
  });

  testWidgets('the rows show at once, with Get Info highlighted', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await open(tester, 0);
    await open(tester, songs);
    library.gate = Completer<void>();

    await holdCenter(tester);

    // While Spotify is asked, the add or remove row says so and does
    // nothing, and the highlight is on Get Info.
    expect(_title(tester), 'apple');
    expect(_titles(tester), <String>[
      GetInfo.title,
      LibraryOptions.checkingTitle,
      SongLinks.albumTitle,
      SongLinks.artistTitle,
      SongArtistRow.checkingTitle,
    ]);
    expect(_status(tester), isNull);
    expect(_selected(tester), 0);

    // A turn moves at once, and selecting the checking row does nothing.
    await open(tester, 1);
    expect(_title(tester), 'apple');
    expect(_titles(tester)[1], LibraryOptions.checkingTitle);
    await highlight(tester, 0);

    library.gate!.complete();
    library.gate = null;
    await tester.pumpAndSettle();

    // The highlight stays on Get Info, never on Remove.
    expect(_titles(tester), <String>[
      GetInfo.title,
      LibraryOptions.removeTitle,
      SongLinks.albumTitle,
      SongLinks.artistTitle,
      SongArtistRow.addTitle,
    ]);
    expect(_selected(tester), 0);
    await pressCenter(tester);
    expect(_titles(tester), contains(GetInfo.lengthLabel));
    expect(library.libraryChanges, isEmpty);
  });

  testWidgets('Get Info opens while the check is still running', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await open(tester, 0);
    await open(tester, songs);
    library.gate = Completer<void>();
    await holdCenter(tester);

    await pressCenter(tester);

    expect(_titles(tester), contains(GetInfo.lengthLabel));
    library.gate!.complete();
    library.gate = null;
    await tester.pumpAndSettle();
    expect(library.libraryChanges, isEmpty);
  });

  testWidgets('Cancel on the removal question changes nothing', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await open(tester, 0);
    await open(tester, songs);
    await holdCenter(tester);
    await change(tester);
    expect(_title(tester), LibraryOptions.confirmRemoveTitle);
    expect(_selected(tester), 0);

    // A press right away is Cancel: back to the options.
    await pressCenter(tester);
    expect(_title(tester), 'apple');
    expect(_titles(tester), <String>[
      GetInfo.title,
      LibraryOptions.removeTitle,
      SongLinks.albumTitle,
      SongLinks.artistTitle,
      SongArtistRow.addTitle,
    ]);

    // MENU cancels too.
    await change(tester);
    await pressMenu(tester);
    expect(_title(tester), 'apple');

    await pressMenu(tester);
    expect(_title(tester), 'Songs');
    expect(library.libraryChanges, isEmpty);
    expect(_titles(tester), <String>['apple', 'Zebra']);
  });

  testWidgets('confirming a removal never adds an item removed meanwhile', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await open(tester, 0);
    await open(tester, songs);
    await holdCenter(tester);
    await change(tester);
    expect(_title(tester), LibraryOptions.confirmRemoveTitle);

    // The item leaves the library elsewhere, and a new login checks it
    // again below the question.
    library.savedTrackList.removeWhere(
      (SpotifyTrack track) => track.name == 'apple',
    );
    final int checks = library.calls['isInLibrary']!;
    final SpotifyAccount account = SpotifyScope.maybeOf(
      tester.element(find.byType(ListScreen).last),
    )!.account;
    await account.logOut();
    await account.logIn();
    await tester.pumpAndSettle();
    // The song and its artist.
    expect(library.calls['isInLibrary'], checks + 2);

    await confirmRemove(tester);
    await tester.pumpAndSettle();

    expect(library.libraryChanges, isEmpty);
    expect(_title(tester), 'apple');
    expect(_titles(tester), <String>[
      GetInfo.title,
      LibraryOptions.addTitle,
      SongLinks.albumTitle,
      SongLinks.artistTitle,
      SongArtistRow.addTitle,
    ]);
  });

  testWidgets('adding needs no confirmation', (WidgetTester tester) async {
    await start(tester);
    await open(tester, 0);
    await open(tester, artists);
    await open(tester, 0);
    await open(tester, allAlbums);
    await highlight(tester, 1);
    await holdCenter(tester);

    await changeAfterShuffle(tester);

    expect(_titles(tester), <String>[LibraryOptions.addedTitle]);
    expect(library.libraryChanges, <String>['+spotify:album:alb2']);
  });

  testWidgets('MENU backs out without changing anything', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await open(tester, 0);
    await open(tester, songs);

    await holdCenter(tester);
    expect(_titles(tester), <String>[
      GetInfo.title,
      LibraryOptions.removeTitle,
      SongLinks.albumTitle,
      SongLinks.artistTitle,
      SongArtistRow.addTitle,
    ]);
    await pressMenu(tester);

    expect(_title(tester), 'Songs');
    expect(library.libraryChanges, isEmpty);
    expect(_titles(tester), <String>['apple', 'Zebra']);
  });

  testWidgets('a press shorter than a hold still plays the song', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await open(tester, 0);
    await open(tester, songs);

    await holdCenter(tester, duration: const Duration(milliseconds: 300));

    // It plays, which opens Now Playing, and the options never open.
    expect(playback.requests, hasLength(1));
    expect(library.calls['isInLibrary'], isNull);
    expect(find.text(LibraryOptions.removeTitle), findsNothing);
  });

  testWidgets('holding a menu row is an ordinary press', (
    WidgetTester tester,
  ) async {
    await start(tester);

    await holdCenter(tester);

    expect(_title(tester), 'Music');
  });

  testWidgets('after a failed check, Try Again takes the row\'s place', (
    WidgetTester tester,
  ) async {
    const SpotifyApiUnreachable offline = SpotifyApiUnreachable(
      'Could not reach Spotify.',
    );
    await start(tester);
    await open(tester, 0);
    await open(tester, songs);
    library.errors['isInLibrary'] = offline;

    await holdCenter(tester);
    // The rows that don't need the check stay where they are.
    final List<String> failed = <String>[
      GetInfo.title,
      LibraryOptions.tryAgainTitle,
      SongLinks.albumTitle,
      SongLinks.artistTitle,
      SongArtistRow.unknownTitle,
    ];
    expect(_titles(tester), failed);
    expect(find.text('Could not reach Spotify.'), findsOneWidget);

    // It fails again, then works. The highlight stays where it is.
    await open(tester, 1);
    // The song and its artist, twice.
    expect(library.calls['isInLibrary'], 4);
    expect(_titles(tester), failed);
    library.errors.remove('isInLibrary');
    await pressCenter(tester);
    expect(_titles(tester)[1], LibraryOptions.removeTitle);
    expect(_selected(tester), 1);
    expect(library.libraryChanges, isEmpty);
  });

  testWidgets('a failed check is retried by a turn past the end too', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await open(tester, 0);
    await open(tester, songs);
    library.errors['isInLibrary'] = const SpotifyApiUnreachable('offline');
    await holdCenter(tester);
    library.errors.remove('isInLibrary');

    await highlight(tester, 4);
    await turnWheel(tester, 1);

    expect(_titles(tester)[1], LibraryOptions.removeTitle);
    expect(_titles(tester).last, SongArtistRow.addTitle);
    expect(_selected(tester), 4);
  });

  testWidgets('a failed change keeps the row, and selecting it retries', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await open(tester, 0);
    await open(tester, songs);
    await holdCenter(tester);
    library.errors['removeFromLibrary'] = const SpotifyApiFailed(500);

    await change(tester);
    await confirmRemove(tester);
    expect(_titles(tester), <String>[
      GetInfo.title,
      LibraryOptions.removeTitle,
      SongLinks.albumTitle,
      SongLinks.artistTitle,
      SongArtistRow.addTitle,
    ]);
    expect(_status(tester), 'Spotify request failed (HTTP 500).');

    library.errors.remove('removeFromLibrary');
    await pressCenter(tester);
    await confirmRemove(tester);
    expect(_titles(tester), <String>[LibraryOptions.removedTitle]);
  });

  testWidgets('a login without the library permission asks to log in again', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await open(tester, 0);
    await open(tester, songs);
    await holdCenter(tester);
    library.errors['removeFromLibrary'] = const SpotifyPermissionMissing();

    await change(tester);
    await confirmRemove(tester);
    expect(_titles(tester), <String>[LibraryOptions.logInAgainTitle]);
    expect(_status(tester), const SpotifyPermissionMissing().message);
    expect(library.libraryChanges, isEmpty);

    // Logging in again checks the song with the new login.
    library.errors.remove('removeFromLibrary');
    final int checks = library.calls['isInLibrary']!;
    await pressCenter(tester);
    expect(auth.logInCalls, 1);
    // The song and its artist.
    expect(library.calls['isInLibrary'], checks + 2);
    expect(_title(tester), 'apple');
    expect(_titles(tester), <String>[
      GetInfo.title,
      LibraryOptions.removeTitle,
      SongLinks.albumTitle,
      SongLinks.artistTitle,
      SongArtistRow.addTitle,
    ]);

    await change(tester);
    await confirmRemove(tester);
    expect(library.libraryChanges, <String>['-spotify:track:apple']);
  });

  testWidgets('a cancelled login again shows why below the row', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await open(tester, 0);
    await open(tester, songs);
    library.errors['isInLibrary'] = const SpotifyPermissionMissing();
    await holdCenter(tester);
    expect(_titles(tester), <String>[LibraryOptions.logInAgainTitle]);

    auth.logInError = const SpotifyLoginCancelled();
    await pressCenter(tester);

    expect(_titles(tester), <String>[LibraryOptions.logInAgainTitle]);
    expect(_status(tester), 'Login was cancelled.');
  });

  testWidgets('a refusal that isn\'t about the permission shows the error', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await open(tester, 0);
    await open(tester, songs);
    await holdCenter(tester);
    library.errors['removeFromLibrary'] = const SpotifyApiForbidden();

    await change(tester);
    await confirmRemove(tester);
    // The row stays to try again, with the usual message, not Log In Again.
    expect(_titles(tester), <String>[
      GetInfo.title,
      LibraryOptions.removeTitle,
      SongLinks.albumTitle,
      SongLinks.artistTitle,
      SongArtistRow.addTitle,
    ]);
    expect(_status(tester), const SpotifyApiForbidden().message);
  });

  group('an artist', () {
    /// Logs in with every permission and opens Music → Artists.
    Future<void> openArtists(WidgetTester tester) async {
      await start(tester);
      auth.scopes = <String>{SpotifyLibrary.followModifyScope};
      await open(tester, 0);
      await open(tester, artists);
      expect(_titles(tester), <String>['The Fakes']);
    }

    testWidgets('is removed after a question, and leaves Artists at once', (
      WidgetTester tester,
    ) async {
      await openArtists(tester);
      await holdCenter(tester);
      expect(_title(tester), 'The Fakes');
      expect(_selected(tester), 0);
      expect(_titles(tester), <String>[
        GetInfo.title,
        ShuffleList.title,
        LibraryOptions.removeTitle,
      ]);

      await changeAfterShuffle(tester);
      expect(library.libraryChanges, isEmpty);
      await confirmRemove(tester);
      expect(library.libraryChanges, <String>['-spotify:artist:art1']);
      expect(_titles(tester), <String>[LibraryOptions.removedTitle]);

      await confirm(tester);
      expect(_title(tester), 'Artists');
      expect(_titles(tester), isEmpty);
    });

    testWidgets('pressing again while a change runs does nothing more', (
      WidgetTester tester,
    ) async {
      await openArtists(tester);
      library.artistList.clear();
      await holdCenter(tester);
      await highlight(tester, 2);
      library.gate = Completer<void>();
      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
      library.gate!.complete();
      await tester.pumpAndSettle();
      expect(library.libraryChanges, <String>['+spotify:artist:art1']);
      await confirm(tester);
      expect(_title(tester), 'Artists');
    });

    testWidgets('pressing twice on the removal row asks once', (
      WidgetTester tester,
    ) async {
      await openArtists(tester);
      await holdCenter(tester);
      await highlight(tester, 2);
      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
      await tester.pumpAndSettle();
      expect(library.libraryChanges, isEmpty);
      expect(_title(tester), LibraryOptions.confirmRemoveTitle);
      // Only one question: Cancel leads straight back to the options.
      await pressCenter(tester);
      expect(_title(tester), 'The Fakes');
      expect(library.libraryChanges, isEmpty);
    });

    for (final bool largeText in <bool>[false, true]) {
      testWidgets('narrow phone${largeText ? ' with Large Text' : ''}: the '
          'question says what removing does, readable and whole', (
        WidgetTester tester,
      ) async {
        await start(
          tester,
          settings: RotorSettings.inMemory()
            ..set(BoolSetting.largeText, largeText),
        );
        usePhone(tester, narrowPhone);
        auth.scopes = <String>{SpotifyLibrary.followModifyScope};
        await open(tester, 0);
        await open(tester, artists);
        await holdCenter(tester);
        await changeAfterShuffle(tester);

        final String note = LibraryOptions.unfollowNote('The Fakes');
        expect(note, "You'll stop following The Fakes in Spotify.");
        final Finder text = find.byKey(ListScreen.noteKey);
        expect(tester.widget<Text>(text).data, note);
        expect(tester.takeException(), isNull);
        final Rect drawn = tester.getRect(text);
        final Rect screen = tester.getRect(find.byType(ListScreen).last);
        expect(
          drawn.top,
          greaterThan(tester.getRect(find.byType(ListRow).last).bottom),
        );
        expect(drawn.bottom, lessThanOrEqualTo(screen.bottom));
        // Drawn at its own size, not made smaller to fit.
        expect(drawn.width, closeTo(tester.getSize(text).width, 0.01));
      });
    }

    testWidgets('removing a song has no such note', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, 0);
      await open(tester, songs);
      await holdCenter(tester);
      await change(tester);
      expect(_title(tester), LibraryOptions.confirmRemoveTitle);
      expect(find.byKey(ListScreen.noteKey), findsNothing);
    });

    testWidgets('is added from their own menu, and Followed says so', (
      WidgetTester tester,
    ) async {
      await openArtists(tester);
      await open(tester, 0);
      // Removed elsewhere meanwhile.
      library.artistList.clear();
      // Every row leads there, the Shuffle row too.
      await highlight(tester, 0);
      await holdCenter(tester);
      expect(_title(tester), 'The Fakes');
      expect(_titles(tester), <String>[
        GetInfo.title,
        ShuffleList.title,
        LibraryOptions.addTitle,
      ]);

      await changeAfterShuffle(tester);
      expect(library.libraryChanges, <String>['+spotify:artist:art1']);
      expect(_titles(tester), <String>[LibraryOptions.addedTitle]);
      await confirm(tester);
      expect(_titles(tester), contains(SpotifyMenus.allAlbumsTitle));

      await holdCenter(tester);
      await pressCenter(tester);
      expect(
        tester
            .widgetList<ListRow>(find.byType(ListRow))
            .singleWhere(
              (ListRow row) => row.item.title == GetInfo.followedLabel,
            )
            .item
            .detail,
        'Yes',
      );
    });

    testWidgets('a login without the permission is asked for a new one, and '
        'nothing changes by itself', (WidgetTester tester) async {
      await openArtists(tester);
      auth
        ..scopes = <String>{'user-library-modify'}
        ..newScopes = <String>{SpotifyLibrary.followModifyScope};
      await holdCenter(tester);

      await changeAfterShuffle(tester);
      expect(_title(tester), LibraryOptions.artistPermissionTitle);
      expect(_titles(tester), <String>[
        PermissionPrompt.logInAgainTitle,
        PermissionPrompt.notNowTitle,
      ]);
      expect(find.text(LibraryOptions.artistPermissionReason), findsOneWidget);

      // Not Now changes nothing.
      await open(tester, 1);
      expect(_title(tester), 'The Fakes');
      expect(auth.logInCalls, 0);

      // The new login checks the artist again, and the user chooses.
      final int checks = library.calls['isInLibrary']!;
      await changeAfterShuffle(tester);
      await pressCenter(tester);
      expect(auth.logInCalls, 1);
      expect(_title(tester), 'The Fakes');
      expect(library.calls['isInLibrary'], checks + 1);
      expect(library.libraryChanges, isEmpty);

      await changeAfterShuffle(tester);
      await confirmRemove(tester);
      expect(library.libraryChanges, <String>['-spotify:artist:art1']);
    });
  });

  test('an episode has no options, so holding it is a press', () {
    expect(SpotifyMenus.trackRow(_episode).onHold, isNull);
  });

  test('a local file has no options, so holding it is a press', () {
    final SpotifyTrack local = SpotifyTrack(
      id: '',
      uri: 'spotify:local:artist:album:song:180',
      name: 'Song',
      duration: const Duration(minutes: 3),
    );
    expect(SpotifyMenus.trackRow(local).onHold, isNull);
    expect(
      StatsMenu.trackRow(SpotifyRanked<SpotifyTrack>(1, local)).onHold,
      isNull,
    );
    expect(LibraryOptions.canSave(local.uri), isFalse);
    expect(LibraryOptions.canSave('spotify:track:t'), isTrue);
    expect(LibraryOptions.canSave('spotify:album:a'), isTrue);
    expect(LibraryOptions.canSave('spotify:artist:a'), isTrue);
    expect(LibraryOptions.canSave('spotify:playlist:p'), isFalse);
  });

  test('every song, album and artist row has the options', () {
    final RotorSpotify spotify = fakeSpotify();
    final SpotifyTrack song = fakeTrack('Song');
    expect(SpotifyMenus.trackRow(song).onHold, isNotNull);
    expect(SpotifyMenus.albumRow(spotify)(_saved).onHold, isNotNull);
    expect(
      StatsMenu.trackRow(SpotifyRanked<SpotifyTrack>(1, song)).onHold,
      isNotNull,
    );
    expect(
      StatsMenu.playRow(
        SpotifyPlay(track: song, playedAt: DateTime.utc(2026)),
        DateTime.utc(2026),
      ).onHold,
      isNotNull,
    );
    expect(SpotifyMenus.artistRow(spotify)(_artist).onHold, isNotNull);
    for (final ListItem row in SpotifyMenus.artistMenu(spotify, _artist)) {
      expect(row.onHold, isNotNull, reason: row.title);
    }
    expect(
      StatsMenu.artistRow(spotify)(SpotifyRanked<SpotifyArtist>(1, _artist))
          .onHold,
      isNotNull,
    );
  });

  group('a song\'s options lead', () {
    final SpotifyArtist other = SpotifyArtist(
      id: 'art2',
      uri: 'spotify:artist:art2',
      name: 'Guest',
    );

    SpotifyTrack song({List<SpotifyArtist>? artists}) => SpotifyTrack(
      id: 's',
      uri: 'spotify:track:s',
      name: 'Song',
      duration: const Duration(minutes: 3),
      artists: artists ?? <SpotifyArtist>[_artist],
      album: _unsaved,
    );

    /// The titles of the options of [track], opened from [openedFrom].
    List<String> rows(SpotifyTrack track, {String? openedFrom}) {
      final LibraryOptionsSource source = LibraryOptionsSource(
        fakeSpotify(),
        track.uri,
        info: SongInfo(track),
        openedFrom: openedFrom,
      );
      addTearDown(source.dispose);
      // Get Info, the library row, and the artist's own row last.
      return source.value.items
          .skip(2)
          .where(
            (ListItem item) => !const <String>[
              SongArtistRow.checkingTitle,
              SongArtistRow.artistsTitle,
            ].contains(item.title),
          )
          .map((ListItem item) => '${item.title}: ${item.detail}')
          .toList();
    }

    test('to its album and artists, but not back where they came from', () {
      const String album = 'Go to Album: Mocks';
      expect(rows(song()), <String>[album, 'Go to Artist: The Fakes']);
      expect(rows(song(), openedFrom: _unsaved.uri), <String>[
        'Go to Artist: The Fakes',
      ]);
      expect(rows(song(), openedFrom: _artist.uri), <String>[album]);

      final SpotifyTrack two = song(artists: <SpotifyArtist>[_artist, other]);
      expect(rows(two), <String>[album, 'Go to Artist: The Fakes, Guest']);
      expect(rows(two, openedFrom: _artist.uri), <String>[
        album,
        'Go to Artist: Guest',
      ]);
    });

    testWidgets('to screens that aren\'t in the library, and MENU goes back '
        'to the song', (WidgetTester tester) async {
      await start(tester);
      library.savedTrackList.insert(0, song());
      await open(tester, 0);
      await open(tester, likedSongs);
      await holdCenter(tester);

      await open(tester, 2);
      expect(_title(tester), 'Mocks');
      expect(_titles(tester), <String>['Unsaved']);
      expect(library.calls['track'], isNull);

      // In the album, the way to the album is left out.
      await holdCenter(tester);
      expect(_titles(tester), isNot(contains(SongLinks.albumTitle)));
      await pressMenu(tester);

      await pressMenu(tester);
      expect(_title(tester), 'Liked Songs');
      expect(_selected(tester), 0);

      await holdCenter(tester);
      await open(tester, 3);
      expect(_title(tester), 'The Fakes');
      expect(_titles(tester), contains(SpotifyMenus.allAlbumsTitle));
    });

    test('to an album that this copy of the song doesn\'t name', () {
      expect(rows(fakeTrack('Song')), <String>[
        'Go to Album: null',
        'Go to Artist: Test Artist',
      ]);
      expect(rows(fakeTrack('Song'), openedFrom: _saved.uri), hasLength(1));
    });

    for (final bool largeText in <bool>[false, true]) {
      testWidgets('with their titles whole on a narrow phone'
          '${largeText ? ' with Large Text' : ''}', (
        WidgetTester tester,
      ) async {
        usePhone(tester, narrowPhone);
        final RotorSettings settings = RotorSettings.inMemory();
        if (largeText) {
          settings.toggle(BoolSetting.largeText);
        }
        final RotorSpotify spotify = fakeSpotify();
        final SpotifyTrack long = song(
          artists: <SpotifyArtist>[
            SpotifyArtist(
              id: 'long',
              uri: 'spotify:artist:long',
              name: 'An Orchestra With a Very Long Name Indeed',
            ),
          ],
        );
        await tester.pumpWidget(
          RotorApp(
            haptics: FakeHaptics(),
            settings: settings,
            spotify: spotify,
            root: LibraryOptions.spec(
              spotify,
              uri: long.uri,
              title: long.name,
              info: SongInfo(long),
            ),
          ),
        );
        await tester.pumpAndSettle();

        for (final String title in <String>[
          SongLinks.albumTitle,
          SongLinks.artistTitle,
        ]) {
          final RenderParagraph text = tester.renderObject(
            find.descendant(
              of: find.text(title),
              matching: find.byType(RichText),
            ),
          );
          expect(
            text.size.width,
            greaterThanOrEqualTo(
              text.getMaxIntrinsicWidth(double.infinity).floorToDouble(),
            ),
            reason: title,
          );
        }
        // The long name is what gives way, but a screen reader hears it.
        expect(
          find.descendant(
            of: find.widgetWithText(ListRow, SongLinks.artistTitle),
            matching: find.textContaining('An Orchestra'),
          ),
          findsNothing,
        );
        expect(
          find.bySemanticsLabel(
            'Go to Artist, An Orchestra With a Very Long Name Indeed',
          ),
          findsOneWidget,
        );
        await highlight(tester, 3);
        expect(
          tester
              .widget<ClickWheel>(find.byType(ClickWheel))
              .semanticsValue
              ?.value,
          'Go to Artist, An Orchestra With a Very Long Name Indeed',
        );
      });
    }

    test('nowhere for an album', () {
      final LibraryOptionsSource source = LibraryOptionsSource(
        fakeSpotify(),
        _saved.uri,
        info: AlbumInfo(_saved),
      );
      addTearDown(source.dispose);
      expect(source.value.items, hasLength(2));
    });
  });
}
