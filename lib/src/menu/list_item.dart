import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/art/item_art.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_retry.dart';
import 'package:rotor/src/stats/charts/stats_charts.dart';

/// What a screen shows. Selecting a [ListItem] opens one.
///
/// Screens are data: [ListSpec] is a list screen, [ClockSpec] the clock,
/// [NowPlayingSpec] the Now Playing screen, [ChartSpec] a Stats chart and
/// [EmptySpec] an empty placeholder. `screenFor` in
/// `lib/src/screens/screen_route.dart` turns a spec into a widget.
@immutable
sealed class ScreenSpec {
  const ScreenSpec({required this.title});

  /// Shown in the title bar.
  final String title;
}

/// A screen that shows a list of rows.
///
/// The rows come from a [ListSource]. A fixed list, such as a menu, uses
/// [ListSpec.new] with [items]. A list loaded later, such as a Spotify
/// library, uses [ListSpec.source] with a function that makes the source.
/// The list screen calls it once when it opens, with its own context so the
/// function can find what it needs above the screen, and disposes the source
/// when it closes.
final class ListSpec extends ScreenSpec {
  /// A list of fixed [items].
  const ListSpec({
    required super.title,
    required List<ListItem> this.items,
    this.art,
    this.longTitle,
  }) : _source = null;

  /// A list whose rows come from the source [source] makes.
  const ListSpec.source({
    required super.title,
    required ListSource Function(BuildContext context) this._source,
    this.art,
    this.longTitle,
  }) : items = null;

  /// A fuller title, such as the title with the artist it belongs to, that
  /// the title bar shows in place of [title] when it fits whole, or null.
  final String? longTitle;

  /// The image the art panel shows for the whole list, whatever row is
  /// highlighted and while it has no rows, such as the song an options
  /// screen is for, or null to show each row's own.
  final ItemArt? art;

  /// The fixed items, including hidden ones, or null for a [ListSpec.source].
  final List<ListItem>? items;

  final ListSource Function(BuildContext context)? _source;

  /// Makes a new source for the list's rows, for the screen at [context].
  ListSource createSource(BuildContext context) =>
      _source?.call(context) ?? StaticListSource(items!);
}

/// A screen with a title bar and nothing else, for menu items that don't
/// do anything yet.
final class EmptySpec extends ScreenSpec {
  const EmptySpec({required super.title});
}

/// The Clock screen: the time, large, with the date below it.
final class ClockSpec extends ScreenSpec {
  const ClockSpec({this.now = DateTime.now}) : super(title: 'Clock');

  /// Where the screen reads the time. Tests and golden images pass a fixed
  /// time.
  final DateTime Function() now;
}

/// The Now Playing screen: what Spotify plays, with its progress.
final class NowPlayingSpec extends ScreenSpec {
  const NowPlayingSpec({this.startingUris = const <String>{}})
    : super(title: 'Now Playing');

  /// The tracks, episodes or contexts just asked to play, if any, such as a
  /// context and its fallbacks. Until Spotify reports one of them as the
  /// track or the context, for a short while, the screen shows nothing
  /// rather than the track before.
  final Set<String> startingUris;
}

/// A full-screen Stats chart: [charts] in order, opened at [index]. The
/// wheel moves between them, so the title bar follows the chart shown.
final class ChartSpec extends ScreenSpec {
  ChartSpec({required this.charts, this.index = 0})
    : assert(index >= 0 && index < charts.length, 'No chart at $index.'),
      super(title: charts[index].title);

  /// Every chart the wheel can move to.
  final List<StatsChart> charts;

  /// The chart shown first. The Charts list has a row per chart in the
  /// same order, so it's also the row that opened it, and the chart screen
  /// returns the index of the chart shown last for the list to highlight.
  final int index;
}

