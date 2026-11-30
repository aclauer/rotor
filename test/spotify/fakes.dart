import 'package:rotor/src/spotify/auth_browser.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_tokens.dart';
import 'package:rotor/src/spotify/token_store.dart';

/// A [TokenStore] in memory.
class InMemoryTokenStore implements TokenStore {
  InMemoryTokenStore([this.tokens]);

  SpotifyTokens? tokens;
  int writes = 0;

  @override
  Future<SpotifyTokens?> read() async => tokens;

  @override
  Future<void> write(SpotifyTokens tokens) async {
    writes++;
    this.tokens = tokens;
  }

  @override
  Future<void> clear() async => tokens = null;
}

/// An [AuthBrowser] that answers with a callback built from the request.
class FakeAuthBrowser implements AuthBrowser {
  FakeAuthBrowser(this.respond);

  /// Builds the callback URL from the authorize URL, or throws.
  Uri Function(Uri authorizeUrl) respond;

  Uri? lastUrl;
  String? lastCallbackScheme;

  /// A browser where the user approves and Spotify sends [code].
  factory FakeAuthBrowser.approving({String code = 'auth-code'}) =>
      FakeAuthBrowser(
        (Uri url) => Uri.parse('rotor://callback').replace(
          queryParameters: <String, String>{
            'code': code,
            'state': url.queryParameters['state']!,
          },
        ),
      );

  /// A browser the user closes.
  factory FakeAuthBrowser.cancelled() =>
      FakeAuthBrowser((_) => throw const SpotifyLoginCancelled());

  @override
  Future<Uri> authenticate(Uri url, {required String callbackScheme}) async {
    lastUrl = url;
    lastCallbackScheme = callbackScheme;
    return respond(url);
  }
}

/// A [SpotifyAuth] for widget tests, with no network or platform code.
class FakeSpotifyAuth implements SpotifyAuth {
  FakeSpotifyAuth({this.loggedIn = false});

  bool loggedIn;

  /// Thrown by the next [logIn], if set.
  SpotifyAuthException? logInError;

  /// Thrown by [accessToken], if set.
  SpotifyAuthException? accessTokenError;

  int logInCalls = 0;
  int logOutCalls = 0;

  /// How many [accessToken] calls asked for a refresh.
  int forceRefreshCalls = 0;

  @override
  Future<bool> isLoggedIn() async => loggedIn;

  @override
  Future<void> logIn() async {
    logInCalls++;
    final SpotifyAuthException? error = logInError;
    if (error != null) {
      logInError = null;
      throw error;
    }
    loggedIn = true;
  }

  @override
  Future<String> accessToken({bool forceRefresh = false}) async {
    if (forceRefresh) {
      forceRefreshCalls++;
    }
    final SpotifyAuthException? error = accessTokenError;
    if (error != null) {
      throw error;
    }
    if (!loggedIn) {
      throw const SpotifyNotLoggedIn();
    }
    return forceRefreshCalls == 0
        ? 'fake-access-token'
        : 'fake-access-token-$forceRefreshCalls';
  }

  @override
  Future<void> logOut() async {
    logOutCalls++;
    loggedIn = false;
  }
}
