import 'dart:async';
import 'dart:convert';
import 'dart:math';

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
    DateTime Function()? clock,
    Random? random,
  }) : _http = httpClient,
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

  final http.Client _http;
  final TokenStore _store;
  final DateTime Function() _clock;
  final Random _random;

  SpotifyTokens? _tokens;
  bool _loaded = false;
  Future<SpotifyTokens>? _refreshing;

  /// The URL that starts the sign-in.
  Uri authorizeUrl({required String codeChallenge, required String state}) =>
      SpotifyConfig.authorizeEndpoint.replace(
        queryParameters: <String, String>{
          'client_id': clientId,
          'response_type': 'code',
          'redirect_uri': SpotifyConfig.redirectUri,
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
      callbackScheme: SpotifyConfig.callbackScheme,
    );

    final Map<String, String> params = callback.queryParameters;
    if (params['state'] != state) {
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
        'redirect_uri': SpotifyConfig.redirectUri,
        'client_id': clientId,
        'code_verifier': verifier,
      });
    } on _InvalidGrant {
      throw const SpotifyAuthFailed(
        'Spotify rejected the login code. Please try again.',
      );
    }
    await _save(tokens);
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
  Future<void> logOut() async {
    _tokens = null;
    _loaded = true;
    await _store.clear();
  }

  Future<SpotifyTokens?> _currentTokens() async {
    if (!_loaded) {
      _tokens = await _store.read();
      _loaded = true;
    }
    return _tokens;
  }

  /// Refreshes once even when several callers ask at the same time.
  Future<SpotifyTokens> _refresh(SpotifyTokens tokens) =>
      _refreshing ??= _doRefresh(tokens).whenComplete(() => _refreshing = null);

  Future<SpotifyTokens> _doRefresh(SpotifyTokens tokens) async {
    _requireClientId();
    try {
      final SpotifyTokens refreshed = await _requestTokens(<String, String>{
        'grant_type': 'refresh_token',
        'refresh_token': tokens.refreshToken,
        'client_id': clientId,
      }, previousRefreshToken: tokens.refreshToken);
      if (_tokens == null) {
        // Logged out while the refresh was running: don't bring tokens back.
        throw const SpotifyNotLoggedIn();
      }
      await _save(refreshed);
      return refreshed;
    } on _InvalidGrant {
      await logOut();
      throw const SpotifySessionExpired();
    }
  }

  Future<void> _save(SpotifyTokens tokens) async {
    _tokens = tokens;
    _loaded = true;
    await _store.write(tokens);
  }

  Future<SpotifyTokens> _requestTokens(
    Map<String, String> body, {
    String? previousRefreshToken,
  }) async {
    final http.Response response;
    try {
      response = await _http.post(SpotifyConfig.tokenEndpoint, body: body);
    } on http.ClientException catch (error) {
      throw SpotifyAuthFailed('Could not reach Spotify: ${error.message}');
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
      );
    } on FormatException {
      throw const SpotifyAuthFailed('Unexpected response from Spotify.');
    }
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
