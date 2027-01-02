import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:rotor/src/playback/playback.dart';

/// Rotor's home screen widget.
///
/// The real one is [MethodChannelHomeWidget]; tests use a fake. No method
/// throws.
abstract interface class HomeWidget {
  /// Whether the user has the widget on the home screen.
  Future<bool> isAdded();

  /// Shows [player] as what plays now, with its [cover] as encoded image
  /// bytes. Without one, the widget keeps the cover it has if it's the same
  /// image. Completes once it's saved, so a redraw after that shows it.
  Future<void> show(PlayerState player, {Uint8List? cover});

  /// Shows the track it has as the last one played, for when Rotor no
  /// longer knows what plays.
  Future<void> showLastPlayed();

  /// Removes the track.
  Future<void> clear();

  /// Answers the widget's buttons. It returns whether the button could do
  /// its job; if not, the widget stops offering them.
  set onCommand(Future<bool> Function(HomeWidgetCommand command) handler);

  /// Called when a widget with no track to show was drawn, such as one just
  /// added.
  set onEmpty(void Function() handler);

  /// Each tap on the widget while it shows a track, including the one that
  /// launched Rotor.
  Stream<void> get taps;
}

/// A button on the home screen widget.
enum HomeWidgetCommand { playPause, next, previous }

/// [HomeWidget] on the channel of the Swift bridge
/// (`ios/Runner/HomeWidgetBridge.swift`). Where there is no bridge (Android,
/// and tests), nothing happens.
class MethodChannelHomeWidget implements HomeWidget {
  MethodChannelHomeWidget({
    this.channel = const MethodChannel('rotor/home_widget'),
  }) {
    channel.setMethodCallHandler(_handle);
    unawaited(_takeLaunchTap());
  }

  final MethodChannel channel;

  // Not a broadcast stream: a tap that comes before anyone listens is kept.
  final StreamController<void> _taps = StreamController<void>();
  Future<bool> Function(HomeWidgetCommand command)? _onCommand;
  void Function()? _onEmpty;

  @override
  Stream<void> get taps => _taps.stream;

  @override
  set onCommand(Future<bool> Function(HomeWidgetCommand command) handler) =>
      _onCommand = handler;

  @override
  set onEmpty(void Function() handler) => _onEmpty = handler;

  @override
  Future<bool> isAdded() async => await _call<bool>('isAdded') ?? false;

  @override
  Future<void> show(PlayerState player, {Uint8List? cover}) => _call<void>(
    'show',
    <String, Object?>{
      'title': player.trackName,
      'artist': player.artistName,
      'album': player.albumName,
      'durationMs': player.duration.inMilliseconds,
      'positionMs': player.position.inMilliseconds,
      'positionAtMs': (player.reportedAt ?? clock.now()).millisecondsSinceEpoch,
      'speed': player.playbackSpeed > 0 ? player.playbackSpeed : 1.0,
      'isPaused': player.isPaused,
      'trackUri': player.trackUri,
      'imageId': player.imageRef,
      'cover': cover,
    },
  );

  @override
  Future<void> showLastPlayed() => _call<void>('showLastPlayed');

  @override
  Future<void> clear() => _call<void>('clear');

  Future<Object?> _handle(MethodCall call) async {
    switch (call.method) {
      case 'command':
        final HomeWidgetCommand? command = HomeWidgetCommand.values
            .asNameMap()[call.arguments];
        return command != null && (await _onCommand?.call(command) ?? false);
      case 'empty':
        _onEmpty?.call();
        return null;
      case 'tapped':
        _taps.add(null);
        return true;
      default:
        throw MissingPluginException();
    }
  }

  Future<void> _takeLaunchTap() async {
    if (await _call<bool>('takeTap') ?? false) {
      _taps.add(null);
    }
  }

