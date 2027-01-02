import 'dart:io';

import 'package:flutter/services.dart';

import 'package:rotor/src/playback/web_player.dart';

/// Rotor's real page for the web player, with [_script] in place of Spotify's
/// SDK, so the web view and its bridge can be tested without an account.
///
/// The page is written into the app's bundle, which only a simulator allows,
/// so nothing of it is part of the app.
abstract final class FakeWebSdk {
  static const String _asset = 'assets/web_player/player_fake_sdk.html';
  static const String _frameScript = 'assets/web_player/media_session_fake.js';

  static final RegExp _sdk = RegExp(r'<script src="https://sdk[^<]*</script>');

  /// A player that loads the page with the made-up SDK.
  static Future<WebViewWebPlayer> player() async {
    final String page = await rootBundle.loadString(WebViewWebPlayer.asset);
    if (_sdk.allMatches(page).length != 1) {
      throw StateError("The page doesn't load Spotify's SDK as expected.");
    }
    final Directory app = File(Platform.resolvedExecutable).parent;
    File('${app.path}/Frameworks/App.framework/flutter_assets/$_asset')
        .writeAsStringSync(
          page.replaceFirstMapped(_sdk, (_) => '<script>$_script</script>'),
        );
    File(
      '${app.path}/Frameworks/App.framework/flutter_assets/$_frameScript',
    ).writeAsStringSync(
      '$_recorder\n${await rootBundle.loadString(WebViewWebPlayer.frameScript)}',
    );
    return WebViewWebPlayer(channel: const _FakePageChannel());
  }

  /// Runs before Rotor's script in each frame, and records the times that
  /// reach iOS.
  static const String _recorder = r'''
(function () {
  if (window === window.top) return;
  var set = MediaSession.prototype.setPositionState;
  MediaSession.prototype.setPositionState = function (state) {
    if (state) {
      window.parent.postMessage(
        { type: 'recorded', position: state.position, duration: state.duration }, '*');
    }
    return set.apply(this, arguments);
  };
})();
''';

  /// The SDK's interface, as far as the page uses it. It "plays" once it has
  /// a token, and answers some seeks in special ways, named in [FakeSeek].
  /// What it did is in the names of the songs it reports.
  ///
  /// Like the real one, it has a frame of its own that tells iOS the times,
  /// in milliseconds unless it was asked for seconds.
  static const String _script = r'''
(function () {
  var listeners = {}, state = null, frame = null, unit = 1, times = null;
  window.addEventListener('message', function (event) {
    if (event.data.type === 'recorded') times = event.data;
  });
  function tellTimes() {
    if (!state || !frame) return;
    var media = frame.contentWindow.navigator.mediaSession;
    media.playbackState = state.paused ? 'paused' : 'playing';
    media.setPositionState({ position: state.position / unit, duration: state.duration / unit });
  }
  function emit(name, data) { (listeners[name] || []).forEach(function (f) { f(data); }); }
  function play(name, position, duration) {
    state = {
      paused: false, loading: false, position: position || 0, duration: duration || 180000,
      context: { uri: 'fake:list', metadata: null }, disallows: { skipping_prev: true },
      track_window: { current_track: {
        uri: 'fake:' + name, name: name, type: 'track', artists: [{ name: 'Fake' }],
        linked_from: { uri: null, id: null },
        album: { name: 'Fake', images: [{ url: 'https://example.com/1', width: 1 }] }
      } }
    };
    tellTimes();
    emit('player_state_changed', state);
  }
  window.Spotify = { Player: function (options) {
    this.addListener = function (name, f) { (listeners[name] = listeners[name] || []).push(f); };
    this.getCurrentState = async function () { return state; };
    this.connect = async function () {
      frame = document.createElement('iframe');
      document.body.appendChild(frame);
      options.getOAuthToken(function (token) {
        if (!token) { emit('authentication_error', { message: 'No token' }); return; }
        emit('ready', { device_id: 'fake-' + Math.random() });
        play('token ' + token);
      });
      return true;
    };
    this.pause = async function () { if (state) { state.paused = true; tellTimes(); emit('player_state_changed', state); } };
    this.resume = async function () { if (state) { state.paused = false; tellTimes(); emit('player_state_changed', state); } };
    this.nextTrack = async function () { play('next'); };
    this.previousTrack = async function () { play('previous'); };
    this.disconnect = async function () {
      localStorage.setItem('left', 'told');
      setTimeout(function () { localStorage.setItem('left', 'done'); }, 300);
    };
    this.seek = async function (ms) {
      if (ms === 1001) { state = null; emit('player_state_changed', null); }
      else if (ms === 1002) { while (true) {} }
      else if (ms === 1003) { location.href = 'https://example.com/'; }
      else if (ms === 1004) {
        var frame = document.createElement('iframe');
        frame.src = 'https://example.com/';
        document.body.appendChild(frame);
      }
      else if (ms === 1005) { play('left ' + localStorage.getItem('left')); }
      else if (ms === 1006) { localStorage.removeItem('left'); play('forgot'); }
      else if (ms === 1007) { throw new Error('A failing command'); }
      else if (ms === 1008) {
        var app = window.webkit.messageHandlers.rotor;
        [null, 'text', 3, [], {}, { type: 5 }, { type: 'unknown', data: 'text' },
          { type: 'ready', data: { deviceId: 7 } }, { type: 'token_request', data: 'text' },
          { type: 'state', data: { state: 'text' } }].forEach(function (m) { app.postMessage(m); });
        [{}, { track_window: {} }, { track_window: { current_track: {} } }]
          .forEach(function (s) { emit('player_state_changed', s); });
      }
      else if (ms === 1009) { unit = 1; play('long', 38193, 355200); }
      else if (ms === 1010) { unit = 1000; play('long', 38193, 355200); }
      else if (ms === 1011) { play('times ' + Math.round(times.position) + ' of ' + Math.round(times.duration)); }
      else { play('seek ' + ms); }
    };
  } };
  window.addEventListener('load', function () { window.onSpotifyWebPlaybackSDKReady(); });
})();
''';
}

/// Seeks that make the made-up SDK do something else.
enum FakeSeek {
  /// Another device takes over.
  takeOver(1001),

  /// The page stops answering, forever.
  hang(1002),

  /// The page tries to go to another address.
  leave(1003),

  /// The page adds a frame from another address.
  addFrame(1004),

  /// Names a song after what an earlier page did when it was unloaded:
  /// "left told" for hearing it, "left done" for having time to finish.
  whatEarlierPageDid(1005),

  /// Forgets what earlier pages did.
  forget(1006),

  /// The command throws in the page.
  fail(1007),

  /// The page sends messages and states with missing or odd fields.
  sendNonsense(1008),

  /// Plays a song from 38 seconds, 355 seconds long, telling iOS its times in
  /// milliseconds, or in seconds.
  playInMilliseconds(1009),
  playInSeconds(1010),

  /// Names a song after the times iOS was told last: "times 38 of 355".
  whatTimes(1011);

  const FakeSeek(this.milliseconds);

  final int milliseconds;

  Duration get position => Duration(milliseconds: milliseconds);
}

/// The player's own channel, with the made-up page in place of Rotor's.
class _FakePageChannel extends MethodChannel {
  const _FakePageChannel() : super(WebViewWebPlayer.channelName);

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) =>
      super.invokeMethod<T>(
        method,
        method == 'load'
            ? <String, Object?>{
                ...(arguments as Map<Object?, Object?>).cast<String, Object?>(),
                'asset': FakeWebSdk._asset,
                'frameScript': FakeWebSdk._frameScript,
              }
            : arguments,
      );
}
