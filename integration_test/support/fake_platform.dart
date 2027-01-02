import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'package:rotor/main.dart' as app;
import 'package:rotor/src/playback/spotify_remote.dart';
import 'package:rotor/src/playback/web_player.dart';
import 'package:rotor/src/spotify/spotify_config.dart';
import 'package:rotor/src/spotify/spotify_tokens.dart';
import 'package:rotor/src/spotify/token_store.dart';

import 'fake_spotify.dart';
import 'fake_web_page.dart';

/// Answers calls on a method channel.
typedef ChannelHandler = Future<Object?> Function(MethodCall call);

/// Makes [handler] answer the calls on [channel] instead of iOS.
typedef Intercept = void Function(
  MethodChannel channel,
  ChannelHandler handler,
);

/// Runs the real app, `lib/main.dart` unchanged, against a [FakeSpotify].
///
/// Only the network and the platform channels to other apps are replaced:
/// the Spotify bridge, the web player's page and the login page. The settings, the listening
/// history and the login are stored on the device as usual, so they can be
/// checked across launches.
class FakeSpotifyHost {
  FakeSpotifyHost(this.intercept) {
    intercept(
      const MethodChannel(MethodChannelSpotifyRemote.channelName),
      _fromThisLaunch((MethodCall call) => spotify.handleRemote(call)),
    );
    // An event channel asks for its events through method calls.
    intercept(const MethodChannel(_events), (MethodCall call) async => null);
    intercept(const MethodChannel('flutter_web_auth_2'), _logIn);
    intercept(
      const MethodChannel(WebViewWebPlayer.channelName),
      _fromThisLaunch((MethodCall call) => page.handle(call)),
    );
  }

  final Intercept intercept;

  static const String _events =
      '${MethodChannelSpotifyRemote.channelName}/events';

  static final Object _launchKey = Object();

  /// The made-up Spotify. A new one can take its place before a launch.
  FakeSpotify spotify = FakeSpotify(sendEvent: sendEvent);

  /// The page of Rotor's own web player.
  late final FakeWebPage page = FakeWebPage(spotify);

  FakeSpotifyClient? _client;
  // Counted over every host, since apps of earlier tests still run.
  static int _launch = 0;

  static void sendEvent(Object? event) =>
      ServicesBinding.instance.channelBuffers.push(
        _events,
        const StandardMethodCodec().encodeSuccessEnvelope(event),
        (_) {},
      );

  /// The ID of the simulator this may run in, from `tool/e2e.sh`.
  static const String _simulator = String.fromEnvironment('E2E_SIMULATOR');

  /// Fails anywhere but in the simulator kept for this, since it replaces
  /// the app's login and settings.
  static void checkDevice() {
    // A simulator keeps its apps' files in a folder named by its ID.
    if (_simulator.isEmpty ||
        !Directory.systemTemp.path.contains('/Devices/$_simulator/')) {
      throw StateError(
        'The made-up Spotify only runs in its own simulator. Start it with '
        'tool/e2e.sh. See docs/end-to-end-tests.md.',
      );
    }
  }

  /// Starts the app as a launch from the Home Screen does.
  ///
  /// An app started before can't be taken apart in the same process, so it
  /// is cut off instead: its requests and calls to Spotify fail from now on.
  Future<void> launch() async {
    _client?.close();
    final FakeSpotifyClient client = _client = spotify.client();
    await runZoned(
      () => http.runWithClient(app.main, () => client),
      zoneValues: <Object?, Object?>{_launchKey: ++_launch},
    );
  }

  /// Starts the app once, on the host that [setUp] makes, with a login
  /// stored. The binding that [setUp] makes shares the app's zone.
  static Future<void> launchByHand(FakeSpotifyHost Function() setUp) async {
    checkDevice();
    late final FakeSpotifyHost host;
    await http.runWithClient(() async {
      host = setUp();
      await saveLogin();
      await app.main();
    }, () => host.spotify.client());
  }

  /// Ends the app's connection to Spotify and waits until the app has dealt
  /// with it, so that it doesn't answer to the system any more, such as on
  /// the way to the background. It stays in memory, and its timers still
  /// run: an app that ended while paused ends its Live Activity minutes
  /// later. Its web player is left paused, as one that waits for its song to
  /// end would load again then, and take the page of the app launched last.
  Future<void> settle() async {
    page.settle();
    spotify.dropConnection();
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }

  /// Cuts off the app and ends the made-up Spotify. Call [settle] first.
  void close() {
    _launch++;
    _client?.close();
    page.dispose();
    spotify.dispose();
  }

  /// Stores a login, as left by an earlier launch, with the permissions
  /// [scope], or all of them but [without].
  static Future<void> saveLogin({
    String? scope,
    Set<String> without = const <String>{},
  }) => SecureTokenStore().write(
    SpotifyTokens(
      accessToken: FakeSpotify.accessToken,
      refreshToken: 'made-up-refresh-token',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
      scope:
          scope ??
          SpotifyScopes.all
              .where((String scope) => !without.contains(scope))
              .join(' '),
    ),
  );

  static Future<void> clearLogin() => SecureTokenStore().clear();

  /// Answers the app launched last, and fails calls of earlier ones.
  ///
  /// Only calls made in a launch's zone tell which app they come from: what
  /// the app does by itself, such as on an event from Spotify. What a press
  /// starts runs in the test's zone, with the timers it sets, and what the
  /// system starts runs in neither. Those calls all count as the app launched
  /// last, so an app that ends should have little left to say ([settle]).
  ChannelHandler fromThisLaunch(ChannelHandler handler) =>
      _fromThisLaunch(handler);

  ChannelHandler _fromThisLaunch(ChannelHandler handler) => (MethodCall call) {
    final Object? launch = Zone.current[_launchKey];
    if (launch != null && launch != _launch) {
      throw PlatformException(code: SpotifyRemoteError.notConnected.name);
    }
    return handler(call);
  };

  /// How the login page ends without a login, or null for a user who agrees.
  /// The code `CANCELED` is the user closing it.
  String? loginFailure;

  /// Spotify's login page, where the user always agrees.
  Future<Object?> _logIn(MethodCall call) async {
    if (call.method != 'authenticate') {
      return null;
    }
    final String? failure = loginFailure;
    if (failure != null) {
      throw PlatformException(code: failure);
    }
    final Map<Object?, Object?> arguments =
        call.arguments as Map<Object?, Object?>;
    final Uri url = Uri.parse(arguments['url']! as String);
    return Uri.parse(url.queryParameters['redirect_uri']!)
        .replace(
          queryParameters: <String, String>{
            'code': 'made-up-code',
            'state': url.queryParameters['state']!,
          },
        )
        .toString();
  }
}
