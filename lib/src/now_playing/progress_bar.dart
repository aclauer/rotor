import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/theme/rotor_theme.dart';

/// The Now Playing progress bar: a rounded track filled from the left as far
/// as [fraction], in the theme's progress colors.
///
/// While [scrubbing], a diamond marks the position, like the scrubber on
/// the hardware.
class ProgressBar extends StatelessWidget {
  const ProgressBar({
    required this.fraction,
    this.scrubbing = false,
    super.key,
  });

  /// How far the fill reaches, from 0 to 1. Repaints the bar alone when it
  /// changes, without a rebuild.
  final ValueListenable<double> fraction;

  /// Whether to show the scrub marker.
  final bool scrubbing;

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    // Its own layer: the bar repaints every frame while playing, and the
    // rest of the screen mustn't repaint with it.
    return RepaintBoundary(
      child: SizedBox(
        // Room for the marker, which is taller than the bar.
        height: theme.progressBarHeight * 2,
        width: double.infinity,
        child: CustomPaint(
          painter: ProgressBarPainter(
            fraction: fraction,
            scrubbing: scrubbing,
            height: theme.progressBarHeight,
            radius: theme.progressBarRadius,
            trackColor: theme.progressTrackColor,
            borderColor: theme.progressTrackBorderColor,
            fill: theme.progressFillGradient,
            markerOutline: theme.screenBackground,
          ),
        ),
      ),
    );
  }
}

/// Paints a [ProgressBar], centered vertically in its box.
class ProgressBarPainter extends CustomPainter {
  ProgressBarPainter({
    required this.fraction,
    required this.scrubbing,
    required this.height,
    required this.radius,
    required this.trackColor,
    required this.borderColor,
    required this.fill,
    required this.markerOutline,
  }) : super(repaint: fraction);

  final ValueListenable<double> fraction;
  final bool scrubbing;
  final double height;
  final double radius;
  final Color trackColor;
  final Color borderColor;
  final Gradient fill;
  final Color markerOutline;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect bar = Rect.fromLTWH(
      0,
      (size.height - height) / 2,
      size.width,
      height,
    );
    final RRect track = RRect.fromRectAndRadius(bar, Radius.circular(radius));
    canvas.drawRRect(track, Paint()..color = trackColor);

    final double end = bar.width * fraction.value.clamp(0, 1);
    if (end > 0) {
      final Rect filled = Rect.fromLTWH(bar.left, bar.top, end, bar.height);
      canvas
        ..save()
        ..clipRRect(track)
        ..drawRect(filled, Paint()..shader = fill.createShader(bar))
        ..restore();
    }
    canvas.drawRRect(
      track.deflate(0.5),
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );

    if (scrubbing) {
      final double half = height * 0.9;
      final Offset center = Offset(bar.left + end, bar.center.dy);
      final Path diamond = Path()
        ..moveTo(center.dx, center.dy - half)
        ..lineTo(center.dx + half * 0.75, center.dy)
        ..lineTo(center.dx, center.dy + half)
        ..lineTo(center.dx - half * 0.75, center.dy)
        ..close();
      canvas
        ..drawPath(
          diamond,
          Paint()..shader = fill.createShader(diamond.getBounds()),
        )
        ..drawPath(
          diamond,
          Paint()
            ..color = markerOutline
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
    }
  }

  @override
  bool shouldRepaint(ProgressBarPainter oldDelegate) =>
      oldDelegate.fraction != fraction ||
      oldDelegate.scrubbing != scrubbing ||
      oldDelegate.height != height ||
      oldDelegate.radius != radius ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.borderColor != borderColor ||
      oldDelegate.fill != fill ||
      oldDelegate.markerOutline != markerOutline;
}
