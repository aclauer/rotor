import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:rotor/src/spotify/spotify_auth.dart';

/// Gives a valid Spotify access token, a new one if [forceRefresh] is true.
/// `SpotifyAuth.accessToken` is one.
typedef AccessTokenProvider = Future<String> Function({bool forceRefresh});

/// Plays Spotify in Rotor itself, through Spotify's Web Playback SDK in a
/// hidden web page. It is a Spotify Connect device: the Web API starts music
/// on its [deviceId], and this controls what it plays.
///
/// The real one is [WebViewWebPlayer]; tests use a fake. No method throws.
abstract interface class WebPlayer {
  /// What happens in the player, from [load] to [unload].
  Stream<WebPlayerEvent> get events;

  /// The ID to start music on with the Web API, or null while the player
  /// isn't ready. Spotify gives each loaded page a new one, so it's never
  /// saved.
  String? get deviceId;

  /// Loads the player, replacing the one loaded before. A [WebPlayerReady]
  /// follows once it can play. Answers false, without an event, where it
  /// can't run.
  ///
  /// [accessToken] is asked for a token now and each time Spotify needs a
  /// new one. The login needs the `streaming` scope.
  ///
  /// Nothing else in the app may have an active audio session meanwhile.
  Future<bool> load(AccessTokenProvider accessToken);

  /// Stops the music and removes the player. Completes once it's gone.
  Future<void> unload();

  /// The commands answer how far they got. They also work while offline,
  /// after a [WebPlayerNotReady], on what is buffered.
  Future<WebPlayerCommandResult> pause();
  Future<WebPlayerCommandResult> resume();
  Future<WebPlayerCommandResult> seek(Duration position);
  Future<WebPlayerCommandResult> next();

  /// Goes to the previous track, however far into the current one playback
  /// is.
  Future<WebPlayerCommandResult> previous();
}

/// How far a command of a [WebPlayer] got.
enum WebPlayerCommandResult {
  /// The player got it. Spotify doesn't say whether it worked: a refused
  /// one comes as a [WebPlayerError.playback] event.
  sent,

  /// The player has nothing loaded to control, such as after another device
  /// took over.
  nothingLoaded,

  /// There is no player to control: none is loaded, it hasn't been ready
  /// yet, or the system ended it.
  notReady,

  /// The player couldn't run it.
  failed,
}

/// Something that happened in a [WebPlayer].
@immutable
sealed class WebPlayerEvent {
  const WebPlayerEvent();
}

/// The player is connected and can play on [deviceId]. Comes again after a
/// [WebPlayerNotReady], with the music as it was.
final class WebPlayerReady extends WebPlayerEvent {
  const WebPlayerReady(this.deviceId);

  final String deviceId;

  @override
  bool operator ==(Object other) =>
      other is WebPlayerReady && other.deviceId == deviceId;

  @override
  int get hashCode => deviceId.hashCode;
}

/// The player went offline. What it has buffered plays on, and it gets ready
/// again by itself.
final class WebPlayerNotReady extends WebPlayerEvent {
  const WebPlayerNotReady();
}

/// The player's [state] changed. Null means nothing is loaded in it, such as
/// after another device took over.
final class WebPlayerStateChanged extends WebPlayerEvent {
  const WebPlayerStateChanged(this.state);

  final WebPlayerState? state;

  @override
  bool operator ==(Object other) =>
      other is WebPlayerStateChanged && other.state == state;

  @override
  int get hashCode => state.hashCode;
}

/// Something failed. The player stays loaded, but after any [error] other
/// than [WebPlayerError.playback] it may need a new [WebPlayer.load].
final class WebPlayerFailed extends WebPlayerEvent {
  const WebPlayerFailed(this.error, [this.message]);

  final WebPlayerError error;

  /// The cause in English, not for the user.
  final String? message;

  @override
  bool operator ==(Object other) =>
      other is WebPlayerFailed &&
      other.error == error &&
      other.message == message;

  @override
  int get hashCode => Object.hash(error, message);

  @override
  String toString() => 'WebPlayerFailed(${error.name}: $message)';
}

