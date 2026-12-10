import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/library/library_sort.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

/// [count] names in alphabetical order, a few per letter, after some that
/// start with digits.
List<String> _names(int count) => <String>[
  for (int i = 0; i < count; i++)
    i < count - 10
        ? '${String.fromCharCode(65 + i * 26 ~/ (count - 10))}x '
              'Song ${i.toString().padLeft(3, '0')}'
        : '${i - count + 10}0 Song',
];

/// Fixed rows, with [letters] if given.
class _Rows implements ListSource {
  _Rows(List<String> titles, {bool lettered = true})
    : value = ListRows(
        items: <ListItem>[for (final String t in titles) ListItem(title: t)],
        letters: lettered
            ? <String>[
                for (final String t in titles) LibrarySorting.indexLetter(t),
              ]
            : null,
      );

  @override
  final ListRows value;

  @override
  void request(int count) {}

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}

  @override
  void dispose() {}
}

/// Rows whose letters a test can take away.
class _MutableRows extends ChangeNotifier implements ListSource {
  _MutableRows(this._titles) : value = _Rows(_titles).value;

  final List<String> _titles;

  @override
  ListRows value;

  void dropLetters() {
    value = _Rows(_titles, lettered: false).value;
    notifyListeners();
  }

  @override
  void request(int count) {}
}

ListScreenState _state(WidgetTester tester) =>
    tester.state<ListScreenState>(find.byType(ListScreen));

String? _letter(WidgetTester tester) => _state(tester).shownLetter;

/// The letter's opacity as drawn, or null when there is none.
double? _opacity(WidgetTester tester) {
  final Finder box = find.byKey(LetterOverlay.boxKey);
  if (box.evaluate().isEmpty) {
    return null;
  }
  return tester
      .widget<AnimatedOpacity>(
        find.ancestor(of: box, matching: find.byType(AnimatedOpacity)),
      )
      .opacity;
}

