import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/settings/settings_store.dart';

/// An on/off setting.
enum BoolSetting {
  /// A haptic tick on each wheel step that moves.
  haptics(key: 'haptics', defaultValue: true),

  /// A click sound on each wheel step that moves.
  clickSound(key: 'click_sound', defaultValue: true),

  /// Keeping Rotor running in the background while Spotify plays, so the
  /// Live Activity stays current. Its play/pause and next buttons need it:
  /// with it off they're hidden, and a tap on the activity opens Rotor. See
  /// `BackgroundKeepalive`.
  keepalive(key: 'background_keepalive', defaultValue: true),

  /// Bigger text on the screen: list rows and the title bar, and the
  /// theme's Now Playing text. See `RotorTheme.largeText`.
  largeText(key: 'large_text', defaultValue: false);

  const BoolSetting({required this.key, required this.defaultValue});

  /// The key the value is saved under.
  final String key;

  /// The value until the user changes it.
  final bool defaultValue;

  /// Every setting's key, for opening the store.
  static Set<String> get keys => <String>{
    for (final BoolSetting setting in values) setting.key,
  };
}

/// A way to order a library list.
enum LibrarySort {
  /// By name, A to Z.
  title(value: 'title', label: 'Title'),

  /// By when the item was saved to the library, newest first.
  dateAdded(value: 'date_added', label: 'Date Added'),

  /// By release date, newest first.
  releaseDate(value: 'release_date', label: 'Release Date'),

  /// By artist, A to Z.
  artist(value: 'artist', label: 'Artist'),

  /// By publisher, A to Z.
  publisher(value: 'publisher', label: 'Publisher');

  const LibrarySort({required this.value, required this.label});

  /// What's saved for this order.
  final String value;

  /// The name shown in Settings → Sorting.
  final String label;
}

/// A library list whose order the user chooses in Settings → Sorting.
enum SortedList {
  /// Music → Songs.
  songs(
    key: 'sort_songs',
    title: 'Songs',
    options: <LibrarySort>[
      LibrarySort.title,
      LibrarySort.dateAdded,
      LibrarySort.releaseDate,
      LibrarySort.artist,
    ],
    defaultSort: LibrarySort.title,
  ),

  /// Music → Albums.
  albums(
    key: 'sort_albums',
    title: 'Albums',
    options: <LibrarySort>[
      LibrarySort.title,
      LibrarySort.dateAdded,
      LibrarySort.releaseDate,
      LibrarySort.artist,
    ],
    defaultSort: LibrarySort.dateAdded,
  ),

  /// Podcasts.
  podcasts(
    key: 'sort_podcasts',
    title: 'Podcasts',
    options: <LibrarySort>[
      LibrarySort.title,
      LibrarySort.dateAdded,
      LibrarySort.publisher,
    ],
    defaultSort: LibrarySort.dateAdded,
  );

  const SortedList({
    required this.key,
    required this.title,
    required this.options,
    required this.defaultSort,
  });

  /// The key the order is saved under.
  final String key;

  /// The list's name, as in its row in Settings → Sorting.
  final String title;

  /// The orders the list can be shown in, in the order they're offered.
  final List<LibrarySort> options;

  /// The order until the user changes it.
  final LibrarySort defaultSort;

  /// Every list's key, for opening the store.
  static Set<String> get keys => <String>{
    for (final SortedList list in values) list.key,
  };
}

/// One choice in Settings → Sorting: showing [list] in [sort] order.
@immutable
class SortChoice {
  const SortChoice(this.list, this.sort);

  final SortedList list;
  final LibrarySort sort;

  @override
  bool operator ==(Object other) =>
      other is SortChoice && other.list == list && other.sort == sort;

  @override
  int get hashCode => Object.hash(list, sort);
}

/// The user's settings.
///
/// Reads come from the [SettingsStore], or a setting's default when nothing
/// was saved. Changes notify listeners at once and save in the background.
class RotorSettings extends ChangeNotifier {
  RotorSettings(this._store);

  /// Settings kept in memory only, all at their defaults.
  RotorSettings.inMemory() : this(MemorySettingsStore());

  final SettingsStore _store;

  /// Every setting's key, for opening the store.
  static Set<String> get keys => <String>{
    ...BoolSetting.keys,
    ...SortedList.keys,
  };

  // Values changed this launch, so a read never waits on a save.
  final Map<BoolSetting, bool> _changed = <BoolSetting, bool>{};
  final Map<SortedList, LibrarySort> _changedSorts =
      <SortedList, LibrarySort>{};

  /// The settings from the closest [RotorSettingsScope] above [context], or
  /// null. Rebuilds [context] when a setting changes.
  static RotorSettings? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<RotorSettingsScope>()
      ?.notifier;

  /// Like [maybeOf], without rebuilding [context] on changes. For event
  /// handlers.
  static RotorSettings? maybeRead(BuildContext context) =>
      context.getInheritedWidgetOfExactType<RotorSettingsScope>()?.notifier;

  /// Whether [setting] is on.
  bool operator [](BoolSetting setting) =>
      _changed[setting] ?? _store.getBool(setting.key) ?? setting.defaultValue;

  /// Turns [setting] on or off.
  void set(BoolSetting setting, bool value) {
    if (this[setting] == value) {
      return;
    }
    _changed[setting] = value;
    unawaited(_save(setting.key, () => _store.setBool(setting.key, value)));
    notifyListeners();
  }

  /// Turns [setting] off if it's on, and on if it's off.
  void toggle(BoolSetting setting) => set(setting, !this[setting]);

  /// The order [list] is shown in. A saved order the list doesn't offer
  /// reads as its default.
  LibrarySort sortOf(SortedList list) {
    final LibrarySort? changed = _changedSorts[list];
    if (changed != null) {
      return changed;
    }
    final String? saved = _store.getString(list.key);
    for (final LibrarySort sort in list.options) {
      if (sort.value == saved) {
        return sort;
      }
    }
    return list.defaultSort;
  }

  /// Shows [list] in [sort] order, which must be one of its options.
  void setSort(SortedList list, LibrarySort sort) {
    assert(list.options.contains(sort), '${list.title} has no $sort order.');
    if (sortOf(list) == sort) {
      return;
    }
    _changedSorts[list] = sort;
    unawaited(_save(list.key, () => _store.setString(list.key, sort.value)));
    notifyListeners();
  }

  /// Whether [choice] is the order its list is shown in.
  bool isChosen(SortChoice choice) => sortOf(choice.list) == choice.sort;

  Future<void> _save(String key, Future<void> Function() write) async {
    try {
      await write();
    } on Object catch (error, stack) {
      // The setting still changes for this launch; it just isn't kept.
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'rotor settings',
          context: ErrorDescription('while saving $key'),
        ),
      );
    }
  }
}

/// Provides [RotorSettings] to the widgets below it, and rebuilds those that
/// read them with [RotorSettings.maybeOf] when a setting changes.
class RotorSettingsScope extends InheritedNotifier<RotorSettings> {
  const RotorSettingsScope({
    required RotorSettings settings,
    required super.child,
    super.key,
  }) : super(notifier: settings);
}
