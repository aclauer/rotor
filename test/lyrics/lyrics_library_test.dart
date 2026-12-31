import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart' hide test;

import 'package:rotor/src/lyrics/lrclib.dart';
import 'package:rotor/src/lyrics/lyrics.dart';
import 'package:rotor/src/lyrics/lyrics_library.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../support/fake_lyrics.dart';
import '../support/fake_time.dart';

SongFacts _song(String title) => SongFacts(
  title: title,
  artist: 'The Placeholders',
  album: 'Night Routes',
  duration: const Duration(minutes: 3),
);

const LyricsText _made = LyricsText(LyricsKind.plain, 'made up');

/// A store that always fails.
class _BrokenStore implements LyricsStore {
  @override
  Future<String?> read() => Future<String?>.error(StateError('broken'));

  @override
  Future<void> write(String? document) =>
      Future<void>.error(StateError('broken'));
}

void main() {
  late FakeLyricsSource source;
  late MemoryLyricsStore store;
  late LyricsLibrary library;

  LyricsLibrary open() => LyricsLibrary(source: source, store: store);

  setUpInFakeTime(() {
    source = FakeLyricsSource(_made);
    store = MemoryLyricsStore();
    library = open();
  });

  test('looks a song up once, also after a relaunch', () async {
    await Future.wait(<Future<Lyrics>>[
      library.load('a', _song('A')),
      library.load('a', _song('A')),
    ]);
    await library.load('a', _song('A'));
    final Lyrics lyrics = await open().load('a', _song('A'));

    expect(source.lookups, <String>['A']);
    expect((lyrics as PlainLyrics).lines.single.text, 'made up');
  });

  test('a failure is not kept', () async {
    source.error = LyricsFailure.unreachable;
    await expectLater(
      library.load('a', _song('A')),
      throwsA(LyricsFailure.unreachable),
    );
    source.error = null;
    expect(await library.load('a', _song('A')), isA<PlainLyrics>());
    expect(source.lookups, hasLength(2));
  });

  test('a song without lyrics is asked for again sooner', () async {
    source.answers['None'] = const LyricsText(LyricsKind.none);
    final DateTime start = DateTime(2030);
    DateTime now = start;
    await withClock(Clock(() => now), () async {
      await library.load('a', _song('A'));
      await library.load('none', _song('None'));

      now = start.add(LyricsLibrary.keepUnsureFor);
      expect(await library.kept('none'), isA<NoLyrics>());
      now = now.add(const Duration(seconds: 1));
      expect(await library.kept('none'), isNull);
      expect(await library.kept('a'), isA<PlainLyrics>());

      now = start.add(LyricsLibrary.keepFor + const Duration(seconds: 1));
      expect(await library.kept('a'), isNull);
    });
  });

  test('provisional lyrics are kept a day, also after a relaunch', () async {
    source.answers['Unsure'] = const LyricsText.provisional('made up');
    DateTime now = DateTime(2030);
    await withClock(Clock(() => now), () async {
      expect(await library.load('unsure', _song('Unsure')), isA<PlainLyrics>());
      await library.load('sure', _song('Sure'));
      library = open();

      now = now.add(LyricsLibrary.keepUnsureFor);
      expect(await library.kept('unsure'), isA<PlainLyrics>());
      now = now.add(const Duration(seconds: 1));
      expect(await library.kept('unsure'), isNull);
      expect(await library.kept('sure'), isA<PlainLyrics>());

      // The next lookup can find better ones.
      source.answers['Unsure'] = LyricsText(LyricsKind.synced, fakeLrc(3));
      expect(
        await library.load('unsure', _song('Unsure')),
        isA<SyncedLyrics>(),
      );
    });
  });

  test('keeps the songs shown last, within its limits', () async {
    for (int i = 0; i < LyricsLibrary.maxSongs; i++) {
      await library.load('$i', _song('$i'));
    }
    // Shown again, so it isn't the oldest.
    await library.kept('0');
    await library.load('new', _song('new'));
    expect(await library.kept('0'), isNotNull);
    expect(await library.kept('1'), isNull);

    // Songs that fill the cache together push out the oldest.
    source.answer = LyricsText(
      LyricsKind.plain,
      'x' * LyricsLibrary.maxSongCharacters,
    );
    const int fits =
        LyricsLibrary.maxCharacters ~/ LyricsLibrary.maxSongCharacters;
    for (int i = 0; i <= fits; i++) {
      await library.load('long $i', _song('long $i'));
    }
    expect(await library.kept('long 0'), isNull);
    expect(await library.kept('long 1'), isNotNull);
    expect(await library.kept('new'), isNull);
  });

  test('a song that is too large is shown but pushes nothing out', () async {
    await library.load('a', _song('A'));
    source.answer = LyricsText(
      LyricsKind.plain,
      'x' * (LyricsLibrary.maxSongCharacters + 1),
    );
    expect(await library.load('b', _song('B')), isA<PlainLyrics>());
    expect(await library.kept('b'), isNull);
    expect(await library.kept('a'), isNotNull);
  });

  test('logging out deletes the lyrics kept', () async {
    final ValueNotifier<bool> loggedIn = ValueNotifier<bool>(true);
    library = LyricsLibrary(source: source, store: store, loggedIn: loggedIn);
    await library.load('a', _song('A'));
    expect(store.document, contains('made up'));

    loggedIn.value = false;
    await Future<void>.delayed(Duration.zero);
    expect(store.document, isNull);
    expect(await library.kept('a'), isNull);
  });

  test('lyrics opened while logged out are never saved', () async {
    final ValueNotifier<bool> loggedIn = ValueNotifier<bool>(false);
    library = LyricsLibrary(source: source, store: store, loggedIn: loggedIn);
    await library.load('a', _song('A'));
    expect(store.document, isNull);
    // Still one lookup per song.
    await library.load('a', _song('A'));
    expect(source.lookups, <String>['A']);

    // Nor after a login, with the next song that is.
    loggedIn.value = true;
    await library.load('b', _song('B'));
    expect(store.document, contains('"b"'));
    expect(store.document, isNot(contains('"a"')));
  });

  test('clear forgets everything, and lookups under way', () async {
    await library.load('a', _song('A'));
    source.gate = Completer<void>();
    final Future<Lyrics> loading = library.load('b', _song('B'));
    await Future<void>.delayed(Duration.zero);

    await library.clear();
    source.gate!.complete();
    await loading;

    expect(await library.kept('a'), isNull);
    expect(await library.kept('b'), isNull);
    expect(store.document, isNull);
  });

  test('a broken document or store is no lyrics kept', () async {
    for (final String document in <String>[
      'not json',
      '[]',
      '{"songs": [1, {"uri": "a"}, '
          '{"uri": "a", "until": 0, "kind": "?", "text": ""}]}',
    ]) {
      store = MemoryLyricsStore(document);
      expect(await open().kept('a'), isNull);
    }
    final LyricsLibrary broken = LyricsLibrary(
      source: source,
      store: _BrokenStore(),
    );
    expect(await broken.load('a', _song('A')), isA<PlainLyrics>());
    expect(await broken.kept('a'), isA<PlainLyrics>());
  });

  test('the phone store saves and removes the document', () async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final SharedPreferencesLyricsStore phone = SharedPreferencesLyricsStore();
    expect(await phone.read(), isNull);
    await phone.write('document');
    expect(await phone.read(), 'document');
    expect(
      await SharedPreferencesAsync().getString(
        SharedPreferencesLyricsStore.key,
      ),
      'document',
    );
    await phone.write(null);
    expect(await phone.read(), isNull);
  });
}
