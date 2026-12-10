import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_profile.dart';

import '../spotify/fakes.dart';

void main() {
  late FakeSpotifyAuth auth;
  late int profileLoads;
  late Object? profileError;

  SpotifyAccount account() => SpotifyAccount(
    auth: auth,
    loadProfile: () async {
      profileLoads++;
      final Object? error = profileError;
      if (error != null) {
        throw error;
      }
      return const SpotifyProfile(id: 'me', displayName: 'Test Listener');
    },
  );

  setUp(() {
    auth = FakeSpotifyAuth();
    profileLoads = 0;
    profileError = null;
  });

  test('starts logged out without a stored login', () async {
    final SpotifyAccount a = account();
    expect(a.state, SpotifyLoginState.checking);
    await a.start();
    expect(a.state, SpotifyLoginState.loggedOut);
    expect(a.profile, isNull);
    expect(profileLoads, 0);
  });

  test('starts logged in with a stored login and loads the profile', () async {
    auth.loggedIn = true;
    final SpotifyAccount a = account();
    await a.start();
    expect(a.isLoggedIn, isTrue);
    expect(a.profile?.name, 'Test Listener');
  });

  test('a profile that fails to load still counts as logged in', () async {
    auth.loggedIn = true;
    profileError = Exception('offline');
    final SpotifyAccount a = account();
    await a.start();
    expect(a.isLoggedIn, isTrue);
    expect(a.profile, isNull);

    profileError = null;
    await a.loadProfile();
    expect(a.profile?.id, 'me');
  });

  test('loading the profile while it loads waits for the same load', () async {
    auth.loggedIn = true;
    final SpotifyAccount a = account();
    final Future<void> started = a.start();
    await Future<void>.delayed(Duration.zero);

    await a.loadProfile();

    expect(a.profile?.id, 'me');
    expect(profileLoads, 1);
    await started;
  });

  test('logs in and out, starting a new session each time', () async {
    final SpotifyAccount a = account();
    await a.start();
    final int loggedOut = a.session;
    int notified = 0;
    a.addListener(() => notified++);

    await a.logIn();
    expect(auth.logInCalls, 1);
    expect(a.isLoggedIn, isTrue);
    expect(a.isBusy, isFalse);
    expect(a.profile?.name, 'Test Listener');
    expect(a.session, greaterThan(loggedOut));
    final int loggedIn = a.session;

    await a.logOut();
    expect(auth.logOutCalls, 1);
    expect(a.state, SpotifyLoginState.loggedOut);
    expect(a.profile, isNull);
    expect(a.session, greaterThan(loggedIn));
    expect(notified, greaterThan(0));
  });

  test('a failed login keeps the error for the user', () async {
    final SpotifyAccount a = account();
    await a.start();
    auth.logInError = const SpotifyLoginCancelled();

    await a.logIn();

    expect(a.state, SpotifyLoginState.loggedOut);
    expect(a.error, 'Login was cancelled.');
    expect(a.isBusy, isFalse);

    await a.logIn();
    expect(a.error, isNull);
    expect(a.isLoggedIn, isTrue);
  });

  test('recheck logs out when the stored login is gone', () async {
    auth.loggedIn = true;
    final SpotifyAccount a = account();
    await a.start();
    final int session = a.session;

    // Spotify ended the session, and the auth service removed the tokens.
    auth.loggedIn = false;
    await a.recheck();

    expect(a.state, SpotifyLoginState.loggedOut);
    expect(a.session, greaterThan(session));
  });

  test(
    'an old login\'s slow profile load doesn\'t block the new one',
    () async {
      final List<Completer<SpotifyProfile>> loads =
          <Completer<SpotifyProfile>>[];
      final SpotifyAccount a = SpotifyAccount(
        auth: auth,
        loadProfile: () {
          final Completer<SpotifyProfile> load = Completer<SpotifyProfile>();
          loads.add(load);
          return load.future;
        },
      );
      await a.start();

      unawaited(a.logIn());
      await pumpEventQueue();
      expect(loads, hasLength(1));
      await a.logOut();
      unawaited(a.logIn());
      await pumpEventQueue();
      // The new login loads its own profile.
      expect(loads, hasLength(2));

      loads.first.complete(const SpotifyProfile(id: 'old'));
      await pumpEventQueue();
      expect(a.profile, isNull);
      loads.last.complete(const SpotifyProfile(id: 'new'));
      await pumpEventQueue();
      expect(a.profile?.id, 'new');
    },
  );

  test('a failing logout or login doesn\'t leave the account busy', () async {
    final _ThrowingAuth throwing = _ThrowingAuth()..loggedIn = true;
    final SpotifyAccount a = SpotifyAccount(
      auth: throwing,
      loadProfile: () async => const SpotifyProfile(id: 'me'),
    );
    await a.start();

    await a.logOut();
    expect(a.isBusy, isFalse);
    expect(a.error, SpotifyAccount.unexpectedError);
    // The tokens are still stored, so it still counts as logged in.
    expect(a.isLoggedIn, isTrue);

    throwing.loggedIn = false;
    await a.recheck();
    await a.logIn();
    expect(a.isBusy, isFalse);
    expect(a.error, SpotifyAccount.unexpectedError);
    expect(a.state, SpotifyLoginState.loggedOut);

    // And the next press still works.
    throwing.fail = false;
    await a.logIn();
    expect(a.isLoggedIn, isTrue);
    expect(a.error, isNull);
  });

  test('a real error in login propagates, but still clears busy', () async {
    final SpotifyAccount a = SpotifyAccount(
      auth: _BuggyAuth(),
      loadProfile: () async => const SpotifyProfile(id: 'me'),
    );
    await a.start();

    await expectLater(a.logIn(), throwsStateError);

    expect(a.isBusy, isFalse);
    expect(a.error, isNull);
  });
}

/// A [FakeSpotifyAuth] whose login hits a bug, not an exception.
class _BuggyAuth extends FakeSpotifyAuth {
  @override
  Future<void> logIn() async => throw StateError('bug');
}

/// A [FakeSpotifyAuth] whose secure storage fails on login and logout.
class _ThrowingAuth extends FakeSpotifyAuth {
  bool fail = true;

  @override
  Future<void> logIn() async {
    if (fail) {
      throw PlatformException(code: 'keychain');
    }
    await super.logIn();
  }

  @override
  Future<void> logOut() async {
    if (fail) {
      throw PlatformException(code: 'keychain');
    }
    await super.logOut();
  }
}
