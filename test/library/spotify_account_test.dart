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
}
