import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_config.dart';

/// The logged-in user, from `GET /v1/me`.
class SpotifyProfile {
  const SpotifyProfile({required this.id, this.displayName});

  /// The Spotify user ID.
  final String id;

  /// The name shown in Spotify, if the user set one.
  final String? displayName;

  /// [displayName], or [id] when there is none.
  String get name {
    final String? displayName = this.displayName;
    return displayName == null || displayName.isEmpty ? id : displayName;
  }
}

/// Reads the logged-in user's profile from the Web API.
class SpotifyProfileClient {
  const SpotifyProfileClient({
    required this.auth,
    required this.httpClient,
    this.requestTimeout = SpotifyConfig.requestTimeout,
  });

  final SpotifyAuth auth;
  final http.Client httpClient;

  /// How long a request may take before it fails.
  final Duration requestTimeout;

  /// The current user. Retries once with a refreshed token after a 401.
  ///
  /// Throws a [SpotifyAuthException] if the request fails.
  Future<SpotifyProfile> fetchMe() async {
    final Uri url = SpotifyConfig.apiBase.resolve('me');
    http.Response response = await _get(url, await auth.accessToken());
    if (response.statusCode == 401) {
      response = await _get(url, await auth.accessToken(forceRefresh: true));
    }
    if (response.statusCode != 200) {
      throw SpotifyAuthFailed(
        'Could not load your Spotify profile (HTTP ${response.statusCode}).',
      );
    }
    final Object? json;
    try {
      json = jsonDecode(response.body);
    } on FormatException {
      throw const SpotifyAuthFailed('Unexpected profile from Spotify.');
    }
    if (json is! Map<String, Object?> || json['id'] is! String) {
      throw const SpotifyAuthFailed('Unexpected profile from Spotify.');
    }
    final Object? displayName = json['display_name'];
    return SpotifyProfile(
      id: json['id']! as String,
      displayName: displayName is String ? displayName : null,
    );
  }

  Future<http.Response> _get(Uri url, String accessToken) async {
    try {
      return await httpClient
          .get(
            url,
            headers: <String, String>{'Authorization': 'Bearer $accessToken'},
          )
          .timeout(requestTimeout);
    } on TimeoutException {
      throw const SpotifyAuthFailed('Spotify took too long to answer.');
    } on http.ClientException catch (error) {
      throw SpotifyAuthFailed('Could not reach Spotify: ${error.message}');
    } on IOException {
      throw const SpotifyAuthFailed('Could not reach Spotify.');
    }
  }
}
