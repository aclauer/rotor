import 'package:flutter/widgets.dart';

/// What the play indicator in the title bar shows.
enum PlayIndicator {
  /// A right-pointing triangle: a track is playing.
  playing,

  /// Two vertical bars: a track is loaded and paused.
  paused,
}

/// The size of the play indicator in the title bar, in points.
const Size kPlayIndicatorSize = Size(6, 8);

/// The filled outline of [indicator], [kPlayIndicatorSize] big, centered on
/// [center].
Path playIndicatorPath(PlayIndicator indicator, {required Offset center}) {
  final Rect box = Rect.fromCenter(
    center: center,
    width: kPlayIndicatorSize.width,
    height: kPlayIndicatorSize.height,
  );
  return switch (indicator) {
    PlayIndicator.playing =>
      Path()
        ..moveTo(box.left, box.top)
        ..lineTo(box.right, box.center.dy)
        ..lineTo(box.left, box.bottom)
        ..close(),
    PlayIndicator.paused =>
      Path()
        ..addRect(Rect.fromLTWH(box.left, box.top, 2, box.height))
        ..addRect(Rect.fromLTWH(box.right - 2, box.top, 2, box.height)),
  };
}

/// Paints [indicator] centered in its box, in [color].
class PlayIndicatorPainter extends CustomPainter {
  const PlayIndicatorPainter({required this.indicator, required this.color});

  final PlayIndicator indicator;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      playIndicatorPath(indicator, center: size.center(Offset.zero)),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(PlayIndicatorPainter oldDelegate) =>
      indicator != oldDelegate.indicator || color != oldDelegate.color;
}

/// The size of the battery icon in the title bar, in points: the 19 x 9
/// outline and the 2-point terminal on its right, with half a point between.
const Size kBatteryIconSize = Size(21.5, 9);

/// The outline of the battery icon, without the terminal, in an icon box
/// whose top left is [origin].
RRect batteryOutline(Offset origin) => RRect.fromRectAndRadius(
  Rect.fromLTWH(origin.dx + 0.5, origin.dy + 0.5, 18, 8),
  const Radius.circular(2),
);

/// The fill inside the battery outline for [level], from 0 to 100, in an
/// icon box whose top left is [origin]. It is 15 points wide when full and
/// empty at 0.
Rect batteryFill(Offset origin, int level) => Rect.fromLTWH(
  origin.dx + 2,
  origin.dy + 2,
  15 * level.clamp(0, 100) / 100,
  5,
);

/// Paints the battery icon: the outline and terminal in [outlineColor] and
/// the charge, [level] percent, in [fillColor]. While [charging], a bolt in
/// [outlineColor] is drawn over the middle.
class BatteryPainter extends CustomPainter {
  const BatteryPainter({
    required this.level,
    required this.charging,
    required this.outlineColor,
    required this.fillColor,
  });

  final int level;
  final bool charging;
  final Color outlineColor;
  final Color fillColor;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset origin = Offset(
      size.width - kBatteryIconSize.width,
      (size.height - kBatteryIconSize.height) / 2,
    );
    canvas
      ..drawRRect(
        batteryOutline(origin),
        Paint()
          ..color = outlineColor
          ..style = PaintingStyle.stroke,
      )
      ..drawRect(
        Rect.fromLTWH(origin.dx + 19.5, origin.dy + 3, 2, 3),
        Paint()..color = outlineColor,
      );
    final Rect fill = batteryFill(origin, level);
    if (!fill.isEmpty) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(fill, const Radius.circular(1)),
        Paint()..color = fillColor,
      );
    }
    if (charging) {
      canvas.drawPath(batteryBoltPath(origin), Paint()..color = outlineColor);
    }
  }

  @override
  bool shouldRepaint(BatteryPainter oldDelegate) =>
      level != oldDelegate.level ||
      charging != oldDelegate.charging ||
      outlineColor != oldDelegate.outlineColor ||
      fillColor != oldDelegate.fillColor;
}

/// The charging bolt, centered in the battery outline of an icon box whose
/// top left is [origin]. It is 5 points wide and 9 tall, as tall as the
/// outline.
Path batteryBoltPath(Offset origin) {
  final double x = origin.dx + 7;
  final double y = origin.dy;
  return Path()
    ..moveTo(x + 3, y)
    ..lineTo(x, y + 5)
    ..lineTo(x + 2.2, y + 5)
    ..lineTo(x + 1.6, y + 9)
    ..lineTo(x + 5, y + 3.8)
    ..lineTo(x + 2.8, y + 3.8)
    ..close();
}
