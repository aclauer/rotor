import 'package:flutter/foundation.dart';

/// What a screen shows. Selecting a [ListItem] opens one.
///
/// Screens are data: [ListSpec] is a list screen and [EmptySpec] is an empty
/// placeholder. `screenFor` in `lib/src/screens/screen_route.dart` turns a
/// spec into a widget.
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
/// The list screen calls it once when it opens and disposes the source when
/// it closes.
final class ListSpec extends ScreenSpec {
  /// A list of fixed [items].
  const ListSpec({required super.title, required List<ListItem> items})
    : _items = items,
      _source = null;

  /// A list whose rows come from the source [source] makes.
  const ListSpec.source({
    required super.title,
    required ListSource Function() source,
  }) : _items = null,
       _source = source;

  final List<ListItem>? _items;
  final ListSource Function()? _source;

  /// The fixed items, including hidden ones, or null for a [ListSpec.source].
  List<ListItem>? get items => _items;

  /// Makes a new source for the list's rows.
  ListSource createSource() => _source?.call() ?? StaticListSource(_items!);
}

/// A screen with a title bar and nothing else, for menu items that don't
/// do anything yet.
final class EmptySpec extends ScreenSpec {
  const EmptySpec({required super.title});
}

/// One row of a list screen.
@immutable
class ListItem {
  const ListItem({
    required this.title,
    this.detail,
    this.opens,
    bool? showsChevron,
    this.hidden = false,
  }) : _showsChevron = showsChevron;

  /// The text on the left of the row.
  final String title;

  /// Optional short text on the right of the row, such as a count or a
  /// time.
  final String? detail;

  /// The screen the center button opens, or null if selecting the row does
  /// nothing.
  final ScreenSpec? opens;

  final bool? _showsChevron;

  /// Whether the row ends with a chevron. Defaults to whether it [opens] a
  /// screen. Rows that will start playback, such as Shuffle Songs, have
  /// none.
  bool get showsChevron => _showsChevron ?? opens != null;

  /// Whether [StaticListSource] leaves the row out. Used for Now Playing,
  /// which isn't shown until playback exists.
  final bool hidden;
}

/// The rows of a list at one moment.
@immutable
class ListRows {
  const ListRows({
    this.items = const <ListItem>[],
    this.isLoading = false,
    this.error,
  });

  /// Rows not loaded yet: shown as an empty list while loading.
  static const ListRows loading = ListRows(isLoading: true);

  /// The rows loaded so far.
  final List<ListItem> items;

  /// Whether more rows are on their way.
  final bool isLoading;

  /// Why loading stopped, or null. [items] still holds what loaded before.
  final Object? error;
}

/// Where a list screen's rows come from.
///
/// The list screen listens to it, shows [value], and calls [request] as the
/// highlight moves, so a source can load rows a page at a time, as far as
/// the user scrolls. A source belongs to one list screen, which calls
/// [dispose] when it closes.
abstract interface class ListSource implements ValueListenable<ListRows> {
  /// Asks for at least the first [count] rows. A source that already has
  /// them, or has no more, does nothing. Called often: once per highlight
  /// move.
  void request(int count);

  /// Stops loading and frees resources. The source isn't used again.
  void dispose();
}

/// A [ListSource] of fixed rows, such as a menu. It leaves out
/// [ListItem.hidden] rows.
class StaticListSource implements ListSource {
  StaticListSource(List<ListItem> items)
    : value = ListRows(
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
