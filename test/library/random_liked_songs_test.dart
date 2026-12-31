import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/library/random_liked_songs.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';
import '../support/spotify.dart';

void main() {
  /// A library of [count] liked songs, `0` the newest.
  (FakeSpotifyLibrary, RotorSpotify) library(int count) {
    final FakeSpotifyLibrary library = FakeSpotifyLibrary(
      savedTrackList: <SpotifyTrack>[
        for (int i = 0; i < count; i++) fakeTrack('$i'),
      ],
    );
    return (library, fakeSpotify(library: library));
  }

  List<int> places(List<String> uris) => <int>[
    for (final String uri in uris) int.parse(uri.split(':').last),
  ];

  test('draws from the whole library, evenly', () async {
    const int count = 1010;
    const int draws = 400;
    final (_, RotorSpotify spotify) = library(count);
    final Random random = Random(7);
    final List<int> perTenth = List<int>.filled(10, 0);
    int newestFirst = 0;
    for (int i = 0; i < draws; i++) {
      final List<int> drawn = places(
        await RandomLikedSongs(spotify, random).draw(),
      );
      expect(drawn, hasLength(SpotifyMenus.maxQueue));
      expect(drawn.toSet(), hasLength(drawn.length));
      for (final int place in drawn) {
        perTenth[place * 10 ~/ count]++;
      }
      if (drawn.first < 50) {
        newestFirst++;
      }
    }

    const int expected = draws * SpotifyMenus.maxQueue ~/ 10;
    for (final int tenth in perTenth) {
      expect(tenth, inInclusiveRange(expected * 0.75, expected * 1.25));
    }
    expect(newestFirst, lessThan(draws * 0.12));
  });

  test('sends few requests, and none for songs already loaded', () async {
    final (FakeSpotifyLibrary fake, RotorSpotify spotify) = library(1000);
    await RandomLikedSongs(spotify, Random(1)).draw();
    expect(fake.calls['savedTracks'], 1);
    expect(
      fake.calls['savedTracksFrom'],
      lessThanOrEqualTo(RandomLikedSongs.maxPages),
    );

    final (FakeSpotifyLibrary small, RotorSpotify loaded) = library(120);
    await loaded.savedTracks.loadAtLeast(120);
    final List<String> drawn = await RandomLikedSongs(loaded, Random(1)).draw();
    expect(drawn, hasLength(SpotifyMenus.maxQueue));
    expect(small.calls['savedTracksFrom'], isNull);
  });

  test('draws a short library whole, mixed', () async {
    final (_, RotorSpotify spotify) = library(30);
    final RandomLikedSongs queue = RandomLikedSongs(spotify, Random(1));
    expect(queue.uris, isEmpty);

    final List<int> drawn = places(await queue.draw());

    expect(drawn, unorderedEquals(List<int>.generate(30, (int i) => i)));
    expect(drawn, isNot(orderedEquals(List<int>.generate(30, (int i) => i))));
    expect(places(queue.uris), drawn);
  });

  test('draws nothing without liked songs, and fails with a page', () async {
    final (_, RotorSpotify none) = library(0);
    expect(await RandomLikedSongs(none, Random(1)).draw(), isEmpty);

    final (FakeSpotifyLibrary fake, RotorSpotify spotify) = library(1000);
    fake.errors['savedTracksFrom'] = const SpotifyApiFailed(500);
    await expectLater(
      RandomLikedSongs(spotify, Random(1)).draw(),
      throwsA(isA<SpotifyApiFailed>()),
    );
  });
}
