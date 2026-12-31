import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/permission_prompt.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_auth_service.dart';
import 'package:rotor/src/spotify/spotify_config.dart';
import 'package:rotor/src/spotify/spotify_tokens.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_settings_store.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

const String _reason =
    'This feature needs a permission that your Spotify login lacks. '
    'Log in again to allow it.';

String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar).last).title;

List<String> _titles(WidgetTester tester) => tester
    .widgetList<ListRow>(find.byType(ListRow))
    .map((ListRow row) => row.item.title)
    .toList();

String _note(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(ListScreen.noteKey)).data!;

/// Expects the whole text below the rows to show, on the screen.
void _expectNoteFits(WidgetTester tester) {
  final RenderParagraph text = tester.renderObject(
    find.byKey(ListScreen.noteKey),
  );
  expect(text.didExceedMaxLines, isFalse);
  expect(text.size.height, text.getMaxIntrinsicHeight(text.size.width));
  final Rect note = tester.getRect(find.byKey(ListScreen.noteKey));
  final Rect screen = tester.getRect(find.byType(ListScreen).last);
  expect(note.bottom, lessThanOrEqualTo(screen.bottom + 0.01));
  expect(note.right, lessThanOrEqualTo(screen.right + 0.01));
  expect(
    note.top,
    greaterThanOrEqualTo(tester.getRect(find.byType(ListRow).last).bottom),
  );
}

