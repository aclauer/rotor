import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_library_debug_view.dart';
import 'package:rotor/src/spotify/spotify_login_debug_screen.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_profile.dart';

import 'fakes.dart';

void main() {
  FakeSpotifyLibrary fakeLibrary({int pageSize = 50}) => FakeSpotifyLibrary(
    pageSize: pageSize,
    playlistList: <SpotifyPlaylist>[
      SpotifyPlaylist(
        id: 'p1',
        uri: 'spotify:playlist:p1',
        name: 'Theirs',
        ownerId: 'other',
      ),
      SpotifyPlaylist(
        id: 'p2',
        uri: 'spotify:playlist:p2',
        name: 'Mine',
        ownerId: 'me',
      ),
    ],
    playlistItems: <String, List<SpotifyTrack>>{
      'p2': <SpotifyTrack>[fakeTrack('In Mine')],
    },
    savedTrackList: <SpotifyTrack>[
      for (int i = 1; i <= 5; i++) fakeTrack('Song $i'),
    ],
    savedAlbumList: <SpotifyAlbum>[
      SpotifyAlbum(id: 'a1', uri: 'spotify:album:a1', name: 'Album One'),
    ],
    albumTrackLists: <String, List<SpotifyTrack>>{
      'a1': <SpotifyTrack>[fakeTrack('Album Track', artist: 'Solo')],
    },
    artistList: <SpotifyArtist>[
      SpotifyArtist(id: 'r1', uri: 'spotify:artist:r1', name: 'Followed One'),
    ],
  );

  Future<void> pumpView(WidgetTester tester, FakeSpotifyLibrary library) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SingleChildScrollView(
          child: SpotifyLibraryDebugView(library: library, userId: 'me'),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows counts and the first names of each category', (
    WidgetTester tester,
  ) async {
    await pumpView(tester, fakeLibrary());
    expect(find.text('Playlists: 2'), findsOneWidget);
    expect(find.text('  Theirs'), findsOneWidget);
    expect(find.text('Items of "Mine": 1'), findsOneWidget);
    expect(find.text('  In Mine - Test Artist'), findsOneWidget);
    expect(find.text('Liked songs: 5'), findsOneWidget);
    expect(find.text('  Song 3 - Test Artist'), findsOneWidget);
    expect(find.text('  Song 4 - Test Artist'), findsNothing);
    expect(find.text('Albums: 1'), findsOneWidget);
    expect(find.text('Tracks of "Album One": 1'), findsOneWidget);
    expect(find.text('Artists: 1'), findsOneWidget);
    expect(find.text('  Followed One'), findsOneWidget);
    expect(find.text('Podcasts: 0'), findsOneWidget);
    expect(find.text('Loading library...'), findsNothing);
  });

  testWidgets('loads only first pages until asked to page through', (
    WidgetTester tester,
  ) async {
    final FakeSpotifyLibrary library = fakeLibrary(pageSize: 2)
      ..skipsPerPage = <SpotifySkipReason, int>{
        SpotifySkipReason.notPlayable: 2,
        SpotifySkipReason.localFile: 1,
      };
    await pumpView(tester, library);
    expect(library.pagesLoaded['savedTracks'], 1);

    await tester.tap(find.text('Page through liked songs'));
    await tester.pumpAndSettle();
    expect(library.pagesLoaded['savedTracks'], 1 + 3);
    final String status = tester
        .widget<Text>(find.byKey(const Key('spotify-library-paging-status')))
        .data!;
    expect(status, startsWith('5 songs + 9 skipped of 5, in 3 pages'));
    expect(status, endsWith('. Skipped: localFile 3, notPlayable 6'));
  });

  testWidgets('paging is disabled while the categories load', (
    WidgetTester tester,
  ) async {
    final FakeSpotifyLibrary library = fakeLibrary()..gate = Completer<void>();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SingleChildScrollView(
          child: SpotifyLibraryDebugView(library: library, userId: 'me'),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Loading library...'), findsOneWidget);
    await tester.tap(find.text('Page through liked songs'));
    await tester.pump();
    expect(
      find.byKey(const Key('spotify-library-paging-status')),
      findsNothing,
    );

    library.gate!.complete();
    await tester.pumpAndSettle();
    expect(library.pagesLoaded['savedTracks'], 1);
    await tester.tap(find.text('Page through liked songs'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('spotify-library-paging-status')),
      findsOneWidget,
    );
  });

  testWidgets('picks a collaborative playlist, or none', (
    WidgetTester tester,
  ) async {
    await pumpView(
      tester,
      FakeSpotifyLibrary(
        playlistList: <SpotifyPlaylist>[
          SpotifyPlaylist(id: 'p1', uri: 'u1', name: 'Followed', ownerId: 'x'),
          SpotifyPlaylist(
            id: 'p2',
            uri: 'u2',
            name: 'Shared',
            ownerId: 'y',
            collaborative: true,
          ),
        ],
      ),
    );
    expect(find.text('Items of "Shared": 0'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await pumpView(
      tester,
      FakeSpotifyLibrary(
        playlistList: <SpotifyPlaylist>[
          SpotifyPlaylist(id: 'p1', uri: 'u1', name: 'Followed', ownerId: 'x'),
        ],
      ),
    );
    expect(find.textContaining('Items of'), findsNothing);
  });

  testWidgets('a failing category shows its error and the rest still load', (
    WidgetTester tester,
  ) async {
    final FakeSpotifyLibrary library = fakeLibrary()
      ..errors['savedShows'] = const SpotifyApiForbidden()
      ..errors['playlists'] = const SpotifyRateLimited();
    await pumpView(tester, library);
    expect(find.text('Playlists: failed'), findsOneWidget);
    expect(find.textContaining('Spotify is busy'), findsOneWidget);
    expect(find.text('Podcasts: failed'), findsOneWidget);
    expect(find.text('Liked songs: 5'), findsOneWidget);
  });

  testWidgets('the login screen shows the library once logged in', (
    WidgetTester tester,
  ) async {
    final FakeSpotifyAuth auth = FakeSpotifyAuth();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SpotifyLoginDebugScreen(
          auth: auth,
          loadProfile: () async =>
              const SpotifyProfile(id: 'me', displayName: 'Ada'),
          library: fakeLibrary(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SpotifyLibraryDebugView), findsNothing);

    await tester.tap(find.text('Log in'));
    await tester.pumpAndSettle();
    expect(find.text('Items of "Mine": 1'), findsOneWidget);

    await tester.ensureVisible(find.text('Log out'));
    await tester.tap(find.text('Log out'));
    await tester.pumpAndSettle();
    expect(find.byType(SpotifyLibraryDebugView), findsNothing);
  });
}
