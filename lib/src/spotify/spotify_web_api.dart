import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_config.dart';

/// Sends authorized requests to the Spotify Web API and decodes the JSON.
///
/// - Gets the token from [auth]; after a 401 it refreshes the token and
///   retries once.
/// - After a 429 it waits for `Retry-After` and retries, at most
///   [maxRateLimitRetries] times and only when the wait is no longer than
///   [maxRetryAfter]. Otherwise it throws [SpotifyRateLimited].
/// - A 429 whose body says the quota is used up (`QUOTA_EXCEEDED`) isn't
///   retried: it throws [SpotifyQuotaExceeded] at once.
/// - Only ever sends the token to URLs under [baseUrl], including `next`
///   links taken from responses.
///
/// Throws [SpotifyApiException]s for Web API failures and lets the
/// `SpotifyAuthException`s from [auth] through.
class SpotifyWebApi {
  SpotifyWebApi({
    required this.auth,
    required this.httpClient,
    Uri? baseUrl,
    this.requestTimeout = SpotifyConfig.requestTimeout,
    this.maxRateLimitRetries = 2,
    this.maxRetryAfter = const Duration(seconds: 30),
    Future<void> Function(Duration)? delay,
    DateTime Function()? clock,
  }) : baseUrl = baseUrl ?? SpotifyConfig.apiBase,
       _delay = delay ?? Future<void>.delayed,
       _clock = clock ?? DateTime.now;

  final SpotifyAuth auth;
  final http.Client httpClient;

  /// The API root, ending in a slash.
  final Uri baseUrl;

  /// How long one request may take before it fails.
  final Duration requestTimeout;

  /// How many times a request is retried after a 429.
  final int maxRateLimitRetries;

  /// The longest `Retry-After` that Rotor waits for.
  final Duration maxRetryAfter;

  /// The wait used when a 429 has no valid `Retry-After`.
  static const Duration defaultRetryAfter = Duration(seconds: 1);

  final Future<void> Function(Duration) _delay;
  final DateTime Function() _clock;

  /// The URL of [path] under [baseUrl], with [query].
  Uri endpoint(String path, [Map<String, String>? query]) {
    final Uri url = baseUrl.resolve(path);
    return query == null ? url : url.replace(queryParameters: query);
  }

  /// GETs [url] and returns the JSON object it answers with.
  Future<Map<String, Object?>> getJson(Uri url) async {
    final Object? json = await getJsonValue(url);
    if (json is! Map<String, Object?>) {
      throw const SpotifyUnexpectedResponse();
    }
    return json;
  }

  /// GETs [url] and returns the JSON value it answers with, whatever its
  /// type, for endpoints that answer with something other than an object.
  Future<Object?> getJsonValue(Uri url) async =>
      _decode((await _send(_Method.get, url)).bodyBytes);

  /// PUTs to [url] with no body. Any 2xx status counts as done; the body is
  /// ignored.
  Future<void> put(Uri url) async {
    await _send(_Method.put, url);
  }

  /// DELETEs [url] with no body. Any 2xx status counts as done; the body is
  /// ignored.
  Future<void> delete(Uri url) async {
    await _send(_Method.delete, url);
  }

  /// Sends [method] to [url], with the token refresh, rate limit and error
  /// handling described on the class, and returns the successful response:
  /// 200 for a GET, any 2xx otherwise.
  Future<http.Response> _send(_Method method, Uri url) async {
    if (!_isUnderBase(url)) {
      // Never send the token anywhere else, even if a response links there.
      throw const SpotifyUnexpectedResponse();
    }
    bool refreshed = false;
    int rateLimitRetries = 0;
    String token = await auth.accessToken();
    while (true) {
      final http.Response response = await _request(method, url, token);
      final int status = response.statusCode;
      if (status == 200 ||
          (method != _Method.get && status >= 200 && status < 300)) {
        return response;
      }
      switch (status) {
        case 401 when !refreshed:
          refreshed = true;
          token = await auth.accessToken(forceRefresh: true);
        case 401:
          throw const SpotifyApiUnauthorized();
        case 429 when _isQuotaExceeded(response):
          throw SpotifyQuotaExceeded(
            retryAfter: response.headers.containsKey('retry-after')
                ? _retryAfter(response)
                : null,
          );
        case 429:
          final Duration wait = _retryAfter(response);
          if (rateLimitRetries >= maxRateLimitRetries || wait > maxRetryAfter) {
            throw SpotifyRateLimited(retryAfter: wait);
          }
          rateLimitRetries++;
          await _delay(wait);
        case 403:
          throw const SpotifyApiForbidden();
        case 404:
          throw const SpotifyApiNotFound();
        default:
          throw SpotifyApiFailed(status);
      }
    }
  }

  bool _isUnderBase(Uri url) =>
      url.scheme == baseUrl.scheme &&
      url.host == baseUrl.host &&
      url.port == baseUrl.port &&
      url.userInfo.isEmpty &&
      url.path.startsWith(baseUrl.path);

  Future<http.Response> _request(
    _Method method,
    Uri url,
    String accessToken,
  ) async {
    final Map<String, String> headers = <String, String>{
      'Authorization': 'Bearer $accessToken',
    };
    try {
      return await switch (method) {
        _Method.get => httpClient.get(url, headers: headers),
        _Method.put => httpClient.put(url, headers: headers),
        _Method.delete => httpClient.delete(url, headers: headers),
      }.timeout(requestTimeout);
    } on TimeoutException {
      throw const SpotifyApiUnreachable('Spotify took too long to answer.');
    } on http.ClientException {
      throw const SpotifyApiUnreachable('Could not reach Spotify.');
    } on IOException {
      throw const SpotifyApiUnreachable('Could not reach Spotify.');
    }
  }

  /// Whether a 429 says the quota is used up: `{"error": {"reason":
  /// "QUOTA_EXCEEDED"}}`. Any other body, including none, is a rate limit.
  static bool _isQuotaExceeded(http.Response response) {
    try {
      final Object? json = jsonDecode(utf8.decode(response.bodyBytes));
      return json is Map<String, Object?> &&
          json['error'] is Map<String, Object?> &&
          (json['error']! as Map<String, Object?>)['reason'] ==
              quotaExceededReason;
    } on FormatException {
      return false;
    }
  }

  /// The `reason` of a 429 sent when the quota is used up.
  static const String quotaExceededReason = 'QUOTA_EXCEEDED';

  /// The wait a 429 asks for: `Retry-After` in seconds or as an HTTP date,
  /// else [defaultRetryAfter].
  Duration _retryAfter(http.Response response) {
    final String value = response.headers['retry-after']?.trim() ?? '';
    final int? seconds = int.tryParse(value);
    if (seconds != null) {
      return seconds < 0 ? defaultRetryAfter : Duration(seconds: seconds);
    }
    try {
      final Duration wait = HttpDate.parse(value).difference(_clock());
      return wait.isNegative ? Duration.zero : wait;
    } on FormatException {
      return defaultRetryAfter;
    } on HttpException {
      return defaultRetryAfter;
    }
  }

  /// Decodes as UTF-8 whatever the `Content-Type` says, as JSON requires.
  static Object? _decode(List<int> body) {
    try {
      return jsonDecode(utf8.decode(body));
    } on FormatException {
      throw const SpotifyUnexpectedResponse();
    }
  }
}

enum _Method { get, put, delete }
