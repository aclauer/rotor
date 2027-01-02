import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart' hide test;

import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/up_next.dart';
import 'package:rotor/src/now_playing/up_next_jump.dart';
import 'package:rotor/src/playback/counted_playback.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';
import '../support/fake_time.dart';
import '../support/fake_web_spotify.dart';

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
    requests: (SpotifyTrack song, List<SpotifyTrack?> after) {
      final PlayerState player = playback.state.value.player!;
      return upNextRequests(
        song: song,
        after: after,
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
    });

    test('come after a song chosen further down', () async {
      await open(queued: <String>['q1', 'q2']);
      expect(await choose('three'), isTrue);
      expect(spotify.heard, <String>['three']);
      // Spotify keeps its queue, and plays it first.
      expect(spotify.following.take(3), <String>['q1', 'q2', 'four']);
      expect(shown().take(3), <String>['q1', 'q2', 'four']);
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