  Future<T?> _call<T>(String method, [Map<String, Object?>? arguments]) async {
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

/// Keeps the home screen widget in line with [Playback].
///
/// The widget says "Now Playing" only while Rotor knows it: connected, with
/// a player state from this connection. Once the connection goes, such as
/// when Rotor is suspended in the background, the track becomes the last one
/// played.
///
/// iOS limits how often a widget redraws, so it's only told about changes
/// that show: not the position moving on, and a new track together with its
/// cover when that comes within [coverWait]. While no widget is added, it's
/// told nothing.
class HomeWidgetController {
  HomeWidgetController({
    required this._playback,
    required this._widget,
    required this._loggedIn,
    this._refresh,
  }) {
    _widget.onCommand = _run;
    _widget.onEmpty = _drawnEmpty;
    _playback.state.addListener(_changed);
    _loggedIn.addListener(_loginChanged);
    // What it shows is from before this launch.
    unawaited(_widget.showLastPlayed());
    _changed();
  }

  /// How long a new track waits for its cover before it shows without it.
  static const Duration coverWait = Duration(seconds: 1);

  /// How far a position may be from where the widget has it before that
  /// counts as a seek.
  static const Duration seekTolerance = Duration(seconds: 2);

  /// How often a track that plays on without a change is asked for and saved
  /// again. Only a state received since counts: the widget stops saying a
  /// track plays when it has none this recent.
  static const Duration confirmEvery = Duration(minutes: 10);

  /// How long a button may take. The widget waits for the answer.
  static const Duration commandTimeout = Duration(seconds: 5);

  /// How long a button that worked then waits for its result to be saved.
  /// iOS redraws the widget as soon as it's answered.
  static const Duration resultWait = Duration(milliseconds: 1500);

  /// The least time between two answers to a widget drawn without a track,
  /// and how long such a widget counts as proof that one is added, since iOS
  /// may list a new one late.
  static const Duration emptyInterval = Duration(minutes: 1);

  final Playback _playback;
  final HomeWidget _widget;
  final ValueListenable<bool> _loggedIn;

  /// Asks the player what plays now, if it can. The answer comes as a new
  /// state in [_playback].
  final Future<void> Function()? _refresh;

  /// When the connection was last missing. A player state from before then
  /// says nothing about now.
  DateTime? _disconnectedAt;

  /// The state the widget shows as playing now, or null when it shows none,
  /// and whether it has the cover.
  PlayerState? _shown;
  bool _shownCover = false;

  /// The last cover loaded, and the image it's for.
  String? _coverRef;
  Uint8List? _cover;

  Timer? _confirmation;

  /// The buttons that wait for their results to be saved, how many were
  /// pressed since the first of them, and how many changes came since then.
  /// Each button waits for all of them, so quick presses end on the last
  /// one's result.
  final List<Completer<void>> _waiting = <Completer<void>>[];
  int _presses = 0;
  int _changes = 0;

  /// The last player state received.
  PlayerState? _received;

  /// When a widget was last drawn without a track, and when and with which
  /// track that was last answered.
  DateTime? _emptyAt;
  DateTime? _emptyAnsweredAt;
  String? _emptyAnsweredWith;

  bool _syncing = false;
  bool _dirty = false;
  bool _disposed = false;

  bool get _connected =>
      _playback.state.value.connection == PlaybackConnection.connected;

  void _loginChanged() {
    if (_loggedIn.value) {
      _changed();
    } else {
      _forget();
      unawaited(_widget.clear());
    }
  }

  void _changed() {
    if (!_connected) {
      _disconnectedAt = clock.now();
    }
    final PlayerState? player = _playback.state.value.player;
    if (player != null && player != _received) {
      if (_waiting.isNotEmpty && !_looksSame(_received, player)) {
        _changes++;
      }
      _received = player;
    }
    unawaited(_sync());
  }

  /// A widget has no track to show, such as one just added: saves what
  /// plays for it. At most once for each track and in each [emptyInterval],
  /// so a widget that can't get the track doesn't ask forever.
  void _drawnEmpty() {
    final DateTime now = clock.now();
    _emptyAt = now;
    final PlayerState? player = _playback.state.value.player;
    final DateTime? answeredAt = _emptyAnsweredAt;
    if (!_connected ||
        player == null ||
        !player.hasTrack ||
        player.trackUri == _emptyAnsweredWith ||
        (answeredAt != null && now.difference(answeredAt) < emptyInterval)) {
      return;
    }
    _emptyAnsweredAt = now;
    _emptyAnsweredWith = player.trackUri;
    _forget();
    _changed();
  }

  /// Whether a widget is added, or was just drawn.
  Future<bool> _isAdded() async {
    final DateTime? emptyAt = _emptyAt;
    return (emptyAt != null &&
            clock.now().difference(emptyAt) < emptyInterval) ||
        await _widget.isAdded();
  }

  /// Brings the widget in line with the playback, one platform call at a
  /// time. A change while it runs makes it go again.
  Future<void> _sync() async {
    if (_syncing) {
      _dirty = true;
      return;
    }
    _syncing = true;
    try {
      do {
        _dirty = false;
        await _syncOnce();
      } while (_dirty && !_disposed);
    } finally {
      _syncing = false;
    }
  }

  Future<void> _syncOnce() async {
    if (_disposed || !_loggedIn.value) {
      return;
    }
    if (!_connected) {
      if (_shown != null) {
        _forget();
        await _widget.showLastPlayed();
      }
      return;
    }
    final PlayerState? player = _playback.state.value.player;
    if (player == null || _isOutdated(player)) {
      return;
    }
    if (!player.hasTrack) {
      _forget();
      await _widget.clear();
      return;
    }
    final String? imageRef = player.imageRef;
    final bool isChange = !_looksSame(_shown, player);
    if (!isChange &&
        (_shownCover || imageRef == null) &&
        !_isConfirmation(player)) {
      _answerPresses();
      return;
    }
    if (!await _isAdded()) {
      // One added again later is new, whatever plays then.
      _emptyAnsweredWith = null;
      if (_shown != null) {
        _forget();
        await _widget.clear();
      }
      // There's nothing to save for them.
      _answerPresses();
      return;
    }
    if (imageRef != null && imageRef != _coverRef) {
      await _loadCover(imageRef);
    }
    if (_playback.state.value.player != player ||
        !_connected ||
        !_loggedIn.value) {
      // Something newer to show.
      _dirty = true;
      return;
    }
    final Uint8List? cover = imageRef == _coverRef ? _cover : null;
    if (!isChange && cover == null && !_isConfirmation(player)) {
      _answerPresses();
      return;
    }
    _shown = player;
    _shownCover = cover != null;
    _confirmation?.cancel();
    _confirmation = player.isPaused || _refresh == null
        ? null
        : Timer.periodic(confirmEvery, (_) => unawaited(_refresh()));
    await _widget.show(player, cover: cover);
    if (_playback.state.value.player == player) {
      _answerPresses();
    }
  }

  /// Lets the buttons answer, once the widget has what changed for the last
  /// of them.
  void _answerPresses() {
    if (_changes < _presses) {
      return;
    }
    for (final Completer<void> waiting in _waiting) {
      if (!waiting.isCompleted) {
        waiting.complete();
      }
    }
  }

  /// Whether [player] says that the track shown still plays, long enough
  /// after the widget last heard so.
  bool _isConfirmation(PlayerState player) {
    final DateTime? from = _shown?.reportedAt;
    final DateTime? to = player.reportedAt;
    return !player.isPaused &&
        from != null &&
        to != null &&
        to.difference(from) >= confirmEvery;
  }

  /// The widget shows nothing as playing now.
  void _forget() {
    _shown = null;
    _confirmation?.cancel();
    _confirmation = null;
  }

  bool _isOutdated(PlayerState player) {
    final DateTime? disconnectedAt = _disconnectedAt;
    final DateTime? reportedAt = player.reportedAt;
    return disconnectedAt != null &&
        reportedAt != null &&
        reportedAt.isBefore(disconnectedAt);
  }

  /// Loads the cover, for up to [coverWait], or not waiting for one that has
  /// to load while a button waits. One that comes later is shown then, if
  /// it's still the right one.
  Future<void> _loadCover(String imageRef) async {
    final Future<void> loaded = _playback.fetchImage(imageRef).then((
      Uint8List? cover,
    ) {
      if (cover != null &&
          !_disposed &&
          _playback.state.value.player?.imageRef == imageRef) {
        _coverRef = imageRef;
        _cover = cover;
        _changed();
      }
    });
    await loaded.timeout(
      _waiting.isEmpty ? coverWait : Duration.zero,
      onTimeout: () {},
    );
  }

  /// Whether the widget looks the same with [shown] and, later, [player].
  /// While playing, the position moves on in the widget by itself.
  static bool _looksSame(PlayerState? shown, PlayerState player) {
    if (shown == null ||
        shown.trackUri != player.trackUri ||
        shown.trackName != player.trackName ||
        shown.artistName != player.artistName ||
        shown.albumName != player.albumName ||
        shown.imageRef != player.imageRef ||
        shown.duration != player.duration ||
        shown.isPaused != player.isPaused ||
        (!player.isPaused && shown.playbackSpeed != player.playbackSpeed)) {
      return false;
    }
    Duration expected = shown.position;
    final DateTime? from = shown.reportedAt;
    final DateTime? to = player.reportedAt;
    if (!shown.isPaused && from != null && to != null) {
      expected += to.difference(from) * shown.playbackSpeed;
    }
    return (player.position - expected).abs() < seekTolerance;
  }

  /// Does what a button on the widget asks, through the same playback as
  /// the wheel. Only while connected: connecting may switch to the Spotify
  /// app, which can't be done from the home screen.
  ///
  /// iOS redraws the widget when this answers, so it first waits for what the
  /// button changed to be saved, for up to [resultWait]. A button may also
  /// change nothing that shows.
  Future<bool> _run(HomeWidgetCommand command) async {
    if (_disposed || !_connected || !_loggedIn.value) {
      return false;
    }
    if (_waiting.isEmpty) {
      _presses = 0;
      _changes = 0;
    }
    _presses++;
    final Completer<void> changed = Completer<void>();
    _waiting.add(changed);
    final Future<void> done = switch (command) {
      HomeWidgetCommand.playPause => _playback.togglePlayPause(),
      HomeWidgetCommand.next => _playback.skipNext(),
      HomeWidgetCommand.previous => _playback.skipPrevious(),
    };
    await done.timeout(commandTimeout, onTimeout: () {});
    if (_connected) {
      await changed.future.timeout(resultWait, onTimeout: () {});
    }
    _waiting.remove(changed);
    return _connected;
  }

  void dispose() {
    _disposed = true;
    _forget();
    _playback.state.removeListener(_changed);
    _loggedIn.removeListener(_loginChanged);
  }
}
