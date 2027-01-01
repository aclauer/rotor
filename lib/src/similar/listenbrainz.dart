import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:http/http.dart' as http;

import 'package:rotor/src/lyrics/lrclib.dart';
import 'package:rotor/src/similar/similar_songs.dart';
import 'package:rotor/src/similar/song_name.dart';

/// Finds similar songs with the experimental
/// [labs API](https://labs.api.listenbrainz.org) of ListenBrainz, a free
/// community service that needs no key.
///
/// Two songs are similar there when many people play them in one sitting.
/// A search is three requests, one after the other:
///
/// 1. the song's ID, by its title and artist, the only things sent about it
/// 2. the songs similar to that ID
/// 3. the Spotify IDs of the best of those
///
/// Nothing is retried by itself. After a 429 or 503, no request goes out
/// until the wait is over. The last answers are kept in memory, so the same
/// song isn't asked about twice.
class ListenBrainzSource implements SimilarSongsSource {
  ListenBrainzSource(
    this._client, {
    Uri? baseUrl,
    this.timeout = const Duration(seconds: 10),
  }) : _baseUrl = baseUrl ?? Uri.https(host);

  static const String host = 'labs.api.listenbrainz.org';

  /// The client name sent with each request. It's generic: it says nothing
  /// about the app's owner, their accounts or the source code.
  static const String userAgent = LrclibSource.userAgent;

  /// How ListenBrainz works out which songs are similar: one of the names
  /// its API lists. This one goes by all the years it has, which covers the
  /// most songs.
  static const String algorithm =
      'session_based_days_7500_session_300_contribution_5_threshold_15_'
      'limit_50_skip_30';

  /// How many songs to look up on Spotify.
  static const int maxLookups = 50;

  /// The wait after a 429 or 503 that doesn't say how long.
  static const Duration defaultWait = Duration(minutes: 1);

  /// The longest wait taken from an answer.
  static const Duration maxWait = Duration(hours: 1);

  /// The largest answer read. The usual ones are under 50 kilobytes.
  static const int maxBytes = 512 * 1024;

  /// How many songs' answers are kept.
  static const int maxKept = 20;

  final http.Client _client;
  final Uri _baseUrl;

  /// How long one request may take.
  final Duration timeout;

  DateTime? _waitUntil;
  final LinkedHashMap<SongName, List<SimilarSong>> _kept =
      LinkedHashMap<SongName, List<SimilarSong>>();

  static final RegExp _spotifyId = RegExp(r'^[A-Za-z0-9]{22}$');

  @override
  Future<List<SimilarSong>> find(
    SongName song, {
    Future<void>? cancelled,
  }) async {
    final List<SimilarSong>? kept = _kept.remove(song);
    if (kept != null) {
      return _kept[song] = kept;
    }
    bool isCancelled = false;
    unawaited(cancelled?.then((_) => isCancelled = true));
    final List<SimilarSong>? found = await _find(
      song,
      cancelled,
      () => isCancelled,
    );
    if (found == null || isCancelled) {
      return const <SimilarSong>[];
    }
    _kept[song] = found;
    if (_kept.length > maxKept) {
      _kept.remove(_kept.keys.first);
    }
    return found;
  }

  /// The songs, or null once [isCancelled].
  Future<List<SimilarSong>?> _find(
    SongName song,
    Future<void>? cancelled,
    bool Function() isCancelled,
  ) async {
    final String title = LrclibSource.plainTitle(song.title);
    final List<Map<String, Object?>> names = await _post(
      'acr-lookup/json',
      <Object>[
        for (final String artist in song.credits)
          <String, String>{
            'artist_credit_name': artist,
            'recording_name': title,
          },
      ],
      cancelled,
    );
    final String? id = _bestMatch(names);
    if (id == null || isCancelled()) {
      return isCancelled() ? null : const <SimilarSong>[];
    }
    final List<Map<String, Object?>> similar = await _post(
      'similar-recordings/json',
      <Object>[
        <String, Object>{
          'recording_mbids': <String>[id],
          'algorithm': algorithm,
        },
      ],
      cancelled,
    );
    final List<Map<String, Object?>> best =
        SimilarPicker.pick<Map<String, Object?>>(
          similar.where(
            (Map<String, Object?> row) =>
                row['recording_mbid'] is String &&
                row['recording_name'] is String &&
                row['artist_credit_name'] is String,
          ),
          song: song,
          max: maxLookups,
          title: (Map<String, Object?> row) => row['recording_name']! as String,
          artist: (Map<String, Object?> row) =>
              row['artist_credit_name']! as String,
        );
    if (best.isEmpty || isCancelled()) {
      return isCancelled() ? null : const <SimilarSong>[];
    }
    final List<Map<String, Object?>> ids = await _post(
      'spotify-id-from-mbid/json',
      <Object>[
        for (final Map<String, Object?> row in best)
          <String, Object?>{'recording_mbid': row['recording_mbid']},
      ],
      cancelled,
    );
    final Map<String, String> uris = <String, String>{
      for (final Map<String, Object?> row in ids)
        if ((row['recording_mbid'], _firstId(row['spotify_track_ids'])) case (
          final String recording,
          final String track,
        ))
          recording: 'spotify:track:$track',
    };
    return <SimilarSong>[
      for (final Map<String, Object?> row in best)
        if (uris[row['recording_mbid']] case final String uri)
          SimilarSong(
            uri: uri,
            title: row['recording_name']! as String,
            artist: row['artist_credit_name']! as String,
          ),
    ];
  }

