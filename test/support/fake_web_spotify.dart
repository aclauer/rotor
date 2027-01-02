import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:rotor/src/playback/rotor_playback.dart';
import 'package:rotor/src/playback/spotify_web_player.dart';
import 'package:rotor/src/playback/web_player.dart';
import 'package:rotor/src/spotify/spotify_devices.dart';
import 'package:rotor/src/spotify/spotify_queue.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

import '../playback/fake_web_player.dart';
import '../spotify/fakes.dart';
import 'fake_settings_store.dart';

/// A made-up Spotify behind Rotor's own player: a playlist, its shuffled
/// order, the songs the user queued, and the Web API that tells of them.
///
/// It takes the time Spotify took on a phone: a request [answers] later, and a
/// song sounds, and shows, [starts] after it was asked for.
class FakeWebSpotify extends FakeWebPlayer {
  FakeWebSpotify(this.playlist) {
    api = SpotifyWebApi(
      auth: FakeSpotifyAuth(loggedIn: true),
      httpClient: MockClient(_answer),
      maxRateLimitRetries: 0,
      maxServerErrorRetries: 0,
    );
    playback = RotorPlayback(
      player: this,
      web: SpotifyWebPlayer(
        api: api,
        devices: PhoneDeviceCache(FakeSettingsStore()),
        timeout: RotorPlayback.playTimeout,
        triesCollections: true,
      ),
      devices: SpotifyWebDevices(api),
      accessToken: FakeSpotifyAuth(loggedIn: true).accessToken,
      loadImage: (_) async => null,
      inForeground: ValueNotifier<bool>(true),
    );
  }

  static const String contextUri = 'spotify:playlist:mix';

  /// The songs of the playlist by name, as Spotify has it now.
  List<String> playlist;

  /// Those Spotify passes over, as they can't be played.
  Set<String> unplayable = <String>{};

  /// The songs the user queued.
  final List<String> queued = <String>[];

  bool isShuffling = false;

  /// Whether starting something takes the songs the user queued off.
  bool clearsQueue = false;

  /// How many of the next skips are lost when they come before the song of the
  /// one before plays.
  int losesSkips = 0;
  bool _isStarting = false;

  /// Whether the context can't be started by a song's URI.
  bool refusesUri = false;

  /// Instead of the song asked for, the next play starts this one.
  String? startsInstead;

  /// Whether that goes for every play after it too.
  bool alwaysInstead = false;

  Duration answers = const Duration(milliseconds: 400);
  Duration starts = const Duration(milliseconds: 2100);

  late final SpotifyWebApi api;
  late final RotorPlayback playback;
  late final SpotifyQueue queue = SpotifyWebQueue(api);

  /// Each song that sounded, in order.
  final List<String> heard = <String>[];

  /// What plays from, or null for a plain list of songs.
  String? _context;
  List<String> _upcoming = <String>[];
  int _plays = 0;

  static String uriOf(String name) => 'spotify:track:$name';
  static String _nameOf(Object? uri) => '$uri'.split(':').last;

  String? get current => state == null ? null : _nameOf(state!.uri);

  List<String> get following => <String>[...queued, ..._upcoming];

  /// Plays [name] from the playlist, as if it had been for a while.
  Future<void> begin(String name) async {
    await playback.load();
    _context = contextUri;
    final List<String> songs = <String>[
      for (final String song in playlist)
        if (!unplayable.contains(song)) song,
    ];
    _upcoming = isShuffling
        ? (songs..remove(name)).reversed.toList()
        : songs.sublist(songs.indexOf(name) + 1);
    _show(name);
    heard.clear();
  }

  void _show(String name) {
    heard.add(name);
    report(
      WebPlayerStateChanged(
        WebPlayerState(
          uri: uriOf(name),
          name: name,
          artists: const <String>['Test Artist'],
          albumName: 'Album',
          position: Duration.zero,
          duration: const Duration(minutes: 3),
          isPaused: false,
          contextUri: _context,
          isShuffling: isShuffling,
        ),
      ),
    );
  }

  /// [name] sounds once it has loaded, unless something else was asked for.
  void _start(String name) {
    final int play = ++_plays;
    _isStarting = true;
    Timer(starts, () {
      if (play == _plays) {
        _isStarting = false;
        _show(name);
      }
    });
  }

  @override
  Future<WebPlayerCommandResult> next() async {
    final WebPlayerCommandResult result = await super.next();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (_isStarting && losesSkips > 0) {
      losesSkips--;
      return result;
    }
    if (queued.isNotEmpty) {
      _start(queued.removeAt(0));
    } else if (_upcoming.isNotEmpty) {
      _start(_upcoming.removeAt(0));
    }
    return result;
  }

  Map<String, Object?> _track(String name) => <String, Object?>{
    'type': 'track',
    'id': name,
    'uri': uriOf(name),
    'name': name,
    'duration_ms': 180000,
    'artists': <Object>[
      <String, Object>{
        'id': 'a',
        'uri': 'spotify:artist:a',
        'name': 'Test Artist',
      },
    ],
  };

  Future<http.Response> _answer(http.Request request) async {
    await Future<void>.delayed(answers);
    final String path = request.url.path.split('me/player').last;
    http.Response json(Object body, [int status = 200]) =>
        http.Response(jsonEncode(body), status);
    switch ('${request.method} $path') {
      case 'GET /queue':
        return json(<String, Object?>{
          'currently_playing': current == null ? null : _track(current!),
          'queue': <Object>[
            for (final String name in following.take(20)) _track(name),
          ],
        });
      case 'GET ':
        return json(<String, Object?>{
          'shuffle_state': isShuffling,
          'is_playing': true,
          'context': _context == null
              ? null
              : <String, Object?>{'uri': _context},
          'item': current == null ? null : _track(current!),
        });
      case 'PUT /shuffle':
        isShuffling = request.url.queryParameters['state'] == 'true';
      case 'PUT /play':
        return _play(jsonDecode(request.body) as Map<String, Object?>)
            ? http.Response('', 204)
            : json(<String, Object>{
                'error': <String, Object>{'status': 400, 'message': 'Refused'},
              }, 400);
    }
    return http.Response('', 204);
  }

  bool _play(Map<String, Object?> body) {
    final Map<String, Object?> offset =
        body['offset'] as Map<String, Object?>? ?? const <String, Object?>{};
    final Object? uris = body['uris'];
    final List<String> songs = uris is List<Object?>
        ? uris.map(_nameOf).toList()
        : playlist;
    final Object? uri = offset['uri'];
    if (uri != null && (refusesUri || !songs.contains(_nameOf(uri)))) {
      return false;
    }
    int at = uri != null
        ? songs.indexOf(_nameOf(uri))
        : offset['position'] as int? ?? 0;
    while (at < songs.length && unplayable.contains(songs[at])) {
      at++;
    }
    if (at >= songs.length) {
      return false;
    }
    if (clearsQueue) {
      queued.clear();
    }
    _context = body['context_uri'] as String?;
    _upcoming = <String>[
      for (final String song in songs.sublist(at + 1))
        if (!unplayable.contains(song)) song,
    ];
    final String? instead = startsInstead;
    if (!alwaysInstead) {
      startsInstead = null;
    }
    _start(instead ?? songs[at]);
    return true;
  }
}
