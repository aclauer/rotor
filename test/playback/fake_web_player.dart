import 'dart:async';

import 'package:rotor/src/playback/web_player.dart';

/// A [WebPlayer] with no page, which acts as the test tells it to.
///
/// Each call is recorded in [calls], such as `load` or `seek 1000`.
class FakeWebPlayer implements WebPlayer {
  final StreamController<WebPlayerEvent> _events =
      StreamController<WebPlayerEvent>.broadcast();

  final List<String> calls = <String>[];

  /// Whether there is a bridge to load the player with.
  bool available = true;

  /// The device ID [load] gets ready with, or null to not get ready.
  String? readyAs = 'rotor-device';

  /// Whether each new player fails to start, at once.
  bool failsToStart = false;

  /// Whether commands answer as if the player were gone.
  bool answerNotReady = false;

  /// The token provider of the last [load], while loaded.
  AccessTokenProvider? accessToken;

  /// What the player has loaded, if anything.
  WebPlayerState? state;

  @override
  String? deviceId;

  bool _started = false;
  int _loads = 0;

  bool get isLoaded => accessToken != null;

  @override
  Stream<WebPlayerEvent> get events => _events.stream;

  /// Reports [event], as the player does: not while nothing is loaded, nor
  /// when it only repeats what was reported.
  void report(WebPlayerEvent event) {
    if (!isLoaded || _repeats(event)) {
      return;
    }
    switch (event) {
      case WebPlayerReady(:final String deviceId):
        this.deviceId = deviceId;
        _started = true;
      case WebPlayerNotReady():
        deviceId = null;
      case WebPlayerStateChanged(:final WebPlayerState? state):
        this.state = state;
      case WebPlayerFailed():
        break;
      case WebPlayerEnded():
        _clear();
    }
    _events.add(event);
  }

  bool _repeats(WebPlayerEvent event) => switch (event) {
    WebPlayerReady(:final String deviceId) => deviceId == this.deviceId,
    WebPlayerNotReady() => deviceId == null,
    WebPlayerStateChanged(:final WebPlayerState? state) => state == this.state,
    WebPlayerFailed() || WebPlayerEnded() => false,
  };

  void _clear() {
    accessToken = null;
    deviceId = null;
    state = null;
    _started = false;
  }

  @override
  Future<bool> load(AccessTokenProvider accessToken) async {
    calls.add('load');
    _clear();
    if (!available) {
      return false;
    }
    this.accessToken = accessToken;
    final int load = ++_loads;
    if (failsToStart) {
      Timer.run(() {
        if (load == _loads) {
          report(const WebPlayerFailed(WebPlayerError.start));
        }
      });
    } else if (readyAs case final String id) {
      // The page takes a while, so its events come after this returns.
      Timer.run(() {
        if (load == _loads) {
          report(WebPlayerReady(id));
        }
      });
    }
    return true;
  }

  @override
  Future<void> unload() async {
    calls.add('unload');
    _clear();
  }

  Future<WebPlayerCommandResult> _command(String call) async {
    calls.add(call);
    return !_started || answerNotReady
        ? WebPlayerCommandResult.notReady
        : state == null
        ? WebPlayerCommandResult.nothingLoaded
        : WebPlayerCommandResult.sent;
  }

  @override
  Future<WebPlayerCommandResult> pause() => _command('pause');

  @override
  Future<WebPlayerCommandResult> resume() => _command('resume');

  @override
  Future<WebPlayerCommandResult> seek(Duration position) =>
      _command('seek ${position.inMilliseconds}');

  @override
  Future<WebPlayerCommandResult> next() => _command('next');

  @override
  Future<WebPlayerCommandResult> previous() => _command('previous');

  /// What [isSoundInUse] answers.
  bool soundInUse = false;

  @override
  Future<bool> isSoundInUse() async => soundInUse;

  /// What [isOffline] answers.
  bool offline = false;

  @override
  Future<bool> isOffline() async => offline;
}
