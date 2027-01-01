import 'dart:convert';

import 'package:flutter/foundation.dart';

/// The tokens Spotify issues after a login or a refresh.
@immutable
class SpotifyTokens {
  const SpotifyTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    this.scope = '',
  });

  /// Reads a token response from `POST /api/token`.
  ///
  /// Spotify may leave out `refresh_token` on a refresh; then
  /// [previousRefreshToken] is kept. It may also leave out `scope` when the
  /// scopes are the ones already known: [knownScope], those asked for at
  /// login or granted before a refresh.
  factory SpotifyTokens.fromTokenResponse(
    Map<String, Object?> json, {
    required DateTime now,
    String? previousRefreshToken,
    String knownScope = '',
  }) {
    final Object? accessToken = json['access_token'];
    final Object? expiresIn = json['expires_in'];
    final Object? refreshToken = json['refresh_token'] ?? previousRefreshToken;
    if (accessToken is! String ||
        expiresIn is! int ||
        refreshToken is! String) {
      throw const FormatException('Unexpected token response from Spotify');
    }
    final Object? scope = json['scope'];
    return SpotifyTokens(
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAt: now.add(Duration(seconds: expiresIn)),
      scope: scope is String ? scope : knownScope,
    );
  }

  /// Reads tokens written by [encode].
  factory SpotifyTokens.decode(String source) {
    final Object? json = jsonDecode(source);
    if (json is! Map<String, Object?>) {
      throw const FormatException('Stored Spotify tokens are not an object');
    }
    final Object? accessToken = json['accessToken'];
    final Object? refreshToken = json['refreshToken'];
    final Object? expiresAt = json['expiresAt'];
    final Object? scope = json['scope'];
    if (accessToken is! String ||
        refreshToken is! String ||
        expiresAt is! int) {
      throw const FormatException('Stored Spotify tokens are incomplete');
    }
    return SpotifyTokens(
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAt: DateTime.fromMillisecondsSinceEpoch(expiresAt, isUtc: true),
      scope: scope is String ? scope : '',
    );
  }

  /// The bearer token for Web API requests.
  final String accessToken;

  /// Used to get a new access token without signing in again.
  final String refreshToken;

  /// When [accessToken] stops working.
  final DateTime expiresAt;

  /// The space-separated scopes Spotify granted.
  final String scope;

  /// Whether [accessToken] has expired, or will within [margin], at [now].
  bool isExpired(DateTime now, {Duration margin = Duration.zero}) =>
      !now.add(margin).isBefore(expiresAt);

  /// The tokens as a JSON string, for storage.
  String encode() => jsonEncode(<String, Object>{
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    'expiresAt': expiresAt.toUtc().millisecondsSinceEpoch,
    'scope': scope,
  });

  @override
  bool operator ==(Object other) =>
      other is SpotifyTokens &&
      other.accessToken == accessToken &&
      other.refreshToken == refreshToken &&
      other.expiresAt.isAtSameMomentAs(expiresAt) &&
      other.scope == scope;

  @override
  int get hashCode => Object.hash(
    accessToken,
    refreshToken,
    expiresAt.millisecondsSinceEpoch,
    scope,
  );

  // Never print the tokens themselves.
  @override
  String toString() => 'SpotifyTokens(expiresAt: $expiresAt)';
}
