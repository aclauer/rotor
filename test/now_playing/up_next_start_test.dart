import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart' hide test;

import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/up_next.dart';
import 'package:rotor/src/now_playing/up_next_jump.dart';
import 'package:rotor/src/playback/counted_playback.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/web_player.dart';
import 'package:rotor/src/similar/similar_playback.dart';
import 'package:rotor/src/similar/similar_songs.dart';
import 'package:rotor/src/similar/song_name.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';
import '../support/fake_time.dart';
import '../support/fake_web_spotify.dart';

/// Finds the same songs for every song.
class _Source implements SimilarSongsSource {
  @override
  Future<List<SimilarSong>> find(
    SongName song, {
    required Cancellation cancelled,
  }) async => <SimilarSong>[
    for (int i = 0; i < 5; i++)
      SimilarSong(
        uri: 'spotify:track:similar$i',
        title: 'similar$i',
        artist: 'Artist $i',
      ),
  ];
}

/// Choosing a song of Up Next in Rotor's own player, which takes as long as on
/// a phone.
void main() {
  const List<String> mix = <String>[
    'zero',
    'one',
    'two',
    'three',
    'four',
    'five',
    'six',
    'seven',
    'eight',
  ];

  late FakeWebSpotify spotify;
  late CountedPlayback playback;
  late UpNextSource source;
  late List<PlaybackError> errors;

  /// What Rotor has loaded of the playlist.
  late List<String> loaded;
  late bool hasAllSongs;

  /// The songs Rotor added to the queue.
  late List<String> added;

  List<String> shown() => <String>[
    for (final ListItem item in source.value.items) item.title,
  ];

  /// Plays the first song of [playlist], and opens Up Next.
  Future<void> open({
    List<String> playlist = mix,
    List<String>? as,
    bool all = true,
    bool shuffled = false,
    Set<String> unplayable = const <String>{},
    List<String> queued = const <String>[],
  }) async {
    spotify = FakeWebSpotify(playlist)
      ..isShuffling = shuffled
      ..unplayable = unplayable
      ..queued.addAll(queued);
    loaded = as ?? playlist;
    added = <String>[];
    hasAllSongs = all;
    playback = CountedPlayback(spotify.playback);
    errors = <PlaybackError>[];
    playback.errors.listen(errors.add);
    await spotify.begin(playlist.first);
    source = UpNextSource(queue: spotify.queue, playback: playback)..request(1);
    await Future<void>.delayed(const Duration(seconds: 5));
  }

  UpNextJump jump() => UpNextJump(
    playback: playback,
    source: source,
    mayGoOn: () => true,
    plan: (List<SpotifyTrack?> entries, int index) {
      final PlayerState player = playback.state.value.player!;
      return upNextPlan(
        entries: entries,
        index: index,
        added: added,
        contextUri: player.contextUri,
        currentUri: player.trackUri,
        songs: <SpotifyTrack>[
          for (final (int i, String name) in loaded.indexed)
            fakeTrack(name).atPosition(i),
        ],
        hasAllSongs: hasAllSongs,
        isShuffling: player.isShuffling,
        listed: playback.listed,
        random: math.Random(1),
      );
    },
  );

  void mark(String name) =>
      source.starting = source.rowIds[shown().indexOf(name)];

  /// Chooses [name], and answers whether it plays once all has settled.
  Future<bool> choose(String name) async {
    mark(name);
    final bool plays = await jump().run();
    source.starting = null;
    await Future<void>.delayed(const Duration(seconds: 10));
    return plays;
  }

  /// Expects that choosing [name] plays it, that no other song sounded, and
  /// that the ones shown after it follow.
  Future<void> expectStarts(String name) async {
    final List<String> after = shown().sublist(shown().indexOf(name) + 1);
    spotify.heard.clear();
    expect(await choose(name), isTrue);
    expect(spotify.current, name);
    expect(spotify.heard, <String>[name]);
    expect(spotify.following.take(after.length), after);
    expect(shown().take(after.length), after);
    expect(errors, isEmpty);
  }

  group('starts the song, and nothing else sounds', () {
    for (final String name in <String>[
      'one',
      'two',
      'three',
      'four',
      'eight',
    ]) {
      test('$name of a playlist in order, which goes on', () async {
        await open();
        await expectStarts(name);
        expect(playback.state.value.player?.contextUri, isNotNull);
      });
    }

    test('on a network that takes long to answer', () async {
      await open();
      spotify.answers = const Duration(milliseconds: 1800);
      await expectStarts('four');
    });

    test('when songs take much longer to start', () async {
      await open();
      spotify.starts = const Duration(seconds: 4);
      await expectStarts('one');
      await expectStarts('four');
    });

    test(
      'of a playlist that Rotor has loaded in part, or not at all',
      () async {
        for (final List<String> part in <List<String>>[
          mix.sublist(0, 3),
          <String>[],
        ]) {
          await open(as: part, all: false);
          await expectStarts('five');
          expect(playback.state.value.player?.contextUri, isNotNull);
        }
      },
    );

    test('of a playlist that plays shuffled, in the order shown', () async {
      await open(shuffled: true);
      expect(shown().take(3), <String>['eight', 'seven', 'six']);
      await expectStarts('five');
      // The songs passed come after all others.
      expect(
        spotify.following.skip(4),
        unorderedEquals(<String>['eight', 'seven', 'six']),
      );
    });

    test('with songs that can\'t be played in between', () async {
      await open(unplayable: <String>{'two', 'five'});
      expect(shown(), isNot(contains('two')));
      await expectStarts('four');
    });

    test('of a playlist changed since it was loaded', () async {
      // Two songs are gone, one is new, and two changed places.
      await open(
        as: <String>['gone', 'zero', 'one', 'two', 'gone too', ...mix.skip(4)],
      );
      await expectStarts('four');
      await open(as: <String>['zero', 'two', 'one', ...mix.skip(3)]);
      await expectStarts('one');
    });

    test('also when Spotify refuses its URI', () async {
      await open(as: <String>['gone', ...mix]);
      spotify.refusesUri = true;
      await expectStarts('four');
    });

    test('that is in the playlist twice, at the place shown', () async {
      final List<String> twice = <String>[...mix, 'two', 'nine', 'ten'];
      await open(playlist: twice);
      final int second = shown().lastIndexOf('two');
      source.starting = source.rowIds[second];
      expect(await jump().run(), isTrue);
      expect(spotify.heard, <String>['two']);
      expect(spotify.following.take(2), <String>['nine', 'ten']);
    });
  });

  group('songs the user queued', () {
    test('play on when the next one is chosen', () async {
      await open(queued: <String>['q1', 'q2']);
      await expectStarts('q1');
      expect(spotify.following.take(2), <String>['q2', 'one']);
      expect(playback.state.value.player?.contextUri, isNotNull);
    });

    test(
      'come once after a song chosen further down, and then the rest',
      () async {
        const List<String> after = <String>['q1', 'q2', 'four', 'five', 'six'];
        for (final bool isShuffled in <bool>[false, true]) {
          await open(queued: <String>['q1', 'q2'], shuffled: isShuffled);
          final List<String> shownBefore = shown();
          final String name = isShuffled ? shownBefore[4] : 'three';
          final List<String> rest = isShuffled
              ? <String>['q1', 'q2', ...shownBefore.skip(5)]
              : after;
          mark(name);
          final Future<bool> plays = jump().run();
          while (spotify.heard.isEmpty) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
          // As soon as it starts, before the list is read again.
          expect(shown().take(rest.length), rest);
          expect(await plays, isTrue);
          source.starting = null;
          await Future<void>.delayed(const Duration(seconds: 10));
          expect(spotify.heard, <String>[name]);
          expect(spotify.following.take(rest.length), rest);
          expect(shown(), spotify.following);
          expect(shown().toSet(), hasLength(shown().length));
          expect(errors, isEmpty);
        }
      },
    );

    test('that Spotify drops for a new song go from the list', () async {
      await open(queued: <String>['q1', 'q2']);
      spotify.clearsQueue = true;
      expect(await choose('three'), isTrue);
      expect(spotify.heard, <String>['three']);
      expect(shown(), <String>['four', 'five', 'six', 'seven', 'eight']);
    });

    for (final (String name, List<String> after) in <(String, List<String>)>[
      ('q2', <String>['q3', 'one', 'two', 'three']),
      ('q3', <String>['one', 'two', 'three', 'four']),
    ]) {
      test('are skipped to, so none comes twice: $name', () async {
        for (final Duration answers in <Duration>[
          const Duration(milliseconds: 400),
          const Duration(seconds: 3),
        ]) {
          await open(queued: <String>['q1', 'q2', 'q3']);
          spotify.answers = answers;
          await expectStarts(name);
          expect(spotify.following.take(4), after);
          expect(playback.state.value.player?.contextUri, isNotNull);
        }
      });
    }

    test('are skipped to all the way when skips get lost', () async {
      await open(queued: <String>['q1', 'q2', 'q3']);
      spotify.losesSkips = 2;
      expect(await choose('q3'), isTrue);
      expect(spotify.current, 'q3');
      expect(spotify.following.take(2), <String>['one', 'two']);
      expect(errors, isEmpty);
    });

    test('are known in a shuffled list when Rotor added them', () async {
      // They are in the playlist too, so nothing else tells.
      await open(shuffled: true, queued: <String>['two', 'five']);
      added = <String>['spotify:track:two', 'spotify:track:five'];
      await expectStarts('five');
      expect(spotify.following.take(2), <String>['eight', 'seven']);
    });

    test(
      'are right after another one was chosen as the first starts',
      () async {
        for (final (String name, List<String> after)
            in <(String, List<String>)>[
              ('q2', <String>['q3', 'one', 'two']),
              ('q3', <String>['one', 'two']),
              ('three', <String>['q2', 'q3', 'four']),
            ]) {
          await open(queued: <String>['q1', 'q2', 'q3']);
          mark('q1');
          final Future<bool> plays = jump().run();
          while (spotify.heard.isEmpty) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
          await Future<void>.delayed(const Duration(milliseconds: 300));
          mark(name);
          expect(await plays, isTrue);
          source.starting = null;
          await Future<void>.delayed(const Duration(seconds: 10));
          expect(spotify.heard, <String>['q1', name]);
          expect(spotify.following.take(after.length), after);
          expect(shown().take(after.length), after);
          expect(errors, isEmpty);
        }
      },
    );

    test('and two chosen one after the other', () async {
      await open(queued: <String>['q1', 'q2', 'q3', 'q4']);
      mark('q2');
      final Future<bool> plays = jump().run();
      await Future<void>.delayed(const Duration(seconds: 1));
      mark('q4');
      expect(await plays, isTrue);
      expect(spotify.heard, <String>['q4']);
      expect(spotify.following.first, 'one');
    });
  });

  group('another song', () {
    test('that plays instead is corrected once', () async {
      await open();
      spotify.startsInstead = 'seven';
      expect(await choose('four'), isTrue);
      expect(spotify.heard, <String>['seven', 'four']);
      expect(spotify.current, 'four');
      expect(spotify.following.take(2), <String>['five', 'six']);
      expect(errors, isEmpty);
    });

    test('that plays again after that is told', () async {
      await open();
      spotify
        ..startsInstead = 'seven'
        ..alwaysInstead = true;
      expect(await choose('four'), isFalse);
      expect(spotify.heard, <String>['seven', 'seven']);
      expect(errors.single, isA<SongNotStarted>());
    });

    test('chosen on the way starts, and the first is never heard', () async {
      await open();
      mark('four');
      final Future<bool> plays = jump().run();
      await Future<void>.delayed(const Duration(seconds: 1));
      mark('six');
      expect(await plays, isTrue);
      expect(spotify.heard, <String>['six']);
    });
  });

  test('a song that ends on a slow network restarts nothing', () async {
    await open();
    spotify
      ..answers = const Duration(milliseconds: 1800)
      ..heard.clear();
    mark('four');
    final Future<bool> plays = jump().run();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    // The next one, by itself.
    spotify.report(
      const WebPlayerStateChanged(
        WebPlayerState(
          uri: 'spotify:track:one',
          name: 'one',
          artists: <String>['Test Artist'],
          albumName: 'Album',
          position: Duration.zero,
          duration: Duration(minutes: 3),
          isPaused: false,
          contextUri: FakeWebSpotify.contextUri,
          isShuffling: false,
        ),
      ),
    );
    expect(await plays, isTrue);
    await Future<void>.delayed(const Duration(seconds: 10));
    expect(spotify.heard, <String>['four']);
  });

  test('similar songs leave a song alone that was chosen', () async {
    for (final String name in <String>['two', 'four']) {
      await open();
      playback = CountedPlayback(
        SimilarPlayback(
          spotify.playback,
          source: _Source(),
          playable: (List<SimilarSong> songs, _) async => songs,
          albumSongs: (_) async => <SpotifyTrack>[
            for (final String name in mix) fakeTrack(name),
          ],
          isOn: () => true,
          changes: ValueNotifier<bool>(true),
        ),
      );
      playback.errors.listen(errors.add);
      await playback.play(
        const PlayRequest.inContext(
          contextUri: FakeWebSpotify.contextUri,
          trackUri: 'spotify:track:one',
          index: 1,
          similarTo: SongName(title: 'one', artists: <String>['Test Artist']),
        ),
      );
      source = UpNextSource(queue: spotify.queue, playback: playback)
        ..request(1);
      await Future<void>.delayed(const Duration(seconds: 20));
      await expectStarts(name);
    }
  });

  test('a command from the user ends it, and nothing is corrected', () async {
    await open();
    spotify.startsInstead = 'seven';
    mark('four');
    final Future<bool> plays = jump().run();
    await Future<void>.delayed(const Duration(seconds: 3));
    await playback.togglePlayPause();
    expect(await plays, isFalse);
    await Future<void>.delayed(const Duration(seconds: 10));
    expect(spotify.heard, <String>['seven']);
    expect(errors, isEmpty);
  });
}