void main() {
  Future<void> show(
    WidgetTester tester,
    List<String> titles, {
    bool lettered = true,
  }) async {
    usePhone(tester, iPhone17Pro);
    await tester.pumpWidget(
      RotorApp(
        root: ListSpec.source(
          title: 'Songs',
          source: (_) => _Rows(titles, lettered: lettered),
        ),
        haptics: FakeHaptics(),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a fast spin shows the highlighted row\'s letter', (
    WidgetTester tester,
  ) async {
    final List<String> titles = _names(300);
    await show(tester, titles);
    expect(_letter(tester), isNull);
    expect(_opacity(tester), isNull);

    await spinWheel(tester, 48, stepsPerSecond: 72);

    final int selected = _state(tester).selectedIndex;
    expect(selected, greaterThan(48));
    expect(_letter(tester), LibrarySorting.indexLetter(titles[selected]));
    expect(_opacity(tester), 1);
    expect(
      find.descendant(
        of: find.byKey(LetterOverlay.boxKey),
        matching: find.text(_letter(tester)!),
      ),
      findsOneWidget,
    );
    // In the middle of the rows.
    final Rect box = tester.getRect(find.byKey(LetterOverlay.boxKey));
    final Rect rows = tester.getRect(find.byKey(ListScreen.rowsKey));
    expect(box.center.dx, closeTo(rows.center.dx, 1));
    expect(box.width, box.height);
  });

  testWidgets('it fades out shortly after the spin stops', (
    WidgetTester tester,
  ) async {
    await show(tester, _names(300));
    await spinWheel(tester, 48, stepsPerSecond: 72);
    expect(_letter(tester), isNotNull);

    await tester.pump(ListScreen.letterHold);
    expect(_letter(tester), isNull);
    // Fading: still drawn, on its way to clear.
    expect(_opacity(tester), 0);
    await tester.pump(ListScreen.letterFade ~/ 2);
    final double fading = tester
        .renderObject<RenderAnimatedOpacity>(
          find.ancestor(
            of: find.byKey(LetterOverlay.boxKey),
            matching: find.byType(AnimatedOpacity),
          ),
        )
        .opacity
        .value;
    expect(fading, greaterThan(0));
    expect(fading, lessThan(1));
    await tester.pumpAndSettle();
    expect(
      tester
          .renderObject<RenderAnimatedOpacity>(
            find.ancestor(
              of: find.byKey(LetterOverlay.boxKey),
              matching: find.byType(AnimatedOpacity),
            ),
          )
          .opacity
          .value,
      0,
    );
  });

  testWidgets('a slow turn after a spin lets it fade, following the row', (
    WidgetTester tester,
  ) async {
    final List<String> titles = _names(300);
    await show(tester, titles);
    await spinWheel(tester, 48, stepsPerSecond: 72);
    await tester.pump(const Duration(milliseconds: 300));

    // Slowing down to one row per step doesn't keep it up.
    await turnWheel(tester, -1, settle: false);
    final int selected = _state(tester).selectedIndex;
    expect(_letter(tester), LibrarySorting.indexLetter(titles[selected]));
    await tester.pump(const Duration(milliseconds: 300));
    expect(_letter(tester), isNull);
  });

  testWidgets('a slow turn shows no letter', (WidgetTester tester) async {
    await show(tester, _names(300));
    await spinWheel(tester, 48, stepsPerSecond: 24);
    expect(_state(tester).selectedIndex, 48);
    expect(_letter(tester), isNull);
    expect(_opacity(tester), isNull);
  });

  testWidgets('a list without letters shows none', (WidgetTester tester) async {
    await show(tester, _names(300), lettered: false);
    await spinWheel(tester, 48, stepsPerSecond: 72);
    expect(_state(tester).selectedIndex, greaterThan(48));
    expect(_letter(tester), isNull);
    expect(_opacity(tester), isNull);
  });

  testWidgets('a list too short to accelerate shows none', (
    WidgetTester tester,
  ) async {
    await show(tester, _names(100));
    await spinWheel(tester, 48, stepsPerSecond: 72);
    expect(_state(tester).selectedIndex, 48);
    expect(_letter(tester), isNull);
  });

  testWidgets('rows that lose their letters hide it at once', (
    WidgetTester tester,
  ) async {
    final List<String> titles = _names(300);
    late _MutableRows source;
    usePhone(tester, iPhone17Pro);
    await tester.pumpWidget(
      RotorApp(
        root: ListSpec.source(
          title: 'Songs',
          source: (_) => source = _MutableRows(titles),
        ),
        haptics: FakeHaptics(),
      ),
    );
    await tester.pumpAndSettle();
    await spinWheel(tester, 48, stepsPerSecond: 72);
    expect(_letter(tester), isNotNull);

    source.dropLetters();
    await tester.pump();

    expect(_letter(tester), isNull);
    expect(_opacity(tester), 0);
  });

  testWidgets('digits show "#"', (WidgetTester tester) async {
    final List<String> titles = <String>[
      for (int i = 0; i < 300; i++) '${i.toString().padLeft(3, '0')} Song',
    ];
    await show(tester, titles);
    await spinWheel(tester, 24, stepsPerSecond: 72);
    expect(_letter(tester), '#');
  });

  group('in the library', () {
    Future<void> openSongs(WidgetTester tester, RotorSettings settings) async {
      usePhone(tester, iPhone17Pro);
      await tester.pumpWidget(
        RotorApp(
          haptics: FakeHaptics(),
          playback: FakePlayback(),
          settings: settings,
          spotify: fakeSpotify(
            auth: FakeSpotifyAuth(loggedIn: true),
            library: FakeSpotifyLibrary(
              savedTrackList: <SpotifyTrack>[
                for (final String name in _names(300).reversed)
                  fakeTrack(name, artist: 'The Band'),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Music, then Songs.
      await pressCenter(tester);
      await turnWheel(tester, 4);
      await pressCenter(tester);
    }

    for (final (LibrarySort sort, String? letter) in <(LibrarySort, String?)>[
      (LibrarySort.title, null),
      (LibrarySort.artist, 'B'),
      (LibrarySort.dateAdded, null),
      (LibrarySort.releaseDate, null),
    ]) {
      testWidgets('Songs by ${sort.label}', (WidgetTester tester) async {
        final RotorSettings settings = RotorSettings.inMemory()
          ..setSort(SortedList.songs, sort);
        await openSongs(tester, settings);
        await spinWheel(tester, 48, stepsPerSecond: 72);
        final ListScreenState state = _state(tester);
        expect(state.selectedIndex, greaterThan(48));
        final String? title = sort == LibrarySort.title
            ? LibrarySorting.indexLetter(_names(300)[state.selectedIndex])
            : null;
        expect(_letter(tester), letter ?? title);
      });
    }
  });
}
