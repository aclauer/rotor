import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Shows that shuffle is on: two crossing arrows, as on the iPod, in [color]
/// and [height] high.
class ShuffleIcon extends StatelessWidget {
  const ShuffleIcon({required this.color, required this.height, super.key});

  /// What a screen reader calls it.
  static const String label = 'Shuffle on';

  /// How much wider than high it is.
  static const double aspectRatio = 13 / 9;

  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    image: true,
    child: CustomPaint(
      size: Size(height * aspectRatio, height),
      painter: ShuffleIconPainter(color: color),
    ),
  );
}

/// Paints a [ShuffleIcon], filling its box.
class ShuffleIconPainter extends CustomPainter {
  const ShuffleIconPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // Drawn on a grid 13 wide and 9 high.
    final double unit = math.min(size.width / 13, size.height / 9);
    canvas
      ..save()
      ..scale(unit);
    final Paint line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..strokeJoin = StrokeJoin.round;
    final Paint fill = Paint()..color = color;
    for (final (double from, double to) in <(double, double)>[(2, 7), (7, 2)]) {
      canvas
        ..drawPath(
          Path()
            ..moveTo(0, from)
            ..lineTo(3, from)
            ..lineTo(7, to)
            ..lineTo(10, to),
          line,
        )
        ..drawPath(
          Path()
            ..moveTo(9.5, to - 2)
            ..lineTo(13, to)
            ..lineTo(9.5, to + 2)
            ..close(),
          fill,
        );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(ShuffleIconPainter oldDelegate) =>
      color != oldDelegate.color;
}
