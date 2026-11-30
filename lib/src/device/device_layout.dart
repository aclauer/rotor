import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Where the screen and the click wheel sit on the device, and how big they
/// are.
///
/// A layout is data: [resolve] turns it into rectangles for a given window
/// size and safe area, and the device widgets draw whatever those rectangles
/// say. [DeviceLayout.classic] is the default. Get the current layout with
/// [DeviceLayout.of].
@immutable
class DeviceLayout with Diagnosticable {
  const DeviceLayout({
    required this.maxAspectRatio,
    required this.letterboxMargin,
    required this.sideMargin,
    required this.screenTopMargin,
    required this.screenWheelGap,
    required this.minScreenHeight,
    required this.wheelWidthFraction,
    required this.wheelBottomMargin,
    required this.centerButtonFraction,
    required this.showsArtPanel,
  }) : assert(maxAspectRatio > 0),
       assert(wheelWidthFraction > 0 && wheelWidthFraction <= 1),
       assert(centerButtonFraction > 0 && centerButtonFraction < 1);

  /// The default layout: a tall screen at the top and a thumb-sized wheel
  /// low on the device.
  static const DeviceLayout classic = DeviceLayout(
    maxAspectRatio: 0.6,
    letterboxMargin: 16,
    sideMargin: 24,
    screenTopMargin: 12,
    screenWheelGap: 32,
    minScreenHeight: 120,
    wheelWidthFraction: 2 / 3,
    wheelBottomMargin: 28,
    centerButtonFraction: 0.38,
    showsArtPanel: true,
  );

  /// The widest the device gets, as width divided by height.
  ///
  /// On a phone the device fills the window. On a window wider than this,
  /// such as a tablet or an unfolded foldable, the device is drawn as a
  /// rounded body of this aspect ratio, centered in the window.
  final double maxAspectRatio;

  /// The gap around the body when it is centered in a wide window.
  final double letterboxMargin;

  /// The gap between each side of the body (or the safe area) and the screen
  /// frame. The wheel's width is measured inside the same margins.
  final double sideMargin;

  /// The gap between the top of the safe area (or the body) and the screen
  /// frame.
  final double screenTopMargin;

  /// The smallest gap between the bottom of the screen frame and the wheel.
  final double screenWheelGap;

  /// The smallest height of the screen frame. On a very short window the
  /// wheel shrinks to keep the screen at least this tall.
  final double minScreenHeight;

  /// The wheel's diameter as a fraction of the width inside [sideMargin].
  /// 2/3 is about 236 pt on a 402 pt-wide phone, a size a thumb can turn.
  final double wheelWidthFraction;

  /// The gap between the bottom of the wheel and the bottom of the safe area
  /// (or the body), so turns near the bottom don't trigger the home
  /// indicator gesture.
  final double wheelBottomMargin;

  /// The center button's radius as a fraction of the wheel's radius. Both
  /// the drawn button and the touch area use it.
  final double centerButtonFraction;

  /// Whether list screens show the album-art panel next to the list.
  final bool showsArtPanel;

  /// The layout from the closest [DeviceLayoutScope] above [context], or
  /// [DeviceLayout.classic] if there is none.
  static DeviceLayout of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DeviceLayoutScope>()?.layout ??
      DeviceLayout.classic;

  /// The rectangles of the body, screen frame and wheel in a window of
  /// [size] with the safe area [padding].
  DeviceGeometry resolve(Size size, EdgeInsets padding) {
    final Rect window = Offset.zero & size;
    final bool letterboxed = size.width > size.height * maxAspectRatio;

    final Rect body;
    final Rect content;
    if (letterboxed) {
      final Rect area = padding.deflateRect(window).deflate(letterboxMargin);
      final double height = math.max(0, area.height);
      final double width = math.max(
        0,
        math.min(area.width, height * maxAspectRatio),
      );
      body = Rect.fromCenter(center: area.center, width: width, height: height);
      content = body;
    } else {
      body = window;
      content = padding.deflateRect(window);
    }

    final double left = content.left + sideMargin;
    final double right = math.max(left, content.right - sideMargin);
    final double screenTop = content.top + screenTopMargin;
    final double wheelBottom = content.bottom - wheelBottomMargin;
    final double roomForWheel =
        wheelBottom - screenTop - minScreenHeight - screenWheelGap;
    // Whole points keep the wheel's edges on pixel boundaries, so they stay
    // crisp.
    final double diameter = math
        .max(0, math.min((right - left) * wheelWidthFraction, roomForWheel))
        .floorToDouble();
    // Centered under the screen, which may be off the window's center when
    // the left and right safe insets differ.
    final Rect wheel = Rect.fromLTWH(
      ((left + right - diameter) / 2).floorToDouble(),
      wheelBottom - diameter,
      diameter,
      diameter,
    );
    final Rect screen = Rect.fromLTRB(
      left,
      screenTop,
      right,
      math.max(screenTop, wheel.top - screenWheelGap),
    );

    return DeviceGeometry(
      body: body,
      screen: screen,
      wheel: wheel,
      letterboxed: letterboxed,
    );
  }

