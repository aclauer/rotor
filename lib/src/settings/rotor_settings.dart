import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/settings/hold_hint_place.dart';
import 'package:rotor/src/settings/settings_store.dart';

/// An on/off setting.
enum BoolSetting {
  /// A haptic tick on each wheel step that moves.
  haptics(key: 'haptics', defaultValue: true),

  /// A click sound on each wheel step that moves.
  clickSound(key: 'click_sound', defaultValue: true),

  /// Going on with similar music after a song from Search. Finding it sends
  /// the song's title and artist to ListenBrainz. See `SimilarPlayback`.
  similarSongs(key: 'similar_songs', defaultValue: true),

  /// Keeping Rotor running in the background while Spotify plays, so the
  /// Live Activity stays current. Its play/pause and next buttons need it:
  /// with it off they're hidden, and a tap on the activity opens Rotor. See
  /// `BackgroundKeepalive`.
  keepalive(key: 'background_keepalive', defaultValue: true),

  /// Bigger text on the screen: list rows and the title bar, and the
  /// theme's Now Playing text. See `RotorTheme.largeText`.
  largeText(key: 'large_text', defaultValue: false),

  /// Playing songs in Rotor itself instead of the Spotify app. Not every
  /// platform can, so read it through `PlayInRotor`.
  playInRotor(key: 'play_in_rotor', defaultValue: true),

  /// Showing the little player on the lock screen, below iOS's own, while
  /// songs play in Rotor itself. See `NowPlayingActivityController`.
  lockScreenCard(key: 'lock_screen_card', defaultValue: true);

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

/// Shows whether an on/off setting is on, for a row that opens a screen
/// about it.
enum SwitchState implements ChoiceSetting {
  similarSongs(BoolSetting.similarSongs);

  const SwitchState(this.setting);

  final BoolSetting setting;

  @override
  String labelIn(RotorSettings settings) => settings[setting] ? 'On' : 'Off';

  @override
  String? shortLabelIn(RotorSettings settings) => null;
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

/// A setting with one of a set of values, such as a list's order. A row
/// that [ListItem.showsChoiceOf] it shows the current value's label as its
/// detail text.
abstract interface class ChoiceSetting {
  /// The name of the current value in [settings], such as "Title".
  String labelIn(RotorSettings settings);

  /// A shorter name for the current value, shown where [labelIn] doesn't
  /// fit, or null when it has none.
  String? shortLabelIn(RotorSettings settings);
}

/// One value of a [ChoiceSetting]. A row that [ListItem.chooses] it shows a
/// check mark while it's current, and the center button makes it current.
abstract interface class SettingChoice {
  /// Whether this is the current value in [settings].
  bool isChosenIn(RotorSettings settings);

  /// Makes this the current value in [settings].
  void chooseIn(RotorSettings settings);
}

/// A library list whose order the user chooses in Settings → Sorting.
enum SortedList implements ChoiceSetting {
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

  @override
  String labelIn(RotorSettings settings) => settings.sortOf(this).label;

  @override
  String? shortLabelIn(RotorSettings settings) => null;
}

/// One choice in Settings → Sorting: showing [list] in [sort] order.
@immutable
class SortChoice implements SettingChoice {
  const SortChoice(this.list, this.sort);

  final SortedList list;
  final LibrarySort sort;

  @override
  bool isChosenIn(RotorSettings settings) => settings.isChosen(this);

  @override
  void chooseIn(RotorSettings settings) => settings.setSort(list, sort);

  @override
  bool operator ==(Object other) =>
      other is SortChoice && other.list == list && other.sort == sort;

  @override
  int get hashCode => Object.hash(list, sort);
}

/// How long the screen stays lit after the last wheel or button input,
/// chosen in Settings → Backlight. After that the screen dims until the next
/// input.
enum BacklightTimer implements SettingChoice {
  /// The screen never dims.
  alwaysOn(value: 'always_on', label: 'Always On'),

  /// Dims after 10 seconds.
  tenSeconds(
    value: '10_seconds',
    label: '10 Seconds',
    timeout: Duration(seconds: 10),
  ),

  /// Dims after 30 seconds.
  thirtySeconds(
    value: '30_seconds',
    label: '30 Seconds',
    timeout: Duration(seconds: 30),
  ),

  /// Dims after a minute.
  oneMinute(
    value: '1_minute',
    label: '1 Minute',
    timeout: Duration(minutes: 1),
  );

  const BacklightTimer({
    required this.value,
    required this.label,
    this.timeout,
  });

