import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rotor/src/spotify/pkce.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_auth_service.dart';
import 'package:rotor/src/spotify/spotify_config.dart';
import 'package:rotor/src/spotify/spotify_tokens.dart';

import 'fakes.dart';

const String clientId = 'test-client-id';

http.Response tokenResponse({
  String access = 'access-new',
  String? refresh = 'refresh-new',
  int expiresIn = 3600,
  String? scope = 'user-library-read',
}) => http.Response(
  jsonEncode(<String, Object>{
    'access_token': access,
    'token_type': 'Bearer',
    'expires_in': expiresIn,
    'scope': ?scope,
    'refresh_token': ?refresh,
  }),
  200,
  headers: <String, String>{'content-type': 'application/json'},
);

http.Response errorResponse(String error, {int status = 400}) => http.Response(
  jsonEncode(<String, String>{
    'error': error,
    'error_description': 'Refresh token revoked',
  }),
  status,
);

void main() {
  final DateTime now = DateTime.utc(2026, 6, 1, 12);
  late InMemoryTokenStore store;
  late List<http.Request> requests;

  setUp(() {
    store = InMemoryTokenStore();
    requests = <http.Request>[];
  });

  SpotifyAuthService service({
    required FutureOr<http.Response> Function(http.Request) handler,
    FakeAuthBrowser? browser,
    String id = clientId,
    Duration requestTimeout = const Duration(seconds: 15),
    Uri? redirectUri,
  }) => SpotifyAuthService(
    clientId: id,
    // `flutter test` builds with the default flavor (dev), so pin Rotor's
    // redirect unless a test picks one.
    redirectUri: redirectUri ?? SpotifyConfig.redirectUriFor('prod'),
    httpClient: MockClient((http.Request request) async {
      requests.add(request);
      return handler(request);
    }),
    tokenStore: store,
    browser: browser ?? FakeAuthBrowser.approving(),
    clock: () => now,
    requestTimeout: requestTimeout,
  );

  SpotifyTokens storedTokens({required DateTime expiresAt}) => SpotifyTokens(
    accessToken: 'access-old',
    refreshToken: 'refresh-old',
    expiresAt: expiresAt,
  );

  group('redirect per flavor', () {
    const Map<String, String> redirects = <String, String>{
      'dev': 'rotor-dev://callback',
      'prod': 'rotor://callback',
    };

    redirects.forEach((String flavor, String redirect) {
      test('$flavor signs in through $redirect', () async {
        final FakeAuthBrowser browser = FakeAuthBrowser.approving(
          redirect: redirect,
        );
        final SpotifyAuthService auth = service(
          handler: (_) => tokenResponse(),
          browser: browser,
          redirectUri: SpotifyConfig.redirectUriFor(flavor),
        );
        await auth.logIn();

        expect(browser.lastUrl!.queryParameters['redirect_uri'], redirect);
        expect(browser.lastCallbackScheme, Uri.parse(redirect).scheme);
        expect(requests.single.bodyFields['redirect_uri'], redirect);
        expect(store.tokens, isNotNull);
      });
    });

    test('without a redirect, the build flavor picks it', () {
      final SpotifyAuthService auth = SpotifyAuthService(
        clientId: clientId,
        httpClient: MockClient((_) async => tokenResponse()),
        tokenStore: store,
      );
      expect(auth.redirectUri, SpotifyConfig.redirectUriFor(appFlavor));
    });

    for (final (String flavor, String other) in <(String, String)>[
      ('dev', 'rotor://callback'),
      ('prod', 'rotor-dev://callback'),
    ]) {
      test('$flavor rejects the other app\'s $other', () async {
        final SpotifyAuthService auth = service(
          handler: (_) => tokenResponse(),
          browser: FakeAuthBrowser.approving(redirect: other),
          redirectUri: SpotifyConfig.redirectUriFor(flavor),
        );
        await expectLater(auth.logIn(), throwsA(isA<SpotifyAuthFailed>()));
        expect(requests, isEmpty);
        expect(store.tokens, isNull);
      });
    }
  });

  group('authorize URL', () {
    test('has every PKCE and OAuth parameter', () async {
      final FakeAuthBrowser browser = FakeAuthBrowser.approving();
      await service(handler: (_) => tokenResponse(), browser: browser).logIn();

      final Uri url = browser.lastUrl!;
      expect(url.scheme, 'https');
      expect(url.host, 'accounts.spotify.com');
      expect(url.path, '/authorize');
      final Map<String, String> query = url.queryParameters;
      expect(query['client_id'], clientId);
      expect(query['response_type'], 'code');
      expect(query['redirect_uri'], 'rotor://callback');
      expect(query['code_challenge_method'], 'S256');
      expect(query['code_challenge'], matches(RegExp(r'^[A-Za-z0-9\-_]{43}$')));
      expect(query['state'], isNotEmpty);
      expect(query['scope']!.split(' '), SpotifyScopes.all);
      expect(query, isNot(contains('client_secret')));
      expect(browser.lastCallbackScheme, 'rotor');
    });

    test('the challenge matches the verifier sent in the exchange', () async {
      final FakeAuthBrowser browser = FakeAuthBrowser.approving();
      await service(handler: (_) => tokenResponse(), browser: browser).logIn();

      final String verifier = requests.single.bodyFields['code_verifier']!;
      expect(
        browser.lastUrl!.queryParameters['code_challenge'],
        Pkce.challengeFor(verifier),
      );
    });

    test(
      'scopes cover library, playlists, follows, top, recent and playback',
      () {
        expect(
          SpotifyScopes.all,
          containsAll(<String>[
            'user-library-read',
            'user-library-modify',
            'playlist-read-private',
            'playlist-read-collaborative',
            'user-follow-read',
            'user-follow-modify',
            'user-top-read',
            'user-read-recently-played',
            'user-read-playback-state',
            'user-modify-playback-state',
            'user-read-playback-position',
            'app-remote-control',
            'streaming',
            'user-read-email',
            'user-read-private',
          ]),
        );
      },
    );
  });

  group('logIn', () {
    test('exchanges the code and stores the tokens', () async {
      final SpotifyAuthService auth = service(handler: (_) => tokenResponse());
      await auth.logIn();

      final http.Request request = requests.single;
      expect(request.method, 'POST');
      expect(request.url, SpotifyConfig.tokenEndpoint);
      expect(
        request.headers['content-type'],
        startsWith('application/x-www-form-urlencoded'),
      );
      expect(request.bodyFields, <String, String>{
        'grant_type': 'authorization_code',
        'code': 'auth-code',
        'redirect_uri': 'rotor://callback',
        'client_id': clientId,
        'code_verifier': request.bodyFields['code_verifier']!,
      });
      expect(request.headers, isNot(contains('authorization')));

      expect(store.tokens!.accessToken, 'access-new');
      expect(store.tokens!.refreshToken, 'refresh-new');
      expect(store.tokens!.expiresAt, now.add(const Duration(hours: 1)));
      expect(await auth.isLoggedIn(), isTrue);
      expect(await auth.accessToken(), 'access-new');
    });

    test('a cancelled login stores nothing', () async {
      final SpotifyAuthService auth = service(
        handler: (_) => tokenResponse(),
        browser: FakeAuthBrowser.cancelled(),
      );
      await expectLater(auth.logIn(), throwsA(isA<SpotifyLoginCancelled>()));
      expect(requests, isEmpty);
      expect(store.tokens, isNull);
      expect(await auth.isLoggedIn(), isFalse);
    });

    test('a declined consent counts as cancelled', () async {
      final SpotifyAuthService auth = service(
        handler: (_) => tokenResponse(),
        browser: FakeAuthBrowser(
          (Uri url) => Uri.parse('rotor://callback').replace(
            queryParameters: <String, String>{
              'error': 'access_denied',
              'state': url.queryParameters['state']!,
            },
          ),
        ),
      );
      await expectLater(auth.logIn(), throwsA(isA<SpotifyLoginCancelled>()));
      expect(requests, isEmpty);
    });

    test('a state mismatch is rejected before the exchange', () async {
      final SpotifyAuthService auth = service(
        handler: (_) => tokenResponse(),
        browser: FakeAuthBrowser(
          (_) => Uri.parse('rotor://callback?code=evil&state=forged'),
        ),
      );
      await expectLater(auth.logIn(), throwsA(isA<SpotifyStateMismatch>()));
      expect(requests, isEmpty);
      expect(store.tokens, isNull);
    });

    test('a missing state is rejected', () async {
      final SpotifyAuthService auth = service(
        handler: (_) => tokenResponse(),
        browser: FakeAuthBrowser((_) => Uri.parse('rotor://callback?code=x')),
      );
      await expectLater(auth.logIn(), throwsA(isA<SpotifyStateMismatch>()));
      expect(requests, isEmpty);
    });

    Uri redirectTo(String target, Uri authorizeUrl) => Uri.parse(target)
        .replace(
          queryParameters: <String, String>{
            'code': 'auth-code',
            'state': authorizeUrl.queryParameters['state']!,
          },
        );

    for (final String target in <String>[
      'rotor://elsewhere',
      'rotor://callback/extra',
      'other://callback',
    ]) {
      test('a redirect to $target is rejected', () async {
        final SpotifyAuthService auth = service(
          handler: (_) => tokenResponse(),
          browser: FakeAuthBrowser((Uri url) => redirectTo(target, url)),
        );
        await expectLater(auth.logIn(), throwsA(isA<SpotifyAuthFailed>()));
        expect(requests, isEmpty);
      });
    }

    test('a redirect with a trailing slash is accepted', () async {
      final SpotifyAuthService auth = service(
        handler: (_) => tokenResponse(),
        browser: FakeAuthBrowser(
          (Uri url) => redirectTo('rotor://callback/', url),
        ),
      );
      await auth.logIn();
      expect(store.tokens, isNotNull);
    });

    test('a failed exchange stores nothing', () async {
      final SpotifyAuthService auth = service(
        handler: (_) => errorResponse('invalid_grant'),
      );
      await expectLater(auth.logIn(), throwsA(isA<SpotifyAuthFailed>()));
      expect(store.tokens, isNull);
    });

    test('a network error is reported', () async {
      final SpotifyAuthService auth = service(
        handler: (_) => throw http.ClientException('offline'),
      );
      await expectLater(auth.logIn(), throwsA(isA<SpotifyAuthFailed>()));
    });

    test('a missing Client ID fails clearly', () async {
      final FakeAuthBrowser browser = FakeAuthBrowser.approving();
      final SpotifyAuthService auth = service(
        handler: (_) => tokenResponse(),
        browser: browser,
        id: '',
      );
      await expectLater(
        auth.logIn(),
        throwsA(
          isA<SpotifyConfigMissing>().having(
            (SpotifyConfigMissing e) => e.message,
            'message',
            contains('SPOTIFY_CLIENT_ID'),
          ),
        ),
      );
      expect(browser.lastUrl, isNull);
    });
  });

  group('accessToken', () {
    test('throws when not logged in', () async {
      final SpotifyAuthService auth = service(handler: (_) => tokenResponse());
      await expectLater(auth.accessToken(), throwsA(isA<SpotifyNotLoggedIn>()));
    });

    test('returns the stored token while it is valid', () async {
      store.tokens = storedTokens(expiresAt: now.add(const Duration(hours: 1)));
      final SpotifyAuthService auth = service(handler: (_) => tokenResponse());
      expect(await auth.accessToken(), 'access-old');
      expect(requests, isEmpty);
    });

    test('refreshes a token that is about to expire', () async {
      store.tokens = storedTokens(
        expiresAt: now.add(const Duration(minutes: 2)),
      );
      final SpotifyAuthService auth = service(handler: (_) => tokenResponse());
      expect(await auth.accessToken(), 'access-new');

      expect(requests.single.bodyFields, <String, String>{
        'grant_type': 'refresh_token',
        'refresh_token': 'refresh-old',
        'client_id': clientId,
      });
      expect(store.tokens!.accessToken, 'access-new');
      expect(store.tokens!.refreshToken, 'refresh-new');
    });

    test('keeps the old refresh token when Spotify sends none', () async {
      store.tokens = storedTokens(expiresAt: now);
      final SpotifyAuthService auth = service(
        handler: (_) => tokenResponse(refresh: null),
      );
      await auth.accessToken();
      expect(store.tokens!.refreshToken, 'refresh-old');
    });

    test('forceRefresh refreshes a valid token', () async {
      store.tokens = storedTokens(expiresAt: now.add(const Duration(hours: 1)));
      final SpotifyAuthService auth = service(handler: (_) => tokenResponse());
      expect(await auth.accessToken(forceRefresh: true), 'access-new');
      expect(requests, hasLength(1));
    });

    test('concurrent callers share one refresh', () async {
      store.tokens = storedTokens(expiresAt: now);
      final SpotifyAuthService auth = service(handler: (_) => tokenResponse());
      final List<String> tokens = await Future.wait(<Future<String>>[
        auth.accessToken(),
        auth.accessToken(),
        auth.accessToken(),
      ]);
      expect(tokens, everyElement('access-new'));
      expect(requests, hasLength(1));
    });

    test('an expired or revoked refresh token logs out', () async {
      store.tokens = storedTokens(expiresAt: now);
      final SpotifyAuthService auth = service(
        handler: (_) => errorResponse('invalid_grant'),
      );
      await expectLater(
        auth.accessToken(),
        throwsA(isA<SpotifySessionExpired>()),
      );
      expect(store.tokens, isNull);
      expect(await auth.isLoggedIn(), isFalse);
    });

    test('a server error keeps the tokens for a later retry', () async {
      store.tokens = storedTokens(expiresAt: now);
      final SpotifyAuthService auth = service(
        handler: (_) => http.Response('oops', 503),
      );
      await expectLater(auth.accessToken(), throwsA(isA<SpotifyAuthFailed>()));
      expect(store.tokens, isNotNull);
    });
  });

  group('network failures', () {
    test('a hung refresh times out, keeps the tokens and can retry', () async {
      store.tokens = storedTokens(expiresAt: now);
      bool hang = true;
      final SpotifyAuthService auth = service(
        handler: (_) =>
            hang ? Completer<http.Response>().future : tokenResponse(),
        requestTimeout: const Duration(milliseconds: 10),
      );
      await expectLater(
        auth.accessToken(),
        throwsA(
          isA<SpotifyAuthFailed>().having(
            (SpotifyAuthFailed e) => e.message,
            'message',
            contains('too long'),
          ),
        ),
      );
      expect(store.tokens!.accessToken, 'access-old');

      hang = false;
      expect(await auth.accessToken(), 'access-new');
    });

    test('a socket error during refresh keeps the tokens', () async {
      store.tokens = storedTokens(expiresAt: now);
      final SpotifyAuthService auth = service(
        handler: (_) => throw const SocketException('no route'),
      );
      await expectLater(auth.accessToken(), throwsA(isA<SpotifyAuthFailed>()));
      expect(store.tokens!.refreshToken, 'refresh-old');
      expect(await auth.isLoggedIn(), isTrue);
    });

    test('a client error during refresh keeps the tokens', () async {
      store.tokens = storedTokens(expiresAt: now);
      final SpotifyAuthService auth = service(
        handler: (_) => throw http.ClientException('offline'),
      );
      await expectLater(auth.accessToken(), throwsA(isA<SpotifyAuthFailed>()));
      expect(store.tokens!.refreshToken, 'refresh-old');
    });

    test('a hung login exchange times out', () async {
      final SpotifyAuthService auth = service(
        handler: (_) => Completer<http.Response>().future,
        requestTimeout: const Duration(milliseconds: 10),
      );
      await expectLater(auth.logIn(), throwsA(isA<SpotifyAuthFailed>()));
      expect(store.tokens, isNull);
    });
  });

  group('logOut', () {
    test('clears the stored tokens', () async {
      store.tokens = storedTokens(expiresAt: now.add(const Duration(hours: 1)));
      final SpotifyAuthService auth = service(handler: (_) => tokenResponse());
      expect(await auth.isLoggedIn(), isTrue);
      await auth.logOut();
      expect(store.tokens, isNull);
      expect(await auth.isLoggedIn(), isFalse);
      await expectLater(auth.accessToken(), throwsA(isA<SpotifyNotLoggedIn>()));
    });

    test('a refresh finishing after logout does not restore tokens', () async {
      store.tokens = storedTokens(expiresAt: now);
      final Completer<http.Response> pending = Completer<http.Response>();
      final SpotifyAuthService auth = service(handler: (_) => pending.future);
      final Future<String> token = auth.accessToken();
      await pumpEventQueue();
      await auth.logOut();
      pending.complete(tokenResponse());
      await expectLater(token, throwsA(isA<SpotifyNotLoggedIn>()));
      expect(store.tokens, isNull);
    });

    // Logs out and in again while the first session's refresh is pending,
    // then finishes that refresh with [staleResult].
    Future<(SpotifyAuthService, Future<String>)> reloginDuringRefresh(
      http.Response staleResult,
    ) async {
      store.tokens = storedTokens(expiresAt: now);
      final Completer<http.Response> pending = Completer<http.Response>();
      final SpotifyAuthService auth = service(
        handler: (http.Request request) =>
            request.bodyFields['grant_type'] == 'refresh_token'
            ? pending.future
            : tokenResponse(access: 'access-login', refresh: 'refresh-login'),
      );
      final Future<String> staleToken = auth.accessToken();
      await pumpEventQueue();
      await auth.logOut();
      await auth.logIn();
      pending.complete(staleResult);
      return (auth, staleToken);
    }

    test('a stale refresh does not overwrite a newer login', () async {
      final (SpotifyAuthService auth, Future<String> staleToken) =
          await reloginDuringRefresh(tokenResponse(access: 'access-stale'));
      expect(await staleToken, 'access-login');
      expect(store.tokens!.accessToken, 'access-login');
      expect(store.tokens!.refreshToken, 'refresh-login');
      expect(await auth.accessToken(), 'access-login');
    });

    test('a stale invalid_grant does not log out a newer login', () async {
      final (SpotifyAuthService auth, Future<String> staleToken) =
          await reloginDuringRefresh(errorResponse('invalid_grant'));
      expect(await staleToken, 'access-login');
      expect(store.tokens!.accessToken, 'access-login');
      expect(await auth.isLoggedIn(), isTrue);
    });
  });
  test('a login answered without its scopes has the ones asked for', () async {
    final SpotifyAuthService auth = service(
      handler: (_) => tokenResponse(scope: null),
    );
    await auth.logIn();

    expect(await auth.grantedScopes(), SpotifyScopes.all.toSet());
  });

  test('a refresh answered without scopes keeps the known ones', () async {
    store.tokens = SpotifyTokens(
      accessToken: 'access-old',
      refreshToken: 'refresh-old',
      expiresAt: now,
      scope: 'user-library-read streaming',
    );
    final SpotifyAuthService auth = service(
      handler: (_) => tokenResponse(scope: null),
    );
    await auth.accessToken();

    expect(await auth.grantedScopes(), <String>{
      'user-library-read',
      'streaming',
    });
    expect(store.tokens!.scope, 'user-library-read streaming');
  });

  test('a cancelled new login keeps the old one', () async {
    final SpotifyTokens old = storedTokens(
      expiresAt: now.add(const Duration(hours: 1)),
    );
    store.tokens = old;
    final SpotifyAuthService auth = service(
      handler: (_) => tokenResponse(),
      browser: FakeAuthBrowser.cancelled(),
    );

    await expectLater(auth.logIn(), throwsA(isA<SpotifyLoginCancelled>()));

    expect(store.tokens, old);
    expect(await auth.accessToken(), 'access-old');
    expect(requests, isEmpty);
  });

  test('a new login that can\'t be stored keeps the old one', () async {
    final SpotifyTokens old = storedTokens(
      expiresAt: now.add(const Duration(hours: 1)),
    );
    store
      ..tokens = old
      ..writeError = PlatformException(code: 'keychain');
    final SpotifyAuthService auth = service(handler: (_) => tokenResponse());

    await expectLater(auth.logIn(), throwsA(isA<PlatformException>()));

    expect(await auth.accessToken(), 'access-old');
    expect(store.tokens, old);
  });

  test('a refresh that can\'t be stored still counts', () async {
    store
      ..tokens = storedTokens(expiresAt: now)
      ..writeError = PlatformException(code: 'keychain');
    final SpotifyAuthService auth = service(handler: (_) => tokenResponse());

    expect(await auth.accessToken(), 'access-new');

    // The next refresh sends the new refresh token, and is stored.
    store.writeError = null;
    await auth.accessToken(forceRefresh: true);
    expect(requests.last.bodyFields['refresh_token'], 'refresh-new');
    expect(store.tokens!.refreshToken, 'refresh-new');
  });

  test('reports the scopes of the stored grant, if known', () async {
    final SpotifyAuthService auth = service(handler: (_) => tokenResponse());
    expect(await auth.grantedScopes(), isNull);

    store.tokens = SpotifyTokens(
      accessToken: 'access',
      refreshToken: 'refresh',
      expiresAt: now.add(const Duration(hours: 1)),
      scope: 'user-library-read  user-library-modify',
    );
    expect(
      await service(handler: (_) => tokenResponse()).grantedScopes(),
      <String>{'user-library-read', 'user-library-modify'},
    );

    // A login saved without its scopes says nothing about them.
    store.tokens = storedTokens(expiresAt: now.add(const Duration(hours: 1)));
    expect(
      await service(handler: (_) => tokenResponse()).grantedScopes(),
      isNull,
    );
  });
}
