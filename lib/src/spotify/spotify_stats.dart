import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

/// The period a top list covers.
enum SpotifyTimeRange {
  /// About the last 4 weeks.
  shortTerm('short_term', '4 Weeks'),

  /// About the last 6 months.
  mediumTerm('medium_term', '6 Months'),

  /// Spotify's long-term range: about the last year of data, including new
  /// data as it comes in. Shown as "1 Year".
  longTerm('long_term', '1 Year');

  const SpotifyTimeRange(this.apiValue, this.label);

  /// The `time_range` value the Web API takes.
  final String apiValue;

  /// The menu name.
  final String label;
}

/// An item of a top list and its place in Spotify's ranking, from 1.
///
/// The rank counts every entry Spotify sent, including ones Rotor skips, so
/// it always matches the Spotify app.
class SpotifyRanked<T> {
  const SpotifyRanked(this.rank, this.item);

  final int rank;
  final T item;

  /// A row title for the item named [name], led by its rank: "1. Name".
  String title(String name) => '$rank. $name';
}

/// A song the user played, and when the play ended.
class SpotifyPlay {
  const SpotifyPlay({
    required this.track,
    required this.playedAt,
    this.contextUri,
  });

  final SpotifyTrack track;

  /// When Spotify recorded the play, in UTC.
  final DateTime playedAt;

  /// The playlist, album or other list the song played from, if Spotify
  /// says.
  final String? contextUri;
}

/// The user's listening stats. The real implementation is
/// [SpotifyWebStats]; tests use a fake.
///
/// Methods throw `SpotifyApiException`s and `SpotifyAuthException`s.
abstract interface class SpotifyStats {
  /// The user's most played songs over [range], most played first. Later
  /// pages load through [SpotifyPage.next].
  Future<SpotifyPage<SpotifyRanked<SpotifyTrack>>> topTracks(
    SpotifyTimeRange range,
  );

  /// The user's most played artists over [range], most played first.
  Future<SpotifyPage<SpotifyRanked<SpotifyArtist>>> topArtists(
    SpotifyTimeRange range,
  );

  /// The last songs the user played, newest first. Spotify keeps only the
  /// last 50 and doesn't include podcast episodes, nor plays shorter than
  /// 30 seconds. With [after], only plays recorded after it.
  Future<List<SpotifyPlay>> recentlyPlayed({DateTime? after});
}

/// [SpotifyStats] backed by the Web API.
class SpotifyWebStats implements SpotifyStats {
  const SpotifyWebStats(this.api, {this.pageSize = maxPageSize});

  /// The largest page these endpoints return.
  static const int maxPageSize = 50;

  final SpotifyWebApi api;

  /// Items per request, at most [maxPageSize].
  final int pageSize;

  @override
  Future<SpotifyPage<SpotifyRanked<SpotifyTrack>>> topTracks(
    SpotifyTimeRange range,
  ) => _top(
    'tracks',
    range,
    SpotifyTrack.tryParse,
    (Object? json) =>
        SpotifyTrack.skipReason(json) ?? SpotifySkipReason.missingId,
  );

  @override
  Future<SpotifyPage<SpotifyRanked<SpotifyArtist>>> topArtists(
    SpotifyTimeRange range,
  ) => _top('artists', range, SpotifyArtist.tryParse, _artistSkipReason);

  /// Why [SpotifyArtist.tryParse] rejected [json]: artists are only
  /// skipped when null or without an ID.
  static SpotifySkipReason _artistSkipReason(Object? json) =>
      json == null ? SpotifySkipReason.nullItem : SpotifySkipReason.missingId;

  @override
  Future<List<SpotifyPlay>> recentlyPlayed({DateTime? after}) async {
    // Spotify keeps only the last 50 plays, so one request covers them all;
    // the `before` cursor in `next` finds nothing older.
    final Map<String, Object?> body = await api.getJson(
      api.endpoint('me/player/recently-played', <String, String>{
        'limit': '$maxPageSize',
        if (after != null) 'after': '${after.millisecondsSinceEpoch}',
      }),
    );
    final Object? entries = body['items'];
    if (entries is! List<Object?>) {
      throw const SpotifyUnexpectedResponse();
    }
    return <SpotifyPlay>[for (final Object? entry in entries) ?_play(entry)];
  }

