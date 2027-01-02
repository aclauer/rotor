import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart' hide test;

import 'package:rotor/src/playback/home_widget.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/similar/similar_playback.dart';
import 'package:rotor/src/similar/similar_songs.dart';
import 'package:rotor/src/similar/song_name.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../playback/home_widget_test.dart' show FakeHomeWidget;
import '../support/fake_playback.dart';
import '../support/fake_time.dart';

/// Answers after [delay].
class _FakeSource implements SimilarSongsSource {
  final List<SongName> asked = <SongName>[];
  int cancelled = 0;
  Duration delay = const Duration(seconds: 3);
  int count = 5;
  bool fails = false;

  @override
  Future<List<SimilarSong>> find(
    SongName song, {
    required Cancellation cancelled,
  }) async {
    asked.add(song);
    unawaited(cancelled.whenCancelled.then((_) => this.cancelled++));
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
  const String album = 'spotify:album:album';
  late FakePlayback inner;
  late _FakeSource source;
  late SimilarPlayback playback;
  late ValueNotifier<bool> isOn;

  /// The titles of the album's songs, in order.
  late List<String> albumSongs;
  late int albumReads;
  late int checks;
  late bool albumFails;

  PlayRequest chosen(String title) => PlayRequest.inContext(
    contextUri: album,
    trackUri: 'spotify:track:$title',
    similarTo: SongName(title: title, artists: const <String>['Artist']),
  );

  PlayRequest similarTo(String title, {int count = 5}) =>
      PlayRequest.trackList(<String>[
        'spotify:track:$title',
        for (int i = 0; i < count; i++) 'spotify:track:$title-$i',
      ], index: 1);

  Future<void> wait(Duration time) => Future<void>.delayed(time);

  Duration seconds(int count) => Duration(seconds: count);

  void report(
    String title, {
    Duration at = Duration.zero,
    bool isPaused = false,
    String? context = album,
    String? uri,
    Duration duration = length,
    String artist = 'Artist',
  }) => inner.report(
    PlayerState(
      trackUri: uri ?? 'spotify:track:$title',
      trackName: title,
      artistName: artist,
      albumName: 'Album',
      position: at,
      duration: duration,
      isPaused: isPaused,
      contextUri: context,
    ),
  );

  /// Chooses [title] and plays it to its end.
  Future<void> playToEnd(String title) async {
    await playback.play(chosen(title));
    report(title);
    await wait(length);
  }

  setUpInFakeTime(() {
    inner = FakePlayback();
    source = _FakeSource();
    isOn = ValueNotifier<bool>(true);
    albumSongs = <String>['one', 'two', 'three', 'four'];
    albumReads = 0;
    checks = 0;
    albumFails = false;
    playback = SimilarPlayback(
      inner,
      source: source,
      playable: (List<SimilarSong> songs, Cancellation cancelled) async {
        checks++;
        return songs;
      },
      albumSongs: (String uri) async {
        expect(uri, album);
        albumReads++;
        if (albumFails) {
          throw Exception('No answer');
        }
        return <SpotifyTrack>[
          for (final String title in albumSongs)
            SpotifyTrack(
              id: title,
              uri: 'spotify:track:$title',
              name: title,
              duration: length,
            ),
        ];
      },
      isOn: () => isOn.value,
      changes: isOn,
    );
  });

  tearDown(() => playback.dispose());

  /// That nothing was sent but what the user chose.
  void expectAlbumPlaysOn() {
    expect(inner.wentOn, isEmpty);
    expect(inner.requests, hasLength(1));
  }

  test('starts the song at once, asks once it plays, and goes on with '
      'similar songs after it', () async {
    await playback.play(chosen('one'));
    expect(inner.requests, <PlayRequest>[chosen('one')]);
    expect(source.asked, isEmpty);

    report('one');
    await wait(seconds(10));
    expect(source.asked, <SongName>[
      const SongName(title: 'one', artists: <String>['Artist']),
    ]);
    expect((checks, albumReads), (1, 1));
    // Nothing is sent while the song plays.
    expectAlbumPlaysOn();
    await wait(length - seconds(10));
    report('two');
    await wait(const Duration(milliseconds: 100));
    expect(inner.wentOn, <PlayRequest>[similarTo('one')]);

    // Only once, and it's no selection of the user's.
    report('one-0', context: null);
    report('two');
    await wait(seconds(5));
    expect(inner.wentOn, hasLength(1));
    expect(inner.requests, hasLength(1));
  });

  test('reads nothing of the album before there are similar songs', () async {
    source.count = SimilarPlayback.minSongs - 1;
    await playToEnd('one');
    report('two');
    await wait(length);
    report('three');
    await wait(Duration.zero);
    expect((checks, albumReads), (0, 0));
    expectAlbumPlaysOn();
  });

  test('leaves the album alone when something can not be asked', () async {
    source.fails = true;
    await playToEnd('one');
    report('two');
    await wait(Duration.zero);
    expectAlbumPlaysOn();

    source.fails = false;
    albumFails = true;
    inner.commands.clear();
    await playToEnd('one');
    report('two');
    await wait(Duration.zero);
    expectAlbumPlaysOn();
  });

  test('a late answer waits for the next start of a song', () async {
    source.delay = seconds(30);
    await playback.play(chosen('one'));
    report('one');
    await wait(seconds(2));
    await playback.skipNext();
    report('two');
    await wait(seconds(40));
    expectAlbumPlaysOn();
    await wait(length - seconds(40));
    report('three');
    await wait(const Duration(milliseconds: 100));
    expect(inner.wentOn, <PlayRequest>[similarTo('one')]);
  });

  test('an answer right after a skip still replaces the song', () async {
    await playback.play(chosen('one'));
    report('one');
    await wait(seconds(1));
    await playback.skipNext();
    report('two');
    await wait(seconds(3));
    expect(inner.wentOn, <PlayRequest>[similarTo('one')]);
  });

  test('going back one song keeps the plan', () async {
    await playback.play(chosen('two'));
    report('two');
    await wait(seconds(10));
    await playback.skipPrevious();
    report('one');
    await wait(length);
    report('two');
    await wait(const Duration(milliseconds: 100));
    expect(inner.wentOn, <PlayRequest>[similarTo('two')]);
  });

  test('a new selection ends the search for the one before', () async {
    await playback.play(chosen('one'));
    report('one');
    await wait(seconds(1));
    await playback.play(const PlayRequest.context(album));
    await wait(Duration.zero);
    expect(source.cancelled, 1);
    await wait(length - seconds(1));
    report('two');
    await wait(seconds(10));
    expect(inner.wentOn, isEmpty);
  });

  test('asks nothing for other selections', () async {
    await playback.play(const PlayRequest.track('spotify:track:one'));
    report('one');
    await wait(seconds(5));
    expect(source.asked, isEmpty);
  });

  test('a refused list leaves the album alone, for good', () async {
    inner.goesOn = false;
    await playToEnd('one');
    report('two');
    await wait(length);
    report('three');
    await wait(seconds(5));
    expect(inner.wentOn, hasLength(1));
    expect(inner.requests, hasLength(1));
  });

  group('music never starts when Rotor was away', () {
    test('after a song alone on its album, opened much later', () async {
      albumSongs = <String>['one'];
      await playback.play(chosen('one'));
      report('one');
      // Suspended: nothing is heard of its end until much later.
      await wait(const Duration(minutes: 50));
      report('one', isPaused: true);
      await wait(seconds(10));
      expectAlbumPlaysOn();
    });

    test('with the stop heard in time, but Rotor suspended then', () async {
      albumSongs = <String>['one'];
      await playToEnd('one');
      inner.setConnection(PlaybackConnection.disconnected);
      report('one', isPaused: true);
      await wait(seconds(10));
      expectAlbumPlaysOn();
    });

    test('after the connection was lost for a moment', () async {
      await playback.play(chosen('one'));
      report('one');
      await wait(const Duration(minutes: 1));
      inner.setConnection(PlaybackConnection.disconnected);
      await wait(seconds(5));
      report('one', at: const Duration(minutes: 1, seconds: 5));
      await wait(length - const Duration(minutes: 1, seconds: 5));
      report('two');
      await wait(seconds(5));
      expectAlbumPlaysOn();
    });

    test('with the next song, heard late', () async {
      await playback.play(chosen('one'));
      report('one');
      await wait(const Duration(minutes: 50));
      report('two');
      await wait(seconds(5));
      expectAlbumPlaysOn();
    });
  });

  group('music started elsewhere goes on', () {
    test('from another list, also when it comes to the same song', () async {
      await playback.play(chosen('one'));
      report('one');
      await wait(const Duration(minutes: 1));
      report('two', context: 'spotify:playlist:other');
      await wait(seconds(5));
      // Ended for good, whatever plays later.
      report('one');
      await wait(length);
      report('two');
      await wait(seconds(5));
      expectAlbumPlaysOn();
    });

    test('from another place in the same album', () async {
      await playback.play(chosen('one'));
      report('one');
      await wait(const Duration(minutes: 1));
      report('three');
      await wait(length);
      report('four');
      await wait(seconds(5));
      expectAlbumPlaysOn();
    });

    test('from an earlier place in the same album', () async {
      await playback.play(chosen('three'));
      report('three');
      await wait(const Duration(minutes: 1));
      report('one');
      await wait(length);
      report('two');
      await wait(length);
      report('three');
      await wait(length);
      report('four');
      await wait(seconds(5));
      expectAlbumPlaysOn();
    });

    test('with a song that only has the same title', () async {
      await playToEnd('one');
      report(
        'two',
        uri: 'spotify:track:another',
        duration: const Duration(minutes: 5),
      );
      await wait(seconds(5));
      expectAlbumPlaysOn();
    });
  });

  test('songs the user queued play first, also from the same album', () async {
    await playToEnd('one');
    report('queued', context: null);
    await wait(length);
    report('one', uri: 'spotify:track:one-live', artist: 'Other');
    await wait(length);
    expectAlbumPlaysOn();

    report('two');
    await wait(const Duration(milliseconds: 100));
    expect(inner.wentOn, <PlayRequest>[similarTo('one')]);
  });

  group('turning it off', () {
    test('ends a search that runs', () async {
      await playback.play(chosen('one'));
      report('one');
      await wait(seconds(1));
      isOn.value = false;
      await wait(Duration.zero);
      expect(source.cancelled, 1);
      await wait(seconds(5));
      expect((checks, albumReads), (0, 0));

      // Turning it on again doesn't take it up.
      isOn.value = true;
      await wait(length);
      report('two');
      await wait(seconds(5));
      expectAlbumPlaysOn();
    });

    test('after the search leaves the album alone', () async {
      await playToEnd('one');
      isOn.value = false;
      report('two');
      await wait(seconds(5));
      expectAlbumPlaysOn();
    });

    test('just before the list is sent, sends none', () async {
      inner.goOnDelay = seconds(1);
      await playToEnd('one');
      report('two');
      await wait(const Duration(milliseconds: 500));
      isOn.value = false;
      await wait(seconds(5));
      expectAlbumPlaysOn();
    });

    test('asks nothing for a song chosen after it', () async {
      isOn.value = false;
      await playToEnd('one');
      expect(source.asked, isEmpty);
    });
  });

  group('a pause is never overridden', () {
    test('just before the next song begins', () async {
      await playback.play(chosen('one'));
      report('one');
      await wait(length - seconds(1));
      unawaited(playback.togglePlayPause());
      await wait(seconds(1));
      // It began before the pause arrived.
      report('two');
      await wait(seconds(10));
      expectAlbumPlaysOn();
    });

    test('while the list is about to be sent', () async {
      inner.goOnDelay = seconds(1);
      await playToEnd('one');
      report('two');
      await wait(const Duration(milliseconds: 500));
      unawaited(playback.togglePlayPause());
      await wait(seconds(10));
      expectAlbumPlaysOn();
    });

    test('made elsewhere, also once it plays again', () async {
      source.delay = length + seconds(2);
      await playToEnd('one');
      report('two');
      await wait(const Duration(milliseconds: 500));
      report('two', at: const Duration(milliseconds: 500), isPaused: true);
      await wait(seconds(1));
      report('two', at: const Duration(milliseconds: 500));
      await wait(seconds(10));
      expectAlbumPlaysOn();
    });
  });

  group('a button on the widget or the lock screen card', () {
    late FakeHomeWidget widget;

    setUpInFakeTime(() {
      widget = FakeHomeWidget();
      final HomeWidgetController controller = HomeWidgetController(
        playback: playback,
        widget: widget,
        loggedIn: ValueNotifier<bool>(true),
      );
      addTearDown(controller.dispose);
    });

    test('pauses for good, just before the next song begins', () async {
      await playback.play(chosen('one'));
      report('one');
      await wait(length - seconds(1));
      unawaited(widget.press(HomeWidgetCommand.playPause));
      await wait(seconds(1));
      report('two');
      await wait(seconds(10));
      expect(inner.commands, contains('playPause'));
      expectAlbumPlaysOn();
    });

    test('skips to the similar songs', () async {
      await playback.play(chosen('one'));
      report('one');
      await wait(seconds(10));
      unawaited(widget.press(HomeWidgetCommand.next));
      report('two');
      await wait(seconds(1));
      expect(inner.commands, contains('next'));
      expect(inner.wentOn, <PlayRequest>[similarTo('one')]);
    });

    test('goes back a song and keeps the plan', () async {
      source.delay = seconds(30);
      await playback.play(chosen('one'));
      report('one');
      await wait(seconds(10));
      unawaited(widget.press(HomeWidgetCommand.next));
      report('two');
      await wait(seconds(5));
      unawaited(widget.press(HomeWidgetCommand.previous));
      report('one');
      await wait(length);
      expect(inner.commands, containsAll(<String>['next', 'previous']));
      expect(inner.wentOn, isEmpty);
      report('two');
      await wait(seconds(1));
      expect(inner.wentOn, <PlayRequest>[similarTo('one')]);
    });
  });

  group('when nothing follows the song', () {
    setUpInFakeTime(() => albumSongs = <String>['zero', 'one']);

    test('goes on once the music has stopped', () async {
      await playToEnd('one');
      report('one', isPaused: true);
      await wait(const Duration(milliseconds: 500));
      expectAlbumPlaysOn();
      await wait(seconds(1));
      expect(inner.wentOn, <PlayRequest>[similarTo('one')]);
    });

    test('takes a stop before the last song for a pause', () async {
      albumSongs = <String>['one', 'two'];
      await playToEnd('one');
      report('one', isPaused: true);
      await wait(seconds(10));
      expectAlbumPlaysOn();
    });

    test('never takes a pause for the end', () async {
      await playback.play(chosen('one'));
      report('one');
      await wait(length - seconds(2));
      await playback.togglePlayPause();
      report('one', at: length - seconds(2), isPaused: true);
      await wait(seconds(10));
      report('one', isPaused: true);
      await wait(seconds(10));
      expectAlbumPlaysOn();
    });

    test('a pause between two songs is not the end', () async {
      await playToEnd('one');
      report('one', isPaused: true);
      await wait(const Duration(milliseconds: 300));
      report('queued', context: null);
      await wait(seconds(10));
      expectAlbumPlaysOn();
    });
  });
}
