import 'package:flutter/widgets.dart';

import 'package:rotor/src/device/device_layout.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The whole device: the body, the screen in its frame and the click wheel,
/// placed by the [DeviceLayout] from [DeviceLayout.of].
///
/// Put it at the root of the window. It reads the window's safe area from
/// the [MediaQuery], and gives [screen] a [MediaQuery] with no padding, since
/// the screen is already clear of the safe area.
class DeviceFrame extends StatelessWidget {
  const DeviceFrame({required this.screen, required this.wheel, super.key});

  /// What the screen shows. It fills the screen and is clipped to it.
  final Widget screen;

  /// The click wheel. It gets a square.
  final Widget wheel;

  /// The key of the device body, for tests.
  static const Key bodyKey = Key('device-body');

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final DeviceLayout layout = DeviceLayout.of(context);
    final EdgeInsets padding = MediaQuery.paddingOf(context);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final DeviceGeometry geometry = layout.resolve(
          constraints.biggest,
          padding,
        );
        return ColoredBox(
          color: theme.backdropColor,
          child: Stack(
            children: <Widget>[
              Positioned.fromRect(
                rect: geometry.body,
                child: DecoratedBox(
                  key: bodyKey,
                  decoration: BoxDecoration(
                    gradient: theme.bodyGradient,
                    // On a phone the body is the whole window, whose own
                    // corners are rounded already, so only a centered body
                    // gets the rounded outline.
                    borderRadius: geometry.letterboxed
                        ? BorderRadius.circular(theme.bodyRadius)
                        : null,
                    border: geometry.letterboxed
                        ? Border.all(
                            color: theme.bodyBorderColor,
                            width: theme.bodyBorderWidth,
                          )
                        : null,
                  ),
                ),
              ),
              Positioned.fromRect(
                rect: geometry.screen,
                child: MediaQuery.removePadding(
                  context: context,
                  removeLeft: true,
                  removeTop: true,
                  removeRight: true,
                  removeBottom: true,
                  // Separate layers, so a change on the screen doesn't
                  // repaint the wheel or the body, and the other way round.
                  child: RepaintBoundary(child: ScreenFrame(child: screen)),
                ),
              ),
              Positioned.fromRect(
                rect: geometry.wheel,
                child: RepaintBoundary(child: wheel),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The screen and its frame: a light bezel, a thin dark border, then the
/// screen itself, which clips [child].
class ScreenFrame extends StatelessWidget {
  const ScreenFrame({required this.child, super.key});

  /// What the screen shows.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.bezelColor,
        borderRadius: BorderRadius.circular(theme.bezelRadius),
      ),
      child: Padding(
        padding: EdgeInsets.all(theme.bezelWidth),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: theme.screenBorderColor,
            borderRadius: BorderRadius.circular(theme.screenBorderRadius),
          ),
          child: Padding(
            padding: EdgeInsets.all(theme.screenBorderWidth),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(theme.screenRadius),
              child: ColoredBox(
                color: theme.screenBackground,
                child: SizedBox.expand(child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
