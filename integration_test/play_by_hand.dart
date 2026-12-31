import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'support/fake_platform.dart';
import 'support/fake_spotify.dart';

/// Opens the app on a made-up Spotify, to use by hand in a simulator:
///
/// ```sh
/// flutter run -t integration_test/play_by_hand.dart \
///   --dart-define=SPOTIFY_CLIENT_ID=made-up
/// ```
///
/// The Live Activity is the real one. The VM service extension
/// `ext.rotor.spotify` changes the made-up Spotify; see
/// docs/end-to-end-tests.md.
Future<void> main() async {
  if (kReleaseMode) {
    throw UnsupportedError('The made-up Spotify is only for testing.');
  }
  // Set up in the app's own zone, which Flutter wants the binding to share.
  await FakeSpotifyHost.launchByHand(() {
    final _InterceptingBinding binding = _InterceptingBinding();
    final FakeSpotifyHost host = FakeSpotifyHost(binding.intercept);
    _addControls(host.spotify);
    return host;
  });
}

/// Answers `ext.rotor.spotify?do=<command>`.
void _addControls(FakeSpotify spotify) {
  final Map<String, void Function(String value)> commands =
      <String, void Function(String value)>{
        'drop': (_) => spotify.dropConnection(),
        'running': (String value) => spotify.running = value == 'true',
        'installed': (String value) => spotify.installed = value == 'true',
        'premium': (String value) => spotify.premium = value == 'true',
        'online': (String value) => spotify.online = value == 'true',
        'latency': (String value) =>
            spotify.latency = Duration(milliseconds: int.parse(value)),
        'pause': (_) => spotify.player.pause(),
        'resume': (_) => spotify.player.resume(),
        'next': (_) => spotify.player.next(),
        'end': (_) => spotify.player.skipToEnd(),
        'seek': (String value) =>
            spotify.player.seek(Duration(seconds: int.parse(value))),
      };
  developer.registerExtension('ext.rotor.spotify', (
    String method,
    Map<String, String> parameters,
  ) async {
    commands[parameters['do']]?.call(parameters['value'] ?? 'true');
    return developer.ServiceExtensionResponse.result(
      jsonEncode(<String, Object?>{
        'song': spotify.player.currentName,
        'position': spotify.player.position.inSeconds,
        'paused': spotify.player.paused,
        'connected': spotify.connected,
        'calls': spotify.remoteCalls.reversed.take(10).toList(),
      }),
    );
  });
}

class _InterceptingBinding extends WidgetsFlutterBinding {
  final Map<String, (MethodCodec, ChannelHandler)> _handlers =
      <String, (MethodCodec, ChannelHandler)>{};

  void intercept(MethodChannel channel, ChannelHandler handler) =>
      _handlers[channel.name] = (channel.codec, handler);

  @override
  BinaryMessenger createBinaryMessenger() =>
      _InterceptingMessenger(super.createBinaryMessenger(), _handlers);
}

class _InterceptingMessenger implements BinaryMessenger {
  _InterceptingMessenger(this._real, this._handlers);

  final BinaryMessenger _real;
  final Map<String, (MethodCodec, ChannelHandler)> _handlers;

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    final (MethodCodec, ChannelHandler)? answer = _handlers[channel];
    return answer == null
        ? _real.send(channel, message)
        : _answer(answer.$1, answer.$2, message);
  }

  static Future<ByteData?> _answer(
    MethodCodec codec,
    ChannelHandler handler,
    ByteData? message,
  ) async {
    try {
      return codec.encodeSuccessEnvelope(
        await handler(codec.decodeMethodCall(message)),
      );
    } on PlatformException catch (error) {
      return codec.encodeErrorEnvelope(
        code: error.code,
        message: error.message,
      );
    } on MissingPluginException {
      return null;
    }
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) =>
      _real.setMessageHandler(channel, handler);

  // Deprecated, but part of the interface.
  @override
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    PlatformMessageResponseCallback? callback,
  ) async => ServicesBinding.instance.channelBuffers.push(
    channel,
    data,
    callback ?? (_) {},
  );
}
