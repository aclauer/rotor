import 'dart:convert';

import 'package:http/http.dart' as http;

/// Answers as the labs API of ListenBrainz does, with made-up songs.
class FakeListenBrainz {
  final List<http.Request> requests = <http.Request>[];

  List<String> get paths => <String>[
    for (final http.Request request in requests) request.url.path,
  ];

  /// Which of the names asked for it knows, in the order it answers.
  List<int> matches = <int>[1];

  /// The titles and artists of the similar songs.
  List<(String, String)> similar = <(String, String)>[
    for (int i = 0; i < 10; i++) ('Similar $i', 'Artist $i'),
  ];

  /// What it answers for the Spotify IDs of some similar songs, by their
  /// place. The others have one each.
  final Map<int, List<Object?>?> ids = <int, List<Object?>?>{};

  int status = 200;
  String? retryAfter;
  Duration delay = Duration.zero;

  /// The Spotify ID of the similar song at [place].
  static String spotifyId(int place) => 'similar${'$place'.padLeft(15, '0')}';

  Future<http.Response> answer(http.Request request) async {
    requests.add(request);
    await Future<void>.delayed(delay);
    if (status != 200) {
      return http.Response(
        '',
        status,
        headers: <String, String>{'retry-after': ?retryAfter},
      );
    }
    final List<Object?> asked = jsonDecode(request.body) as List<Object?>;
    final List<Object?> rows = switch (request.url.pathSegments.first) {
      'acr-lookup' => <Object?>[
        for (final int index in matches)
          if (index < asked.length)
            <String, Object?>{'index': index, 'recording_mbid': 'match-$index'},
      ],
      'similar-recordings' => <Object?>[
        for (final (int i, (String title, String artist)) in similar.indexed)
          <String, Object?>{
            'recording_mbid': 'recording-$i',
            'recording_name': title,
            'artist_credit_name': artist,
            'score': 1000 - i,
          },
      ],
      'spotify-id-from-mbid' => <Object?>[
        for (final Object? row in asked)
          <String, Object?>{
            'recording_mbid': (row! as Map<String, Object?>)['recording_mbid'],
            'spotify_track_ids': _idsOf(
              (row as Map<String, Object?>)['recording_mbid']! as String,
            ),
          },
      ],
      _ => <Object?>[],
    };
    return http.Response.bytes(utf8.encode(jsonEncode(rows)), 200);
  }

  List<Object?>? _idsOf(String recording) {
    final int place = int.parse(recording.split('-').last);
    return ids.containsKey(place) ? ids[place] : <Object?>[spotifyId(place)];
  }
}
