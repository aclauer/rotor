import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'package:rotor/src/playback/spotify_remote.dart';
import 'package:rotor/src/similar/listenbrainz.dart';

import 'fake_catalog.dart';
import 'fake_lrclib.dart';
import 'fake_player.dart';

/// A made-up Spotify: the Web API ([client]) and the Spotify app behind
/// Rotor's bridge ([handleRemote]), over one library and one player.
///
/// It answers at the network and platform channel, so everything in Rotor
/// above them is the real code.
class FakeSpotify {
  FakeSpotify({required this.sendEvent, DateTime? now})
    : catalog = FakeCatalog(now ?? DateTime.now()) {
    player.onChange = _changed;
    onChange.add(_report);
    _seedHistory();
  }

  /// Sends an event to Rotor on the bridge's event channel.
  final void Function(Object? event) sendEvent;

  final FakeCatalog catalog;
  late final FakePlayer player = FakePlayer(catalog);

  /// Called after every change of what plays, or where.
  final List<void Function()> onChange = <void Function()>[];

  void _changed() {
    for (final void Function() listener in onChange) {
      listener();
    }
  }

  // The Spotify app.

  bool installed = true;

  /// Whether the Spotify app is running, so Rotor can connect to it.
  bool running = true;

  /// Whether the account has Premium.
  bool premium = true;

  /// Whether Rotor is connected to the Spotify app.
  bool connected = false;

  /// How many times Rotor switched to the Spotify app.
  int appSwitches = 0;

  /// Every command sent to the Spotify app, such as `play spotify:track:x`.
  final List<String> remoteCalls = <String>[];

  /// The lyrics service, behind the same network.
  final FakeLrclib lrclib = FakeLrclib();

  // The Web API.

  /// Whether requests reach Spotify at all.
  bool online = true;

  /// How long each answer takes.
  Duration latency = Duration.zero;

  /// Every request, as `METHOD path`.
  final List<String> requests = <String>[];

  // ListenBrainz, which finds similar songs.

  /// Whether ListenBrainz knows the songs of the catalog. Then those by
  /// other artists are similar to each of them.
  bool knowsSimilarSongs = false;

  /// What ListenBrainz was asked, as the path and the body.
  final List<String> similarRequests = <String>[];

  /// The Spotify ID ListenBrainz gives for the song [number] of the catalog:
  /// another copy of it, which Spotify swaps for its own.
  static String _copyId(int number) => 'copy${'$number'.padLeft(18, '0')}';

  final List<_Refusal> _refusals = <_Refusal>[];
  final List<(String, Duration)> _lateAnswers = <(String, Duration)>[];

  static const String phoneId = 'phone-1';
  static const String speakerId = 'speaker-1';

  /// The Spotify Connect device that plays.
  String activeDevice = phoneId;

  /// The device ID of Rotor's own web player, while it's connected.
  String? webPlayerId;

  /// Moves the music to [device], as from another app.
  void moveTo(String device) {
    activeDevice = device;
    _changed();
  }

  /// The device each play through the Web API asked for, null for the
  /// active one.
  final List<String?> webPlays = <String?>[];

  /// How many plays were asked for so far, through App Remote or the Web API.
  int get plays =>
      webPlays.length +
      remoteCalls
          .where(
            (String call) =>
                call.startsWith('play') || call.startsWith('authorize'),
          )
          .length;

  static const String accessToken = 'made-up-access-token';

  /// Refuses the next [times] requests that start with [request], such as
  /// `GET me/albums` or `PUT me/player/shuffle?state=true`, with [status],
  /// and Spotify's [reason] code and [message] if given.
  void failNext(
    String request,
    int status, {
    int times = 1,
    String? reason,
    String? message,
  }) {
    for (int i = 0; i < times; i++) {
      _refusals.add((
        request: request,
        status: status,
        reason: reason,
        message: message,
      ));
    }
  }

  /// Does what the next request that starts with [request] asks at once,
  /// but answers it only after [delay].
  void answerLate(String request, Duration delay) =>
      _lateAnswers.add((request, delay));

  final Map<Timer, Completer<void>> _waits = <Timer, Completer<void>>{};

