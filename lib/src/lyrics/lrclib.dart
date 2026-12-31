import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:rotor/src/library/library_sort.dart';
import 'package:rotor/src/lyrics/lyrics.dart';
import 'package:rotor/src/playback/playback.dart';

/// What identifies a song to a lyrics service: only its title, artist,
/// album and length.
@immutable
class SongFacts {
  const SongFacts({
    required this.title,
    required this.artist,
    required this.album,
    required this.duration,
  });

  /// The facts of the song [player] plays, or null when it can't have
  /// lyrics to look up: an episode, an ad, a file of the user's own, or a
  /// song without a title, an artist or a usable length.
  static SongFacts? of(PlayerState player) {
    if (player.isEpisode ||
        !player.trackUri.startsWith('spotify:track:') ||
        player.trackName.trim().isEmpty ||
        player.artistName.trim().isEmpty ||
        player.duration < const Duration(seconds: 1) ||
        player.duration > const Duration(hours: 1)) {
      return null;
    }
    return SongFacts(
      title: player.trackName.trim(),
      artist: player.artistName.trim(),
      album: player.albumName.trim(),
      duration: player.duration,
    );
  }

  final String title;
  final String artist;
  final String album;
  final Duration duration;
}

/// Why lyrics couldn't be looked up, with a [message] for the user.
enum LyricsFailure implements Exception {
  /// No answer, such as while offline.
  unreachable("Couldn't reach the lyrics service."),

  /// The service asked Rotor to wait.
  busy('The lyrics service is busy.'),

  /// An answer that makes no sense.
  failed("Couldn't load the lyrics.");

  const LyricsFailure(this.message);

  final String message;
}

/// Finds a song's lyrics, as the text to keep.
abstract interface class LyricsSource {
  /// The lyrics of [song]. Throws a [LyricsFailure] when it can't tell.
  Future<LyricsText> find(SongFacts song);
}

/// What kind of lyrics a [LyricsText] holds.
enum LyricsKind { synced, plain, instrumental, none }

/// Lyrics as the service sent them, before they're parsed.
@immutable
class LyricsText {
  const LyricsText(this.kind, [this.text = '']);

  /// The best lyrics in [synced] (LRC) and [plain]: times when they can be
  /// used, otherwise only the words.
  factory LyricsText.best({String? synced, String? plain}) {
    if (synced != null && LyricsParser.parseSynced(synced) != null) {
      return LyricsText(LyricsKind.synced, synced);
    }
    for (final String? text in <String?>[plain, synced]) {
      if (text != null && LyricsParser.parsePlain(text).isNotEmpty) {
        return LyricsText(LyricsKind.plain, text);
      }
    }
    return const LyricsText(LyricsKind.none);
  }

  final LyricsKind kind;

  /// The LRC file or the plain words, or empty without any.
  final String text;

  /// The lyrics to show.
  Lyrics parse() => switch (kind) {
    LyricsKind.synced => switch (LyricsParser.parseSynced(text)) {
      final List<LyricsLine> lines => SyncedLyrics(lines),
      null => const NoLyrics(),
    },
    LyricsKind.plain => PlainLyrics(LyricsParser.parsePlain(text)),
    LyricsKind.instrumental => const InstrumentalLyrics(),
    LyricsKind.none => const NoLyrics(),
  };
}

/// Looks lyrics up on [LRCLIB](https://lrclib.net), a free community
/// service that needs no key.
///
/// A lookup is one request with all four [SongFacts]. LRCLIB answers it
/// only with a record of that album, so when it has none, a second request
/// leaves the album out, and the additions to a title that don't change the
/// recording ([plainTitle]). Either answer counts only if it [matches].
///
/// Nothing is retried by itself. After a 429 or 503, no request goes out
/// until the wait LRCLIB asked for is over, plus up to 30% more, as its
/// docs ask.
class LrclibSource implements LyricsSource {
  LrclibSource(
    this._client, {
    Uri? baseUrl,
    this.timeout = const Duration(seconds: 10),
    math.Random? random,
  }) : _baseUrl = baseUrl ?? Uri.parse('https://lrclib.net/'),
       _random = random ?? math.Random();

  /// How Rotor names itself, as LRCLIB requires: the app, its version and
  /// its public page. The version is the one in `pubspec.yaml`.
  static const String userAgent =
      'Rotor v0.1.0 (https://github.com/aclauer/rotor)';

  /// How far a record's length may be from the song's when the album is the
  /// same: LRCLIB's own 2 seconds, and the half second lost in rounding.
  static const Duration albumTolerance = Duration(milliseconds: 2500);

  /// How far it may be when the album isn't known to be the same.
  static const Duration otherTolerance = Duration(milliseconds: 1500);

  /// The pause between a lookup's two requests, as LRCLIB's docs ask.
  static const Duration requestGap = Duration(milliseconds: 300);

  /// The wait after a 429 or 503 that doesn't say how long.
  static const Duration defaultWait = Duration(seconds: 5);

  /// The largest answer read. A song's lyrics are a few kilobytes.
  static const int maxBytes = 512 * 1024;

  final http.Client _client;
  final Uri _baseUrl;
  final math.Random _random;

  /// How long one request may take.
  final Duration timeout;

  DateTime? _waitUntil;

