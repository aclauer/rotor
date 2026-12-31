import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/library_sort.dart';
import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/library/smart_playlists.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';

List<SpotifyTrack> _tracks(int count) => <SpotifyTrack>[
  for (int i = 1; i <= count; i++) fakeTrack('Song $i'),
];

ListItem _row(SpotifyTrack track) => ListItem(title: track.name);

List<String> _titles(ListSource source) =>
    source.value.items.map((ListItem item) => item.title).toList();

final SpotifyAlbum fakeAlbum = SpotifyAlbum(
  id: 'gone',
  uri: 'spotify:album:gone',
  name: 'Gone',
);

void main() {
  group('CachedList', () {
    test('loadAtLeast loads only the pages needed, once', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(25),
        pageSize: 10,
      );
      // Nobody shows the list: it still loads as far as asked.
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
      );

      await list.loadAtLeast(12);
      expect(list.items, hasLength(20));
      expect(library.pagesLoaded['savedTracks'], 2);

      await list.loadAtLeast(20);
      expect(library.pagesLoaded['savedTracks'], 2);

      await list.loadAtLeast(100);
      expect(list.items, hasLength(25));
      expect(list.isComplete, isTrue);
    });

    test('loadAtLeast waits for a load already running', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(5),
      );
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
      )..request(1);

      await list.loadAtLeast(1);
      expect(list.items, hasLength(5));
      expect(library.calls['savedTracks'], 1);
    });

    test('loadAtLeast throws the error, also within the retry gap', () async {
      DateTime now = DateTime(2026);
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(5),
      );
      library.errors['savedTracks'] = const SpotifyApiFailed(500);
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
        clock: () => now,
      );

      await expectLater(list.loadAtLeast(1), throwsA(isA<SpotifyApiFailed>()));
      library.errors.remove('savedTracks');
      // Too soon to try again: no request.
      await expectLater(list.loadAtLeast(1), throwsA(isA<SpotifyApiFailed>()));
      expect(library.calls['savedTracks'], 1);

      now = now.add(CachedList.defaultRetryGap);
      await list.loadAtLeast(1);
      expect(list.items, hasLength(5));
    });

    test('loadAtLeast on a cancelled list fails', () async {
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        FakeSpotifyLibrary(savedTrackList: _tracks(5)).savedTracks,
      )..cancel();

      await expectLater(
        list.loadAtLeast(1),
        throwsA(isA<SpotifyNotLoggedIn>()),
      );
    });

    test('loads pages only as far as requested', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(25),
        pageSize: 10,
      );
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
      )..addListener(() {});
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

    test('starts with a first page it was given', () async {
      int laterPages = 0;
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        () async => fail('The first page was given'),
        first: SpotifyPage<SpotifyTrack>(
          items: _tracks(2),
          total: 3,
          next: () async {
            laterPages++;
            return SpotifyPage<SpotifyTrack>(items: _tracks(1), total: 3);
          },
        ),
      )..addListener(() {});
      expect(list.items, hasLength(2));
      expect(list.isComplete, isFalse);
      expect(list.isStarted, isFalse);

      list.request(2);
      await pumpEventQueue();
      expect(laterPages, 0);
      expect(list.isLoading, isFalse);

      list.request(3);
      await pumpEventQueue();
      expect(laterPages, 1);
      expect(list.items, hasLength(3));
      expect(list.isComplete, isTrue);
    });

    test('a request while warming takes over, errors included', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(30),
        pageSize: 10,
      )..gate = Completer<void>();
      final List<Object> heard = <Object>[];
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
        onError: heard.add,
      )..addListener(() {});
      final Future<bool> warmed = list.warm();
      expect(list.isLoading, isTrue);
      expect(list.isStarted, isFalse);
      // Opened while the first page loads: it asks for more.
      list.request(15);
      library.gate!.complete();
      expect(await warmed, isTrue);
      await pumpEventQueue();
      expect(list.items, hasLength(20));

      // A failed warm nobody asked for leaves no error; one asked for does.
      final FakeSpotifyLibrary failing = FakeSpotifyLibrary();
      failing.errors['savedTracks'] = const SpotifyApiUnreachable('offline');
      final CachedList<SpotifyTrack> quiet = CachedList<SpotifyTrack>(
        failing.savedTracks,
        onError: heard.add,
      );
      expect(await quiet.warm(), isFalse);
      expect(quiet.error, isNull);
      expect(heard, hasLength(1));

      final CachedList<SpotifyTrack> opened = CachedList<SpotifyTrack>(
        failing.savedTracks,
      )..addListener(() {});
      final Future<bool> warming = opened.warm();
      opened.request(5);
      expect(await warming, isFalse);
      expect(opened.error, isA<SpotifyApiUnreachable>());

      // Nothing to do for a list already asked for.
      expect(await opened.warm(), isTrue);
      expect(failing.calls['savedTracks'], 2);
    });

    test('warming waits for a load already running', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(30),
        pageSize: 10,
      )..gate = Completer<void>();
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
      )..addListener(() {});
      list.request(15);
      bool warmed = false;
      unawaited(list.warm().then((bool ok) => warmed = ok));
      await pumpEventQueue();
      expect(warmed, isFalse);

      library.gate!.complete();
      await pumpEventQueue();
      expect(warmed, isTrue);
      expect(list.items, hasLength(20));
      // It didn't load a page of its own.
      expect(library.calls['savedTracks'], 2);
    });

    test('a larger request while loading loads further', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(40),
        pageSize: 10,
      )..gate = Completer<void>();
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
      )..addListener(() {});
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

  group('CachedList stops', () {
    test('paging when nobody listens any more', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(100),
        pageSize: 10,
      );
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
      );
      void listener() {}
      // Leaves after the third page, like MENU while Songs loads.
      late void Function() leaving;
      leaving = () {
        if (list.items.length >= 30) {
          list.removeListener(leaving);
        }
      };
      list
        ..addListener(leaving)
        ..request(CachedListSource.everything);
      await pumpEventQueue();
      final int pages = library.pagesLoaded['savedTracks']!;
      expect(pages, 3);
      expect(list.isLoading, isFalse);
      expect(list.isComplete, isFalse);

      // A small request later doesn't inherit the old "everything".
      list
        ..addListener(listener)
        ..request(list.items.length + 1);
      await pumpEventQueue();
      expect(library.pagesLoaded['savedTracks'], pages + 1);
    });

    test('for good after cancel, dropping a page on its way', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(30),
        pageSize: 10,
      )..gate = Completer<void>();
      final List<Object> errors = <Object>[];
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
        onError: errors.add,
      )..addListener(() {});
      list.request(25);
      list.cancel();
      library.gate!.complete();
      await pumpEventQueue();

      expect(list.items, isEmpty);
      expect(library.pagesLoaded['savedTracks'], 1);
      list.request(25);
      await pumpEventQueue();
      expect(library.pagesLoaded['savedTracks'], 1);
      expect(errors, isEmpty);
    });

    test('cancel replaces an error that isn\'t about the login', () async {
      for (final (Exception failure, Type kept) in <(Exception, Type)>[
        (const SpotifyApiUnreachable('offline'), SpotifyNotLoggedIn),
        (const SpotifyAuthFailed('offline'), SpotifyNotLoggedIn),
        (const SpotifySessionExpired(), SpotifySessionExpired),
      ]) {
        final FakeSpotifyLibrary library = FakeSpotifyLibrary()
          ..errors['savedTracks'] = failure;
        final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
          library.savedTracks,
        )..request(1);
        await pumpEventQueue();
        expect(list.error, failure);

        list.cancel();

        expect(list.error.runtimeType, kept);
      }
    });

    test('cancel shows the login ended on a screen still open', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(5),
      )..gate = Completer<void>();
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
      );
      final CachedListSource<SpotifyTrack> source =
          CachedListSource<SpotifyTrack>(list, _row);
      int notified = 0;
      source
        ..addListener(() => notified++)
        ..request(5);
      expect(source.value.isLoading, isTrue);
      final int before = notified;

      list.cancel();

      expect(notified, greaterThan(before));
      expect(source.value.isLoading, isFalse);
      expect(source.value.error, isA<SpotifyNotLoggedIn>());
      expect(source.value.errorMessage, const SpotifyNotLoggedIn().message);
      expect(list.isErrorPermanent, isTrue);

      // The page on its way changes nothing.
      library.gate!.complete();
      await pumpEventQueue();
      expect(source.value.items, isEmpty);
      expect(source.value.error, isA<SpotifyNotLoggedIn>());
      source.dispose();
    });

    test('LibraryCache.clear cancels every list', () {
      final LibraryCache cache = LibraryCache();
      final CachedList<SpotifyTrack> list = cache.list<SpotifyTrack>(
        'savedTracks',
        FakeSpotifyLibrary().savedTracks,
      );
      cache.clear();
      expect(list.isCancelled, isTrue);
    });
  });

  test('a rate limit waits as long as Spotify asked', () async {
    DateTime now = DateTime(2026, 11, 30, 10);
    final FakeSpotifyLibrary library = FakeSpotifyLibrary(
      savedTrackList: _tracks(5),
    );
    library.errors['savedTracks'] = const SpotifyRateLimited(
      retryAfter: Duration(seconds: 45),
    );
    final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
      library.savedTracks,
      clock: () => now,
    )..addListener(() {});
    list.request(5);
    await pumpEventQueue();
    expect(library.calls['savedTracks'], 1);
    library.errors.clear();

    now = now.add(const Duration(seconds: 44));
    list.request(5);
    await pumpEventQueue();
    expect(library.calls['savedTracks'], 1);

    now = now.add(const Duration(seconds: 1));
    list.request(5);
    await pumpEventQueue();
    expect(library.calls['savedTracks'], 2);
    expect(list.items, hasLength(5));
  });

  group('a used-up quota', () {
    test('is not retried until the quota gap passes', () async {
      DateTime now = DateTime(2026, 11, 30, 10);
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(5),
      );
      library.errors['savedTracks'] = const SpotifyQuotaExceeded();
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
        clock: () => now,
      )..addListener(() {});
      list.request(5);
      await pumpEventQueue();
      expect(library.calls['savedTracks'], 1);
      expect(list.error, isA<SpotifyQuotaExceeded>());
      expect(list.isErrorPermanent, isFalse);
      library.errors.clear();

      // Well past the usual 2 s gap, but within the quota gap.
      now = now.add(const Duration(seconds: 59));
      list.request(5);
      await pumpEventQueue();
      expect(library.calls['savedTracks'], 1);

      now = now.add(const Duration(seconds: 1));
      list.request(5);
      await pumpEventQueue();
      expect(library.calls['savedTracks'], 2);
      expect(list.items, hasLength(5));
    });

    test('waits longer when Spotify asks', () {
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        FakeSpotifyLibrary().savedTracks,
        quotaRetryGap: const Duration(seconds: 30),
      );
      expect(
        list.retryGapAfter(const SpotifyQuotaExceeded()),
        const Duration(seconds: 30),
      );
      expect(
        list.retryGapAfter(
          const SpotifyQuotaExceeded(retryAfter: Duration(seconds: 10)),
        ),
        const Duration(seconds: 30),
      );
      expect(
        list.retryGapAfter(
          const SpotifyQuotaExceeded(retryAfter: Duration(minutes: 5)),
        ),
        const Duration(minutes: 5),
      );
      expect(
        list.retryGapAfter(const SpotifyApiUnreachable('offline')),
        CachedList.defaultRetryGap,
      );
    });

    test('shows its message', () {
      expect(
        libraryErrorMessage(const SpotifyQuotaExceeded()),
        const SpotifyQuotaExceeded().message,
      );
    });
  });

  test('a 404 is never retried', () async {
    final FakeSpotifyLibrary library = FakeSpotifyLibrary();
    library.errors['albumTracks'] = const SpotifyApiNotFound();
    final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
      () => library.albumTracks(fakeAlbum),
      retryGap: Duration.zero,
    )..addListener(() {});
    list.request(10);
    await pumpEventQueue();
    library.errors.clear();
    list.request(10);
    await pumpEventQueue();
    expect(library.calls['albumTracks'], 1);
    expect(list.error, isA<SpotifyApiNotFound>());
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

    group('detail lists', () {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary();
      CachedList<SpotifyTrack> album(LibraryCache cache, String id) =>
          cache.list<SpotifyTrack>('album:$id', library.savedTracks);

      test('keeps only the most recently used', () {
        final LibraryCache cache = LibraryCache(maxDetailLists: 2);
        final CachedList<SpotifyTrack> a = album(cache, 'a');
        album(cache, 'b');
        // Using a makes b the least recently used.
        expect(album(cache, 'a'), same(a));
        album(cache, 'c');
        expect(cache.contains('album:a'), isTrue);
        expect(cache.contains('album:b'), isFalse);
        expect(cache.contains('album:c'), isTrue);
        // A forgotten list is made again when asked for.
        expect(album(cache, 'b'), isNotNull);
        expect(cache.contains('album:a'), isFalse);
      });

      test('never forgets a list a screen shows', () {
        final LibraryCache cache = LibraryCache(maxDetailLists: 1);
        final CachedListSource<SpotifyTrack> screen =
            CachedListSource<SpotifyTrack>(album(cache, 'shown'), _row);
        album(cache, 'b');
        album(cache, 'c');
        expect(cache.contains('album:shown'), isTrue);
        expect(cache.contains('album:b'), isFalse);
        expect(cache.contains('album:c'), isTrue);

        // Once the screen closes, it can go.
        screen.dispose();
        album(cache, 'd');
        expect(cache.contains('album:shown'), isFalse);
        expect(cache.contains('album:c'), isFalse);
        expect(cache.contains('album:d'), isTrue);
      });

      test('keeps a list still loading, so clear cancels it', () async {
        final FakeSpotifyLibrary slow = FakeSpotifyLibrary(
          savedTrackList: _tracks(3),
        )..gate = Completer<void>();
        final LibraryCache cache = LibraryCache(maxDetailLists: 1);
        final CachedList<SpotifyTrack> loading = cache.list<SpotifyTrack>(
          'album:loading',
          slow.savedTracks,
        );
        // Opened and closed while its page loads.
        final CachedListSource<SpotifyTrack> screen =
            CachedListSource<SpotifyTrack>(loading, _row)..request(3);
        screen.dispose();
        expect(loading.isLoading, isTrue);

        album(cache, 'b');
        expect(cache.contains('album:loading'), isTrue);
        // Opening it again uses the same list, with no second request.
        expect(
          cache.list<SpotifyTrack>('album:loading', slow.savedTracks),
          same(loading),
        );

        cache.clear();
        slow.gate!.complete();
        await pumpEventQueue();
        expect(loading.isCancelled, isTrue);
        expect(loading.items, isEmpty);
        expect(slow.calls['savedTracks'], 1);
      });

      test('forgets a list once it has loaded', () async {
        final FakeSpotifyLibrary slow = FakeSpotifyLibrary(
          savedTrackList: _tracks(3),
        )..gate = Completer<void>();
        final LibraryCache cache = LibraryCache(maxDetailLists: 1);
        cache.list<SpotifyTrack>('album:a', slow.savedTracks).request(3);
        album(cache, 'b');
        expect(cache.contains('album:a'), isTrue);
        slow.gate!.complete();
        await pumpEventQueue();
        album(cache, 'c');
        expect(cache.contains('album:a'), isFalse);
        expect(cache.contains('album:b'), isFalse);
        expect(cache.contains('album:c'), isTrue);
      });

      test('passes the gaps to its lists', () {
        final LibraryCache cache = LibraryCache(
          retryGap: const Duration(seconds: 5),
          quotaRetryGap: const Duration(minutes: 2),
        );
        final CachedList<SpotifyTrack> list = album(cache, 'a');
        expect(list.retryGap, const Duration(seconds: 5));
        expect(list.quotaRetryGap, const Duration(minutes: 2));
        expect(
          cache.uncached<SpotifyTrack>(library.savedTracks).quotaRetryGap,
          const Duration(minutes: 2),
        );
      });

      test('the top lists are always kept', () {
        final LibraryCache cache = LibraryCache(maxDetailLists: 1);
        final CachedList<SpotifyTrack> liked = cache.list<SpotifyTrack>(
          'savedTracks',
          library.savedTracks,
        );
        album(cache, 'a');
        album(cache, 'b');
        expect(
          cache.list<SpotifyTrack>('savedTracks', library.savedTracks),
          same(liked),
        );
        expect(cache.length, 2);
      });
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
            sort: sortedBy(
              (SpotifyTrack a, SpotifyTrack b) =>
                  a.name.toLowerCase().compareTo(b.name.toLowerCase()),
            ),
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

  test('uncached lists load each time, and clear stops them', () async {
    final LibraryCache cache = LibraryCache();
    int loads = 0;
    Future<SpotifyPage<SpotifyTrack>> load() async {
      loads++;
      return SpotifyPage<SpotifyTrack>(items: <SpotifyTrack>[], total: 0);
    }

    final CachedList<SpotifyTrack> first = cache.uncached<SpotifyTrack>(load);
    final CachedList<SpotifyTrack> second = cache.uncached<SpotifyTrack>(load);
    expect(identical(first, second), isFalse);
    expect(cache.length, 0);
    first.request(1);
    second.request(1);
    await pumpEventQueue();
    expect(loads, 2);

    cache.clear();
    expect(first.isCancelled, isTrue);
    expect(second.isCancelled, isTrue);
  });

  group('refresh', () {
    test(
      'keeps the items until the new ones are in, then swaps them',
      () async {
        final FakeSpotifyLibrary library = FakeSpotifyLibrary(
          savedTrackList: _tracks(25),
          pageSize: 10,
        );
        final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
          library.savedTracks,
        );
        final CachedListSource<SpotifyTrack> source =
            CachedListSource<SpotifyTrack>(list, _row);
        source.request(15);
        await pumpEventQueue();
        expect(list.items, hasLength(20));

        library.savedTrackList.removeAt(0);
        final Completer<void> gate = library.gate = Completer<void>();
        list.refresh();
        expect(list.isLoading, isTrue);
        // The old rows stay while the new ones load.
        expect(_titles(source).first, 'Song 1');
        expect(source.value.items, hasLength(20));

        gate.complete();
        await pumpEventQueue();
        // As many rows as before, loaded again from the start.
        expect(list.generation, 1);
        expect(_titles(source), <String>[
          for (int i = 2; i <= 21; i++) 'Song $i',
        ]);
        expect(list.isLoading, isFalse);
        source.dispose();
      },
    );

    test('drops a load that was running', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(3),
      );
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
      )..addListener(() {});
      final Completer<void> gate = library.gate = Completer<void>();
      list.request(1);
      list.refresh();
      library.savedTrackList.removeAt(0);
      gate.complete();
      await pumpEventQueue();

      expect(list.items.map((SpotifyTrack t) => t.name), <String>[
        'Song 2',
        'Song 3',
      ]);
    });

    test('a list no screen shows loads again when next asked', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(3),
      );
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
      );
      list.request(10);
      await pumpEventQueue();
      expect(library.pagesLoaded['savedTracks'], 1);

      library.savedTrackList.add(fakeTrack('Song 4'));
      list.refresh();
      await pumpEventQueue();
      expect(library.pagesLoaded['savedTracks'], 1);

      list.request(1);
      await pumpEventQueue();
      expect(library.pagesLoaded['savedTracks'], 2);
      expect(list.items, hasLength(4));
    });

    test('a failed refresh keeps the items and tries again later', () async {
      DateTime now = DateTime.utc(2026);
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(3),
      );
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
        clock: () => now,
      )..addListener(() {});
      list.request(10);
      await pumpEventQueue();

      library.errors['savedTracks'] = const SpotifyApiFailed(500);
      list.refresh();
      await pumpEventQueue();
      expect(list.items, hasLength(3));
      expect(list.error, isA<SpotifyApiFailed>());

      library.errors.remove('savedTracks');
      library.savedTrackList.removeAt(0);
      now = now.add(CachedList.defaultRetryGap);
      list.request(1);
      await pumpEventQueue();
      expect(list.items, hasLength(2));
      expect(list.error, isNull);
    });

    test('a list that never loaded has nothing to refresh', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(3),
      );
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
      )..addListener(() {});
      list.refresh();
      await pumpEventQueue();
      expect(library.calls['savedTracks'], isNull);
      expect(list.generation, 0);
    });

    test('LibraryCache.refresh refreshes only a kept list', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(3),
      );
      final LibraryCache cache = LibraryCache();
      cache.refresh('savedTracks');
      expect(cache.contains('savedTracks'), isFalse);

      final CachedList<SpotifyTrack> list = cache.list<SpotifyTrack>(
        'savedTracks',
        library.savedTracks,
      )..addListener(() {});
      list.request(1);
      await pumpEventQueue();
      cache.refresh('savedTracks');
      await pumpEventQueue();
      expect(library.pagesLoaded['savedTracks'], 2);
      expect(list.generation, 1);
    });

    test('a sorted source shows the new items in order', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: <SpotifyTrack>[fakeTrack('Bravo'), fakeTrack('Delta')],
        pageSize: 1,
      );
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
      );
      final CachedListSource<SpotifyTrack> source =
          CachedListSource<SpotifyTrack>(
            list,
            _row,
            sort: LibrarySorting.songs(LibrarySort.title)?.sortedIndexes,
          );
      source.request(1);
      await pumpEventQueue();
      expect(_titles(source), <String>['Bravo', 'Delta']);

      library.savedTrackList
        ..insert(0, fakeTrack('Charlie'))
        ..insert(0, fakeTrack('Alpha'));
      list.refresh();
      await pumpEventQueue();
      expect(_titles(source), <String>['Alpha', 'Bravo', 'Charlie', 'Delta']);
      source.dispose();
    });

    test('a fully loaded list doesn\'t say it\'s loading meanwhile', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(3),
      );
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
      );
      final CachedListSource<SpotifyTrack> source =
          CachedListSource<SpotifyTrack>(list, _row);
      source.request(10);
      await pumpEventQueue();
      expect(source.value.isLoading, isFalse);

      final Completer<void> gate = library.gate = Completer<void>();
      list.refresh();
      expect(list.isRefreshing, isTrue);
      expect(source.value.isLoading, isFalse);
      expect(source.value.items, hasLength(3));

      gate.complete();
      await pumpEventQueue();
      expect(list.isRefreshing, isFalse);
      expect(source.value.isLoading, isFalse);
      source.dispose();
    });

    test('an empty list says it\'s loading meanwhile', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: <SpotifyTrack>[],
      );
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
      );
      final CachedListSource<SpotifyTrack> source =
          CachedListSource<SpotifyTrack>(list, _row);
      source.request(10);
      await pumpEventQueue();
      expect(source.value.isLoading, isFalse);

      library.savedTrackList.add(fakeTrack('New'));
      final Completer<void> gate = library.gate = Completer<void>();
      list.refresh();
      expect(source.value.isLoading, isTrue);

      gate.complete();
      await pumpEventQueue();
      expect(_titles(source), <String>['New']);
      expect(source.value.isLoading, isFalse);
      source.dispose();
    });

    test('a list with more pages still says it\'s loading meanwhile', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(25),
        pageSize: 10,
      );
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
      );
      final CachedListSource<SpotifyTrack> source =
          CachedListSource<SpotifyTrack>(list, _row);
      source.request(5);
      await pumpEventQueue();
      expect(source.value.isLoading, isTrue);

      library.gate = Completer<void>();
      list.refresh();
      expect(source.value.isLoading, isTrue);
      source.dispose();
    });

    test('a smart playlist with all its rows doesn\'t say it\'s loading '
        'meanwhile', () async {
      final FakeSpotifyLibrary library = FakeSpotifyLibrary(
        savedTrackList: _tracks(3),
      );
      final CachedList<SpotifyTrack> list = CachedList<SpotifyTrack>(
        library.savedTracks,
      );
      final DerivedListSource<SpotifyTrack> source =
          DerivedListSource<SpotifyTrack>(
            list,
            select: (List<SpotifyTrack> loaded) => loaded.take(2).toList(),
            isEnough: (List<SpotifyTrack> loaded) => loaded.length >= 2,
            row: _row,
          );
      source.request(10);
      await pumpEventQueue();
      expect(_titles(source), <String>['Song 1', 'Song 2']);
      expect(source.value.isLoading, isFalse);

      final Completer<void> gate = library.gate = Completer<void>();
      list.refresh();
      expect(list.isRefreshing, isTrue);
      expect(source.value.isLoading, isFalse);
      expect(_titles(source), <String>['Song 1', 'Song 2']);

      library.savedTrackList.removeAt(0);
      gate.complete();
      await pumpEventQueue();
      expect(_titles(source), <String>['Song 2', 'Song 3']);
      expect(source.value.isLoading, isFalse);
      source.dispose();
    });
  });

  group('total', () {
    // Pages of [items] numbers each, from a list Spotify counts as [total]
    // entries, with [skips] entries skipped on each page.
    SpotifyPage<int> page(
      int index, {
      required int pages,
      required int total,
      required int items,
      required int skips,
    }) => SpotifyPage<int>(
      items: <int>[for (int i = 0; i < items; i++) index * items + i],
      total: total,
      skippedByReason: <SpotifySkipReason, int>{
        if (skips > 0) SpotifySkipReason.localFile: skips,
      },
      next: index + 1 < pages
          ? () async => page(
              index + 1,
              pages: pages,
              total: total,
              items: items,
              skips: skips,
            )
          : null,
    );

    test('is null before a page loads', () {
      final CachedList<int> list = CachedList<int>(
        () async => page(0, pages: 1, total: 3, items: 3, skips: 0),
      );
      expect(list.total, isNull);
    });

    test(
      'subtracts skipped entries as pages load, then is the count',
      () async {
        // 3 pages of 8 entries: 6 items and 2 skipped on each.
        final CachedList<int> list = CachedList<int>(
          () async => page(0, pages: 3, total: 24, items: 6, skips: 2),
        );
        final List<int?> totals = <int?>[];
        list.addListener(() => totals.add(list.total));

        list.request(1);
        await pumpEventQueue();
        expect(list.total, 22);
        list.request(7);
        await pumpEventQueue();
        expect(list.total, 20);
        list.request(100);
        await pumpEventQueue();
        expect(list.isComplete, isTrue);
        expect(list.total, 18);
        expect(list.items, hasLength(18));

        final List<int> known = totals.whereType<int>().toList();
        for (int i = 1; i < known.length; i++) {
          expect(known[i], lessThanOrEqualTo(known[i - 1]), reason: '$known');
        }
      },
    );

    test('a list without skips counts Spotify\'s total', () async {
      final CachedList<int> list = CachedList<int>(
        () async => page(0, pages: 2, total: 10, items: 5, skips: 0),
      );
      list.request(1);
      await pumpEventQueue();
      expect(list.isComplete, isFalse);
      expect(list.total, 10);
    });
  });
}