  Future<void> _wait(Duration time) {
    final Completer<void> done = Completer<void>();
    late final Timer timer;
    timer = Timer(time, () {
      _waits.remove(timer);
      done.complete();
    });
    _waits[timer] = done;
    return done.future;
  }

  /// Ends everything still running, so nothing outlives a test.
  void dispose() {
    player.dispose();
    online = false;
    connected = false;
    for (final MapEntry<Timer, Completer<void>> wait in _waits.entries) {
      wait.key.cancel();
      wait.value.complete();
    }
    _waits.clear();
  }

  /// Ends the connection to the Spotify app, as iOS does after a while.
  void dropConnection() {
    connected = false;
    sendEvent(<String, Object?>{'event': 'disconnected'});
  }

  /// How long after a change the Spotify app reports it.
  Duration reportDelay = Duration.zero;

  void _report() {
    if (reportDelay == Duration.zero) {
      _reportNow();
    } else {
      unawaited(_wait(reportDelay).then((_) => _reportNow()));
    }
  }

  void _reportNow() {
    if (connected) {
      sendEvent(<String, Object?>{
        'event': 'playerState',
        'state': _playerState(),
      });
    }
  }

  void _seedHistory() {
    // A session today, one yesterday and a song the day before, newest
    // first. Just after midnight, today's is squeezed in since then.
    void play(Json track, DateTime at, String? context) =>
        player.history.add(<String, Object?>{
          'track': track,
          'played_at': at.toUtc().toIso8601String(),
          'context': context == null ? null : <String, Object?>{'uri': context},
        });
    final DateTime now = catalog.now.toLocal();
    final Duration today = now.difference(
      DateTime(now.year, now.month, now.day),
    );
    final Duration recent = today < const Duration(minutes: 24)
        ? today
        : const Duration(minutes: 24);
    final List<Json> songs = catalog.albumSongs['album1']!;
    for (int i = 3; i >= 0; i--) {
      play(
        songs[i],
        now.subtract(recent * ((5 - i) / 6)),
        'spotify:album:album1',
      );
    }
    final List<Json> older = catalog.albumSongs['album3']!;
    for (int i = 4; i >= 0; i--) {
      play(
        older[i],
        DateTime(now.year, now.month, now.day - 1, 12, 4 * i),
        null,
      );
    }
    play(songs[0], DateTime(now.year, now.month, now.day - 2, 12), null);
    for (final List<Json> list in catalog.episodes.values) {
      for (final Json episode in list) {
        final Json point = episode['resume_point']! as Json;
        player.stoppedAt[FakeCatalog.uriOf(episode)] = Duration(
          milliseconds: point['resume_position_ms']! as int,
        );
      }
    }
  }

  // ---- The bridge ----

  /// Answers a call on the bridge's method channel.
  Future<Object?> handleRemote(MethodCall call) async {
    final Json arguments = switch (call.arguments) {
      final Map<Object?, Object?> map => map.cast<String, Object?>(),
      _ => const <String, Object?>{},
    };
    switch (call.method) {
      case 'isSpotifyInstalled':
        return installed;
      case 'connect':
        remoteCalls.add('connect');
        if (!running) {
          throw _error(SpotifyRemoteError.connectionFailed);
        }
        connected = true;
        return null;
      case 'authorize':
        final String uri = arguments['playUri']! as String;
        remoteCalls.add('authorize $uri');
        appSwitches++;
        running = true;
        connected = true;
        if (uri.isEmpty) {
          player.resume();
        } else {
          _play(uri);
        }
        return true;
      case 'cancelAuthorization':
        return null;
      case 'disconnect':
        connected = false;
        return null;
    }
    if (!connected) {
      throw _error(SpotifyRemoteError.notConnected);
    }
    switch (call.method) {
      case 'getPlayerState':
        return _playerState();
      case 'canPlayOnDemand':
        return premium;
      case 'fetchImage':
        return fakeCover(_coverSeed(arguments['imageId']! as String));
    }
    remoteCalls.add(<Object?>[call.method, ...arguments.values].join(' '));
    switch (call.method) {
      case 'play':
        _play(arguments['uri']! as String);
      case 'playInContext':
        final String context = arguments['contextUri']! as String;
        final int index = arguments['index']! as int;
        final List<String>? uris = _urisIn(context);
        if (uris == null || index >= uris.length) {
          throw _error(SpotifyRemoteError.contextFailed);
        }
        player.start(uris, index: index, context: context);
      case 'setShuffle':
        player.setShuffle(arguments['enabled']! as bool);
      case 'pause':
        player.pause();
      case 'resume':
        player.resume();
      case 'skipNext':
        player.next();
      case 'skipPrevious':
        player.previous();
      case 'seekTo':
        player.seek(Duration(milliseconds: arguments['positionMs']! as int));
      case 'setPodcastPlaybackSpeed':
        player.setPodcastSpeed((arguments['speed']! as num).toDouble());
      default:
        throw MissingPluginException(call.method);
    }
    return null;
  }