void main() {
  late FakeSpotifyAuth auth;
  late List<bool> answers;
  late RotorSpotify spotify;

  /// Opens a menu whose one row needs the permission, and selects it.
  Future<void> start(
    WidgetTester tester, {
    Set<String>? scopes,
    SpotifyAuth? realAuth,
    Phone phone = iPhone17Pro,
    RotorSettings? settings,
  }) async {
    usePhone(tester, phone);
    auth = FakeSpotifyAuth(loggedIn: true)..scopes = scopes;
    answers = <bool>[];
    spotify = fakeSpotify(auth: realAuth ?? auth);
    await tester.pumpWidget(
      RotorApp(
        haptics: FakeHaptics(),
        spotify: spotify,
        settings: settings,
        root: ListSpec(
          title: 'Test',
          items: <ListItem>[
            ListItem(
              title: 'Feature',
              onSelect: (BuildContext context) => unawaited(
                PermissionPrompt.ensure(
                  context,
                  account: spotify.account,
                  scopes: const <String>{'streaming'},
                  title: 'Feature',
                  reason: _reason,
                ).then(answers.add),
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await pressCenter(tester);
  }

  void expectPrompt(WidgetTester tester) {
    expect(_title(tester), 'Feature');
    expect(_titles(tester), <String>[
      PermissionPrompt.logInAgainTitle,
      PermissionPrompt.notNowTitle,
    ]);
    expect(_note(tester), contains(_reason));
    expect(answers, isEmpty);
  }

  testWidgets('a login with the permission isn\'t asked', (
    WidgetTester tester,
  ) async {
    await start(tester, scopes: <String>{'streaming', 'user-read-email'});

    expect(answers, <bool>[true]);
    expect(_title(tester), 'Test');
    expect(auth.logInCalls, 0);
  });

  testWidgets('says why, wrapped below the rows, and Not Now goes back', (
    WidgetTester tester,
  ) async {
    await start(tester, scopes: <String>{'user-library-read'});
    expectPrompt(tester);
    final Rect note = tester.getRect(find.byKey(ListScreen.noteKey));
    expect(
      note.top,
      greaterThanOrEqualTo(tester.getRect(find.byType(ListRow).last).bottom),
    );
    expect(tester.takeException(), isNull);

    await turnWheel(tester, 1);
    await pressCenter(tester);

    expect(answers, <bool>[false]);
    expect(_title(tester), 'Test');
    expect(auth.logInCalls, 0);
  });

  testWidgets('MENU counts as Not Now', (WidgetTester tester) async {
    await start(tester, scopes: <String>{'user-library-read'});

    await pressMenu(tester);

    expect(answers, <bool>[false]);
    expect(auth.logInCalls, 0);
  });

  testWidgets('a login whose permissions aren\'t known is asked', (
    WidgetTester tester,
  ) async {
    await start(tester);
    expectPrompt(tester);
  });

  testWidgets('a cancelled login keeps the old one and can be tried again', (
    WidgetTester tester,
  ) async {
    await start(tester, scopes: <String>{'user-library-read'});
    auth.logInError = const SpotifyLoginCancelled();
    await pressCenter(tester);

    expectPrompt(tester);
    expect(_note(tester), startsWith('Login was cancelled.'));
    expect(auth.loggedIn, isTrue);
    expect(auth.logOutCalls, 0);

    auth.newScopes = <String>{'user-library-read', 'streaming'};
    await pressCenter(tester);

    expect(auth.logInCalls, 2);
    expect(auth.logOutCalls, 0);
    expect(answers, <bool>[true]);
    expect(_title(tester), 'Test');
  });

  testWidgets('a new login that still lacks the permission says so', (
    WidgetTester tester,
  ) async {
    await start(tester, scopes: <String>{'user-library-read'});
    await pressCenter(tester);

    expectPrompt(tester);
    expect(_note(tester), startsWith(PermissionPrompt.notGrantedMessage));
  });

  testWidgets('a login already running closes the screen when it succeeds', (
    WidgetTester tester,
  ) async {
    await start(tester, scopes: <String>{'streaming'});
    expect(answers, <bool>[true]);
    answers.clear();
    final Completer<void> gate = Completer<void>();
    auth
      ..scopes = <String>{'user-library-read'}
      ..logInGate = gate;
    unawaited(spotify.account.logIn());

    // Not settled: "Loading…" shows while the login runs.
    await pressCenter(tester);
    expectPrompt(tester);
    await pressCenter(tester);
    expect(auth.logInCalls, 1);

    auth.newScopes = <String>{'streaming'};
    gate.complete();
    await tester.pumpAndSettle();

    expect(answers, <bool>[true]);
    expect(_title(tester), 'Test');
  });

  testWidgets('a network failure keeps the old login', (
    WidgetTester tester,
  ) async {
    final SpotifyTokens old = SpotifyTokens(
      accessToken: 'access-old',
      refreshToken: 'refresh-old',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
      scope: 'user-library-read',
    );
    final InMemoryTokenStore store = InMemoryTokenStore(old);
    final SpotifyAuthService service = SpotifyAuthService(
      clientId: 'client',
      redirectUri: SpotifyConfig.redirectUriFor('prod'),
      httpClient: MockClient(
        (_) async => throw http.ClientException('Connection reset'),
      ),
      tokenStore: store,
      browser: FakeAuthBrowser.approving(),
    );
    await start(tester, realAuth: service);
    final int session = spotify.account.session;
    await pressCenter(tester);

    expectPrompt(tester);
    expect(_note(tester), startsWith('Could not reach Spotify'));
    expect(store.tokens, old);
    expect(await service.accessToken(), 'access-old');
    expect(spotify.account.isLoggedIn, isTrue);
    expect(spotify.account.session, session);
  });

  for (final Phone phone in <Phone>[narrowPhone, smallPhone, iPhone17Pro]) {
    for (final bool largeText in <bool>[false, true]) {
      testWidgets('${phone.name}${largeText ? ' with Large Text' : ''}: a '
          'long error shows whole', (WidgetTester tester) async {
        await start(
          tester,
          scopes: <String>{'user-library-read'},
          phone: phone,
          settings: RotorSettings(
            FakeSettingsStore(<String, bool>{
              BoolSetting.largeText.key: largeText,
            }),
          ),
        );
        _expectNoteFits(tester);

        auth.logInError = const SpotifyAuthFailed(
          'Could not reach Spotify: SocketException: Failed host lookup: '
          "'accounts.spotify.com' (OS Error: nodename nor servname provided, "
          'or not known, errno = 8)',
        );
        await pressCenter(tester);

        expect(_note(tester), startsWith('Could not reach Spotify'));
        expectPrompt(tester);
        _expectNoteFits(tester);
      });
    }
  }
}
