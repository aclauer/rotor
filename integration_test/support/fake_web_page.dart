import 'dart:async';

import 'package:flutter/services.dart';

import 'package:rotor/src/playback/web_player.dart';

import 'fake_catalog.dart';
import 'fake_spotify.dart';

/// The page behind Rotor's web player, and Spotify's SDK in it, over the
/// player of a [FakeSpotify].
///
/// It answers the bridge's channel, so no web view is made. Once it has a
/// token it is a device of its own, which plays only what is sent to it. It
/// gets another device ID each time it loads, as Spotify's does.
class FakeWebPage {
  FakeWebPage(this._spotify) {
    _spotify.onChange.add(_changed);
  }

  final FakeSpotify _spotify;

  /// How long the page takes to load and to connect.
  static const Duration loadTime = Duration(milliseconds: 150);

  /// Called as the page starts to load.
  void Function()? onLoad;

  /// How many times a page was loaded.
  int loads = 0;

  /// Every command it was sent, such as `pause` or `seek 5000`.
  final List<String> commands = <String>[];

  int? _page;
  bool _hadItem = false;
  Timer? _loading;

  bool get isLoaded => _page != null;

  /// Whether it's connected, and so listed as a device.
  bool get isReady => _spotify.webPlayerId != null;

  bool get _hasItem =>
      isReady &&
      _spotify.activeDevice == _spotify.webPlayerId &&
      _spotify.player.current != null;

  /// Whether music plays from it.
  bool get isPlaying => _hasItem && !_spotify.player.paused;

  /// Answers a call on the bridge's method channel.
  Future<Object?> handle(MethodCall call) async {
    final Json arguments = switch (call.arguments) {
      final Map<Object?, Object?> map => map.cast<String, Object?>(),
      _ => const <String, Object?>{},
    };
    switch (call.method) {
      case 'load':
        _remove();
        _page = arguments['page']! as int;
        loads++;
        onLoad?.call();
        _loading = Timer(
          loadTime,
          () => _send('token_request', <String, Object?>{'id': loads}),
        );
        return true;
      case 'unload':
        _remove();
        return null;
      case 'token':
        if (arguments['page'] == _page &&
            arguments['token'] == FakeSpotify.accessToken) {
          _spotify.webPlayerId = 'web-player-$loads';
          _send('ready', <String, Object?>{'deviceId': _spotify.webPlayerId});
        }
        return null;
      case 'command':
        return _command(
          arguments['name']! as String,
          arguments['argument'] as int?,
        );
      case 'soundInUse':
        return 'none';
      case 'isOffline':
        return !_spotify.online;
    }
    throw MissingPluginException(call.method);
  }

  String _command(String name, int? argument) {
    commands.add(argument == null ? name : '$name $argument');
    if (!_hasItem) {
      return 'nothingLoaded';
    }
    switch (name) {
      case 'pause':
        _spotify.player.pause();
      case 'resume':
        _spotify.player.resume();
      case 'nextTrack':
        _spotify.player.next();
      case 'previousTrack':
        // However far into the song it is, unlike the Spotify app.
        _spotify.player.previous(restarts: false);
      case 'seek':
        _spotify.player.seek(Duration(milliseconds: argument!));
      default:
        return 'failed';
    }
    return 'sent';
  }

  /// Ends the page's process, as iOS does when it wants the memory.
  void end() {
    final int? page = _page;
    _remove();
    if (page != null) {
      _send('process_ended', const <String, Object?>{}, page);
    }
  }

  /// Pauses what plays from it, for an app that ends.
  void settle() {
    if (isPlaying) {
      _spotify.player.pause();
    }
  }

  /// Makes Spotify forget the device, as it does with an idle one. The page
  /// can't tell.
  void drop() {
    _hadItem = false;
    _spotify
      ..webPlayerId = null
      ..activeDevice = FakeSpotify.phoneId;
  }

  /// Cuts the network, which the page notices.
  void goOffline() {
    final String? id = _spotify.webPlayerId;
    _spotify.online = false;
    if (_hasItem) {
      _spotify.player.pause();
    }
    _hadItem = false;
    _spotify.webPlayerId = null;
    if (id != null) {
      _send('not_ready', <String, Object?>{'deviceId': id});
    }
  }

  void dispose() {
    _remove();
    _spotify.onChange.remove(_changed);
  }

  void _remove() {
    _loading?.cancel();
    final bool played = _hasItem;
    _page = null;
    _hadItem = false;
    _spotify.webPlayerId = null;
    if (played) {
      _spotify.player.pause();
      _spotify.activeDevice = FakeSpotify.phoneId;
    }
  }

  void _changed() {
    final Json? track = _hasItem ? _spotify.player.current : null;
    if (track == null) {
      if (_hadItem) {
        // Another device took over.
        _hadItem = false;
        _send('state', const <String, Object?>{'state': null});
      }
      return;
    }
    _hadItem = true;
    final Json album = track['album']! as Json;
    final List<String> upcoming = _spotify.player.upcoming;
    _send('state', <String, Object?>{
      'state': <String, Object?>{
        'uri': track['uri'],
        'name': track['name'],
        'artists': <String>[
          for (final Object? artist in track['artists']! as List<Object?>)
            FakeCatalog.nameOf(artist! as Json),
        ],
        'album': album['name'],
        'coverUrl': ((album['images']! as List<Object?>).first! as Json)['url'],
        'kind': 'track',
        'contextUri': _spotify.player.contextUri,
        'nextUri': upcoming.length > 1 ? upcoming[1] : null,
        'previousUri': _spotify.player.previousUri,
        'positionMs': _spotify.player.position.inMilliseconds,
        'durationMs': _spotify.player.duration.inMilliseconds,
        'paused': _spotify.player.paused,
        'loading': false,
        'shuffling': _spotify.player.shuffle,
      },
    });
  }

  void _send(String type, Json data, [int? page]) =>
      ServicesBinding.instance.channelBuffers.push(
        WebViewWebPlayer.channelName,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('event', <String, Object?>{
            'page': page ?? _page,
            'type': type,
            'data': data,
          }),
        ),
        (_) {},
      );
}
