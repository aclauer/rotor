import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/stats/charts/chart_data.dart';
import 'package:rotor/src/stats/charts/duration_text.dart';

/// The data behind each Stats chart, worked out from lists Rotor already
/// loads. Pure functions, so each chart can be tested without a screen.
abstract final class ChartMath {
  /// The most bars in a [ChartStyle.bars] chart.
  static const int maxBars = 6;

  /// The most columns [musicalAge] shows. Earlier decades share the first
  /// column, "Older".
  static const int maxDecades = 7;

  /// How many artists [artistShare] names before "Other".
  static const int namedArtists = 5;

  /// How many months [libraryGrowth] covers, ending with the current one.
  static const int growthMonths = 12;

  /// The albums with the most of [tracks], up to [maxBars], each with
  /// its number of songs. Ties go to the album that comes first in
  /// [tracks].
  static ChartData topAlbums(List<SpotifyTrack> tracks) {
    final Map<String, int> counts = <String, int>{};
    final Map<String, String> names = <String, String>{};
    for (final SpotifyTrack track in tracks) {
      final SpotifyAlbum? album = track.album;
      if (album == null) {
        continue;
      }
      counts[album.id] = (counts[album.id] ?? 0) + 1;
      names.putIfAbsent(album.id, () => album.name);
    }
    if (tracks.isEmpty) {
      return ChartData.empty('No top songs for this time');
    }
    if (counts.isEmpty) {
      return ChartData.empty('No albums for these songs');
    }
    final int total = counts.values.fold<int>(0, (int sum, int n) => sum + n);
    final List<MapEntry<String, int>> ranked = _ranked(counts);
    final List<ChartBar> bars = <ChartBar>[
      for (final MapEntry<String, int> entry in ranked.take(maxBars))
        ChartBar(
          label: names[entry.key]!,
          value: entry.value.toDouble(),
          valueLabel: '${entry.value}',
        ),
    ];
    return ChartData(
      style: ChartStyle.bars,
      bars: bars,
      highlight: 0,
      captionName: bars.first.label,
      caption:
          '${bars.first.label}: ${bars.first.valueLabel} of $total top '
          '${_songs(total)}',
    );
  }

  /// The release decades of [tracks], as columns from the earliest decade
  /// to the latest, with the busiest highlighted: the earliest of equals.
  static ChartData musicalAge(List<SpotifyTrack> tracks) {
    final Map<int, int> decades = <int, int>{};
    int dated = 0;
    for (final SpotifyTrack track in tracks) {
      final int? year = releaseYear(track.album?.releaseDate);
      if (year != null) {
        decades[year ~/ 10 * 10] = (decades[year ~/ 10 * 10] ?? 0) + 1;
        dated++;
      }
    }
    if (dated == 0) {
      return ChartData.empty('No release dates for these songs');
    }
    final int last = decades.keys.reduce((int a, int b) => a > b ? a : b);
    final int earliest = decades.keys.reduce((int a, int b) => a < b ? a : b);
    final int first = earliest < last - (maxDecades - 1) * 10
        ? last - (maxDecades - 2) * 10
        : earliest;
    final List<ChartBar> bars = <ChartBar>[];
    final List<String> names = <String>[];
    if (first != earliest) {
      int older = 0;
      decades.forEach((int decade, int count) {
        if (decade < first) {
          older += count;
        }
      });
      bars.add(
        ChartBar(label: 'Older', value: older.toDouble(), valueLabel: '$older'),
      );
      names.add('older');
    }
    for (int decade = first; decade <= last; decade += 10) {
      final int count = decades[decade] ?? 0;
      bars.add(
        ChartBar(
          label: '’${(decade % 100).toString().padLeft(2, '0')}s',
          value: count.toDouble(),
          valueLabel: '$count',
        ),
      );
      names.add('${decade}s');
    }
    final int top = _maxIndex(bars);
    return ChartData(
      style: ChartStyle.columns,
      bars: bars,
      highlight: top,
      caption:
          'Mostly ${names[top]}: ${bars[top].valueLabel} of $dated '
          '${_songs(dated)}',
    );
  }

