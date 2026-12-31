import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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
/// - After a server error (5xx), which Spotify often answers for a moment,
///   it waits [serverErrorRetryDelay] and retries an idempotent request
///   (GET, PUT, DELETE), at most [maxServerErrorRetries] times. Otherwise it
///   throws [SpotifyApiFailed].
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
    this.maxServerErrorRetries = 1,
    this.serverErrorRetryDelay = const Duration(milliseconds: 300),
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

  /// How many times a request is retried after a server error (5xx).
  final int maxServerErrorRetries;

  /// How long Rotor waits before retrying after a server error.
  final Duration serverErrorRetryDelay;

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
  Future<Map<String, Object?>> getJson(Uri url) async =>
      await send('GET', url) ?? (throw const SpotifyUnexpectedResponse());

  /// GETs [url] and returns the JSON value it answers with, whatever its
  /// type, for endpoints that answer with something other than an object.
  Future<Object?> getJsonValue(Uri url) async {
    final Uint8List? body = await _exchange('GET', url);
    return body == null
        ? (throw const SpotifyUnexpectedResponse())
        : _decodeAny(body);
  }

  /// Sends [method] to [url], with [body] encoded as JSON if given, and
  /// returns the JSON object of a successful answer, or null when the
  /// answer has no body. Only a GET fails on a body that isn't a JSON
  /// object; other methods answer null for it.
  ///
  /// [beforeSend], if given, runs after each access token is read and right
  /// before each request goes out, retries included; it stops the request
  /// by throwing.
  Future<Map<String, Object?>?> send(
    String method,
    Uri url, {
    Object? body,
    void Function()? beforeSend,
  }) async {
    final Uint8List? answer = await _exchange(
      method,
      url,
      body: body,
      beforeSend: beforeSend,
    );
    if (answer == null) {
      return null;
    }
    try {
      return _decode(answer);
    } on SpotifyUnexpectedResponse {
      if (method == 'GET') {
        rethrow;
      }
      return null;
    }
  }

  /// Sends [method] to [url] as [send] describes, and returns the body of a
  /// successful answer, or null when it has none.
  Future<Uint8List?> _exchange(
    String method,
    Uri url, {
    Object? body,
    void Function()? beforeSend,
  }) async {
    if (!_isUnderBase(url)) {
      // Never send the token anywhere else, even if a response links there.
      throw const SpotifyUnexpectedResponse();
    }
    bool refreshed = false;
    int rateLimitRetries = 0;
    int serverErrorRetries = 0;
    String token = await auth.accessToken();
    while (true) {
      beforeSend?.call();
      final http.Response response = await _send(method, url, token, body);
      switch (response.statusCode) {
        case >= 200 && < 300:
          return response.bodyBytes.isEmpty ? null : response.bodyBytes;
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
          final Map<String, Object?>? error = _error(response.bodyBytes);
          throw SpotifyApiForbidden(
            reason: _text(error?['reason']),
            detail: _text(error?['message']),
          );
        case 404:
          final Map<String, Object?>? error = _error(response.bodyBytes);
          throw SpotifyApiNotFound(
            detail: _text(error?['message']),
            reason: _text(error?['reason']),
          );
        case >= 500 && < 600
            when serverErrorRetries < maxServerErrorRetries &&
                _idempotent.contains(method):
          serverErrorRetries++;
          await _delay(serverErrorRetryDelay);
        default:
          throw SpotifyApiFailed(response.statusCode);
      }
    }
  }

  /// The methods that are safe to send twice.
  static const Set<String> _idempotent = <String>{'GET', 'PUT', 'DELETE'};

  bool _isUnderBase(Uri url) =>
      url.scheme == baseUrl.scheme &&
      url.host == baseUrl.host &&
      url.port == baseUrl.port &&
      url.userInfo.isEmpty &&
      url.path.startsWith(baseUrl.path);

  Future<http.Response> _send(
    String method,
    Uri url,
    String accessToken,
    Object? body,
  ) async {
    final http.Request request = http.Request(method, url)
      ..headers['Authorization'] = 'Bearer $accessToken';
    if (body != null) {
      request
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode(body);
    }
    try {
      return await httpClient
          .send(request)
          .then(http.Response.fromStream)
          .timeout(requestTimeout);
    } on TimeoutException {
      throw const SpotifyApiUnreachable('Spotify took too long to answer.');
    } on http.ClientException catch (error) {
      throw _unreachable(error);
    } on IOException catch (error) {
      throw _unreachable(error);
    }
  }

  static SpotifyApiUnreachable _unreachable(Exception error) =>
      SpotifyApiUnreachable(
        'Could not reach Spotify.',
        mayHaveArrived: !_neverConnected(error),
      );

  /// Whether [error] says that no connection was made, so nothing was sent:
  /// the host wasn't found, didn't take the connection, or the secure
  /// connection couldn't be set up. Dart tells these from a connection that
  /// broke later only by the message.
  static bool _neverConnected(Exception error) => switch (error) {
    HandshakeException() => true,
    SocketException(:final String message) =>
      message.startsWith('Failed host lookup') ||
          message.startsWith('Connection failed'),
    _ => false,
  };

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

  /// The `error` object of an error answer, or null.
  static Map<String, Object?>? _error(List<int> body) {
    try {
      final Object? error = _decode(body)['error'];
      return error is Map<String, Object?> ? error : null;
    } on SpotifyUnexpectedResponse {
      return null;
    }
  }

  static String? _text(Object? value) => value is String ? value : null;

  /// Decodes as UTF-8 whatever the `Content-Type` says, as JSON requires.
  static Object? _decodeAny(List<int> body) {
    try {
      return jsonDecode(utf8.decode(body));
    } on FormatException {
      throw const SpotifyUnexpectedResponse();
    }
  }

  /// Decodes a JSON object, as [_decodeAny] does.
  static Map<String, Object?> _decode(List<int> body) {
    final Object? json = _decodeAny(body);
    if (json is! Map<String, Object?>) {
      throw const SpotifyUnexpectedResponse();
    }
    return json;
  }
}