/// One row of a list screen.
@immutable
class ListItem {
  const ListItem({
    required this.title,
    this.detail,
    this.spokenDetail,
    this.opens,
    this.onSelect,
    this.onHold,
    this._showsChevron,
    this.hidden = false,
    this.toggles,
    this.beforeTurningOn,
    this.art,
    this.showsChoiceOf,
    this.chooses,
    this.checked = false,
    this.startsPlayback = false,
    this.speaksDetail = false,
    this.shrinksToFit = false,
    this.dropsDetail = false,
    this.titleFirst = false,
    this.explicit = false,
    this.ignoresHold = false,
  }) : assert(
         !startsPlayback ||
             (opens == null && _showsChevron != true && !checked),
         'A row that starts playback opens no list and ends with its play '
         'marker, not a chevron or a check mark.',
       ),
       assert(
         toggles == null ||
             (opens == null && detail == null && onSelect == null),
         'A toggle row shows its setting as its detail, opens nothing and '
         'has no onSelect.',
       ),
       assert(
         beforeTurningOn == null || toggles != null,
         'Only a toggle row turns something on.',
       ),
       assert(
         showsChoiceOf == null || detail == null,
         'A row that shows a setting has its value as its detail.',
       ),
       assert(
         chooses == null ||
             (opens == null &&
                 detail == null &&
                 onSelect == null &&
                 toggles == null),
         'A choice row shows a check mark as its detail, opens nothing '
         'and has no onSelect.',
       );

  /// The text on the left of the row.
  final String title;

  /// This row with [title] and [detail] in place of its own, if given, and
  /// everything else the same.
  ListItem copyWith({String? title, String? detail}) => ListItem(
    title: title ?? this.title,
    detail: detail ?? this.detail,
    spokenDetail: spokenDetail,
    opens: opens,
    onSelect: onSelect,
    onHold: onHold,
    showsChevron: _showsChevron,
    speaksDetail: speaksDetail,
    shrinksToFit: shrinksToFit,
    dropsDetail: dropsDetail,
    titleFirst: titleFirst,
    hidden: hidden,
    toggles: toggles,
    beforeTurningOn: beforeTurningOn,
    art: art,
    showsChoiceOf: showsChoiceOf,
    chooses: chooses,
    checked: checked,
    startsPlayback: startsPlayback,
    explicit: explicit,
    ignoresHold: ignoresHold,
  );

  /// Optional short text on the right of the row, such as a count or a
  /// time.
  final String? detail;

  /// What a screen reader reads for [detail] when it should say more than
  /// is drawn, such as the artists after a time, or null to read [detail].
  final String? spokenDetail;

  /// The screen the center button opens, or null if selecting the row does
  /// nothing.
  final ScreenSpec? opens;

  /// Called with the list screen's context when the center button is
  /// pressed on the row, instead of opening [opens]. For rows that do
  /// something in place, such as Log In.
  final void Function(BuildContext context)? onSelect;

  /// Called with the list screen's context when the center button is held
  /// on the row, such as to open options for it. Without it, holding the
  /// button and letting go is an ordinary press, unless the row
  /// [ignoresHold].
  final void Function(BuildContext context)? onHold;

  /// Whether holding the center button does nothing on a row without an
  /// [onHold], rather than being an ordinary press. For a row that starts
  /// music, which someone looking for options doesn't ask for.
  final bool ignoresHold;

  final bool? _showsChevron;

  /// Whether the row ends with a chevron. Defaults to whether it [opens] a
  /// screen. Rows that will start playback, such as Shuffle Songs, and rows
  /// with an [onSelect], have none.
  bool get showsChevron => _showsChevron ?? (opens != null && onSelect == null);

  /// Whether the row is left out of the list. [StaticListSource] leaves
  /// hidden rows out; a source made for [ListSpec.source] leaves out its
  /// own.
  final bool hidden;

  /// The on/off setting the row changes, or null. The row shows the
  /// setting as its detail text, On or Off, and the center button turns it
  /// the other way, with one tick.
  final BoolSetting? toggles;

  /// Called with the list screen's context before [toggles] turns on, such
  /// as to ask for a permission. It stays off if this answers false.
  final Future<bool> Function(BuildContext context)? beforeTurningOn;

  /// The row's image for the art panel, such as an album cover, or null
  /// for a menu row, which shows what's playing instead. See
  /// `ListArtPanel`.
  final ItemArt? art;

  /// Whether the row ends with a check mark, for the chosen one of a set of
  /// choices. The check takes the place of the chevron.
  final bool checked;

