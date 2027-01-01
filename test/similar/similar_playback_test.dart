import 'dart:async';

import 'package:flutter_test/flutter_test.dart' hide test;

import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/similar/similar_playback.dart';
import 'package:rotor/src/similar/similar_songs.dart';
import 'package:rotor/src/similar/song_name.dart';

import '../support/fake_playback.dart';
import '../support/fake_time.dart';

/// Answers after [delay], or never while [hangs].
class _FakeSource implements SimilarSongsSource {
  final List<SongName> asked = <SongName>[];
  int cancelled = 0;
  Duration delay = const Duration(seconds: 3);
  int count = 5;
  bool fails = false;

  @override
  Future<List<SimilarSong>> find(
    SongName song, {
    Future<void>? cancelled,
  }) async {
    asked.add(song);
    unawaited(cancelled?.then((_) => this.cancelled++));
    await Future<void>.delayed(delay);
    if (fails) {
      throw const SimilarSongsUnavailable();
    }
    return <SimilarSong>[
      for (int i = 0; i < count; i++)
        SimilarSong(
          uri: 'spotify:track:${song.title}-$i',
          title: '${song.title} like $i',
          artist: 'Artist $i',
        ),
    ];
  }
}

void main() {
  const Duration length = Duration(minutes: 3);
  late FakePlayback inner;
  late _FakeSource source;
  late SimilarPlayback playback;
  late bool isOn;

  PlayRequest chosen(String title) => PlayRequest.inContext(
    contextUri: 'spotify:album:album',
    trackUri: 'spotify:track:$title',
    index: 0,
    similarTo: SongName(title: title, artists: const <String>['Artist']),
  );

  PlayRequest similarTo(String title, {int count = 5}) =>
      PlayRequest.trackList(<String>[
        'spotify:track:$title',
        for (int i = 0; i < count; i++) 'spotify:track:$title-$i',
      ], index: 1);

  Future<void> wait(Duration time) => Future<void>.delayed(time);

  /// Spotify reports [title], from the album unless [album] differs.
  void report(
    String title, {
    Duration at = Duration.zero,
    bool isPaused = false,
    String album = 'Album',
    String? context = 'spotify:album:album',
  }) => inner.report(
    PlayerState(
      trackUri: 'spotify:track:$title',
      trackName: title,
      artistName: 'Artist',
      albumName: album,
      position: at,
      duration: length,
      isPaused: isPaused,
      contextUri: context,
    ),
  );

  setUpInFakeTime(() {
    inner = FakePlayback();
    source = _FakeSource();
    isOn = true;
    playback = SimilarPlayback(
      inner,
      source: source,
      playable: (List<SimilarSong> songs) async => songs,
      isOn: () => isOn,
    );
  });

  tearDown(() => playback.dispose());

  test('starts the song at once, asks once it plays, and goes on with '
      'similar songs after it', () async {
    await playback.play(chosen('one'));
    expect(inner.requests, <PlayRequest>[chosen('one')]);
    expect(source.asked, isEmpty);

    report('one');
    await wait(const Duration(seconds: 10));
    expect(source.asked, <SongName>[
      const SongName(title: 'one', artists: <String>['Artist']),
    ]);
    // Nothing is sent while the song plays.
    expect(inner.commands, hasLength(1));
    await wait(length - const Duration(seconds: 10));
    report('two');
    await wait(Duration.zero);

    expect(inner.requests.last, similarTo('one'));
    expect(inner.commands, hasLength(2));

    // Only once.
    report('one-0', album: 'Other', context: null);
    report('two');
    await wait(const Duration(seconds: 5));
    expect(inner.commands, hasLength(2));
  });

  test('plays the songs the user queued first', () async {
    await playback.play(chosen('one'));
    report('one');
    await wait(length);
    report('queued', album: 'Queued Album');
    await wait(length);
    expect(inner.commands, hasLength(1));

    report('two');
    await wait(Duration.zero);
    expect(inner.requests.last, similarTo('one'));
  });

  test('leaves the album alone without enough songs or an answer', () async {
    for (final void Function() change in <void Function()>[
      () => source.count = SimilarPlayback.minSongs - 1,
      () => source.fails = true,
    ]) {
      change();
      inner.commands.clear();
      await playback.play(chosen('one'));
      report('one');
      await wait(length);
      report('two');
      await wait(length);
      report('three');
      await wait(Duration.zero);
      expect(inner.commands, hasLength(1));
    }
  });

  test('a late answer waits for the next start of a song', () async {
    source.delay = const Duration(seconds: 30);
    await playback.play(chosen('one'));
    report('one');
    await wait(const Duration(seconds: 2));
    await playback.skipNext();
    report('two');
    await wait(const Duration(seconds: 40));
    // A position reported later doesn't count as a start.
    report('two', at: const Duration(seconds: 40));
    await wait(Duration.zero);
    expect(inner.requests, hasLength(1));

    report('three');
    await wait(Duration.zero);
    expect(inner.requests.last, similarTo('one'));
  });

  test('an answer right after a song began still replaces it', () async {
    await playback.play(chosen('one'));
    report('one');
    await wait(const Duration(seconds: 1));
    await playback.skipNext();
    report('two');
    await wait(const Duration(seconds: 3));
    expect(inner.requests.last, similarTo('one'));
  });

  test('a new selection ends the search for the one before', () async {
    await playback.play(chosen('one'));
    report('one');
    await wait(const Duration(seconds: 1));
    await playback.play(chosen('new'));
    await wait(Duration.zero);
    expect(source.cancelled, 1);
    report('new');
    await wait(length);
    report('two');
    await wait(Duration.zero);
    expect(inner.requests.last, similarTo('new'));

    // Anything else chosen leaves what follows alone.
    await playback.play(chosen('one'));
    report('one');
    await wait(length);
    await playback.play(const PlayRequest.context('spotify:album:album'));
    final int commands = inner.commands.length;
    report('two');
    await wait(const Duration(seconds: 10));
    expect(inner.commands, hasLength(commands));
  });

  test('asks nothing for other selections, or while it is off', () async {
    await playback.play(const PlayRequest.track('spotify:track:one'));
    report('one');
    isOn = false;
    await playback.play(chosen('one'));
    report('one');
    await wait(const Duration(seconds: 5));
    expect(source.asked, isEmpty);
  });

  test('turning it off meanwhile leaves the album alone', () async {
    await playback.play(chosen('one'));
    report('one');
    await wait(length);
    isOn = false;
    report('two');
    await wait(Duration.zero);
    expect(inner.commands, hasLength(1));
  });

  test('sends nothing while not connected', () async {
    await playback.play(chosen('one'));
    report('one');
    await wait(length);
    report('two');
    inner.setConnection(PlaybackConnection.disconnected);
    await wait(const Duration(seconds: 5));
    expect(inner.commands, hasLength(1));
  });

  group('when nothing follows the song', () {
    test('goes on once the music has stopped', () async {
      await playback.play(chosen('one'));
      report('one');
      await wait(length);
      report('one', isPaused: true);
      expect(inner.commands, hasLength(1));
      await wait(SimilarPlayback.stopSettle * 2);
      expect(inner.requests.last, similarTo('one'));
    });

    test('never takes a pause by the user for the end', () async {
      await playback.play(chosen('one'));
      report('one');
      await wait(length - const Duration(seconds: 2));
      await playback.togglePlayPause();
      report('one', at: length, isPaused: true);
      await wait(const Duration(seconds: 10));
      report('one', at: length, isPaused: true);
      await wait(const Duration(seconds: 10));
      expect(inner.requests, hasLength(1));

      // Nor one in the middle, started over.
      report('one');
      await wait(const Duration(minutes: 1));
      report('one', isPaused: true);
      await wait(const Duration(seconds: 10));
      expect(inner.requests, hasLength(1));
    });

    test('a pause between two songs is not the end', () async {
      await playback.play(chosen('one'));
      report('one');
      await wait(length);
      report('one', isPaused: true);
      await wait(const Duration(milliseconds: 300));
      report('queued', album: 'Queued Album');
      await wait(const Duration(seconds: 10));
      expect(inner.commands, hasLength(1));
    });
  });
}
