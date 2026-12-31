import 'dart:async';

import 'package:clock/clock.dart';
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

      now = start.add(LyricsLibrary.keepMissesFor);
      expect(await library.kept('none'), isA<NoLyrics>());
      now = now.add(const Duration(seconds: 1));
      expect(await library.kept('none'), isNull);
      expect(await library.kept('a'), isA<PlainLyrics>());

      now = start.add(LyricsLibrary.keepFor + const Duration(seconds: 1));
      expect(await library.kept('a'), isNull);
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

    source.answer = LyricsText(
      LyricsKind.plain,
      'x' * LyricsLibrary.maxCharacters,
    );
    await library.load('long', _song('long'));
    expect(await library.kept('long'), isNotNull);
    expect(await library.kept('0'), isNull);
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
          '{"uri": "a", "at": 0, "kind": "?", "text": ""}]}',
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
