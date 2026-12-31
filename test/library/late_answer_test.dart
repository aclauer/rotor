import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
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