  @override
  Future<LyricsText> find(SongFacts song) async {
    if (song.album.isNotEmpty) {
      final Map<String, Object?>? record = await _get(song, <String, String>{
        'track_name': song.title,
        'artist_name': song.artist,
        'album_name': song.album,
      });
      if (record != null && matches(record, song, albumTolerance)) {
        return _lyricsOf(record);
      }
      await Future<void>.delayed(requestGap);
    }
    final Map<String, Object?>? record = await _get(song, <String, String>{
      'track_name': plainTitle(song.title),
      'artist_name': song.artist,
    });
    return record != null && matches(record, song, otherTolerance)
        ? _lyricsOf(record)
        : const LyricsText(LyricsKind.none);
  }

  /// The record that answers [query] for [song], or null if there's none.
  Future<Map<String, Object?>?> _get(
    SongFacts song,
    Map<String, String> query,
  ) async {
    if (_waitUntil?.isAfter(clock.now()) ?? false) {
      throw LyricsFailure.busy;
    }
    final Uri url = _baseUrl
        .resolve('api/get')
        .replace(
          queryParameters: <String, String>{
            ...query,
            'duration': '${(song.duration.inMilliseconds / 1000).round()}',
          },
        );
    final http.Response response;
    try {
      response = await _client
          .get(url, headers: const <String, String>{'User-Agent': userAgent})
          .timeout(timeout);
    } on TimeoutException {
      throw LyricsFailure.unreachable;
    } on http.ClientException {
      throw LyricsFailure.unreachable;
    } on IOException {
      throw LyricsFailure.unreachable;
    }
    switch (response.statusCode) {
      case 200:
        return _decode(response.bodyBytes);
      case 404:
        return null;
      case 429 || 503:
        _wait(response.headers['retry-after']);
        throw LyricsFailure.busy;
      default:
        throw LyricsFailure.failed;
    }
  }

  void _wait(String? retryAfter) {
    final int? seconds = int.tryParse(retryAfter?.trim() ?? '');
    final Duration wait = seconds == null || seconds < 0
        ? defaultWait
        : Duration(seconds: seconds);
    _waitUntil = clock.now().add(wait * (1 + _random.nextDouble() * 0.3));
  }

  static Map<String, Object?> _decode(Uint8List body) {
    if (body.length > maxBytes) {
      throw LyricsFailure.failed;
    }
    try {
      final Object? json = jsonDecode(utf8.decode(body));
      return json is Map<String, Object?> ? json : throw LyricsFailure.failed;
    } on FormatException {
      throw LyricsFailure.failed;
    }
  }

  static LyricsText _lyricsOf(Map<String, Object?> record) {
    if (record['instrumental'] == true) {
      return const LyricsText(LyricsKind.instrumental);
    }
    String? text(String key) =>
        record[key] is String ? record[key]! as String : null;
    return LyricsText.best(
      synced: text('syncedLyrics'),
      plain: text('plainLyrics'),
    );
  }

  /// Whether [record] is [song]: the same title and artist, ignoring case,
  /// accents, punctuation and what [plainTitle] leaves out, and a length
  /// within [tolerance]. A record without one of them doesn't match.
  @visibleForTesting
  static bool matches(
    Map<String, Object?> record,
    SongFacts song,
    Duration tolerance,
  ) {
    final Object? title = record['trackName'];
    final Object? artist = record['artistName'];
    final Object? seconds = record['duration'];
    if (title is! String || artist is! String || seconds is! num) {
      return false;
    }
    final double apart = (seconds * 1000 - song.duration.inMilliseconds)
        .abs()
        .toDouble();
    return apart <= tolerance.inMilliseconds &&
        _key(plainTitle(title)) == _key(plainTitle(song.title)) &&
        _key(artist) == _key(song.artist);
  }

  static final RegExp _notWord = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);

  /// [name] as it's compared. A name of only symbols keeps them.
  static String _key(String name) {
    final String key = LibrarySorting.sortKey(name.replaceAll('&', ' and '));
    final String words = key.replaceAll(_notWord, '');
    return words.isEmpty ? key : words;
  }

  static final List<RegExp> _additions = <RegExp>[
    // A guest: "(feat. …)".
    RegExp(
      r'\s*[(\[]\s*(?:feat\.?|ft\.?|featuring)\s[^)\]]*[)\]]',
      caseSensitive: false,
    ),
    // A remaster: "- 2011 Remaster", "- Remastered 2011", "(Remastered)".
    RegExp(
      r'\s+-\s+(?:\d{4}\s+)?(?:digital(?:ly)?\s+)?remaster(?:ed)?'
      r'(?:\s+version)?(?:\s+\d{4})?\s*$',
      caseSensitive: false,
    ),
    RegExp(
      r'\s*[(\[]\s*(?:\d{4}\s+)?(?:digital(?:ly)?\s+)?remaster(?:ed)?'
      r'(?:\s+version)?(?:\s+\d{4})?\s*[)\]]',
      caseSensitive: false,
    ),
  ];

  /// [title] without the additions that name the same recording: a guest
  /// and a remaster. Others stay, such as a live take or a remix, since
  /// their words or times differ.
  @visibleForTesting
  static String plainTitle(String title) {
    String plain = title;
    for (final RegExp addition in _additions) {
      plain = plain.replaceAll(addition, '');
    }
    plain = plain.trim();
    return plain.isEmpty ? title : plain;
  }
}