  static PlatformException _error(SpotifyRemoteError error) =>
      PlatformException(code: error.name, message: 'From the fake Spotify');

  void _play(String uri) {
    if (catalog.tracks.containsKey(uri)) {
      player.start(<String>[uri]);
      return;
    }
    final List<String>? uris = _urisIn(uri);
    if (uris == null || uris.isEmpty) {
      throw _error(SpotifyRemoteError.requestFailed);
    }
    player.start(uris, context: uri, startsAnywhere: true);
  }

  /// The songs of the album, artist, playlist, show or liked songs at
  /// [context], or null if there is no such list.
  List<String>? _urisIn(String context) {
    final List<Json>? items = switch (context.split(':')) {
      ['spotify', 'album', final String id] => catalog.albumSongs[id],
      ['spotify', 'artist', final String id] => <Json>[
        for (final Json song in catalog.songs)
          if (_isBy(song, id)) song,
      ],
      ['spotify', 'playlist', final String id] => catalog.playlistSongs[id],
      ['spotify', 'show', final String id] => catalog.episodes[id],
      ['spotify', 'user', FakeCatalog.userId, 'collection'] => <Json>[
        for (final Json saved in catalog.savedSongs) saved['track']! as Json,
      ],
      _ => null,
    };
    return items?.map(FakeCatalog.uriOf).toList();
  }

  Json _playerState() {
    final Json? track = player.current;
    if (track == null) {
      return <String, Object?>{'trackUri': '', 'isPaused': true};
    }
    final Json? album = track['album'] as Json?;
    final Json? show = track['show'] as Json?;
    return <String, Object?>{
      'trackUri': track['uri'],
      'trackName': track['name'],
      'artistName': show == null
          ? ((track['artists']! as List<Object?>).first! as Json)['name']
          : show['name'],
      'albumName': (album ?? show)!['name'],
      'imageId': 'spotify:image:${(album ?? show)!['id']}',
      'positionMs': player.position.inMilliseconds,
      'durationMs': player.duration.inMilliseconds,
      'isPaused': player.paused,
      'isEpisode': player.isEpisode,
      'contextUri': player.contextUri,
      'playbackSpeed': player.isEpisode ? player.podcastSpeed : 1.0,
      'canSeek': true,
      'isShuffling': player.shuffle,
    };
  }

  static String _coverSeed(String imageId) => imageId.split(':').last;

  // ---- The Web API ----

  /// A client whose requests this answers.
  FakeSpotifyClient client() => FakeSpotifyClient(this);

  Future<http.Response> _answer(http.Request request) async {
    final Uri url = request.url;
    if (url.host == 'art.invalid') {
      final [String seed, String file] = url.pathSegments;
      return http.Response.bytes(
        fakeCover(seed, size: int.parse(file.split('.').first)),
        200,
      );
    }
    if (url.host == 'lrclib.net') {
      return lrclib.answer(request);
    }
    if (url.host == ListenBrainzSource.host) {
      return _similar(url.path, request.body);
    }
    if (url.host == 'accounts.spotify.com') {
      return _json(<String, Object?>{
        'access_token': accessToken,
        'refresh_token': 'made-up-refresh-token',
        'expires_in': 3600,
      });
    }
    final String path = url.path.replaceFirst('/v1/', '');
    final String line = '${request.method} $path';
    requests.add(line);
    final String full = url.hasQuery ? '$line?${url.query}' : line;
    final int refused = _refusals.indexWhere(
      (_Refusal refusal) => full.startsWith(refusal.request),
    );
    if (refused >= 0) {
      final _Refusal refusal = _refusals.removeAt(refused);
      return _refuse(
        refusal.status,
        reason: refusal.reason,
        message: refusal.message,
      );
    }
    final int late = _lateAnswers.indexWhere(
      ((String, Duration) answer) => full.startsWith(answer.$1),
    );
    if (late >= 0) {
      final Duration delay = _lateAnswers.removeAt(late).$2;
      final http.Response answer = _answerApi(request, path);
      await _wait(delay);
      return answer;
    }
    return _answerApi(request, path);
  }