  /// What's saved for this choice.
  final String value;

  /// The name shown in Settings → Backlight.
  final String label;

  /// How long the screen stays lit without input, or null to stay lit.
  final Duration? timeout;

  /// The key the choice is saved under.
  static const String key = 'backlight';

  /// The choice until the user changes it.
  static const BacklightTimer defaultTimer = alwaysOn;

  /// The setting itself, for a row that shows the current choice.
  static const ChoiceSetting setting = _BacklightSetting();

  @override
  bool isChosenIn(RotorSettings settings) => settings.backlight == this;

  @override
  void chooseIn(RotorSettings settings) => settings.setBacklight(this);
}

class _BacklightSetting implements ChoiceSetting {
  const _BacklightSetting();

  @override
  String labelIn(RotorSettings settings) => settings.backlight.label;

  @override
  String? shortLabelIn(RotorSettings settings) => null;
}

/// How fast podcast episodes play, chosen in Settings → Podcasts → Speed.
/// It applies to episodes only: songs always play at their own speed.
/// [spotify], the default, leaves the speed to Spotify. A choice is saved
/// by [saved], never by its label, so a label can change.
enum PodcastSpeed implements SettingChoice {
  spotify(null, "Spotify's Setting", shortLabel: 'Spotify'),
  half(0.5, '0.5×'),
  slow(0.8, '0.8×'),
  normal(1, '1×'),
  brisk(1.2, '1.2×'),
  fast(1.5, '1.5×'),
  twice(2, '2×');

  const PodcastSpeed(this.value, this.label, {this.shortLabel});

  /// The playback rate, where 1 is normal speed, or null to leave Spotify's
  /// own speed.
  final double? value;

  /// The name shown in the menu.
  final String label;

  /// The name shown beside the setting where [label] doesn't fit, or null
  /// when [label] is short enough.
  final String? shortLabel;

  /// The key the speed is saved under.
  static const String key = 'podcast_speed';

  /// What's saved for this speed: its rate, such as `1.5`, or `spotify`.
  String get saved => value?.toString() ?? 'spotify';

  /// The speed until the user changes it.
  static const PodcastSpeed defaultSpeed = spotify;

  /// The setting itself, for a row that shows the current speed.
  static const ChoiceSetting setting = _PodcastSpeedSetting();

  @override
  bool isChosenIn(RotorSettings settings) => settings.podcastSpeed == this;

  @override
  void chooseIn(RotorSettings settings) => settings.setPodcastSpeed(this);
}

class _PodcastSpeedSetting implements ChoiceSetting {
  const _PodcastSpeedSetting();

  @override
  String labelIn(RotorSettings settings) => settings.podcastSpeed.label;

  @override
  String? shortLabelIn(RotorSettings settings) =>
      settings.podcastSpeed.shortLabel;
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
    ...HoldHintPlace.keys,
    ...SortedList.keys,
    BacklightTimer.key,
    PodcastSpeed.key,
    chartRangeKey,
    stopwatchLogsKey,
    stopwatchStateKey,
    serialNumberKey,
    engravingKey,
    nowPlayingPanelKey,
  };

  /// The key [chartRange] is saved under.
  static const String chartRangeKey = 'chart_range';

  /// The key [stopwatchLogs] is saved under.
  static const String stopwatchLogsKey = 'stopwatch_logs';

  /// The key [stopwatchState] is saved under.
  static const String stopwatchStateKey = 'stopwatch_state';

  /// The key [serialNumber] is saved under.
  static const String serialNumberKey = 'serial_number';

  /// The key [engraving] is saved under.
  static const String engravingKey = 'engraving';

  /// The key [nowPlayingPanel] is saved under.
  static const String nowPlayingPanelKey = 'now_playing_panel';

  /// How many lines an engraving has.
  static const int engravingLines = 2;

  /// The most characters a line of the engraving holds.
  static const int engravingLineLength = 24;

  // Values changed this launch, so a read never waits on a save.
  final Map<BoolSetting, bool> _changed = <BoolSetting, bool>{};
  final Map<SortedList, LibrarySort> _changedSorts =
      <SortedList, LibrarySort>{};
  BacklightTimer? _changedBacklight;
  PodcastSpeed? _changedSpeed;
  String? _changedChartRange;
  String? _changedPanel;
  String? _changedStopwatchLogs;
  bool _stopwatchLogsChanged = false;
  String? _changedStopwatchState;
  bool _stopwatchStateChanged = false;
  String? _serialNumber;
  List<String>? _changedEngraving;
  final Map<HoldHintPlace, int> _changedHints = <HoldHintPlace, int>{};
  final Set<HoldHintPlace> _hinted = <HoldHintPlace>{};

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