/// The system ended the player's page, as it may at any time, such as while
/// the player is silent in the background. This may only come once the app is
/// back in front. The device is gone, and nothing is loaded until the next
/// [WebPlayer.load], which can follow at once.
final class WebPlayerEnded extends WebPlayerEvent {
  const WebPlayerEnded();
}

/// What kind of failure a [WebPlayerFailed] is.
enum WebPlayerError {
  /// There is no login, or Spotify refused it, such as for a missing scope.
  login,

  /// The account can't play here: it needs Premium.
  account,

  /// The player couldn't start.
  start,

  /// A track couldn't play, or a command was refused.
  playback,
}

/// What a [WebPlayer] is playing at one moment.
@immutable
class WebPlayerState {
  const WebPlayerState({
    required this.uri,
    required this.name,
    required this.artists,
    required this.albumName,
    required this.position,
    required this.duration,
    required this.isPaused,
    this.isLoading = false,
    this.isEpisode = false,
    this.coverUrl,
    this.contextUri,
    this.originalUri,
  });

  /// Reads the state the page sends, or returns null if it isn't one.
  static WebPlayerState? tryParse(Object? map) {
    if (map is! Map<Object?, Object?>) {
      return null;
    }
    final Object? uri = map['uri'];
    if (uri is! String || uri.isEmpty) {
      return null;
    }
    String? optional(String key) => switch (map[key]) {
      final String value when value.isNotEmpty => value,
      _ => null,
    };
    final Object? artists = map['artists'];
    final Object? coverUrl = map['coverUrl'];
    String text(String key) => map[key] is String ? map[key]! as String : '';
    Duration time(String key) => switch (map[key]) {
      final num value when value.isFinite && value > 0 => Duration(
        milliseconds: value.round(),
      ),
      _ => Duration.zero,
    };
    return WebPlayerState(
      uri: uri,
      name: text('name'),
      artists: artists is List<Object?>
          ? List<String>.unmodifiable(artists.whereType<String>())
          : const <String>[],
      albumName: text('album'),
      coverUrl: coverUrl is String ? Uri.tryParse(coverUrl) : null,
      position: time('positionMs'),
      duration: time('durationMs'),
      isPaused: map['paused'] == true,
      isLoading: map['loading'] == true,
      isEpisode: map['kind'] == 'episode',
      contextUri: optional('contextUri'),
      originalUri: optional('originalUri'),
    );
  }

  /// The Spotify URI of the track or episode.
  final String uri;

  /// The URI of the track asked for, when Spotify plays another version of
  /// it, which has a URI of its own ([uri]).
  final String? originalUri;

  /// The URI of what the track plays from, such as a playlist or album, if
  /// Spotify names one.
  final String? contextUri;
  final String name;
  final List<String> artists;

  /// The album, or for an episode, the show.
  final String albumName;

  /// The web address of the cover.
  final Uri? coverUrl;

  /// How far into the track playback was when the player reported this.
  final Duration position;
  final Duration duration;
  final bool isPaused;

  /// Whether the player is still loading the track.
  final bool isLoading;
  final bool isEpisode;

  /// Whether this differs from [other] in nothing but the position.
  bool sameExceptPosition(WebPlayerState other) =>
      other.uri == uri &&
      other.originalUri == originalUri &&
      other.contextUri == contextUri &&
      other.name == name &&
      listEquals(other.artists, artists) &&
      other.albumName == albumName &&
      other.coverUrl == coverUrl &&
      other.duration == duration &&
      other.isPaused == isPaused &&
      other.isLoading == isLoading &&
      other.isEpisode == isEpisode;

  @override
  bool operator ==(Object other) =>
      other is WebPlayerState &&
      other.position == position &&
      sameExceptPosition(other);

  @override
  int get hashCode => Object.hash(
    uri,
    originalUri,
    contextUri,
    name,
    Object.hashAll(artists),
    albumName,
    coverUrl,
    position,
    duration,
    isPaused,
    isLoading,
    isEpisode,
  );
}