  http.Response _answerApi(http.Request request, String path) {
    final Uri url = request.url;
    final Map<String, String> query = url.queryParameters;
    final Json body = request.body.isEmpty
        ? const <String, Object?>{}
        : jsonDecode(request.body) as Json;
    http.Response page(List<Object?> items, [String? wrappedIn]) {
      final Json paging = _page(url, items);
      return _json(
        wrappedIn == null ? paging : <String, Object?>{wrappedIn: paging},
      );
    }

    switch ((request.method, path.split('/'))) {
      case ('GET', ['me']):
        return _json(<String, Object?>{
          'id': FakeCatalog.userId,
          'display_name': FakeCatalog.userName,
          'product': premium ? 'premium' : 'free',
        });
      case ('GET', ['me', 'playlists']):
        return page(catalog.playlists);
      case ('GET', ['playlists', final String id, 'items']):
        final Json playlist = catalog.playlists.firstWhere(
          (Json playlist) => playlist['id'] == id,
        );
        if ((playlist['owner']! as Json)['id'] != FakeCatalog.userId) {
          return _refuse(403);
        }
        return page(<Json>[
          for (final Json song in catalog.playlistSongs[id]!)
            <String, Object?>{'item': song},
        ]);
      case ('GET', ['me', 'tracks']):
        return page(catalog.savedSongs);
      case ('GET', ['me', 'albums']):
        return page(<Json>[
          for (final Json saved in catalog.savedAlbums)
            <String, Object?>{
              ...saved,
              'album': <String, Object?>{
                ...saved['album']! as Json,
                'tracks': _page(
                  url.replace(
                    path:
                        '/v1/albums/${(saved['album']! as Json)['id']}/tracks',
                    queryParameters: <String, String>{'limit': '50'},
                  ),
                  catalog.albumSongs[(saved['album']! as Json)['id']]!,
                ),
              },
            },
        ]);
      case ('GET', ['tracks', final String id]) when id.startsWith('copy'):
        return _json(catalog.songs[int.parse(id.substring(4))]);
      case ('GET', ['tracks', final String id]):
        final Json? track = catalog.tracks['spotify:track:$id'];
        return track == null ? _refuse(404) : _json(track);
      case ('GET', ['albums', final String id, 'tracks']):
        return page(catalog.albumSongs[id]!);
      case ('GET', ['me', 'following']):
        return page(<Json>[
          for (final Json artist in catalog.artists.values)
            if (!unfollowed.contains(FakeCatalog.uriOf(artist))) artist,
        ], 'artists');
      case ('GET', ['artists', final String id, 'albums']):
        return page(<Json>[
          for (final Json album in catalog.albums.values)
            if (_isBy(album, id) &&
                album['album_type'] == query['include_groups'])
              album,
        ]);
      case ('GET', ['me', 'shows']):
        return page(<Json>[
          for (final Json show in catalog.shows)
            <String, Object?>{'added_at': '2025-01-01T00:00:00Z', 'show': show},
        ]);
      case ('GET', ['shows', final String id, 'episodes']):
        return page(<Json>[
          for (final Json episode in catalog.episodes[id]!)
            <String, Object?>{
              ...episode,
              'resume_point': <String, Object?>{
                ...episode['resume_point']! as Json,
                'resume_position_ms':
                    (player.stoppedAt[FakeCatalog.uriOf(episode)] ??
                            Duration.zero)
                        .inMilliseconds,
              },
            },
        ]);
      case ('GET', ['me', 'library', 'contains']):
        return http.Response(jsonEncode(<bool>[isSaved(query['uris']!)]), 200);
      case ('PUT', ['me', 'library']):
        _save(query['uris']!);
        return http.Response('', 200);
      case ('DELETE', ['me', 'library']):
        _unsave(query['uris']!);
        return http.Response('', 200);
      case ('GET', ['me', 'top', 'tracks']):
        final int from = _rangeOffset(query['time_range']);
        final List<Json> songs = catalog.songs;
        return page(<Json>[
          for (int i = 0; i < 40; i++) songs[(from + i * 11) % songs.length],
        ]);
      case ('GET', ['me', 'top', 'artists']):
        final List<Json> artists = catalog.artists.values.toList();
        final int from = _rangeOffset(query['time_range']) % artists.length;
        return page(<Json>[...artists.skip(from), ...artists.take(from)]);
      case ('GET', ['me', 'player', 'recently-played']):
        final int after = int.parse(query['after'] ?? '0');
        return _json(<String, Object?>{
          'items': player.history
              .where(
                (Json play) =>
                    DateTime.parse(play['played_at']! as String)
                        .millisecondsSinceEpoch >
                    after,
              )
              .take(50)
              .toList(),
        });
      case ('GET', ['me', 'player']):
        final Json? track = player.current;
        return track == null || !_isReachable(activeDevice)
            ? http.Response('', 204)
            : _json(<String, Object?>{
                'device': _devices().firstWhere(
                  (Json device) => device['is_active'] == true,
                ),
                'is_playing': !player.paused,
                'shuffle_state': player.shuffle,
                'progress_ms': player.position.inMilliseconds,
                'item': track,
                'context': player.contextUri == null
                    ? null
                    : <String, Object?>{'uri': player.contextUri},
              });
      case ('POST', ['me', 'player', 'queue']):
        if (player.current == null) {
          return _refuse(404, reason: 'NO_ACTIVE_DEVICE');
        }
        if (!premium) {
          return _refuse(403, reason: 'PREMIUM_REQUIRED');
        }
        player.add(query['uri']!);
        return http.Response('', 204);
      case ('GET', ['me', 'player', 'queue']):
        // Spotify always sends this many, and repeats a shorter queue, or
        // the song playing when nothing follows it.
        const int length = 20;
        final Json? current = player.current;
        final List<String> next = player.upcoming.skip(1).toList();
        final List<Object?> queue = <Object?>[
          if (current != null)
            for (int i = 0; i < length; i++)
              next.isEmpty ? current : catalog.tracks[next[i % next.length]],
        ];
        return _json(<String, Object?>{
          'currently_playing': current,
          'queue': queue,
        });
      case ('GET', ['me', 'player', 'devices']):
        return _json(<String, Object?>{'devices': _devices()});
      case ('PUT', ['me', 'player']):
        if (!_isReachable(
          (body['device_ids']! as List<Object?>).single! as String,
        )) {
          return _deviceNotFound();
        }
        moveTo((body['device_ids']! as List<Object?>).single! as String);
        if (body['play'] == true) {
          player.resume();
        }
        return http.Response('', 204);
      case ('PUT', ['me', 'player', 'play']) when body.isEmpty:
        return _button(player.resume);
      case ('PUT', ['me', 'player', 'pause']):
        return _button(player.pause);
      case ('POST', ['me', 'player', 'next']):
        return _button(player.next);
      case ('POST', ['me', 'player', 'previous']):
        return _button(() => player.previous(restarts: false));
      case ('PUT', ['me', 'player', 'seek']):
        return _button(
          () => player.seek(
            Duration(milliseconds: int.parse(query['position_ms']!)),
          ),
        );
      case ('PUT', ['me', 'player', 'shuffle']):
        if (!_isReachable(query['device_id'] ?? activeDevice)) {
          return _deviceNotFound();
        }
        player.setShuffle(query['state'] == 'true');
        return http.Response('', 204);
      case ('PUT', ['me', 'player', 'play']):
        return _webPlay(body, query['device_id']);
      case ('GET', ['search']):
        return _search(url, query);
    }
    return _refuse(404);
  }

