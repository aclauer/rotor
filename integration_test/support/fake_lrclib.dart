import 'dart:convert';

import 'package:http/http.dart' as http;

import 'fake_catalog.dart';

/// A made-up LRCLIB: lyrics for songs of the [FakeCatalog], answered as the
/// real service answers `GET /api/get`.
///
/// Every line in it is made up. A song has none until [add] gives it some.
class FakeLrclib {
  final List<Json> _records = <Json>[];

  /// Every request, in order.
  final List<http.BaseRequest> requests = <http.BaseRequest>[];

  /// Answers every request with this status, if set.
  int? failWith;

  /// When the first made-up line starts, and how long each lasts.
  static const Duration firstLine = Duration(seconds: 2);
  static const Duration lineLength = Duration(seconds: 4);

  /// Made-up line [number] of the song called [song], counted from 1.
  static String line(String song, int number) => '$song, made-up line $number';

  /// When line [number] starts.
  static Duration startOf(int number) => firstLine + lineLength * (number - 1);

  /// The number of the line sung at [position], or 0 before the first.
  static int numberAt(Duration position) => position < firstLine
      ? 0
      : 1 + (position - firstLine).inMicroseconds ~/ lineLength.inMicroseconds;

  /// Gives [song] lyrics that last its whole length: with times, unless
  /// [synced] is false, or none when it's [instrumental]. [album] is the
  /// album's name in the record, by default the song's.
  void add(
    Json song, {
    bool synced = true,
    bool instrumental = false,
    String? album,
  }) {
    final String name = FakeCatalog.nameOf(song);
    final Duration length = Duration(milliseconds: song['duration_ms']! as int);
    final int count = numberAt(length);
    String stamp(int number) {
      final int seconds = startOf(number).inSeconds;
      return '[${'${seconds ~/ 60}'.padLeft(2, '0')}:'
          '${'${seconds % 60}'.padLeft(2, '0')}.00]';
    }

    String text({required bool stamped}) => <String>[
      for (int i = 1; i <= count; i++)
        '${stamped ? stamp(i) : ''}${line(name, i)}',
    ].join('\n');
    _records.add(<String, Object?>{
      'id': _records.length + 1,
      'name': name,
      'trackName': name,
      'artistName': FakeCatalog.nameOf(
        (song['artists']! as List<Object?>).first! as Json,
      ),
      'albumName': album ?? FakeCatalog.nameOf(song['album']! as Json),
      'duration': length.inSeconds,
      'instrumental': instrumental,
      'plainLyrics': instrumental ? null : text(stamped: false),
      'syncedLyrics': instrumental || !synced ? null : text(stamped: true),
    });
  }

  http.Response answer(http.BaseRequest request) {
    requests.add(request);
    final int? status = failWith;
    if (status != null) {
      return http.Response('', status);
    }
    final Map<String, String> query = request.url.queryParameters;
    bool same(Json record, String field, String? wanted) =>
        (record[field]! as String).toLowerCase() == wanted?.toLowerCase();
    for (final Json record in _records) {
      if (request.url.path == '/api/get' &&
          same(record, 'trackName', query['track_name']) &&
          same(record, 'artistName', query['artist_name']) &&
          (query['album_name'] == null ||
              same(record, 'albumName', query['album_name'])) &&
          ((record['duration']! as int) - int.parse(query['duration']!))
                  .abs() <=
              2) {
        return http.Response.bytes(utf8.encode(jsonEncode(record)), 200);
      }
    }
    return http.Response(
      '{"message":"Failed to find specified track","name":"TrackNotFound",'
      '"statusCode":404}',
      404,
    );
  }
}