  /// How fast podcast episodes play. A saved speed that isn't offered
  /// reads as the default.
  PodcastSpeed get podcastSpeed {
    final PodcastSpeed? changed = _changedSpeed;
    if (changed != null) {
      return changed;
    }
    final String? saved = _store.getString(PodcastSpeed.key);
    for (final PodcastSpeed speed in PodcastSpeed.values) {
      if (speed.saved == saved) {
        return speed;
      }
    }
    return PodcastSpeed.defaultSpeed;
  }

  /// Plays podcast episodes at [speed].
  void setPodcastSpeed(PodcastSpeed speed) {
    if (podcastSpeed == speed) {
      return;
    }
    _changedSpeed = speed;
    unawaited(
      _save(
        PodcastSpeed.key,
        () => _store.setString(PodcastSpeed.key, speed.saved),
      ),
    );
    notifyListeners();
  }

  // How many hints [place] had. A saved value that isn't a count reads as
  // none.
  int _hintsIn(HoldHintPlace place) =>
      _changedHints[place] ??
      int.tryParse(_store.getString(place.key) ?? '') ??
      0;

  // Nothing shows these counts, so listeners don't hear about them.
  void _setHints(HoldHintPlace place, int count) {
    _changedHints[place] = count;
    unawaited(_save(place.key, () => _store.setString(place.key, '$count')));
  }

  /// Whether a hint may show in [place]: not a second one this launch, nor
  /// after [HoldHintPlace.maxHints], nor once the user knows it.
  bool hintsAtHold(HoldHintPlace place) =>
      !_hinted.contains(place) && _hintsIn(place) < HoldHintPlace.maxHints;

  /// Counts a hint shown in [place].
  void countHoldHint(HoldHintPlace place) {
    _hinted.add(place);
    _setHints(place, _hintsIn(place) + 1);
  }

  /// Ends the hints in [place]: the user held the center button there.
  void endHoldHints(HoldHintPlace place) {
    if (_hintsIn(place) < HoldHintPlace.maxHints) {
      _setHints(place, HoldHintPlace.maxHints);
    }
  }

  /// Whether [choice] is the order its list is shown in.
  bool isChosen(SortChoice choice) => sortOf(choice.list) == choice.sort;

  /// How long the screen stays lit without input. A saved value that isn't
  /// a choice reads as the default.
  BacklightTimer get backlight {
    final BacklightTimer? changed = _changedBacklight;
    if (changed != null) {
      return changed;
    }
    final String? saved = _store.getString(BacklightTimer.key);
    for (final BacklightTimer timer in BacklightTimer.values) {
      if (timer.value == saved) {
        return timer;
      }
    }
    return BacklightTimer.defaultTimer;
  }

  /// Keeps the screen lit for [timer] without input.
  void setBacklight(BacklightTimer timer) {
    if (backlight == timer) {
      return;
    }
    _changedBacklight = timer;
    unawaited(
      _save(
        BacklightTimer.key,
        () => _store.setString(BacklightTimer.key, timer.value),
      ),
    );
    notifyListeners();
  }

  /// The time range last chosen on a Stats chart, as its saved value, or
  /// null before one was chosen. The chart reads it; a value it doesn't
  /// know reads as its default.
  String? get chartRange =>
      _changedChartRange ?? _store.getString(chartRangeKey);

  /// Keeps [range] as the [chartRange]. Nothing listens for it, so it
  /// doesn't notify.
  void setChartRange(String range) {
    if (chartRange == range) {
      return;
    }
    _changedChartRange = range;
    unawaited(
      _save(chartRangeKey, () => _store.setString(chartRangeKey, range)),
    );
  }

  /// What the panel on Now Playing shows, as its saved value, or null before
  /// it was chosen. The screen reads it; a value it doesn't know reads as
  /// its default.
  String? get nowPlayingPanel =>
      _changedPanel ?? _store.getString(nowPlayingPanelKey);

  /// Keeps [panel] as the [nowPlayingPanel]. Nothing listens for it, so it
  /// doesn't notify.
  void setNowPlayingPanel(String panel) {
    if (nowPlayingPanel == panel) {
      return;
    }
    _changedPanel = panel;
    unawaited(
      _save(
        nowPlayingPanelKey,
        () => _store.setString(nowPlayingPanelKey, panel),
      ),
    );
  }

