import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_login_debug_screen.dart';
import 'package:rotor/src/spotify/spotify_profile.dart';

import 'fakes.dart';

void main() {
  Future<void> pumpScreen(
    WidgetTester tester,
    FakeSpotifyAuth auth, {
    Future<SpotifyProfile> Function()? loadProfile,
  }) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SpotifyLoginDebugScreen(
          auth: auth,
          loadProfile:
              loadProfile ??
              () async => const SpotifyProfile(id: 'u', displayName: 'Ada'),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  String status(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('spotify-login-status'))).data!;

  testWidgets('logs in, shows the name, and logs out', (
    WidgetTester tester,
  ) async {
    final FakeSpotifyAuth auth = FakeSpotifyAuth();
    await pumpScreen(tester, auth);
    expect(status(tester), 'Not logged in');

    await tester.tap(find.text('Log in'));
    await tester.pumpAndSettle();
    expect(status(tester), 'Logged in as Ada');
    expect(auth.logInCalls, 1);

    await tester.tap(find.text('Log out'));
    await tester.pumpAndSettle();
    expect(status(tester), 'Not logged in');
    expect(auth.logOutCalls, 1);
    expect(find.text('Log in'), findsOneWidget);
  });

  testWidgets('shows the name of a stored login on start', (
    WidgetTester tester,
  ) async {
    await pumpScreen(tester, FakeSpotifyAuth(loggedIn: true));
    expect(status(tester), 'Logged in as Ada');
    expect(find.text('Log out'), findsOneWidget);
  });

  testWidgets('shows a clear error when login fails', (
    WidgetTester tester,
  ) async {
    final FakeSpotifyAuth auth = FakeSpotifyAuth()
      ..logInError = const SpotifyConfigMissing();
    await pumpScreen(tester, auth);

    await tester.tap(find.text('Log in'));
    await tester.pumpAndSettle();
    expect(status(tester), 'Not logged in');
    expect(find.byKey(const Key('spotify-login-error')), findsOneWidget);
    expect(find.textContaining('SPOTIFY_CLIENT_ID'), findsOneWidget);
  });

  testWidgets('an expired session on start shows the error and logs out', (
    WidgetTester tester,
  ) async {
    final FakeSpotifyAuth auth = FakeSpotifyAuth(loggedIn: true);
    await pumpScreen(
      tester,
      auth,
      loadProfile: () async {
        auth.loggedIn = false;
        throw const SpotifySessionExpired();
      },
    );
    expect(status(tester), 'Not logged in');
    expect(find.textContaining('log in again'), findsOneWidget);
  });
}