  /// A copy of this layout with the given values replaced.
  DeviceLayout copyWith({
    double? maxAspectRatio,
    double? letterboxMargin,
    double? sideMargin,
    double? screenTopMargin,
    double? screenWheelGap,
    double? minScreenHeight,
    double? wheelWidthFraction,
    double? wheelBottomMargin,
    double? centerButtonFraction,
    bool? showsArtPanel,
  }) {
    return DeviceLayout(
      maxAspectRatio: maxAspectRatio ?? this.maxAspectRatio,
      letterboxMargin: letterboxMargin ?? this.letterboxMargin,
      sideMargin: sideMargin ?? this.sideMargin,
      screenTopMargin: screenTopMargin ?? this.screenTopMargin,
      screenWheelGap: screenWheelGap ?? this.screenWheelGap,
      minScreenHeight: minScreenHeight ?? this.minScreenHeight,
      wheelWidthFraction: wheelWidthFraction ?? this.wheelWidthFraction,
      wheelBottomMargin: wheelBottomMargin ?? this.wheelBottomMargin,
      centerButtonFraction: centerButtonFraction ?? this.centerButtonFraction,
      showsArtPanel: showsArtPanel ?? this.showsArtPanel,
    );
  }

  List<Object> get _props => <Object>[
    maxAspectRatio,
    letterboxMargin,
    sideMargin,
    screenTopMargin,
    screenWheelGap,
    minScreenHeight,
    wheelWidthFraction,
    wheelBottomMargin,
    centerButtonFraction,
    showsArtPanel,
  ];

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DeviceLayout && listEquals(_props, other._props);

  @override
  int get hashCode => Object.hashAll(_props);

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DoubleProperty('maxAspectRatio', maxAspectRatio))
      ..add(DoubleProperty('letterboxMargin', letterboxMargin))
      ..add(DoubleProperty('sideMargin', sideMargin))
      ..add(DoubleProperty('screenTopMargin', screenTopMargin))
      ..add(DoubleProperty('screenWheelGap', screenWheelGap))
      ..add(DoubleProperty('minScreenHeight', minScreenHeight))
      ..add(DoubleProperty('wheelWidthFraction', wheelWidthFraction))
      ..add(DoubleProperty('wheelBottomMargin', wheelBottomMargin))
      ..add(DoubleProperty('centerButtonFraction', centerButtonFraction))
      ..add(FlagProperty('showsArtPanel', value: showsArtPanel));
  }
}

/// The rectangles a [DeviceLayout] resolves to, in window coordinates.
@immutable
class DeviceGeometry {
  const DeviceGeometry({
    required this.body,
    required this.screen,
    required this.wheel,
    required this.letterboxed,
  });

  /// The device body. The whole window on a phone.
  final Rect body;

  /// The outer edge of the screen frame (the bezel).
  final Rect screen;

  /// The click wheel's square. The wheel itself is the circle inside it.
  final Rect wheel;

  /// Whether the body is centered in a window wider than the layout's
  /// [DeviceLayout.maxAspectRatio], instead of filling it.
  final bool letterboxed;
}

/// Provides a [DeviceLayout] to the widgets below it.
///
/// Read it with [DeviceLayout.of].
class DeviceLayoutScope extends InheritedWidget {
  const DeviceLayoutScope({
    required this.layout,
    required super.child,
    super.key,
  });

  /// The layout for the widgets below this one.
  final DeviceLayout layout;

  @override
  bool updateShouldNotify(DeviceLayoutScope oldWidget) =>
      layout != oldWidget.layout;
}
