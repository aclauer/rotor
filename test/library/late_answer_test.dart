import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';
import '../support/spotify.dart';

final SpotifyArtist _artist = SpotifyArtist(
  id: 'x',
  uri: 'spotify:artist:x',
  name: 'X',
);
final SpotifyArtist _otherArtist = SpotifyArtist(
  id: 'o',
  uri: 'spotify:artist:o',
  name: 'O',
);
final SpotifyArtist _ann = SpotifyArtist(
  id: 'ann',
  uri: 'spotify:artist:ann',
  name: 'Ann',
);
final SpotifyAlbum _album = SpotifyAlbum(
  id: 'x',
  uri: 'spotify:album:x',
  name: 'X',
);
final SpotifyAlbum _otherAlbum = SpotifyAlbum(
  id: 'o',
  uri: 'spotify:album:o',
  name: 'O',
);
final SpotifyTrack _track = fakeTrack('X').atPosition(7);
final SpotifyTrack _otherTrack = fakeTrack('O');

/// One kind of library item: X, and the list it belongs to.
typedef _Kind = ({
  String name,
  String uri,
  InfoSubject item,
  CachedList<Object?> Function(RotorSpotify spotify) list,
});

final List<_Kind> _kinds = <_Kind>[
  (
    name: 'a song',
    uri: _track.uri,
    item: SongInfo(_track),
    list: (RotorSpotify spotify) => spotify.savedTracks,
  ),
  (
    name: 'an album',
    uri: _album.uri,
    item: AlbumInfo(_album),
    list: (RotorSpotify spotify) => spotify.savedAlbums,
  ),
  (
    name: 'an artist',
    uri: _artist.uri,
    item: ArtistInfo(_artist),
    list: (RotorSpotify spotify) => spotify.followedArtists,
  ),
];

/// A library with O of every kind, and X when [withX].
FakeSpotifyLibrary _library({required bool withX}) => FakeSpotifyLibrary(
  savedTrackList: <SpotifyTrack>[_otherTrack, if (withX) _track],
  savedAlbumList: <SpotifyAlbum>[_otherAlbum, if (withX) _album],
  artistList: <SpotifyArtist>[_otherArtist, if (withX) _artist],
  otherArtists: <SpotifyArtist>[_artist],
  albumTrackLists: <String, List<SpotifyTrack>>{
    'any': <SpotifyTrack>[_track],
  },
  artistAlbumLists: <String, List<SpotifyAlbum>>{
    'any': <SpotifyAlbum>[_album],
  },
  // Each item on a page of its own.
  pageSize: 1,
);

List<String> _uris(CachedList<Object?> list) => <String>[
  for (final Object? item in list.items)
    switch (item) {
      SpotifyTrack(:final String uri) => uri,
      SpotifyAlbum(:final String uri) => uri,
      SpotifyArtist(:final String uri) => uri,
      _ => '',
    },
];

