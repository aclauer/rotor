import 'package:flutter_test/flutter_test.dart' hide test;

import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/skip_ahead.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';
import '../support/fake_queue.dart';
import '../support/fake_time.dart';

List<SpotifyTrack> _songs(String names) =>
    names.split('').map(fakeTrack).toList();

void main() {
  FakeQueuePlayer player(List<SpotifyTrack?> upcoming) =>
      FakeQueuePlayer(fakeTrack('now'), upcoming)..reportCurrent();

  int skips(FakeQueuePlayer player) =>
      player.commands.where((Object command) => command == 'next').length;

  test('skips to the song, and the rest follows', () async {
    final List<SpotifyTrack> songs = _songs('abcde');
    final FakeQueuePlayer spotify = player(songs)
      ..isPaused = false
      ..reportCurrent();

    expect(await skipAhead(spotify, songs, 2), isTrue);

    expect(spotify.commands, <Object>['next', 'next', 'next']);
    expect(spotify.current.name, 'c');
    expect(spotify.upcoming.map((SpotifyTrack? track) => track!.name), <String>[
      'd',
      'e',
    ]);
  });

  test('counts songs that repeat', () async {
    final List<SpotifyTrack> songs = _songs('abab');
    final FakeQueuePlayer spotify = player(songs);
    await skipAhead(spotify, songs, 3);
    expect(skips(spotify), 4);
    expect(spotify.upcoming, isEmpty);
  });

  test('stops in time when Spotify passes songs by itself', () async {
    final List<SpotifyTrack> songs = _songs('abcd');
    final FakeQueuePlayer spotify = player(<SpotifyTrack?>[
      songs[0],
      null,
      ...songs.skip(2),
    ]);
    expect(await skipAhead(spotify, songs, 2), isTrue);
    expect(skips(spotify), 2);
    expect(spotify.current.name, 'c');
  });

  test('gives up when no song is reported', () async {
    final List<SpotifyTrack> songs = _songs('abc');
    final FakeQueuePlayer spotify = player(songs)..reportsSkips = false;
    expect(await skipAhead(spotify, songs, 2), isFalse);
    expect(skips(spotify), 1);
  });

  test('music that was paused plays at the end', () async {
    final List<SpotifyTrack> songs = _songs('ab');
    final FakeQueuePlayer spotify = player(songs);
    await skipAhead(spotify, songs, 1);
    expect(spotify.commands, <Object>['next', 'next', 'playPause']);
  });

  test('stops at the first error', () async {
    final List<SpotifyTrack> songs = _songs('abc');
    final FakeQueuePlayer spotify = player(songs)
      ..error = const ConnectionLost();
    expect(await skipAhead(spotify, songs, 2), isFalse);
    expect(skips(spotify), 1);
  });
}