  /// How [tracks] spread over their first credited artists: the
  /// [namedArtists] with the most songs, then "Other" for the rest. Ties go
  /// to the artist who comes first in [tracks].
  static ChartData artistShare(List<SpotifyTrack> tracks) {
    final Map<String, int> counts = <String, int>{};
    final Map<String, String> names = <String, String>{};
    int total = 0;
    for (final SpotifyTrack track in tracks) {
      if (track.artists.isEmpty) {
        continue;
      }
      final SpotifyArtist artist = track.artists.first;
      counts[artist.id] = (counts[artist.id] ?? 0) + 1;
      names.putIfAbsent(artist.id, () => artist.name);
      total++;
    }
    if (total == 0) {
      return ChartData.empty('No top songs for this time');
    }
    final List<MapEntry<String, int>> ranked = _ranked(counts);
    final List<MapEntry<String, int>> named = ranked
        .take(namedArtists)
        .toList();
    final int namedTotal = named.fold<int>(
      0,
      (int sum, MapEntry<String, int> entry) => sum + entry.value,
    );
    final int other = total - namedTotal;
    final List<ChartBar> bars = <ChartBar>[
      for (final MapEntry<String, int> entry in named)
        ChartBar(
          label: names[entry.key]!,
          value: entry.value / total,
          valueLabel: percent(entry.value, total),
        ),
      if (other > 0)
        ChartBar(
          label: 'Other',
          value: other / total,
          // The rest of the caption's share, so the two add up to 100%.
          valueLabel: '${100 - _percentOf(namedTotal, total)}%',
        ),
    ];
    final String who = named.length == 1
        ? 'Top artist'
        : 'Top ${named.length} artists';
    return ChartData(
      style: ChartStyle.bars,
      bars: bars,
      highlight: 0,
      scale: 1,
      caption: '$who: ${_percentOf(namedTotal, total)}% of top songs',
    );
  }

  /// The first day of the earliest month [libraryGrowth] covers at [now],
  /// in local time.
  static DateTime growthStart(DateTime now) {
    final DateTime local = now.toLocal();
    return DateTime(local.year, local.month - (growthMonths - 1));
  }

  /// How many of [saved], liked songs with their [SpotifyTrack.addedAt],
  /// were saved in each of the [growthMonths] months up to [now]'s, in
  /// local time. The busiest month is highlighted: the latest of equals.
  static ChartData libraryGrowth(List<SpotifyTrack> saved, DateTime now) {
    final DateTime start = growthStart(now);
    final List<int> counts = List<int>.filled(growthMonths, 0);
    for (final SpotifyTrack track in saved) {
      final DateTime? addedAt = track.addedAt?.toLocal();
      if (addedAt == null) {
        continue;
      }
      final int month =
          (addedAt.year - start.year) * 12 + addedAt.month - start.month;
      if (month >= 0 && month < growthMonths) {
        counts[month]++;
      }
    }
    final int total = counts.fold<int>(0, (int sum, int n) => sum + n);
    if (total == 0) {
      return ChartData.empty('No songs liked in the last 12 months');
    }
    final List<ChartBar> bars = <ChartBar>[
      for (int i = 0; i < growthMonths; i++)
        ChartBar(
          label: _monthNames[(start.month - 1 + i) % 12].substring(0, 3),
          value: counts[i].toDouble(),
          valueLabel: '${counts[i]}',
        ),
    ];
    int top = 0;
    for (int i = 1; i < growthMonths; i++) {
      if (counts[i] >= counts[top]) {
        top = i;
      }
    }
    final DateTime topMonth = DateTime(start.year, start.month + top);
    return ChartData(
      style: ChartStyle.columns,
      bars: bars,
      highlight: top,
      caption:
          'Most in ${_monthNames[topMonth.month - 1]}: ${counts[top]} of '
          '$total ${_songs(total)}',
    );
  }

  /// How many of [recent], the short-term top songs, aren't among
  /// [familiar], the long-term ones, compared by ID: the songs new to the
  /// top songs. A song can be new to them without being a new song, so the
  /// caption doesn't call it new by itself.
  static ChartData freshVsFamiliar(
    List<SpotifyTrack> recent,
    List<SpotifyTrack> familiar,
  ) {
    if (recent.isEmpty) {
      return ChartData.empty('No top songs in the last 4 weeks');
    }
    final Set<String> known = <String>{
      for (final SpotifyTrack track in familiar) track.id,
    };
    final int fresh = recent
        .where((SpotifyTrack track) => !known.contains(track.id))
        .length;
    return _split(
      'Fresh',
      fresh,
      'Familiar',
      recent.length - fresh,
      '$fresh of ${recent.length} are new to your top songs',
    );
  }

  /// The upper bounds, in whole minutes, of [songLengths]' columns. The
  /// last column has no bound.
  static const List<int> lengthBounds = <int>[2, 3, 4, 5, 6];