void main() {
  Future<void> reload(CachedList<Object?> list) async {
    list.refresh();
    await list.loadAtLeast(100);
  }

  for (final _Kind kind in _kinds) {
    test(
      '${kind.name} removed stays gone while Spotify answers late',
      () async {
        final FakeSpotifyLibrary library = _library(withX: true);
        final RotorSpotify spotify = fakeSpotify(library: library);
        final CachedList<Object?> list = kind.list(spotify);
        await list.loadAtLeast(100);
        expect(_uris(list), contains(kind.uri));

        library.answersLate = true;
        await spotify.setInLibrary(kind.uri, saved: false, item: kind.item);
        expect(_uris(list), hasLength(1), reason: 'at once');
        expect(await spotify.isInLibrary(kind.uri), isFalse);

        await reload(list);
        expect(_uris(list), hasLength(1), reason: 'after a late answer');
        expect(_uris(list), isNot(contains(kind.uri)));
        expect(await spotify.isInLibrary(kind.uri), isFalse);
        expect(library.calls['isInLibrary'], isNull);

        // Once Spotify agrees, its answers count again, such as after the
        // item was added elsewhere.
        library.catchUp();
        await reload(list);
        expect(list.confirmed(kind.uri), isNull);
        await library.addToLibrary(kind.uri);
        await reload(list);
        expect(_uris(list), contains(kind.uri));
        expect(await spotify.isInLibrary(kind.uri), isTrue);
      },
    );

    test('${kind.name} added stays while Spotify answers late', () async {
      final FakeSpotifyLibrary library = _library(withX: false);
      final RotorSpotify spotify = fakeSpotify(library: library);
      final CachedList<Object?> list = kind.list(spotify);
      await list.loadAtLeast(100);

      library.answersLate = true;
      await spotify.setInLibrary(kind.uri, saved: true, item: kind.item);
      expect(_uris(list).first, kind.uri, reason: 'at once');
      expect(await spotify.isInLibrary(kind.uri), isTrue);

      await reload(list);
      expect(_uris(list).first, kind.uri, reason: 'after a late answer');
      expect(_uris(list), hasLength(2));

      library.catchUp();
      await reload(list);
      expect(_uris(list), hasLength(2), reason: 'only once');
      expect(list.confirmed(kind.uri), isNull);
      await library.removeFromLibrary(kind.uri);
      await reload(list);
      expect(_uris(list), hasLength(1));
      expect(await spotify.isInLibrary(kind.uri), isFalse);
    });

    test(
      '${kind.name} added before its list ever loaded shows in it',
      () async {
        final FakeSpotifyLibrary library = _library(withX: false);
        final RotorSpotify spotify = fakeSpotify(library: library);
        library.answersLate = true;
        await spotify.setInLibrary(kind.uri, saved: true, item: kind.item);

        final CachedList<Object?> list = kind.list(spotify);
        await list.loadAtLeast(100);
        expect(_uris(list).first, kind.uri);
        expect(_uris(list), hasLength(2));
      },
    );
  }

  for (final _Kind kind in _kinds) {
    for (final bool saved in <bool>[true, false]) {
      test('${kind.name} ${saved ? 'added' : 'removed'}, then changed back in '
          'the Spotify app before its list loads: Spotify counts again after '
          'the time limit', () async {
        DateTime now = DateTime.utc(2026, 12, 9, 12);
        final FakeSpotifyLibrary library = _library(withX: !saved);
        final RotorSpotify spotify = fakeSpotify(
          library: library,
          clock: () => now,
        );
        final CachedList<Object?> list = kind.list(spotify);
        await list.loadAtLeast(100);
        await spotify.setInLibrary(kind.uri, saved: saved, item: kind.item);
        await (saved
            ? library.removeFromLibrary(kind.uri)
            : library.addToLibrary(kind.uri));
        expect(await spotify.isInLibrary(kind.uri), saved);

        now = now.add(CachedList.confirmedFor);
        expect(await spotify.isInLibrary(kind.uri), !saved);
        await list.loadAtLeast(100);
        expect(_uris(list).contains(kind.uri), !saved);
      });
    }

    test('${kind.name}: a login change while the request runs keeps the '
        "change out of the new login's list", () async {
      final FakeSpotifyLibrary library = _library(withX: false);
      final FakeSpotifyAuth auth = FakeSpotifyAuth(loggedIn: true);
      final RotorSpotify spotify = fakeSpotify(library: library, auth: auth);
      await pumpEventQueue();
      final CachedList<Object?> before = kind.list(spotify);
      await before.loadAtLeast(100);

      library
        ..answersLate = true
        ..gate = Completer<void>();
      final Future<void> change = spotify.setInLibrary(
        kind.uri,
        saved: true,
        item: kind.item,
      );
      await spotify.account.logOut();
      await spotify.account.logIn();
      library.gate!.complete();
      library.gate = null;
      await change;

      final CachedList<Object?> after = kind.list(spotify);
      expect(after, isNot(same(before)));
      expect(after.confirmed(kind.uri), isNull);
      await after.loadAtLeast(100);
      expect(_uris(after), hasLength(1));
      expect(await spotify.isInLibrary(kind.uri), isFalse);
    });
  }

  test(
    'a removal is settled once Spotify lists past where the item was',
    () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        artistList: <SpotifyArtist>[
          _artist,
          for (int i = 0; i < 5; i++)
            SpotifyArtist(id: 'a$i', uri: 'spotify:artist:a$i', name: 'A$i'),
        ],
        pageSize: 1,
      );
      final RotorSpotify spotify = fakeSpotify(library: library);
      final CachedList<SpotifyArtist> list = spotify.followedArtists;
      await list.loadAtLeast(3);
      await spotify.setInLibrary(
        _artist.uri,
        saved: false,
        item: ArtistInfo(_artist),
      );
      expect(list.confirmed(_artist.uri), isFalse);

      await list.loadAtLeast(1);
      expect(list.isComplete, isFalse);
      expect(list.confirmed(_artist.uri), isNull);
    },
  );

  test('a removal stays while Spotify answers late, also with items added '
      'elsewhere in between', () async {
    final List<SpotifyTrack> songs = <SpotifyTrack>[
      for (int i = 0; i < 6; i++) fakeTrack('Song $i'),
    ];
    final FakeSpotifyLibrary library = FakeSpotifyLibrary(
      savedTrackList: songs,
      pageSize: 1,
    );
    final RotorSpotify spotify = fakeSpotify(library: library);
    final CachedList<SpotifyTrack> list = spotify.savedTracks;
    await list.loadAtLeast(3);
    library.answersLate = true;
    final SpotifyTrack removed = songs[1];
    await spotify.setInLibrary(
      removed.uri,
      saved: false,
      item: SongInfo(removed),
    );
    // Liked in the Spotify app, which moves every other song down.
    library.savedTrackList.insertAll(0, <SpotifyTrack>[
      fakeTrack('New 1'),
      fakeTrack('New 2'),
    ]);

    for (int count = 1; count <= 7; count++) {
      await list.loadAtLeast(count);
      expect(_uris(list), isNot(contains(removed.uri)), reason: '$count');
      expect(list.confirmed(removed.uri), isFalse, reason: '$count');
    }

    // Settled by the song after it, before the whole list is in.
    library.catchUp();
    list.refresh();
    await list.loadAtLeast(4);
    expect(list.items[3].uri, songs[2].uri);
    expect(list.isComplete, isFalse);
    expect(list.confirmed(removed.uri), isNull);
  });

  test(
    'a removal whose next item is gone too waits for the whole list',
    () async {
      final List<SpotifyTrack> songs = <SpotifyTrack>[
        for (int i = 0; i < 5; i++) fakeTrack('Song $i'),
      ];
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: songs,
        pageSize: 1,
      );
      final RotorSpotify spotify = fakeSpotify(library: library);
      final CachedList<SpotifyTrack> list = spotify.savedTracks;
      await list.loadAtLeast(3);
      await spotify.setInLibrary(
        songs.first.uri,
        saved: false,
        item: SongInfo(songs.first),
      );
      await library.removeFromLibrary(songs[1].uri);

      await list.loadAtLeast(2);
      expect(list.confirmed(songs.first.uri), isFalse);
      await list.loadAtLeast(100);
      expect(list.confirmed(songs.first.uri), isNull);
    },
  );

  test('a change that runs out while the list loads again leaves it out of '
      'date', () async {
    DateTime now = DateTime.utc(2026, 12, 9, 12);
    int loads = 0;
    late final CachedList<SpotifyArtist> list;
    list = CachedList<SpotifyArtist>(
      () async {
        loads++;
        return SpotifyPage<SpotifyArtist>(
          items: <SpotifyArtist>[_otherArtist],
          total: 2,
          next: () async {
            // Between the pages of the first load after the change.
            if (loads == 2) {
              now = now.add(CachedList.confirmedFor);
              expect(list.confirmed(_artist.uri), isNull);
            }
            return SpotifyPage<SpotifyArtist>(
              items: <SpotifyArtist>[_ann],
              total: 2,
            );
          },
        );
      },
      idOf: (SpotifyArtist artist) => artist.uri,
      clock: () => now,
    );
    await list.loadAtLeast(100);

    // The first page was corrected by a change that no longer counts.
    void listener() {}
    list.addListener(listener);
    list
      ..confirm(_artist.uri, present: true, item: _artist)
      ..request(100);
    await pumpEventQueue();
    expect(loads, 2);
    expect(_uris(list), contains(_artist.uri));
    expect(list.isStale, isTrue);

    list.request(1);
    await pumpEventQueue();
    expect(loads, 3);
    expect(_uris(list), <String>[_otherArtist.uri, _ann.uri]);
    expect(list.isStale, isFalse);
    list.removeListener(listener);
  });

  test('a list with a change Spotify did not show yet loads again when it '
      'opens', () async {
    final FakeSpotifyLibrary library = _library(withX: false);
    final RotorSpotify spotify = fakeSpotify(library: library);
    final CachedList<SpotifyTrack> list = spotify.savedTracks;
    await list.loadAtLeast(100);
    library.answersLate = true;
    await spotify.setInLibrary(_track.uri, saved: true, item: SongInfo(_track));
    await list.loadAtLeast(100);
    expect(list.items.first.position, isNull);

    library.catchUp();
    void listener() {}
    list.addListener(listener);
    list.request(1);
    await pumpEventQueue();
    expect(
      list.items
          .singleWhere((SpotifyTrack track) => track.uri == _track.uri)
          .position,
      isNotNull,
    );
    expect(list.confirmed(_track.uri), isNull);

    // Settled: opening it again asks nothing.
    list.removeListener(listener);
    final int pages = library.pagesLoaded['savedTracks']!;
    list
      ..addListener(listener)
      ..request(1);
    await pumpEventQueue();
    expect(library.pagesLoaded['savedTracks'], pages);
    list.removeListener(listener);
  });

  test('an added item Spotify lists on a later page shows once', () async {
    final FakeSpotifyLibrary library = _library(withX: false);
    final RotorSpotify spotify = fakeSpotify(library: library);
    final CachedList<SpotifyArtist> list = spotify.followedArtists;
    await list.loadAtLeast(100);
    library.answersLate = true;
    await spotify.setInLibrary(
      _artist.uri,
      saved: true,
      item: ArtistInfo(_artist),
    );
    library.artistList.add(_artist);

    await reload(list);
    expect(_uris(list), <String>[_otherArtist.uri, _artist.uri]);
    expect(list.confirmed(_artist.uri), isNull);
  });

  test('a song put first plays on its own until Spotify lists it', () async {
    final FakeSpotifyLibrary library = _library(withX: false);
    final RotorSpotify spotify = fakeSpotify(library: library);
    await spotify.savedTracks.loadAtLeast(100);
    library.answersLate = true;
    await spotify.setInLibrary(_track.uri, saved: true, item: SongInfo(_track));

    final SpotifyTrack added = spotify.savedTracks.items.first;
    // Its place in the list it came from isn't its place in Liked Songs.
    expect(added.position, isNull);
    expect(added.addedAt, isNotNull);
  });

  test('Followed follows a confirmed change over a late answer', () async {
    for (final bool follow in <bool>[true, false]) {
      final FakeSpotifyLibrary library = _library(withX: !follow);
      final RotorSpotify spotify = fakeSpotify(library: library);
      await spotify.followedArtists.loadAtLeast(100);
      library.answersLate = true;
      await spotify.setInLibrary(
        _artist.uri,
        saved: follow,
        item: ArtistInfo(_artist),
      );

      final GetInfoSource info = GetInfoSource(spotify, ArtistInfo(_artist));
      await pumpEventQueue();
      final ListItem followed = info.value.items.singleWhere(
        (ListItem row) => row.title == GetInfo.followedLabel,
      );
      expect(followed.detail, follow ? 'Yes' : 'No');
      info.dispose();
    }
  });
}