  /// Whether selecting the row starts playback right away, among rows that
  /// open lists, such as Shuffle Songs in the main menu. The row ends with
  /// a play marker in the chevron's place, so it isn't taken for a menu.
  /// Song and episode rows leave it off: every row of a song list plays, so
  /// a marker on each would say nothing.
  final bool startsPlayback;

  /// Whether a screen reader hears the detail after the title, as
  /// "Title, Detail", for a row whose detail is its value, such as a
  /// label and value row. Other rows are read by their title alone.
  final bool speaksDetail;

  /// Whether the row's text is drawn smaller when the title and the detail
  /// don't fit side by side, instead of cutting one off. For rows of a label
  /// and its value, which mean little without each other.
  final bool shrinksToFit;

  /// Whether the detail is left out when the title wouldn't fit whole beside
  /// it. For rows whose title says what they do, with a detail that only
  /// adds to it.
  final bool dropsDetail;

  /// Whether a long detail gets only the room the title leaves free, and is
  /// left out when that's too little to read. A short one always shows. For
  /// rows told apart by their titles, with a detail that adds to them.
  final bool titleFirst;

  /// Whether the row is an explicit song, marked with a small "E" badge
  /// after its title, as iTunes marks one, so an explicit and a clean
  /// version tell apart. A screen reader hears [explicitLabel] after the
  /// title.
  final bool explicit;

  /// What a screen reader hears after the title of an [explicit] row.
  static const String explicitLabel = 'Explicit';

  /// What a screen reader hears after the title of a row that
  /// [startsPlayback].
  static const String playsHint = 'Plays';

  /// The setting whose current value the row shows as its detail text, such
  /// as a list's order, or null.
  final ChoiceSetting? showsChoiceOf;

  /// The value the row picks for its setting, such as an order for a list,
  /// or null. The row shows [checkMark] while the choice is current, and the
  /// center button makes it current, with one tick.
  final SettingChoice? chooses;

  /// The detail of the current choice among [chooses] rows. The list
  /// screen draws it as a check mark rather than as text.
  static const String checkMark = '\u2713';

  /// Whether the row is the current choice of a choice list: a [checked]
  /// row, or a [chooses] row while its value is current. The row shows a
  /// check mark, and a choice list opens with it highlighted.
  bool isCurrentChoice(RotorSettings? settings) {
    if (checked) {
      return true;
    }
    final SettingChoice? choice = chooses;
    return choice != null && settings != null && choice.isChosenIn(settings);
  }

  /// The detail text to show: On or Off for a row that [toggles] a setting,
  /// the value of the setting a row [showsChoiceOf], a [checkMark] on the
  /// current [chooses] row, and [detail] for any other row. Rows that show a
  /// setting show nothing without [settings].
  String? detailFor(RotorSettings? settings) {
    final BoolSetting? setting = toggles;
    final ChoiceSetting? shown = showsChoiceOf;
    final SettingChoice? choice = chooses;
    if (setting == null && shown == null && choice == null) {
      return detail;
    }
    if (settings == null) {
      return null;
    }
    if (setting != null) {
      return settings[setting] ? 'On' : 'Off';
    }
    if (shown != null) {
      return shown.labelIn(settings);
    }
    return choice!.isChosenIn(settings) ? checkMark : null;
  }

  /// A shorter text to show where [detailFor] doesn't fit, or null when the
  /// row has none.
  String? shortDetailFor(RotorSettings? settings) =>
      settings == null ? null : showsChoiceOf?.shortLabelIn(settings);
}

/// The rows of a list at one moment.
///
/// A list is in one of these states:
/// - loading the first rows: no [items], [isLoading] true
/// - loading more: some [items], [isLoading] true
/// - complete: [items], [isLoading] false, no [error]
/// - failed: [error] set and [isLoading] false, with any [items] that
///   loaded before. The list screen keeps showing those rows, with
///   [errorMessage] below them.
///
/// A complete list with no [items] shows [emptyMessage], if given,
/// centered on the screen.
@immutable
class ListRows {
  const ListRows({
    this.items = const <ListItem>[],
    this.isLoading = false,
    this.error,
    this.errorMessage,
    this.emptyMessage,
    this.note,
    this.order = 0,
    this.start = 0,
    this.letters,
  }) : assert(
         letters == null || letters.length == items.length,
         'letters has one letter per row.',
       ),
       assert(
         error == null || !isLoading,
         'An error stops loading: isLoading must be false.',
       ),
       assert(
         errorMessage == null || error != null,
         'errorMessage needs an error.',
       );

