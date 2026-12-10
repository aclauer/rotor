import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/stats/charts/chart_data.dart';
import 'package:rotor/src/stats/charts/chart_math.dart';

SpotifyArtist _artist(String name) =>
    SpotifyArtist(id: name, uri: 'spotify:artist:$name', name: name);

SpotifyTrack _track(
  String name, {
  String artist = 'Artist',
  String? album,
  String? released,
  Duration duration = const Duration(minutes: 3, seconds: 30),
  bool explicit = false,
  DateTime? addedAt,
}) => SpotifyTrack(
  id: name,
  uri: 'spotify:track:$name',
  name: name,
  duration: duration,
  artists: <SpotifyArtist>[_artist(artist)],
  album: SpotifyAlbum(
    id: album ?? 'album-$name',
    uri: 'spotify:album:${album ?? 'album-$name'}',
    name: album ?? 'Album of $name',
    releaseDate: released,
  ),
  explicit: explicit,
  addedAt: addedAt,
);

List<String> _labels(ChartData data) =>
    data.bars.map((ChartBar bar) => bar.label).toList();

List<String> _values(ChartData data) =>
    data.bars.map((ChartBar bar) => bar.valueLabel).toList();

void main() {
  group('topAlbums', () {
    test('counts top songs per album, most first, ties in order', () {
      final ChartData data = ChartMath.topAlbums(<SpotifyTrack>[
        _track('a', album: 'Second'),
        _track('b', album: 'First'),
        _track('c', album: 'First'),
        _track('d', album: 'Third'),
        _track('e', album: 'Second'),
        _track('f', album: 'First'),
      ]);
      expect(data.style, ChartStyle.bars);
      expect(_labels(data), <String>['First', 'Second', 'Third']);
      expect(_values(data), <String>['3', '2', '1']);
      expect(data.highlight, 0);
      expect(data.scale, isNull);
      expect(data.caption, 'First: 3 of 6 top songs');
    });

    test('shows at most six albums', () {
      final ChartData data = ChartMath.topAlbums(<SpotifyTrack>[
        for (int i = 0; i < 10; i++) _track('$i', album: 'Album $i'),
      ]);
      expect(data.bars, hasLength(ChartMath.maxBars));
      expect(data.bars.first.label, 'Album 0');
    });

    test('is empty without songs, or without albums', () {
      final ChartData data = ChartMath.topAlbums(const <SpotifyTrack>[]);
      expect(data.isEmpty, isTrue);
      expect(data.caption, 'No top songs for this time');
      final ChartData noAlbums = ChartMath.topAlbums(<SpotifyTrack>[
        SpotifyTrack(
          id: 'e',
          uri: 'spotify:episode:e',
          name: 'Episode',
          duration: Duration.zero,
        ),
      ]);
      expect(noAlbums.isEmpty, isTrue);
      expect(noAlbums.caption, 'No albums for these songs');
    });

    test('names the album first in the caption', () {
      final ChartData data = ChartMath.topAlbums(<SpotifyTrack>[
        _track('a', album: 'Only'),
      ]);
      expect(data.captionName, 'Only');
      expect(data.captionValue, ': 1 of 1 top song');
    });
  });

  group('musicalAge', () {
    test('counts each decade, filling the gaps, and names the busiest', () {
      final ChartData data = ChartMath.musicalAge(<SpotifyTrack>[
        _track('a', released: '1987-05-01'),
        _track('b', released: '2012'),
        _track('c', released: '2015-03'),
        _track('d', released: '2003-01-01'),
        _track('e'),
        _track('f', released: '0000'),
      ]);
      expect(data.style, ChartStyle.columns);
      expect(_labels(data), <String>['’80s', '’90s', '’00s', '’10s']);
      expect(_values(data), <String>['1', '0', '1', '2']);
      expect(data.highlight, 3);
      expect(data.caption, 'Mostly 2010s: 2 of 4 songs');
    });

    test('puts decades before the last seven in Older', () {
      final ChartData data = ChartMath.musicalAge(<SpotifyTrack>[
        _track('a', released: '1955'),
        _track('b', released: '1962'),
        _track('c', released: '1971'),
        _track('d', released: '2021'),
        _track('e', released: '2024'),
      ]);
      expect(_labels(data), <String>[
        'Older',
        '’70s',
        '’80s',
        '’90s',
        '’00s',
        '’10s',
        '’20s',
      ]);
      expect(_values(data), <String>['2', '1', '0', '0', '0', '0', '2']);
      // The earliest of equals.
      expect(data.highlight, 0);
      expect(data.caption, 'Mostly older: 2 of 5 songs');
    });

    test('is empty without release dates', () {
      expect(ChartMath.musicalAge(<SpotifyTrack>[_track('a')]).isEmpty, true);
    });

    test('reads the year of each release date form', () {
      expect(ChartMath.releaseYear('2004'), 2004);
      expect(ChartMath.releaseYear('2004-10'), 2004);
      expect(ChartMath.releaseYear('2004-10-04'), 2004);
      expect(ChartMath.releaseYear('0000'), isNull);
      expect(ChartMath.releaseYear('20'), isNull);
      expect(ChartMath.releaseYear(null), isNull);
    });
  });

  group('artistShare', () {
    test('shows the top five first artists, then Other', () {
      final ChartData data = ChartMath.artistShare(<SpotifyTrack>[
        for (int i = 0; i < 4; i++) _track('a$i', artist: 'A'),
        for (int i = 0; i < 2; i++) _track('b$i', artist: 'B'),
        _track('c', artist: 'C'),
        _track('d', artist: 'D'),
        _track('e', artist: 'E'),
        _track('f', artist: 'F'),
      ]);
      expect(_labels(data), <String>['A', 'B', 'C', 'D', 'E', 'Other']);
      expect(_values(data), <String>['40%', '20%', '10%', '10%', '10%', '10%']);
      expect(data.highlight, 0);
      // Shares of the whole: a full bar is 100%.
      expect(data.scale, 1);
      expect(data.maxValue, 1);
      expect(data.caption, 'Top 5 artists: 90% of top songs');
    });

    test('leaves out Other when five artists or fewer', () {
      final ChartData data = ChartMath.artistShare(<SpotifyTrack>[
        _track('a', artist: 'Solo'),
      ]);
      expect(_labels(data), <String>['Solo']);
      expect(data.caption, 'Top artist: 100% of top songs');
    });

    test('is empty without songs', () {
      expect(ChartMath.artistShare(const <SpotifyTrack>[]).isEmpty, isTrue);
    });
  });

  group('libraryGrowth', () {
    final DateTime now = DateTime(2026, 3, 15, 12);

    test('counts the liked songs of each of the last 12 months', () {
      final ChartData data = ChartMath.libraryGrowth(<SpotifyTrack>[
        _track('a', addedAt: DateTime(2026, 3, 1)),
        _track('b', addedAt: DateTime(2026, 1, 31, 23)),
        _track('c', addedAt: DateTime(2026, 1, 2)),
        _track('d', addedAt: DateTime(2025, 4, 1)),
        // Before the first month.
        _track('e', addedAt: DateTime(2025, 3, 31)),
        // Not from the liked songs.
        _track('f'),
      ], now);
      expect(data.style, ChartStyle.columns);
      expect(_labels(data), <String>[
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec',
        'Jan',
        'Feb',
        'Mar',
      ]);
      expect(_values(data), <String>[
        '1',
        '0',
        '0',
        '0',
        '0',
        '0',
        '0',
        '0',
        '0',
        '2',
        '0',
        '1',
      ]);
      expect(data.highlight, 9);
      expect(data.caption, 'Most in January: 2 of 4 songs');
    });

    test('highlights the latest of equal months', () {
      final ChartData data = ChartMath.libraryGrowth(<SpotifyTrack>[
        _track('a', addedAt: DateTime(2025, 6, 1)),
        _track('b', addedAt: DateTime(2026, 2, 1)),
      ], now);
      expect(data.highlight, 10);
    });

    test('starts on the first day of the month 11 months back', () {
      expect(ChartMath.growthStart(now), DateTime(2025, 4));
      expect(ChartMath.growthStart(DateTime(2026, 12, 31)), DateTime(2026));
    });

    test('is empty with no songs liked in the last 12 months', () {
      final ChartData data = ChartMath.libraryGrowth(<SpotifyTrack>[
        _track('a', addedAt: DateTime(2020)),
      ], now);
      expect(data.isEmpty, isTrue);
      expect(data.caption, 'No songs liked in the last 12 months');
    });
  });

  group('freshVsFamiliar', () {
    test('counts recent top songs missing from the long-term tops', () {
      final ChartData data = ChartMath.freshVsFamiliar(
        <SpotifyTrack>[_track('a'), _track('b'), _track('c'), _track('d')],
        <SpotifyTrack>[_track('b'), _track('x')],
      );
      expect(data.style, ChartStyle.split);
      expect(_labels(data), <String>['Fresh', 'Familiar']);
      expect(_values(data), <String>['75%', '25%']);
      expect(data.caption, '3 of 4 aren’t in your 1 Year tops');
    });

    test('is empty without recent top songs', () {
      expect(
        ChartMath.freshVsFamiliar(const <SpotifyTrack>[], <SpotifyTrack>[
          _track('a'),
        ]).isEmpty,
        isTrue,
      );
    });
  });

  group('songLengths', () {
    test('counts songs per minute and names the longest', () {
      final ChartData data = ChartMath.songLengths(<SpotifyTrack>[
        _track('a', duration: const Duration(minutes: 1, seconds: 59)),
        _track('b', duration: const Duration(minutes: 3)),
        _track('c', duration: const Duration(minutes: 3, seconds: 59)),
        _track('d', duration: const Duration(minutes: 7, seconds: 41)),
      ]);
      expect(data.bars.map((ChartBar bar) => bar.drawnLabel), <String>[
        '<2',
        '2–3',
        '3–4',
        '4–5',
        '5–6',
        '6+',
      ]);
      expect(_labels(data), <String>[
        'Under 2 minutes',
        '2 to 3 minutes',
        '3 to 4 minutes',
        '4 to 5 minutes',
        '5 to 6 minutes',
        '6 minutes or more',
      ]);
      expect(_values(data), <String>['1', '0', '2', '0', '0', '1']);
      expect(data.highlight, 2);
      expect(data.caption, 'Mostly 3–4 min: 2 · Longest 7:41');
      // Screen readers get every word in full.
      expect(
        data.semanticsLabel,
        endsWith('. Mostly 3 to 4 minutes: 2, longest 7 minutes 41 seconds'),
      );
    });

    test('is empty without songs', () {
      expect(ChartMath.songLengths(const <SpotifyTrack>[]).isEmpty, isTrue);
    });
  });

  group('explicitShare', () {
    test('splits explicit and clean songs', () {
      final ChartData data = ChartMath.explicitShare(<SpotifyTrack>[
        _track('a', explicit: true),
        _track('b'),
        _track('c'),
      ]);
      expect(_labels(data), <String>['Explicit', 'Clean']);
      expect(_values(data), <String>['33%', '67%']);
      expect(data.caption, '1 of 3 top songs are explicit');
    });

    test('is empty without songs', () {
      expect(ChartMath.explicitShare(const <SpotifyTrack>[]).isEmpty, isTrue);
    });
  });

  test('a chart reads every bar and its caption to a screen reader', () {
    final ChartData data = ChartMath.explicitShare(<SpotifyTrack>[
      _track('a', explicit: true),
      _track('b'),
    ]);
    expect(
      data.semanticsLabel,
      'Explicit: 50%, Clean: 50%. 1 of 2 top songs are explicit',
    );
    expect(ChartData.empty('Nothing').semanticsLabel, 'Nothing');
  });

  test('split bars always add up to 100%', () {
    for (int explicit = 0; explicit <= 7; explicit++) {
      final ChartData data = ChartMath.explicitShare(<SpotifyTrack>[
        for (int i = 0; i < 7; i++) _track('$i', explicit: i < explicit),
      ]);
      final int sum = data.bars
          .map((ChartBar bar) => int.parse(bar.valueLabel.replaceAll('%', '')))
          .reduce((int a, int b) => a + b);
      expect(sum, 100, reason: '$explicit of 7');
    }
    // 1 of 8 is 12.5%, which rounds to 13%; the rest is 87%, not 88%.
    final ChartData data = ChartMath.freshVsFamiliar(
      <SpotifyTrack>[for (int i = 0; i < 8; i++) _track('$i')],
      <SpotifyTrack>[for (int i = 1; i < 8; i++) _track('$i')],
    );
    expect(_values(data), <String>['13%', '87%']);
  });

  test('Artist Share\'s Other bar is the rest of the caption\'s share', () {
    // Six artists with one song each out of seven: the top five are 71%.
    final ChartData data = ChartMath.artistShare(<SpotifyTrack>[
      for (int i = 0; i < 7; i++) _track('$i', artist: 'Artist $i'),
    ]);
    expect(data.caption, 'Top 5 artists: 71% of top songs');
    expect(data.bars.last.label, 'Other');
    expect(data.bars.last.valueLabel, '29%');
  });

  test('formats percentages and lengths', () {
    expect(ChartMath.percent(1, 3), '33%');
    expect(ChartMath.percent(0, 0), '0%');
    expect(ChartMath.duration(const Duration(minutes: 7, seconds: 5)), '7:05');
  });
}
