import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';
import 'package:rotor/src/stats/stats_menu.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

import '../support/fake_haptics.dart';
import '../support/fake_settings_store.dart';
import '../support/phones.dart';
import '../support/wheel.dart';

SpotifyTrack _track({bool explicit = true, bool isEpisode = false}) =>
    SpotifyTrack(
      id: 't',
      uri: 'spotify:track:t',
      name: 'Song',
      duration: const Duration(minutes: 3),
      explicit: explicit,
      isEpisode: isEpisode,
    );

Finder get _badge => find.byKey(ListRow.explicitBadgeKey);

void main() {
  Future<void> start(
    WidgetTester tester,
    List<ListItem> rows, {
    Phone phone = iPhone17Pro,
    bool largeText = false,
  }) async {
    usePhone(tester, phone);
    await tester.pumpWidget(
      RotorApp(
        root: ListSpec(title: 'Songs', items: rows),
        haptics: FakeHaptics(),
        settings: RotorSettings(FakeSettingsStore())
          ..set(BoolSetting.largeText, largeText),
      ),
    );
    await tester.pumpAndSettle();
  }

  test('song rows are marked as Spotify marks the song', () {
    expect(SpotifyMenus.trackRow(_track()).explicit, isTrue);
    expect(SpotifyMenus.trackRow(_track(explicit: false)).explicit, isFalse);
    expect(SpotifyMenus.trackRow(_track(isEpisode: true)).explicit, isFalse);
    expect(
      StatsMenu.trackRow(SpotifyRanked<SpotifyTrack>(1, _track())).explicit,
      isTrue,
    );
    final DateTime now = DateTime.utc(2026);
    expect(
      StatsMenu.playRow(
        SpotifyPlay(track: _track(), playedAt: now),
        now,
      ).explicit,
      isTrue,
    );
  });

  testWidgets('only an explicit row has the badge, right after its title', (
    WidgetTester tester,
  ) async {
    await start(tester, const <ListItem>[
      ListItem(title: 'Clean'),
      ListItem(title: 'Marked', explicit: true),
    ]);
    expect(_badge, findsOneWidget);
    final Rect title = tester.getRect(find.text('Marked'));
    final Rect badge = tester.getRect(_badge);
    expect(badge.left - title.right, inInclusiveRange(1, 8));
    expect(badge.center.dy, closeTo(title.center.dy, 1));
  });

  testWidgets('the badge takes the row\'s colors', (WidgetTester tester) async {
    await start(tester, const <ListItem>[
      ListItem(title: 'Marked', explicit: true),
      ListItem(title: 'Clean'),
    ]);
    const RotorTheme theme = RotorTheme.classic;
    ExplicitBadge badge() => tester.widget<ExplicitBadge>(_badge);
    expect(badge().color, theme.selectionForegroundColor);
    expect(badge().letterColor, theme.selectionGradient.colors.first);

    await turnWheel(tester, 1);
    expect(badge().color, theme.listDetailTextStyle.color);
    expect(badge().letterColor, theme.screenBackground);
  });

  testWidgets('a screen reader hears Explicit after the title', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await start(tester, const <ListItem>[
      ListItem(title: 'Marked', explicit: true),
      ListItem(title: 'Clean'),
    ]);
    expect(
      tester.widget<ClickWheel>(find.byType(ClickWheel)).semanticsValue,
      const WheelSemanticsValue('Marked, Explicit', increased: 'Clean'),
    );
    expect(find.bySemanticsLabel('Marked, Explicit'), findsOneWidget);
    // The badge's letter isn't read on its own.
    expect(find.bySemanticsLabel('E'), findsNothing);
    semantics.dispose();
  });

  for (final bool largeText in <bool>[false, true]) {
    testWidgets('narrow phone${largeText ? ' with Large Text' : ''}: a long '
        'title ends before the badge, which stays whole', (
      WidgetTester tester,
    ) async {
      final String title = 'A song title that never fits ' * 3;
      final String detail = 'An album name that never fits ' * 3;
      await start(
        tester,
        <ListItem>[ListItem(title: title, detail: detail, explicit: true)],
        phone: narrowPhone,
        largeText: largeText,
      );
      expect(tester.takeException(), isNull);
      final Rect badge = tester.getRect(_badge);
      expect(tester.getSize(find.text(title)).width, greaterThan(0));
      expect(tester.getRect(find.text(title)).right, lessThan(badge.left));
      expect(badge.right, lessThan(tester.getRect(find.text(detail)).left));
      expect(badge.width, badge.height);
      expect(
        badge.height,
        largeText
            ? greaterThan(ExplicitBadge.size)
            : greaterThanOrEqualTo(ExplicitBadge.size),
      );
      expect(
        badge.height,
        lessThan(tester.getSize(find.byType(ListRow)).height),
      );
    });
  }
}
