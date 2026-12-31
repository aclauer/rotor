import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/battery/battery.dart';
import 'package:rotor/src/device/status_icons.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/screens/hold_hint.dart';
import 'package:rotor/src/theme/rotor_theme.dart';
import 'package:rotor/src/theme/text_direction.dart';

/// The bar across the top of the screen, with the screen's title centered,
/// the play indicator on the left and the battery on the right.
///
/// The indicator follows the [Playback] in the [PlaybackScope]: ▶ while a
/// track plays, ❚❚ while one is paused, and nothing when no track is loaded
/// or there's no playback. The battery follows the [BatteryScope], and shows
/// only while the phone reports a battery.
///
/// Both sides keep the same width whether their icon shows or not, so the
/// title stays centered and still, and ellipsizes between them.
///
/// A [longTitle], such as the title with what it belongs to, shows in
/// place of [title] when it fits on the line whole; otherwise [title]
/// shows, so the bar never cuts the context into the screen's own name.
///
/// While [showsHoldHint], the hint about holding the center button stands
/// in the title's place, in a lighter style so it isn't taken for one, and
/// a screen reader reads it out.
class TitleBar extends StatelessWidget {
  const TitleBar({
    required this.title,
    this.longTitle,
    this.showsHoldHint = false,
    super.key,
  });

  /// The name of the current screen.
  final String title;

  /// A fuller name shown only when it fits whole, or null.
  final String? longTitle;

  /// Whether [HoldHint.text] shows instead of the title.
  final bool showsHoldHint;

  /// The title shown in [width] with [style], the style the text is drawn
  /// with: [longTitle] if it fits on one line, else [title].
  static String _shownTitle(
    String title,
    String? longTitle,
    TextStyle style,
    double width,
  ) {
    if (longTitle == null) {
      return title;
    }
    final TextPainter painter = TextPainter(
      text: TextSpan(text: longTitle, style: style),
      maxLines: 1,
      textDirection: TextDirection.ltr,
      textScaler: TextScaler.noScaling,
    )..layout(maxWidth: width);
    final bool fits = !painter.didExceedMaxLines;
    painter.dispose();
    return fits ? longTitle : title;
  }

  /// The width of each side of the bar, beside the title.
  static const double sideWidth = 34;

  /// The space between the left edge of the screen and the play indicator.
  static const double playIndicatorInset = 9;

  /// The space between the right edge of the screen and the battery.
  static const double batteryInset = 6.5;

  /// The play indicator, while it shows.
  static const Key playIndicatorKey = Key('titleBar.playIndicator');

  /// The battery, while it shows.
  static const Key batteryKey = Key('titleBar.battery');

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final Playback? playback = PlaybackScope.maybeOf(context);
    final ValueListenable<BatteryReading?>? battery = BatteryScope.maybeOf(
      context,
    );
    return SizedBox(
      height: theme.titleBarHeight,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: theme.titleBarGradient,
          border: Border(bottom: BorderSide(color: theme.titleBarDividerColor)),
        ),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: sideWidth,
              child: playback == null
                  ? null
                  : _PlayIndicatorView(playback: playback, theme: theme),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (BuildContext context, BoxConstraints constraints) {
                  final TextStyle style = showsHoldHint
                      ? theme.titleHintTextStyle
                      : theme.titleTextStyle;
                  final String shown = _shownTitle(
                    showsHoldHint ? HoldHint.shortText : title,
                    showsHoldHint ? HoldHint.text : longTitle,
                    DefaultTextStyle.of(context).style
                        .merge(style)
                        .merge(
                          MediaQuery.boldTextOf(context)
                              ? const TextStyle(fontWeight: FontWeight.bold)
                              : null,
                        ),
                    constraints.maxWidth,
                  );
                  final Widget text = Center(
                    child: Text(
                      shown,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: directionOf(shown),
                      // The bar has a fixed height, so its text doesn't
                      // grow with the text size setting.
                      textScaler: TextScaler.noScaling,
                      style: style,
                    ),
                  );
                  return showsHoldHint
                      ? Semantics(
                          container: true,
                          liveRegion: true,
                          child: text,
                        )
                      : text;
                },
              ),
            ),
            SizedBox(
              width: sideWidth,
              child: battery == null
                  ? null
                  : _BatteryView(battery: battery, theme: theme),
            ),
          ],
        ),
      ),
    );
  }
}

/// What the play indicator shows for [state], or null for nothing.
PlayIndicator? playIndicatorFor(PlaybackState state) {
  final PlayerState? player = state.player;
  if (player == null || player.trackUri.isEmpty) {
    return null;
  }
  return player.isPaused ? PlayIndicator.paused : PlayIndicator.playing;
}

class _PlayIndicatorView extends StatelessWidget {
  const _PlayIndicatorView({required this.playback, required this.theme});

  final Playback playback;
  final RotorTheme theme;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<PlaybackState>(
    valueListenable: playback.state,
    builder: (BuildContext context, PlaybackState state, Widget? child) {
      final PlayIndicator? indicator = playIndicatorFor(state);
      if (indicator == null) {
        return const SizedBox.shrink();
      }
      return Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.only(left: TitleBar.playIndicatorInset),
          child: Semantics(
            label: indicator == PlayIndicator.playing ? 'Playing' : 'Paused',
            child: CustomPaint(
              key: TitleBar.playIndicatorKey,
              size: kPlayIndicatorSize,
              painter: PlayIndicatorPainter(
                indicator: indicator,
                color: theme.statusIconColor,
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _BatteryView extends StatelessWidget {
  const _BatteryView({required this.battery, required this.theme});

  final ValueListenable<BatteryReading?> battery;
  final RotorTheme theme;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<BatteryReading?>(
    valueListenable: battery,
    builder: (BuildContext context, BatteryReading? reading, Widget? _) {
      if (reading == null) {
        return const SizedBox.shrink();
      }
      return Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.only(right: TitleBar.batteryInset),
          child: Semantics(
            label:
                'Battery ${reading.level}%'
                '${reading.charging ? ', charging' : ''}',
            child: CustomPaint(
              key: TitleBar.batteryKey,
              size: kBatteryIconSize,
              painter: BatteryPainter(
                level: reading.level,
                charging: reading.charging,
                outlineColor: theme.statusIconColor,
                fillColor: theme.batteryFillColor,
              ),
            ),
          ),
        ),
      );
    },
  );
}
