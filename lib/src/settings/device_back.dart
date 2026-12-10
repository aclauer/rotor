import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/navigation/wheel_router.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The back of the device: a mirror-steel surface with the Rotor mark, the
/// engraving from Settings → Engraving, and the serial number, drawn in
/// Flutter. It fills the screen and fades in over the About menu.
///
/// The center button and MENU go back. The wheel's steps do nothing and
/// don't tick.
class DeviceBackScreen extends StatelessWidget {
  const DeviceBackScreen({super.key});

  /// The key of the steel surface, for tests.
  static const Key surfaceKey = Key('device-back');

  /// How long the crossfade takes.
  static const Duration fade = Duration(milliseconds: 350);

  /// Shows the back.
  static void open(BuildContext context) =>
      unawaited(Navigator.of(context).push(DeviceBackRoute()));

  @override
  Widget build(BuildContext context) {
    final RotorSettings? settings = RotorSettings.maybeOf(context);
    return WheelInput(
      onStep: _ignoreStep,
      onSelect: () => unawaited(Navigator.of(context).maybePop()),
      semanticsValue: const WheelSemanticsValue('Back of the device'),
      child: DeviceBack(
        key: surfaceKey,
        engraving: settings?.engraving ?? const <String>[],
        serialNumber: settings?.serialNumber,
      ),
    );
  }

  static bool _ignoreStep(int direction) => false;
}

/// The route to the [DeviceBackScreen]: a crossfade, not a slide, as if the
/// device were turned over.
class DeviceBackRoute extends PageRouteBuilder<void> {
  DeviceBackRoute()
    : super(
        settings: const RouteSettings(name: 'Device Back'),
        transitionDuration: DeviceBackScreen.fade,
        reverseTransitionDuration: DeviceBackScreen.fade,
        pageBuilder: (
          BuildContext context,
          Animation<double> animation,
          Animation<double> secondaryAnimation,
        ) => const DeviceBackScreen(),
        transitionsBuilder:
            (
              BuildContext context,
              Animation<double> animation,
              Animation<double> secondaryAnimation,
              Widget child,
            ) => FadeTransition(
              opacity: CurvedAnimation(
                parent: animation,
                curve: Curves.easeInOut,
              ),
              child: child,
            ),
      );
}

/// The steel back itself, with [engraving] and [serialNumber].
class DeviceBack extends StatelessWidget {
  const DeviceBack({required this.engraving, this.serialNumber, super.key});

  /// The engraved lines. Empty lines are left out.
  final List<String> engraving;

  /// The serial number along the bottom, or null for none.
  final String? serialNumber;

  /// The color of engraved text: darker than the steel, with a light edge
  /// below it, as if cut into the surface.
  static const Color engravedColor = Color(0xFF6E7378);

  static const Color _engravedEdge = Color(0xCCFFFFFF);

  /// The mirror steel: light and dark bands across the surface.
  static const LinearGradient steel = LinearGradient(
    begin: Alignment(-1, -1),
    end: Alignment(1, 1),
    colors: <Color>[
      Color(0xFFF4F5F6),
      Color(0xFFC9CDD1),
      Color(0xFFEEF0F2),
      Color(0xFFA9AEB3),
      Color(0xFFDDE0E3),
      Color(0xFFF7F8F9),
      Color(0xFFB8BDC2),
    ],
    stops: <double>[0, 0.18, 0.34, 0.5, 0.66, 0.82, 1],
  );

  @override
  Widget build(BuildContext context) {
    final List<String> lines = engraving
        .where((String line) => line.isNotEmpty)
        .toList();
    const List<Shadow> cut = <Shadow>[
      Shadow(color: _engravedEdge, offset: Offset(0, 0.8)),
    ];
    const TextStyle engraved = TextStyle(
      fontFamily: RotorFonts.sourceSans3,
      fontSize: 15,
      fontWeight: FontWeight.w400,
      color: engravedColor,
      height: 1.25,
      letterSpacing: 0.4,
      shadows: cut,
    );
    return Semantics(
      container: true,
      label: <String>[
        'Back of the device',
        ...lines,
        if (serialNumber != null) 'Serial number $serialNumber',
      ].join(', '),
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: const BoxDecoration(gradient: steel),
        child: CustomPaint(
          painter: const _SheenPainter(),
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final double mark =
                  math.min(constraints.maxWidth, constraints.maxHeight) * 0.28;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  children: <Widget>[
                    const Spacer(flex: 3),
                    SizedBox.square(
                      dimension: mark,
                      child: const CustomPaint(
                        painter: RotorMarkPainter(color: engravedColor),
                      ),
                    ),
                    SizedBox(height: mark * 0.12),
                    Text(
                      'Rotor',
                      textScaler: TextScaler.noScaling,
                      style: engraved.copyWith(
                        fontSize: mark * 0.24,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1,
                      ),
                    ),
                    const Spacer(flex: 2),
                    for (final String line in lines)
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          line,
                          maxLines: 1,
                          textAlign: TextAlign.center,
                          textScaler: TextScaler.noScaling,
                          style: engraved,
                        ),
                      ),
                    const Spacer(flex: 3),
                    if (serialNumber != null)
                      Text(
                        'Serial No. $serialNumber',
                        maxLines: 1,
                        textScaler: TextScaler.noScaling,
                        style: engraved.copyWith(
                          fontSize: 9,
                          letterSpacing: 0.6,
                        ),
                      ),
                    const SizedBox(height: 10),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// A soft diagonal highlight across the steel, as a mirror catches light.
class _SheenPainter extends CustomPainter {
  const _SheenPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final Rect rect = Offset.zero & size;
    final Paint sheen = Paint()
      ..shader = const RadialGradient(
        center: Alignment(-0.4, -0.6),
        radius: 0.9,
        colors: <Color>[Color(0x66FFFFFF), Color(0x00FFFFFF)],
      ).createShader(rect);
    canvas.drawRect(rect, sheen);
  }

  @override
  bool shouldRepaint(_SheenPainter oldDelegate) => false;
}

/// The Rotor mark: a click wheel, a ring with the center button, and a
/// notch at the top for MENU.
class RotorMarkPainter extends CustomPainter {
  const RotorMarkPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = size.center(Offset.zero);
    final double radius = size.shortestSide / 2;
    final double stroke = radius * 0.1;
    final Paint line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    final Paint edge = Paint()
      ..color = const Color(0xCCFFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke * 0.5;
    // The light edge sits just below each cut, as on the engraved text.
    final Offset below = Offset(0, stroke * 0.5);
    for (final (Paint paint, Offset shift) in <(Paint, Offset)>[
      (edge, below),
      (line, Offset.zero),
    ]) {
      canvas
        ..drawCircle(center + shift, radius - stroke, paint)
        ..drawCircle(center + shift, radius * 0.36, paint)
        ..drawLine(
          center + shift + Offset(0, -radius * 0.86),
          center + shift + Offset(0, -radius * 0.62),
          paint,
        );
    }
  }

  @override
  bool shouldRepaint(RotorMarkPainter oldDelegate) =>
      oldDelegate.color != color;
}
