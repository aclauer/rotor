import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/battery/battery.dart';
import 'package:rotor/src/device/device_layout.dart';
import 'package:rotor/src/extras/stopwatch.dart';
import 'package:rotor/src/feedback/click_sound.dart';
import 'package:rotor/src/feedback/wheel_feedback.dart';
import 'package:rotor/src/haptics/haptics.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/lyrics/lyrics_library.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/menu/menu_tree.dart';
import 'package:rotor/src/navigation/device_shell.dart';
import 'package:rotor/src/navigation/screen_stack.dart';
import 'package:rotor/src/playback/counted_playback.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/screens/clock_screen.dart';
import 'package:rotor/src/screens/screen_route.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The root widget of Rotor.
///
/// It draws the device once, a [DeviceShell] with one click wheel, around
/// a [Navigator] whose routes are the screens. The first screen is [root].
///
/// Each wheel step that moves plays a [WheelFeedback]: the haptic tick and
/// the click sound, as the [settings] allow.
class RotorApp extends StatefulWidget {
  const RotorApp({
    this.theme = RotorTheme.classic,
    this.layout = DeviceLayout.classic,
    this.root = MenuTree.main,
    this.haptics = const SystemHaptics(),
    this.clickSound = const SilentClickSound(),
    this.settings,
    this.spotify,
    this.playback,
    this.battery,
    this.lyrics,
    this.stopwatch,
    this.nowPlayingRequests,
    super.key,
  });

  /// The look of the app. Widgets below read it with [RotorTheme.of]. With
  /// the Large Text setting on, they read [RotorTheme.largeText] of it.
  final RotorTheme theme;

  /// Where the screen and wheel sit. Widgets below read it with
  /// [DeviceLayout.of].
  final DeviceLayout layout;

  /// The first screen, which MENU and the back gesture never leave.
  final ScreenSpec root;

  /// Plays the haptic tick for each wheel step, while the setting is on.
  final Haptics haptics;

  /// Plays the click for each wheel step, while the setting is on. Silent
  /// unless given: `main` passes an [AudioClickSound].
  final ClickSound clickSound;

  /// The user's settings. Defaults to settings kept in memory, at their
  /// defaults. Read once: the app keeps the first settings it's given.
  final RotorSettings? settings;

  /// The Spotify login and library behind the Music, Podcasts and Settings
  /// menus. Without it, they act as logged out.
  final RotorSpotify? spotify;

  /// Plays selections and handles ⏯ ⏮ ⏭. Without it, selecting a song and
  /// the playback buttons do nothing.
  final Playback? playback;

  /// The phone's battery, shown in the title bar. Without it, the title bar
  /// shows no battery.
  final BatterySource? battery;

  /// Finds and keeps the lyrics Now Playing shows. Without it, the center
  /// button shows none there.
  final LyricsLibrary? lyrics;

  /// The stopwatch in Extras. Defaults to one the app makes, which keeps
  /// its logs in [settings]. Read once, like [settings].
  final RotorStopwatch? stopwatch;

  /// Asks to open Now Playing from outside the app, such as a tap on the
  /// home screen widget. Read once, like [settings].
  final Stream<void>? nowPlayingRequests;

  @override
  State<RotorApp> createState() => _RotorAppState();
}

