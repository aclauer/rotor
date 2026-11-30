import 'package:flutter/widgets.dart';

import 'package:rotor/src/device/device_layout.dart';
import 'package:rotor/src/haptics/haptics.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/menu/menu_tree.dart';
import 'package:rotor/src/navigation/device_shell.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/screens/screen_route.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The root widget of Rotor.
///
/// It draws the device once, a [DeviceShell] with one click wheel, around
/// a [Navigator] whose routes are the screens. The first screen is [root].
class RotorApp extends StatefulWidget {
  const RotorApp({
    this.theme = RotorTheme.classic,
    this.layout = DeviceLayout.classic,
    this.root = MenuTree.main,
    this.haptics = const SystemHaptics(),
    this.spotify,
    this.playback,
    super.key,
  });

  /// The look of the app. Widgets below read it with [RotorTheme.of].
  final RotorTheme theme;

  /// Where the screen and wheel sit. Widgets below read it with
  /// [DeviceLayout.of].
  final DeviceLayout layout;

  /// The first screen, which MENU and the back gesture never leave.
  final ScreenSpec root;

  /// Plays the tick for each wheel step.
  final Haptics haptics;

  /// The Spotify login and library behind the Music, Podcasts and Settings
  /// menus. Without it, they act as logged out.
  final RotorSpotify? spotify;

  /// Plays selections and handles ⏯ ⏮ ⏭. Without it, selecting a song and
  /// the playback buttons do nothing.
  final Playback? playback;

  @override
  State<RotorApp> createState() => _RotorAppState();
}

class _RotorAppState extends State<RotorApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = widget.theme;
    final RotorSpotify? spotify = widget.spotify;
    final Playback? playback = widget.playback;
    Widget app = RotorThemeScope(
      theme: theme,
      child: DeviceLayoutScope(
        layout: widget.layout,
        child: WidgetsApp(
          title: 'Rotor',
          color: theme.screenBackground,
          debugShowCheckedModeBanner: false,
          navigatorKey: _navigatorKey,
          // The root screen can't be popped, so MENU and the Android back
          // gesture do nothing there, instead of closing the app.
          home: PopScope<Object?>(canPop: false, child: screenFor(widget.root)),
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
                style: theme.listTextStyle,
                child: DeviceShell(
                  navigatorKey: _navigatorKey,
                  haptics: widget.haptics,
                  screen: navigator!,
                ),
              ),
        ),
      ),
    );
    if (playback != null) {
      app = PlaybackScope(playback: playback, child: app);
    }
    return spotify == null ? app : SpotifyScope(spotify: spotify, child: app);
  }
}