  /// The ID found for the first way of writing the song that has one.
  static String? _bestMatch(List<Map<String, Object?>> rows) {
    String? best;
    int? bestIndex;
    for (final Map<String, Object?> row in rows) {
      final Object? id = row['recording_mbid'];
      final Object? index = row['index'];
      if (id is String &&
          index is int &&
          (bestIndex == null || index < bestIndex)) {
        best = id;
        bestIndex = index;
      }
    }
    return best;
  }

  static String? _firstId(Object? ids) {
    if (ids is List<Object?>) {
      for (final Object? id in ids) {
        if (id is String && _spotifyId.hasMatch(id)) {
          return id;
        }
      }
    }
    return null;
  }

  /// POSTs [body] to [path] and returns the objects in the answer.
  Future<List<Map<String, Object?>>> _post(
    String path,
    List<Object> body,
    Future<void>? cancelled,
  ) async {
    if (_waitUntil?.isAfter(clock.now()) ?? false) {
      throw const SimilarSongsUnavailable();
    }
    // Completed when the answer is no longer wanted, which ends the request.
    final Completer<void> done = Completer<void>();
    void end() {
      if (!done.isCompleted) {
        done.complete();
      }
    }

    unawaited(cancelled?.then((_) => end()));
    try {
      return await _send(
        _baseUrl.resolve(path),
        jsonEncode(body),
        done.future,
      ).timeout(timeout);
    } on TimeoutException {
      throw const SimilarSongsUnavailable();
    } on http.ClientException {
      throw const SimilarSongsUnavailable();
    } on IOException {
      throw const SimilarSongsUnavailable();
    } on FormatException {
      throw const SimilarSongsUnavailable();
    } finally {
      end();
    }
  }

  Future<List<Map<String, Object?>>> _send(
    Uri url,
    String body,
    Future<void> done,
  ) async {
    final http.StreamedResponse response = await _client.send(
      http.AbortableRequest('POST', url, abortTrigger: done)
        ..headers['User-Agent'] = userAgent
        ..headers['Content-Type'] = 'application/json'
        ..body = body,
    );
    if (response.statusCode != 200 ||
        (response.contentLength ?? 0) > maxBytes) {
      unawaited(response.stream.listen(null, onError: (Object _) {}).cancel());
      if (response.statusCode == 429 || response.statusCode == 503) {
        _wait(response.headers['retry-after']);
      }
      throw const SimilarSongsUnavailable();
    }
    final BytesBuilder bytes = BytesBuilder(copy: false);
    await for (final List<int> chunk in response.stream) {
      bytes.add(chunk);
      if (bytes.length > maxBytes) {
        throw const SimilarSongsUnavailable();
      }
    }
    final Object? json = jsonDecode(utf8.decode(bytes.takeBytes()));
    return json is List<Object?>
        ? json.whereType<Map<String, Object?>>().toList()
        : throw const SimilarSongsUnavailable();
  }

  void _wait(String? retryAfter) {
    final int? seconds = int.tryParse(retryAfter?.trim() ?? '');
    Duration wait = seconds == null || seconds < 0
        ? defaultWait
        : Duration(seconds: seconds);
    if (wait > maxWait) {
      wait = maxWait;
    }
    _waitUntil = clock.now().add(wait);
  }
}