  /// Does [command] on the active device.
  http.Response _button(void Function() command) {
    if (!_isReachable(activeDevice)) {
      return _deviceNotFound();
    }
    command();
    return http.Response('', 204);
  }

  http.Response _webPlay(Json body, String? device) {
    if (!premium) {
      return _refuse(403, reason: 'PREMIUM_REQUIRED');
    }
    if (!_isReachable(device ?? activeDevice)) {
      return _deviceNotFound();
    }
    final String? context = body['context_uri'] as String?;
    if (context != null && context.endsWith(':collection')) {
      // The player endpoints don't take the liked songs by URI.
      return _refuse(400);
    }
    final List<String>? uris = context == null
        ? (body['uris'] as List<Object?>?)?.cast<String>()
        : _urisIn(context);
    if (uris == null || uris.isEmpty) {
      return _refuse(400);
    }
    final Json? offset = body['offset'] as Json?;
    final int index = offset == null
        ? 0
        : offset['position'] as int? ?? uris.indexOf(offset['uri']! as String);
    if (index < 0 || index >= uris.length) {
      return _refuse(400);
    }
    final int? at = body['position_ms'] as int?;
    webPlays.add(device);
    // A play sent to a device moves the music there.
    activeDevice = device ?? activeDevice;
    player.start(
      uris,
      index: index,
      context: context,
      at: at == null ? null : Duration(milliseconds: at),
    );
    return http.Response('', 204);
  }

