import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:rotor/src/spotify/auth_browser.dart';
import 'package:rotor/src/spotify/pkce.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_config.dart';
import 'package:rotor/src/spotify/spotify_tokens.dart';
import 'package:rotor/src/spotify/token_store.dart';

/// The real [SpotifyAuth]: Authorization Code with PKCE against
/// `accounts.spotify.com`. Never uses a client secret.
class SpotifyAuthService implements SpotifyAuth {
  SpotifyAuthService({
    required this.clientId,
    required http.Client httpClient,
    required TokenStore tokenStore,
    this.browser = const SystemAuthBrowser(),
    this.scopes = SpotifyScopes.all,
    this.requestTimeout = SpotifyConfig.requestTimeout,
    Uri? redirectUri,
    DateTime Function()? clock,
    Random? random,
  }) : redirectUri = redirectUri ?? SpotifyConfig.redirectUri,
       _http = httpClient,
       _store = tokenStore,
       _clock = clock ?? DateTime.now,
       _random = random ?? Random.secure();

  /// A service using the Client ID passed at build time.
  factory SpotifyAuthService.fromEnvironment({
    required http.Client httpClient,
    TokenStore? tokenStore,
  }) => SpotifyAuthService(
    clientId: SpotifyConfig.clientId,
    httpClient: httpClient,
    tokenStore: tokenStore ?? SecureTokenStore(),
  );

  /// Access tokens are refreshed when they expire within this margin.
  static const Duration refreshMargin = Duration(minutes: 5);

  /// The Client ID from the Spotify dashboard. Empty means it wasn't set.
  final String clientId;

  /// Opens the sign-in page.
  final AuthBrowser browser;

  /// The permissions requested at login.
  final List<String> scopes;

  /// How long a token request may take before it fails.
  final Duration requestTimeout;

  /// Where Spotify sends the user back after sign-in. Defaults to the one
  /// for this build's flavor, [SpotifyConfig.redirectUri].
  final Uri redirectUri;

  final http.Client _http;
  final TokenStore _store;
  final DateTime Function() _clock;
  final Random _random;

  SpotifyTokens? _tokens;
  bool _loaded = false;
  Future<SpotifyTokens>? _refreshing;

  /// Ends when the last change to the tokens does. See [_exclusive].
  Future<void> _lastChange = Future<void>.value();

  /// Changes on every login and logout, so a refresh that started in an
  /// earlier session never writes or clears the tokens of a newer one.
  int _session = 0;

  /// The URL that starts the sign-in.
  Uri authorizeUrl({required String codeChallenge, required String state}) =>
      SpotifyConfig.authorizeEndpoint.replace(
        queryParameters: <String, String>{
          'client_id': clientId,
          'response_type': 'code',
          'redirect_uri': redirectUri.toString(),
          'code_challenge_method': 'S256',
          'code_challenge': codeChallenge,
          'state': state,
          'scope': scopes.join(' '),
        },
      );

  @override
  Future<bool> isLoggedIn() async => await _currentTokens() != null;

  @override
  Future<void> logIn() async {
    _requireClientId();
    final String verifier = Pkce.generateVerifier(random: _random);
    final String state = Pkce.generateState(random: _random);
    final Uri callback = await browser.authenticate(
      authorizeUrl(codeChallenge: Pkce.challengeFor(verifier), state: state),
      callbackScheme: redirectUri.scheme,
    );

    if (!_isRedirectUri(callback)) {
      throw const SpotifyAuthFailed('Unexpected login redirect.');
    }
    final Map<String, String> params = callback.queryParameters;
    if (!Pkce.stateMatches(params['state'], state)) {
      throw const SpotifyStateMismatch();
    }
    final String? error = params['error'];
    if (error == 'access_denied') {
      throw const SpotifyLoginCancelled();
    }
    if (error != null) {
      throw SpotifyAuthFailed('Spotify refused the login ($error).');
    }
    final String? code = params['code'];
    if (code == null || code.isEmpty) {
      throw const SpotifyAuthFailed('Spotify sent no authorization code.');
    }

    final SpotifyTokens tokens;
    try {
      tokens = await _requestTokens(<String, String>{
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': redirectUri.toString(),
        'client_id': clientId,
        'code_verifier': verifier,
      }, knownScope: scopes.join(' '));
    } on _InvalidGrant {
      throw const SpotifyAuthFailed(
        'Spotify rejected the login code. Please try again.',
      );
    }
    await _exclusive(() async {
      // Stored first: if that fails, the login before stays in use.
      await _store.write(tokens);
      _startSession();
      _tokens = tokens;
      _loaded = true;
    });
  }

  @override
  Future<String> accessToken({bool forceRefresh = false}) async {
    final SpotifyTokens? tokens = await _currentTokens();
    if (tokens == null) {
      throw const SpotifyNotLoggedIn();
    }
    if (!forceRefresh && !tokens.isExpired(_clock(), margin: refreshMargin)) {
      return tokens.accessToken;
    }
    return (await _refresh(tokens)).accessToken;
  }