  /// Rows not loaded yet: shown as an empty list while loading.
  static const ListRows loading = ListRows(isLoading: true);

  /// What the list screen shows for an error without an [errorMessage].
  static const String defaultErrorMessage = "Couldn't load this list";

  /// The rows loaded so far. They never include hidden rows.
  final List<ListItem> items;

  /// Whether more rows are on their way.
  final bool isLoading;

  /// Why loading stopped, or null. [items] still holds what loaded before.
  /// The next [ListSource.request] for more rows than [items] retries.
  final Object? error;

  /// A short message for the user about [error], such as "This playlist
  /// can't be opened". Null shows [defaultErrorMessage].
  final String? errorMessage;

  /// Whether trying again after [error] can help. When it can and there are
  /// no [items], the list screen offers it.
  bool get canRetry => switch (error) {
    null => false,
    final Object error => offersRetry(error),
  };

  /// What a complete list with no [items] says, such as "No songs", or
  /// null to show nothing.
  final String? emptyMessage;

  /// Text below the rows, wrapped, such as why a screen asks something, or
  /// null. Text too long for the space left is drawn smaller, never cut off.
  /// For a short list that leaves room for it: it doesn't scroll with the
  /// rows.
  final String? note;

  /// Which order the rows are in. A source that puts its rows in a new
  /// order changes it, and the list screen then goes back to the [start], so
  /// the highlight never lands on a different item.
  final int order;

  /// The row the highlight starts on, when the list opens and in a new
  /// [order]. The rows above it are in view then.
  final int start;

  /// The letter each row is filed under, one per item, for a list in
  /// alphabetical order, or null for a list in any other order. While the
  /// wheel spins fast, the list screen shows the highlighted row's letter.
  final List<String>? letters;

  /// These rows, in the order numbered [order].
  ListRows inOrder(int order) => order == this.order
      ? this
      : ListRows(
          items: items,
          isLoading: isLoading,
          error: error,
          errorMessage: errorMessage,
          emptyMessage: emptyMessage,
          note: note,
          order: order,
          start: start,
          letters: letters,
        );
}

/// Where a list screen's rows come from.
///
/// The list screen listens to it, shows [value], and calls [request] as the
/// highlight moves, so a source can load rows a page at a time, as far as
/// the user scrolls. A source belongs to one list screen, which calls
/// [dispose] when it closes.
///
/// The rules a source follows:
/// - [value]'s items never include [ListItem.hidden] rows.
/// - When loading fails, it sets [ListRows.error] and clears
///   [ListRows.isLoading], keeping the rows it had.
/// - [request] after an error retries, if it asks for more rows than the
///   source has, unless the error can't go away by trying again (such as a
///   playlist Spotify won't share).
/// - It may ignore requests for a short while after a failure. The list
///   screen calls [request] after an error only when the user turns past
///   the last row, once per [value], or presses the center button on a
///   list with no rows. So a source that ignores a
///   retry gives the screen a new [value] with the same rows and notifies
///   its listeners, and a later turn can try again.
/// - It may notify listeners at any time, including from inside [request].
abstract interface class ListSource implements ValueListenable<ListRows> {
  /// Asks for at least the first [count] rows. A source that already has
  /// them, has no more, or is already loading them does nothing. After an
  /// error, it tries again, unless trying again can't help. Called often:
  /// once per highlight move, and when a turn reaches the last row loaded
  /// so far.
  void request(int count);

  /// Stops loading and frees resources. The source isn't used again.
  void dispose();
}

/// A [ListSource] of fixed rows, such as a menu. It leaves out
/// [ListItem.hidden] rows. It can have a [ListRows.note].
class StaticListSource implements ListSource {
  StaticListSource(List<ListItem> items, {String? note})
    : value = ListRows(
        note: note,
        items: List<ListItem>.unmodifiable(
          items.where((ListItem item) => !item.hidden),
        ),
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