  static SpotifyPlay? _play(Object? entry) {
    if (entry is! Map<String, Object?>) {
      return null;
    }
    final SpotifyTrack? track = SpotifyTrack.tryParse(entry['track']);
    final Object? playedAt = entry['played_at'];
    final DateTime? time = playedAt is String
        ? DateTime.tryParse(playedAt)?.toUtc()
        : null;
    if (track == null || time == null) {
      return null;
    }
    final Object? context = entry['context'];
    final Object? contextUri = context is Map<String, Object?>
        ? context['uri']
        : null;
    return SpotifyPlay(
      track: track,
      playedAt: time,
      contextUri: contextUri is String && contextUri.isNotEmpty
          ? contextUri
          : null,
    );
  }

  Future<SpotifyPage<SpotifyRanked<T>>> _top<T>(
    String type,
    SpotifyTimeRange range,
    T? Function(Object? json) parse,
    SpotifySkipReason Function(Object? json) skipReason,
  ) => _load(
    api.endpoint('me/top/$type', <String, String>{
      'time_range': range.apiValue,
      'limit': '$pageSize',
    }),
    _Ranking<T>(parse, skipReason),
    0,
    <Uri>{},
  );

  /// Loads the page at [url]. Its first entry has rank `offset` + 1, from
  /// Spotify's `offset`, or [before] + 1 when the page has none; [before]
  /// counts the entries of the pages before it. [visited] holds the URLs of
  /// the pages before it, so a bad response that links in a cycle can't
  /// page forever.
  Future<SpotifyPage<SpotifyRanked<T>>> _load<T>(
    Uri url,
    _Ranking<T> ranking,
    int before,
    Set<Uri> visited,
  ) async {
    visited.add(url);
    final Map<String, Object?> body = await api.getJson(url);
    final Object? entries = body['items'];
    final Object? total = body['total'];
    if (entries is! List<Object?> || total is! int) {
      throw const SpotifyUnexpectedResponse();
    }
    // Spotify's own offset, so a short page can't shift the ranks after it.
    final Object? offset = body['offset'];
    final int start = offset is int && offset >= 0 ? offset : before;
    final List<SpotifyRanked<T>> items = <SpotifyRanked<T>>[];
    final Map<SpotifySkipReason, int> skipped = <SpotifySkipReason, int>{};
    for (int i = 0; i < entries.length; i++) {
      final Object? entry = entries[i];
      final T? item = ranking.parse(entry);
      if (item == null) {
        final SpotifySkipReason reason = ranking.skipReason(entry);
        skipped[reason] = (skipped[reason] ?? 0) + 1;
      } else {
        items.add(SpotifyRanked<T>(start + i + 1, item));
      }
    }
    final int ranked = start + entries.length;
    final Object? next = body['next'];
    final Uri? nextUrl = next is String ? Uri.tryParse(next) : null;
    // Stop on an empty page, a link to a page already loaded, or once the
    // pages hold every entry Spotify counts.
    final bool hasNext =
        nextUrl != null &&
        entries.isNotEmpty &&
        !visited.contains(nextUrl) &&
        ranked < total;
    return SpotifyPage<SpotifyRanked<T>>(
      items: items,
      total: total,
      skippedByReason: skipped,
      next: hasNext ? () => _load(nextUrl, ranking, ranked, visited) : null,
    );
  }
}

/// How to read the entries of one kind of top list.
class _Ranking<T> {
  const _Ranking(this.parse, this.skipReason);

  /// The item for an entry, or null to skip it.
  final T? Function(Object? json) parse;

  /// Why [parse] skipped an entry.
  final SpotifySkipReason Function(Object? json) skipReason;
}