  /// How long [tracks] are, in columns of a minute: under 2, 2–3 and so
  /// on, up to 6 and over. The busiest column is highlighted, and the
  /// caption names the longest song's length.
  static ChartData songLengths(List<SpotifyTrack> tracks) {
    if (tracks.isEmpty) {
      return ChartData.empty('No top songs for this time');
    }
    final List<int> counts = List<int>.filled(lengthBounds.length + 1, 0);
    Duration longest = Duration.zero;
    for (final SpotifyTrack track in tracks) {
      int column = lengthBounds.indexWhere(
        (int bound) => track.duration < Duration(minutes: bound),
      );
      if (column < 0) {
        column = lengthBounds.length;
      }
      counts[column]++;
      if (track.duration > longest) {
        longest = track.duration;
      }
    }
    // Columns draw the short form, captions the long one, and screen
    // readers read words in full (see DurationText).
    final List<String> shortLabels = <String>[
      '<${lengthBounds.first}',
      for (int i = 1; i < lengthBounds.length; i++)
        '${lengthBounds[i - 1]}–${lengthBounds[i]}',
      '${lengthBounds.last}+',
    ];
    final List<String> labels = <String>[
      'Under ${lengthBounds.first} minutes',
      for (int i = 1; i < lengthBounds.length; i++)
        '${lengthBounds[i - 1]} to ${lengthBounds[i]} minutes',
      '${lengthBounds.last} minutes or more',
    ];
    final List<ChartBar> bars = <ChartBar>[
      for (int i = 0; i < counts.length; i++)
        ChartBar(
          label: labels[i],
          shortLabel: shortLabels[i],
          value: counts[i].toDouble(),
          valueLabel: '${counts[i]}',
        ),
    ];
    final int top = _maxIndex(bars);
    return ChartData(
      style: ChartStyle.columns,
      bars: bars,
      highlight: top,
      caption:
          'Mostly ${shortLabels[top]} min: ${counts[top]} · Longest '
          '${duration(longest)}',
      spokenCaption:
          'Mostly ${labels[top]}: ${counts[top]}, longest '
          '${DurationText.spokenClock(longest)}',
    );
  }

  /// How many of [tracks] Spotify marks explicit.
  static ChartData explicitShare(List<SpotifyTrack> tracks) {
    if (tracks.isEmpty) {
      return ChartData.empty('No top songs for this time');
    }
    final int explicit = tracks
        .where((SpotifyTrack track) => track.explicit)
        .length;
    return _split(
      'Explicit',
      explicit,
      'Clean',
      tracks.length - explicit,
      '$explicit of ${tracks.length} top songs are explicit',
    );
  }

  /// A [ChartStyle.split] chart of two counts, highlighting the first.
  static ChartData _split(
    String firstLabel,
    int first,
    String secondLabel,
    int second,
    String caption,
  ) {
    final int total = first + second;
    final int firstPercent = _percentOf(first, total);
    return ChartData(
      style: ChartStyle.split,
      bars: <ChartBar>[
        ChartBar(
          label: firstLabel,
          value: first / total,
          valueLabel: '$firstPercent%',
        ),
        // The rest of 100%, so the parts never add up to 99% or 101%.
        ChartBar(
          label: secondLabel,
          value: second / total,
          valueLabel: '${100 - firstPercent}%',
        ),
      ],
      highlight: 0,
      caption: caption,
    );
  }

  /// [part] of [whole] as a whole percentage, such as "34%".
  static String percent(int part, int whole) => '${_percentOf(part, whole)}%';

  static int _percentOf(int part, int whole) =>
      whole == 0 ? 0 : (part * 100 / whole).round();

  /// [length] as minutes and seconds, such as "7:41".
  static String duration(Duration length) {
    final int seconds = length.inSeconds;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  /// The year of a Spotify release date (`2004`, `2004-10` or
  /// `2004-10-04`), or null when it has none. Spotify sends year 0 for
  /// unknown dates, which counts as none.
  static int? releaseYear(String? releaseDate) {
    if (releaseDate == null || releaseDate.length < 4) {
      return null;
    }
    final int? year = int.tryParse(releaseDate.substring(0, 4));
    return year == null || year <= 0 ? null : year;
  }

  /// [counts] from the largest down; ties keep the order they were added.
  static List<MapEntry<String, int>> _ranked(Map<String, int> counts) {
    final List<MapEntry<String, int>> entries = counts.entries.toList();
    final Map<String, int> order = <String, int>{
      for (int i = 0; i < entries.length; i++) entries[i].key: i,
    };
    return entries..sort((MapEntry<String, int> a, MapEntry<String, int> b) {
      final int byCount = b.value.compareTo(a.value);
      return byCount != 0 ? byCount : order[a.key]!.compareTo(order[b.key]!);
    });
  }

  /// The index of the largest bar; the first of equals.
  static int _maxIndex(List<ChartBar> bars) {
    int top = 0;
    for (int i = 1; i < bars.length; i++) {
      if (bars[i].value > bars[top].value) {
        top = i;
      }
    }
    return top;
  }

  static String _songs(int count) => count == 1 ? 'song' : 'songs';

  static const List<String> _monthNames = <String>[
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
}