/// [WebPlayer] on Rotor's Swift bridge (`ios/Runner/WebPlayerBridge.swift`),
/// which runs the page in [asset]. See `docs/web-player.md`.
///
/// Where there is no bridge (Android, and tests), [load] answers false and
/// the commands [WebPlayerCommandResult.notReady], so no platform check is
/// needed.
class WebViewWebPlayer implements WebPlayer {
  WebViewWebPlayer({this._channel = const MethodChannel(channelName)});

  static const String channelName = 'rotor/web_player';

  /// The page that runs Spotify's SDK.
  static const String asset = 'assets/web_player/player.html';

  /// How long the page may take to get ready before it counts as failed. It
  /// can still get ready later.
  static const Duration readyTimeout = Duration(seconds: 25);

  /// How long to wait before asking for a token again after a failure. Each
  /// further failure doubles it, up to [maxTokenRetryDelay].
  static const Duration tokenRetryDelay = Duration(seconds: 1);
  static const Duration maxTokenRetryDelay = Duration(seconds: 30);

  /// How far the position may be from where playback should have got to
  /// before it counts as a jump.
  static const Duration positionTolerance = Duration(seconds: 1);

  final MethodChannel _channel;
  final StreamController<WebPlayerEvent> _events =
      StreamController<WebPlayerEvent>.broadcast();

  AccessTokenProvider? _accessToken;

  /// The number of the loaded page, or null without one. Each page gets a
  /// new one, so what a removed page still sends is recognized and dropped.
  int? _page;
  int _pageCount = 0;
  bool _tokenGiven = false;
  bool _failed = false;

  /// Whether the page has been ready, and so takes commands.
  bool _started = false;
  Timer? _readyTimer;
  String? _deviceId;

  /// The last state sent to [events], and when.
  WebPlayerState? _state;
  DateTime? _stateAt;

  @override
  Stream<WebPlayerEvent> get events => _events.stream;

  @override
  String? get deviceId => _deviceId;

  @override
  Future<bool> load(AccessTokenProvider accessToken) async {
    _forget();
    final int page = ++_pageCount;
    _page = page;
    _accessToken = accessToken;
    _channel.setMethodCallHandler(_handle);
    _readyTimer = Timer(readyTimeout, () => _failStart('Not ready in time'));
    final Object? answer = await _invoke('load', <String, Object?>{
      'page': page,
      'asset': asset,
    });
    final bool loaded = answer == true;
    if (!loaded && page == _page) {
      _forget();
    }
    return loaded;
  }

  @override
  Future<void> unload() async {
    if (_page == null) {
      return;
    }
    _forget();
    await _invoke('unload');
  }

  /// Drops all that belongs to the loaded page.
  void _forget() {
    _page = null;
    _accessToken = null;
    _tokenGiven = false;
    _failed = false;
    _started = false;
    _readyTimer?.cancel();
    _readyTimer = null;
    _deviceId = null;
    _state = null;
    _stateAt = null;
  }

  @override
  Future<WebPlayerCommandResult> pause() => _command('pause');

  @override
  Future<WebPlayerCommandResult> resume() => _command('resume');

  @override
  Future<WebPlayerCommandResult> seek(Duration position) =>
      _command('seek', position.isNegative ? 0 : position.inMilliseconds);

  @override
  Future<WebPlayerCommandResult> next() => _command('nextTrack');

  @override
  Future<WebPlayerCommandResult> previous() => _command('previousTrack');

  Future<WebPlayerCommandResult> _command(String name, [int? argument]) async {
    if (!_started) {
      return WebPlayerCommandResult.notReady;
    }
    final Object? answer = await _invoke('command', <String, Object?>{
      'name': name,
      'argument': argument,
    });
    return WebPlayerCommandResult.values.asNameMap()[answer] ??
        WebPlayerCommandResult.failed;
  }

