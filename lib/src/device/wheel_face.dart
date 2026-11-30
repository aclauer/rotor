import 'package:flutter/widgets.dart';

import 'package:rotor/src/device/transport_icons.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The wheel radius the proportions below were measured at.
const double _referenceRadius = 112;

/// How far from the center each label sits, as a fraction of the radius.
const double _menuDistance = 0.81;
const double _skipDistance = 0.723;
const double _playPauseDistance = 0.768;

/// The look of the Classic click wheel: a ring with MENU and the transport
/// icons, around a center button.
///
/// Pass it as [ClickWheel.child], with the same [centerButtonFraction] as the
/// wheel, so the drawn button matches the button's touch area. It fills the
/// wheel's square and takes every color from the [RotorTheme].
class WheelFace extends StatelessWidget {
  const WheelFace({super.key, this.centerButtonFraction = 0.38})
    : assert(centerButtonFraction > 0 && centerButtonFraction < 1);

  /// The center button's radius as a fraction of the wheel's radius.
  final double centerButtonFraction;

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double radius = constraints.biggest.shortestSide / 2;
        return Stack(
          fit: StackFit.expand,
          children: <Widget>[
            DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: theme.wheelGradient,
                border: Border.all(
                  color: theme.wheelBorderColor,
                  width: theme.wheelBorderWidth,
                ),
              ),
            ),
            Center(
              child: SizedBox.square(
                dimension: 2 * radius * centerButtonFraction,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: theme.centerButtonGradient,
                    border: Border.all(
                      color: theme.centerButtonBorderColor,
                      width: theme.wheelBorderWidth,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: radius * (1 - _menuDistance),
              child: FractionalTranslation(
                translation: const Offset(0, -0.5),
                child: Text(
                  'MENU',
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  softWrap: false,
                  // Printed on the hardware: it doesn't follow the text size.
                  textScaler: TextScaler.noScaling,
                  style: theme.wheelLabelStyle,
                ),
              ),
            ),
            CustomPaint(
              painter: TransportIconsPainter(
                color: theme.wheelIconColor,
                radius: radius,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Paints the previous, next and play/pause icons around a wheel of
/// [radius], centered in the canvas.
class TransportIconsPainter extends CustomPainter {
  const TransportIconsPainter({required this.color, required this.radius});

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = size.center(Offset.zero);
    final double scale = radius / _referenceRadius;
    final Paint paint = Paint()..color = color;
    final Map<TransportIcon, Offset> positions = <TransportIcon, Offset>{
      TransportIcon.previous: Offset(-radius * _skipDistance, 0),
      TransportIcon.next: Offset(radius * _skipDistance, 0),
      TransportIcon.playPause: Offset(0, radius * _playPauseDistance),
    };
    for (final MapEntry<TransportIcon, Offset> icon in positions.entries) {
      canvas.drawPath(
        transportIconPath(icon.key, center: center + icon.value, scale: scale),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(TransportIconsPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.radius != radius;
}