  /// The saved stopwatch logs, as the text `StopwatchLogs` wrote, or null
  /// before any were saved.
  String? get stopwatchLogs => _stopwatchLogsChanged
      ? _changedStopwatchLogs
      : _store.getString(stopwatchLogsKey);

  /// Keeps [logs] as the [stopwatchLogs], or removes them when null. The
  /// stopwatch notifies its own listeners, so this doesn't.
  void setStopwatchLogs(String? logs) {
    _stopwatchLogsChanged = true;
    _changedStopwatchLogs = logs;
    unawaited(
      _save(stopwatchLogsKey, () => _store.setString(stopwatchLogsKey, logs)),
    );
  }

  /// The stopwatch's run in progress, as the text `RotorStopwatch` wrote,
  /// or null when it's reset.
  String? get stopwatchState => _stopwatchStateChanged
      ? _changedStopwatchState
      : _store.getString(stopwatchStateKey);

  /// Keeps [state] as the [stopwatchState], or removes it when null. The
  /// stopwatch notifies its own listeners, so this doesn't.
  void setStopwatchState(String? state) {
    _stopwatchStateChanged = true;
    _changedStopwatchState = state;
    unawaited(
      _save(
        stopwatchStateKey,
        () => _store.setString(stopwatchStateKey, state),
      ),
    );
  }

  /// This install's serial number, shown in Settings → About, or null
  /// until [ensureSerialNumber] makes one. A saved value that isn't a
  /// serial number reads as none.
  String? get serialNumber {
    final String? known = _serialNumber ?? _store.getString(serialNumberKey);
    return known != null && isSerialNumber(known)
        ? _serialNumber = known
        : null;
  }

  /// The [serialNumber], made at random and saved the first time it's
  /// needed. It stays with the app's saved settings, so it survives
  /// relaunches and a backup restored to a phone, and changes only when
  /// they're lost, such as when the app is deleted. It never leaves the
  /// phone.
  String ensureSerialNumber() {
    final String? known = serialNumber;
    if (known != null) {
      return known;
    }
    final String made = makeSerialNumber(Random.secure());
    unawaited(
      _save(serialNumberKey, () => _store.setString(serialNumberKey, made)),
    );
    return _serialNumber = made;
  }

  /// The characters of a serial number: capital letters and digits, without
  /// the ones easily mistaken for others (I, O).
  static const String serialAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ0123456789';

  /// A new serial number from [random], in the iPod's format: 11
  /// characters from [serialAlphabet], the first a digit.
  static String makeSerialNumber(Random random) {
    final StringBuffer serial = StringBuffer()..write(random.nextInt(10));
    for (int i = 1; i < 11; i++) {
      serial.write(serialAlphabet[random.nextInt(serialAlphabet.length)]);
    }
    return serial.toString();
  }

  /// Whether [text] is a serial number [makeSerialNumber] could make.
  static bool isSerialNumber(String text) =>
      RegExp(r'^[0-9][A-HJ-NP-Z0-9]{10}$').hasMatch(text);

  /// The engraving's lines, from Settings → Engraving, each without
  /// surrounding spaces: always [engravingLines] of them, empty when not
  /// set. It never leaves the phone.
  List<String> get engraving {
    final List<String>? changed = _changedEngraving;
    if (changed != null) {
      return changed;
    }
    return _engravingLines(_store.getString(engravingKey) ?? '');
  }

  /// Whether the engraving has any text.
  bool get isEngraved => engraving.any((String line) => line.isNotEmpty);

  /// Sets the engraving to [lines], cut to [engravingLines] lines of at
  /// most [engravingLineLength] characters, or removes it when they're all
  /// empty.
  void setEngraving(List<String> lines) {
    final List<String> clean = _engravingLines(lines.join('\n'));
    if (listEquals(clean, engraving)) {
      return;
    }
    _changedEngraving = clean;
    final String? saved = clean.every((String line) => line.isEmpty)
        ? null
        : clean.join('\n');
    unawaited(_save(engravingKey, () => _store.setString(engravingKey, saved)));
    notifyListeners();
  }

  static List<String> _engravingLines(String text) {
    final List<String> lines = text.split('\n');
    return List<String>.unmodifiable(<String>[
      for (int i = 0; i < engravingLines; i++)
        i < lines.length ? _engravingLine(lines[i]) : '',
    ]);
  }

  static String _engravingLine(String line) {
    final String trimmed = line.trim();
    final Characters characters = trimmed.characters;
    return characters.length <= engravingLineLength
        ? trimmed
        : characters.take(engravingLineLength).toString().trim();
  }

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
