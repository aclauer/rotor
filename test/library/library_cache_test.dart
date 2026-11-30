import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';

List<SpotifyTrack> _tracks(int count) => <SpotifyTrack>[
  for (int i = 1; i <= count; i++) fakeTrack('Song $i'),
];

ListItem _row(SpotifyTrack track) => ListItem(title: track.name);

List<String> _titles(ListSource source) =>
    source.value.items.map((ListItem item) => item.title).toList();

void main() {
  group('CachedList', () {
    test('loads pages only as far as requested', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(25),
        pageSize: 10,
      );
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
      );
      expect(list.isStarted, isFalse);

      list.request(12);
      expect(list.isLoading, isTrue);
      await pumpEventQueue();
      expect(list.items, hasLength(20));
      expect(library.pagesLoaded['savedTracks'], 2);
      expect(list.isComplete, isFalse);

      // Already loaded: nothing.
      list.request(20);
      await pumpEventQueue();
      expect(library.pagesLoaded['savedTracks'], 2);

      list.request(100);
      await pumpEventQueue();
      expect(list.items, hasLength(25));
      expect(list.isComplete, isTrue);
      expect(library.pagesLoaded['savedTracks'], 3);
    });

    test('a larger request while loading loads further', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(40),
        pageSize: 10,
      )..gate = Completer<void>();
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
      );
      list
        ..request(5)
        ..request(35);
      library.gate!.complete();
      await pumpEventQueue();
      expect(list.items, hasLength(40));
    });

    test('keeps the rows after an error and retries after the gap', () async {
      DateTime now = DateTime(2026, 11, 29, 12);
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(30),
        pageSize: 10,
      );
      final List<Object> errors = <Object>[];
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
        onError: errors.add,
        clock: () => now,
      );
      list.request(5);
      await pumpEventQueue();
      expect(list.items, hasLength(10));

      library.errors['savedTracks'] = const SpotifyApiUnreachable('Offline.');
      list.request(15);
      await pumpEventQueue();
      expect(list.error, isA<SpotifyApiUnreachable>());
      expect(list.isLoading, isFalse);
      expect(list.items, hasLength(10));
      expect(errors, hasLength(1));

      // Within the gap, requests are ignored and the error stays.
      now = now.add(const Duration(milliseconds: 1500));
      for (int i = 0; i < 24; i++) {
        list.request(15);
      }
      await pumpEventQueue();
      expect(errors, hasLength(1));
      expect(list.error, isNotNull);

      // After it, the next request tries again.
      library.errors.clear();
      now = now.add(const Duration(milliseconds: 600));
      list.request(15);
      expect(list.isLoading, isTrue);
      expect(list.error, isNull);
      await pumpEventQueue();
      expect(list.items, hasLength(20));
      expect(list.error, isNull);
    });

    test('a playlist Spotify won\'t share is never retried', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary();
      library.errors['playlistTracks'] = const SpotifyPlaylistNotReadable();
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        () => library.playlistTracks('theirs'),
        clock: () => DateTime(2026),
      );
      list.request(10);
      await pumpEventQueue();
      expect(list.isErrorPermanent, isTrue);

      library.errors.clear();
      list.request(10);
      expect(list.isLoading, isFalse);
      expect(list.error, isA<SpotifyPlaylistNotReadable>());
    });
  });

  group('LibraryCache', () {
    test('keeps one list per key until cleared', () {
      final LibraryCache cache = LibraryCache();
      final FakeSpotifyLibrary library = FakeSpotifyLibrary();
      final CachedList<SpotifyTrack> first = cache.list<SpotifyTrack>(
        'savedTracks',
        library.savedTracks,
      );
      expect(
        cache.list<SpotifyTrack>('savedTracks', library.savedTracks),
        same(first),
      );
      cache.clear();
      expect(cache.length, 0);
      expect(
        cache.list<SpotifyTrack>('savedTracks', library.savedTracks),
        isNot(same(first)),
      );
    });
  });

  group('CachedListSource', () {
    test('follows the ListSource contract', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(15),
        pageSize: 10,
      );
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
        retryGap: Duration.zero,
      );
      final CachedListSource<SpotifyTrack> source =
          CachedListSource<SpotifyTrack>(list, _row);
      int notified = 0;
      source.addListener(() => notified++);

      // Not loaded yet counts as loading.
      expect(source.value.isLoading, isTrue);
      expect(source.value.items, isEmpty);

      source.request(5);
      await pumpEventQueue();
      expect(_titles(source), hasLength(10));
      expect(source.value.isLoading, isTrue);
      expect(notified, greaterThan(0));

      library.errors['savedTracks'] = const SpotifyApiUnreachable('Offline.');
      source.request(12);
      await pumpEventQueue();
      expect(source.value.items, hasLength(10));
      expect(source.value.isLoading, isFalse);
      expect(source.value.errorMessage, 'Offline.');

      library.errors.clear();
      source.request(12);
      await pumpEventQueue();
      expect(source.value.items, hasLength(15));
      expect(source.value.isLoading, isFalse);
      expect(source.value.error, isNull);

      source.dispose();
      // The list outlives the source, for the next screen.
      expect(list.items, hasLength(15));
    });

    test('a sorted source shows rows only once every page loaded', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: <SpotifyTrack>[
          fakeTrack('beta'),
          fakeTrack('Alpha', artist: 'Second'),
          fakeTrack('gamma'),
          fakeTrack('alpha', artist: 'First'),
          fakeTrack('Alpha', artist: 'second'),
        ],
        pageSize: 2,
      );
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
      );
      final List<SpotifyTrack> seen = <SpotifyTrack>[];
      final CachedListSource<SpotifyTrack> source =
          CachedListSource<SpotifyTrack>(
            list,
            (SpotifyTrack track) {
              seen.add(track);
              return ListItem(title: track.name, detail: track.artistNames);
            },
            sort: (SpotifyTrack a, SpotifyTrack b) =>
                a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          );

      source.request(1);
      expect(source.value.items, isEmpty);
      expect(source.value.isLoading, isTrue);
      await pumpEventQueue();

      expect(library.pagesLoaded['savedTracks'], 3);
      expect(source.value.isLoading, isFalse);
      // Equal titles keep Spotify's order.
      expect(
        source.value.items.map((ListItem i) => '${i.title}/${i.detail}'),
        <String>[
          'Alpha/Second',
          'alpha/First',
          'Alpha/second',
          'beta/Test Artist',
          'gamma/Test Artist',
        ],
      );
      expect(seen, hasLength(5));
      source.dispose();
    });
  });

  test('libraryErrorMessage uses the exception\'s message', () {
    expect(
      libraryErrorMessage(const SpotifyApiUnreachable('Could not reach.')),
      'Could not reach.',
    );
    expect(libraryErrorMessage(StateError('bug')), isNull);
  });

  test('pages can come from SpotifyPage directly', () async {
    // A list with no items is complete after one page.
    final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
      () async => SpotifyPage<SpotifyTrack>(items: <SpotifyTrack>[], total: 0),
    );
    list.request(10);
    await pumpEventQueue();
    expect(list.isComplete, isTrue);
    expect(list.items, isEmpty);
  });
}