  @override
  Future<Set<String>?> grantedScopes() async {
    final String? scope = (await _currentTokens())?.scope.trim();
    if (scope == null || scope.isEmpty) {
      return null;
    }
    return scope.split(RegExp(r'\s+')).toSet();
  }

  @override
  Future<void> logOut() => _exclusive(_forget);

  Future<void> _forget() async {
    _startSession();
    _tokens = null;
    _loaded = true;
    await _store.clear();
  }

  /// Runs [change] once every earlier change to the tokens has ended, so the
  /// stored tokens and those in memory always belong to the same login.
  Future<T> _exclusive<T>(Future<T> Function() change) {
    final Future<T> result = _lastChange.then((_) => change());
    _lastChange = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  void _startSession() {
    _session++;
    // A refresh still running belongs to the old session; don't share it.
    _refreshing = null;
  }

  Future<SpotifyTokens?> _currentTokens() async {
    if (!_loaded) {
      _tokens = await _store.read();
      _loaded = true;
    }
    return _tokens;
  }

  /// Refreshes once even when several callers ask at the same time.
  Future<SpotifyTokens> _refresh(SpotifyTokens tokens) {
    final Future<SpotifyTokens>? running = _refreshing;
    if (running != null) {
      return running;
    }
    late final Future<SpotifyTokens> shared;
    shared = _doRefresh(tokens).whenComplete(() {
      if (identical(_refreshing, shared)) {
        _refreshing = null;
      }
    });
    return _refreshing = shared;
  }

  Future<SpotifyTokens> _doRefresh(SpotifyTokens tokens) async {
    _requireClientId();
    final int session = _session;
    try {
      final SpotifyTokens refreshed = await _requestTokens(
        <String, String>{
          'grant_type': 'refresh_token',
          'refresh_token': tokens.refreshToken,
          'client_id': clientId,
        },
        previousRefreshToken: tokens.refreshToken,
        knownScope: tokens.scope,
      );
      return await _exclusive(() async {
        if (session != _session) {
          return _tokensOfNewerSession();
        }
        await _save(refreshed);
        return refreshed;
      });
    } on _InvalidGrant {
      return _exclusive(() async {
        if (session != _session) {
          return _tokensOfNewerSession();
        }
        await _forget();
        throw const SpotifySessionExpired();
      });
    }
  }

  /// The answer for a refresh that finished after a logout or a new login:
  /// the newer session's tokens, untouched, or [SpotifyNotLoggedIn].
  SpotifyTokens _tokensOfNewerSession() {
    final SpotifyTokens? current = _tokens;
    if (current == null) {
      throw const SpotifyNotLoggedIn();
    }
    return current;
  }

  /// Keeps refreshed [tokens]. They count from here on even if storing them
  /// fails, as Spotify may no longer take the refresh token before them; the
  /// next refresh stores its own.
  Future<void> _save(SpotifyTokens tokens) async {
    _tokens = tokens;
    _loaded = true;
    try {
      await _store.write(tokens);
    } on Exception catch (error) {
      debugPrint("Spotify login: couldn't store it: ${error.runtimeType}");
    }
  }

  Future<SpotifyTokens> _requestTokens(
    Map<String, String> body, {
    String? previousRefreshToken,
    required String knownScope,
  }) async {
    final http.Response response;
    try {
      response = await _http
          .post(SpotifyConfig.tokenEndpoint, body: body)
          .timeout(requestTimeout);
    } on TimeoutException {
      throw const SpotifyAuthFailed('Spotify took too long to answer.');
    } on http.ClientException catch (error) {
      throw SpotifyAuthFailed('Could not reach Spotify: ${error.message}');
    } on IOException {
      throw const SpotifyAuthFailed('Could not reach Spotify.');
    }

    final Object? json = _decodeJson(response.body);
    if (response.statusCode != 200) {
      final Object? error = json is Map<String, Object?> ? json['error'] : null;
      if (error == 'invalid_grant') {
        throw const _InvalidGrant();
      }
      throw SpotifyAuthFailed(
        'Spotify login failed (HTTP ${response.statusCode}'
        '${error is String ? ', $error' : ''}).',
      );
    }
    if (json is! Map<String, Object?>) {
      throw const SpotifyAuthFailed('Unexpected response from Spotify.');
    }
    try {
      return SpotifyTokens.fromTokenResponse(
        json,
        now: _clock(),
        previousRefreshToken: previousRefreshToken,
        knownScope: knownScope,
      );
    } on FormatException {
      throw const SpotifyAuthFailed('Unexpected response from Spotify.');
    }
  }

  /// Whether [callback] is [redirectUri] plus a query. The system session
  /// only matches the scheme, so check the rest here.
  bool _isRedirectUri(Uri callback) {
    return callback.scheme == redirectUri.scheme &&
        callback.host == redirectUri.host &&
        (callback.path.isEmpty || callback.path == '/');
  }

  void _requireClientId() {
    if (clientId.isEmpty) {
      throw const SpotifyConfigMissing();
    }
  }

  static Object? _decodeJson(String body) {
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }
}

/// Spotify rejected the grant: an expired or revoked refresh token, or a
/// used or invalid authorization code.
class _InvalidGrant implements Exception {
  const _InvalidGrant();
}
