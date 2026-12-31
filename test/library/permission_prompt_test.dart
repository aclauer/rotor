import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/permission_prompt.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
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

String? _status(WidgetTester tester) {
  final Finder status = find.byKey(ListScreen.statusKey);
  return status.evaluate().isEmpty ? null : tester.widget<Text>(status).data;
}

void main() {
  late FakeSpotifyAuth auth;
  late List<bool> answers;

  /// Opens a menu whose one row needs the permission, and selects it.
  Future<void> start(WidgetTester tester, {Set<String>? scopes}) async {
    usePhone(tester, iPhone17Pro);
    auth = FakeSpotifyAuth(loggedIn: true)..scopes = scopes;
    answers = <bool>[];
    final RotorSpotify spotify = fakeSpotify(auth: auth);
    await tester.pumpWidget(
      RotorApp(
        haptics: FakeHaptics(),
        spotify: spotify,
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
    expect(find.text(_reason), findsOneWidget);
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
    expect(_status(tester), 'Login was cancelled.');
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
    expect(_status(tester), PermissionPrompt.notGrantedMessage);
  });
}