  http.Response _similar(String path, String body) {
    similarRequests.add('$path $body');
    final List<Json> songs = catalog.songs;
    final List<Json> asked = (jsonDecode(body) as List<Object?>).cast<Json>();
    String artistOf(Json song) =>
        FakeCatalog.nameOf((song['artists']! as List<Object?>).first! as Json);
    List<Object?> rows = const <Object?>[];
    if (path.startsWith('/acr-lookup')) {
      rows = <Json>[
        for (final (int index, Json name) in asked.indexed)
          for (final (int i, Json song) in songs.indexed)
            if (knowsSimilarSongs &&
                FakeCatalog.nameOf(song) == name['recording_name'] &&
                artistOf(song) == name['artist_credit_name'])
              <String, Object?>{'index': index, 'recording_mbid': '$i'},
      ];
    } else if (path.startsWith('/similar-recordings')) {
      final Object? id =
          (asked.single['recording_mbids']! as List<Object?>).single;
      final String artist = artistOf(songs[int.parse(id! as String)]);
      rows = <Json>[
        for (final (int i, Json song) in songs.indexed)
          if (artistOf(song) != artist)
            <String, Object?>{
              'recording_mbid': '$i',
              'recording_name': FakeCatalog.nameOf(song),
              'artist_credit_name': artistOf(song),
            },
      ];
    } else if (path.startsWith('/spotify-id-from-mbid')) {
      rows = <Json>[
        for (final Json row in asked)
          <String, Object?>{
            ...row,
            'spotify_track_ids': <String>[
              _copyId(int.parse(row['recording_mbid']! as String)),
            ],
          },
      ];
    }
    return http.Response.bytes(utf8.encode(jsonEncode(rows)), 200);
  }

  http.Response _search(Uri url, Map<String, String> query) {
    final String text = query['q']!.toLowerCase();
    bool matches(Json item) =>
        FakeCatalog.nameOf(item).toLowerCase().contains(text) ||
        <Object?>[...?item['artists'] as List<Object?>?].any(
          (Object? artist) =>
              FakeCatalog.nameOf(artist! as Json).toLowerCase().contains(text),
        );
    final Map<String, Iterable<Json>> kinds = <String, Iterable<Json>>{
      'track': catalog.songs,
      'album': catalog.albums.values,
      'artist': catalog.artists.values,
      'playlist': catalog.playlists,
    };
    return _json(<String, Object?>{
      for (final String kind in query['type']!.split(','))
        '${kind}s': _page(url, kinds[kind]!.where(matches).toList()),
    });
  }

  static int _rangeOffset(String? range) => switch (range) {
    'medium_term' => 3,
    'long_term' => 5,
    _ => 0,
  };

  static bool _isBy(Json album, String artistId) =>
      (album['artists']! as List<Object?>).any(
        (Object? artist) => (artist! as Json)['id'] == artistId,
      );

  /// The phone is there only while its Spotify app runs, and Rotor's web
  /// player only while its page is connected.
  bool _isReachable(String device) => switch (device) {
    phoneId => running,
    speakerId => true,
    _ => device == webPlayerId,
  };