class _RotorAppState extends State<RotorApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  final ScreenStack _screens = ScreenStack();
  late final bool _ownsSettings;
  late final RotorSettings _settings;
  late WheelFeedback _feedback;
  late final RotorStopwatch _stopwatch;
  BatteryMonitor? _battery;
  CountedPlayback? _playback;
  StreamSubscription<void>? _nowPlayingRequests;

  @override
  void initState() {
    super.initState();
    _ownsSettings = widget.settings == null;
    _settings = widget.settings ?? RotorSettings.inMemory();
    _feedback = _createFeedback();
    _stopwatch = widget.stopwatch ?? RotorStopwatch(settings: _settings);
    _battery = _createBatteryMonitor();
    _playback = _createPlayback();
    // After the first frame, when there's a navigator to open it on.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _nowPlayingRequests = widget.nowPlayingRequests?.listen(
          (_) => _openNowPlaying(),
        );
      }
    });
    // Loads the clock's date formats after the first frame, so opening
    // Clock doesn't stutter and startup isn't slower.
    WidgetsBinding.instance.addPostFrameCallback((_) => warmUpClockFormats());
  }

  /// Opens Now Playing over the current screen, unless it's already there.
  void _openNowPlaying() {
    final Route<Object?>? top = _screens.top;
    if (top is ScreenRoute && top.spec is NowPlayingSpec) {
      return;
    }
    unawaited(
      _navigatorKey.currentState?.push(
        ScreenRoute<void>(const NowPlayingSpec()),
      ),
    );
  }

  WheelFeedback _createFeedback() => WheelFeedback(
    settings: _settings,
    haptics: widget.haptics,
    sound: widget.clickSound,
  );

  CountedPlayback? _createPlayback() => switch (widget.playback) {
    final Playback playback => CountedPlayback(playback),
    null => null,
  };

  BatteryMonitor? _createBatteryMonitor() {
    final BatterySource? source = widget.battery;
    return source == null ? null : (BatteryMonitor(source)..start());
  }

  @override
  void didUpdateWidget(RotorApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.haptics != widget.haptics ||
        oldWidget.clickSound != widget.clickSound) {
      _feedback = _createFeedback();
    }
    if (oldWidget.playback != widget.playback) {
      _playback = _createPlayback();
    }
    if (oldWidget.battery != widget.battery) {
      _battery?.dispose();
      _battery = _createBatteryMonitor();
    }
  }

  @override
  void dispose() {
    unawaited(_nowPlayingRequests?.cancel());
    _battery?.dispose();
    // A stopwatch the app made itself is its own to dispose.
    if (widget.stopwatch == null) {
      _stopwatch.dispose();
    }
    // Settings the app made itself are its own to dispose.
    if (_ownsSettings) {
      _settings.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = widget.theme;
    final RotorSpotify? spotify = widget.spotify;
    final Playback? playback = _playback;
    // The Large Text setting swaps in a bigger theme, so every screen gets
    // it through RotorTheme.of.
    Widget app = ListenableBuilder(
      listenable: _settings,
      builder: (BuildContext context, Widget? child) => RotorThemeScope(
        theme: _settings[BoolSetting.largeText] ? theme.largeText() : theme,
        child: child!,
      ),
      child: DeviceLayoutScope(
        layout: widget.layout,
        child: RotorSettingsScope(
          settings: _settings,
          child: StopwatchScope(
            stopwatch: _stopwatch,
            child: WheelFeedbackScope(
              feedback: _feedback,
              child: WidgetsApp(
                title: 'Rotor',
                color: theme.screenBackground,
                debugShowCheckedModeBanner: false,
                navigatorKey: _navigatorKey,
                navigatorObservers: <NavigatorObserver>[_screens],
                // The root screen can't be popped, so MENU and the Android
                // back gesture do nothing there, instead of closing the
                // app.
                home: PopScope<Object?>(
                  canPop: false,
                  child: screenFor(widget.root),
                ),
                pageRouteBuilder:
                    <T>(RouteSettings settings, WidgetBuilder builder) =>
                        PageRouteBuilder<T>(
                          settings: settings,
                          pageBuilder: (
                            BuildContext context,
                            Animation<double> animation,
                            Animation<double> secondaryAnimation,
                          ) => builder(context),
                        ),
                builder: (BuildContext context, Widget? navigator) =>
                    DefaultTextStyle(
                      style: RotorTheme.of(context).listTextStyle,
                      child: DeviceShell(
                        navigatorKey: _navigatorKey,
                        screens: _screens,
                        haptics: _feedback,
                        screen: navigator!,
                      ),
                    ),
              ),
            ),
          ),
        ),
      ),
    );
    final BatteryMonitor? battery = _battery;
    if (battery != null) {
      app = BatteryScope(battery: battery, child: app);
    }
    final LyricsLibrary? lyrics = widget.lyrics;
    if (lyrics != null) {
      app = LyricsScope(lyrics: lyrics, child: app);
    }
    if (playback != null) {
      app = PlaybackScope(playback: playback, child: app);
    }
    return spotify == null ? app : SpotifyScope(spotify: spotify, child: app);
  }
}
