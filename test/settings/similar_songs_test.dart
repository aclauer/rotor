import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/menu/menu_tree.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';

import '../support/fake_haptics.dart';
import '../support/fake_settings_store.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';
import '../support/wheel.dart';

void main() {
  late FakeSettingsStore store;

  setUp(() => store = FakeSettingsStore());

  Future<void> open(
    WidgetTester tester, {
    Phone phone = iPhone17Pro,
    double devicePixelRatio = 3,
  }) async {
    usePhone(tester, phone, devicePixelRatio: devicePixelRatio);
    await tester.pumpWidget(
      RotorApp(
        haptics: FakeHaptics(),
        settings: RotorSettings(store),
        root: MenuTree.settings,
      ),
    );
    await tester.pumpAndSettle();
    final int row = MenuTree.settings.items!
        .where((ListItem item) => !item.hidden)
        .toList()
        .indexWhere((ListItem item) => item.title == 'Similar Songs');
    await turnWheel(tester, row);
    await pressCenter(tester);
  }

  testWidgets('says what is sent, and turns it off and on', (
    WidgetTester tester,
  ) async {
    await open(tester);
    final Text note = tester.widget<Text>(find.byKey(ListScreen.noteKey));
    expect(note.data, contains("only the song's title and artist"));
    expect(note.data, contains('ListenBrainz'));
    expect(find.text('On'), findsOneWidget);

    await pressCenter(tester);
    expect(find.text('Off'), findsOneWidget);
    expect(store.values[BoolSetting.similarSongs.key], isFalse);
    await pressMenu(tester);
    // Settings shows it too.
    final ListRow row = tester
        .widgetList<ListRow>(find.byType(ListRow))
        .firstWhere((ListRow row) => row.item.title == 'Similar Songs');
    expect(row.item.detailFor(RotorSettings(store)), 'Off');
  });

  for (final Phone phone in <Phone>[narrowPhone, smallPhone]) {
    for (final bool large in <bool>[false, true]) {
      testWidgets('the note shows whole on a ${phone.name}'
          '${large ? ', Large Text' : ''}', (WidgetTester tester) async {
        store.values[BoolSetting.largeText.key] = large;
        await open(tester, phone: phone);

        final Rect screen = tester.getRect(find.byType(ListScreen));
        final Rect note = tester.getRect(find.byKey(ListScreen.noteKey));
        final Rect row = tester.getRect(find.byType(ListRow));
        expect(note.top, greaterThan(row.bottom));
        expect(note.bottom, lessThan(screen.bottom));
        expect(note.right, lessThan(screen.right));
      });
    }
  }

  testWidgets(
    'Similar Songs on a small phone with Large Text',
    skip: !kGoldensSupported,
    tags: kGoldenTag,
    (WidgetTester tester) async {
      store.values[BoolSetting.largeText.key] = true;
      await open(tester, phone: smallPhone, devicePixelRatio: 2);
      await expectLater(
        find.byType(RotorApp),
        matchesGoldenFile('goldens/similar_songs_small_375x667.png'),
      );
    },
  );
}