  /// The bridge's answer, or null if it failed or there is no bridge.
  Future<Object?> _invoke(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<Object?>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<void> _handle(MethodCall call) async {
    final Object? event = call.arguments;
    if (call.method != 'event' ||
        event is! Map<Object?, Object?> ||
        _page == null ||
        event['page'] != _page) {
      return;
    }
    final Object? sent = event['data'];
    final Map<Object?, Object?> data = sent is Map<Object?, Object?>
        ? sent
        : const <Object?, Object?>{};
    final Object? text = data['message'];
    final String? message = text is String ? text : null;
    switch (event['type']) {
      case 'token_request':
        unawaited(_answerTokenRequest(data['id']));
      case 'ready':
        _ready(data['deviceId']);
      case 'not_ready':
        if (_deviceId != null) {
          _deviceId = null;
          _events.add(const WebPlayerNotReady());
        }
      case 'state':
        _stateChanged(WebPlayerState.tryParse(data['state']));
      case 'authentication_error':
        _fail(WebPlayerError.login, message);
      case 'account_error':
        _fail(WebPlayerError.account, message);
      case 'initialization_error' || 'page_failed':
        _fail(WebPlayerError.start, message);
      case 'script_failed':
        _fail(WebPlayerError.start, "Spotify's script didn't load");
      case 'connect_failed':
        _failStart("Spotify didn't connect");
      case 'playback_error' || 'autoplay_failed':
        _events.add(WebPlayerFailed(WebPlayerError.playback, message));
      case 'process_ended':
        _forget();
        _events.add(const WebPlayerEnded());
    }
  }

  void _ready(Object? deviceId) {
    // Spotify may report ready again without having been away.
    if (deviceId is! String || deviceId.isEmpty || deviceId == _deviceId) {
      return;
    }
    _readyTimer?.cancel();
    _deviceId = deviceId;
    _started = true;
    _events.add(WebPlayerReady(deviceId));
  }

  void _fail(WebPlayerError error, String? message) {
    _failed = true;
    _readyTimer?.cancel();
    _events.add(WebPlayerFailed(error, message));
  }

  /// Reports that the player didn't start, unless the page already said why.
  void _failStart(String message) {
    if (!_failed) {
      _fail(WebPlayerError.start, message);
    }
  }

  /// Passes [state] on if it tells something new. Spotify sends bursts of
  /// states that only repeat how far playback has got.
  void _stateChanged(WebPlayerState? state) {
    final WebPlayerState? last = _state;
    final DateTime now = clock.now();
    if (state == null || last == null) {
      if (state == last) {
        return;
      }
    } else if (state.sameExceptPosition(last)) {
      final bool moves = !last.isPaused && !last.isLoading;
      final Duration expected =
          last.position + (moves ? now.difference(_stateAt!) : Duration.zero);
      if ((state.position - expected).abs() <= positionTolerance) {
        return;
      }
    }
    _state = state;
    _stateAt = now;
    _events.add(WebPlayerStateChanged(state));
  }

  /// Answers the page's token request [id]. The page asks once and then
  /// waits, so a failure that can pass, such as no network, is tried again
  /// for as long as the page is loaded. Without a login the answer is empty,
  /// which ends the request as refused.
  Future<void> _answerTokenRequest(Object? id) async {
    final int? page = _page;
    // The page keeps its token for as long as it can, so asking again means
    // that one is no longer good. It also refuses the same token twice.
    final bool forceRefresh = _tokenGiven;
    Duration delay = tokenRetryDelay;
    String token = '';
    while (page == _page) {
      try {
        token = await _accessToken!(forceRefresh: forceRefresh);
        break;
      } on SpotifyNotLoggedIn catch (error) {
        _loginFailed(page, error);
        break;
      } on SpotifySessionExpired catch (error) {
        _loginFailed(page, error);
        break;
      } on SpotifyConfigMissing catch (error) {
        _loginFailed(page, error);
        break;
      } on Object {
        await Future<void>.delayed(delay);
        delay *= 2;
        if (delay > maxTokenRetryDelay) {
          delay = maxTokenRetryDelay;
        }
      }
    }
    if (page != _page) {
      return;
    }
    _tokenGiven = token.isNotEmpty;
    await _invoke('token', <String, Object?>{
      'page': page,
      'request': id,
      'token': token,
    });
  }

  void _loginFailed(int? page, SpotifyAuthException error) {
    if (page == _page) {
      _fail(WebPlayerError.login, error.message);
    }
  }
}