  static http.Response _deviceNotFound() =>
      _refuse(404, reason: 'NO_ACTIVE_DEVICE', message: 'Device not found');

  List<Json> _devices() => <Json>[
    for (final (String id, String name, String type)
        in <(String, String, String)>[
          (phoneId, 'Test Phone', 'Smartphone'),
          (speakerId, 'Kitchen Speaker', 'Speaker'),
          if (webPlayerId case final String id) (id, 'Rotor', 'Computer'),
        ])
      if (_isReachable(id))
        <String, Object?>{
          'id': id,
          'name': name,
          'type': type,
          'is_active': id == activeDevice,
          'is_restricted': false,
        },
  ];

  /// The artists the user doesn't follow, by URI. At first they follow
  /// every one.
  final Set<String> unfollowed = <String>{};

  static bool _isArtist(String uri) => uri.startsWith('spotify:artist:');

  /// Whether the song, album or artist at [uri] is in the library.
  bool isSaved(String uri) => _isArtist(uri)
      ? !unfollowed.contains(uri)
      : _savedList(uri).any((Json saved) => _savedUri(saved) == uri);

  /// How often Rotor asked whether something is in the library.
  int get libraryChecks =>
      requests.where((String line) => line == 'GET me/library/contains').length;

  /// Removes the song or album at [uri], as from another device.
  void removeElsewhere(String uri) => _unsave(uri);

  List<Json> _savedList(String uri) => uri.startsWith('spotify:album:')
      ? catalog.savedAlbums
      : catalog.savedSongs;

  static String _savedUri(Json saved) =>
      FakeCatalog.uriOf((saved['track'] ?? saved['album'])! as Json);

  void _save(String uri) {
    if (isSaved(uri)) {
      return;
    }
    if (_isArtist(uri)) {
      unfollowed.remove(uri);
      return;
    }
    final bool isAlbum = uri.startsWith('spotify:album:');
    _savedList(uri).insert(0, <String, Object?>{
      'added_at': DateTime.now().toUtc().toIso8601String(),
      if (isAlbum)
        'album': catalog.albums[uri.split(':').last]
      else
        'track': catalog.tracks[uri],
    });
  }

  void _unsave(String uri) {
    if (_isArtist(uri)) {
      unfollowed.add(uri);
      return;
    }
    _savedList(uri).removeWhere((Json saved) => _savedUri(saved) == uri);
  }

  static Json _page(Uri url, List<Object?> all) {
    final int limit = int.parse(url.queryParameters['limit'] ?? '20');
    final int offset = int.parse(url.queryParameters['offset'] ?? '0');
    final int end = math.min(offset + limit, all.length);
    return <String, Object?>{
      'href': '$url',
      'items': offset < end ? all.sublist(offset, end) : const <Object?>[],
      'total': all.length,
      'limit': limit,
      'offset': offset,
      'next': end < all.length
          ? '${url.replace(queryParameters: <String, String>{...url.queryParameters, 'offset': '$end'})}'
          : null,
    };
  }

  static http.Response _json(Json body) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), 200);

  static http.Response _refuse(int status, {String? reason, String? message}) =>
      http.Response(
        jsonEncode(<String, Object?>{
          'error': <String, Object?>{
            'status': status,
            'message': message ?? 'From the fake Spotify',
            'reason': ?reason,
          },
        }),
        status,
      );
}

/// A request to refuse, and how.
typedef _Refusal = ({
  String request,
  int status,
  String? reason,
  String? message,
});

/// The HTTP client of one launch of the app. Once [close]d it reaches
/// nothing, like the client of an app that was quit.
class FakeSpotifyClient extends http.BaseClient {
  FakeSpotifyClient(this._spotify);

  final FakeSpotify _spotify;
  bool _closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_spotify.latency > Duration.zero) {
      await _spotify._wait(_spotify.latency);
    }
    if (_closed || !_spotify.online) {
      throw http.ClientException('The fake Spotify is offline', request.url);
    }
    final http.Response answer = await _spotify._answer(
      request as http.Request,
    );
    return http.StreamedResponse(
      Stream<List<int>>.value(answer.bodyBytes),
      answer.statusCode,
      contentLength: answer.contentLength,
      headers: answer.headers,
      request: request,
    );
  }

  @override
  void close() => _closed = true;
}
