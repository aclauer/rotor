import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/widgets.dart';

import 'package:rotor/src/theme/rotor_theme.dart';

/// The names of what a part of the screen can show, next to each other, with
/// a line under the current one.
///
/// [position] may be between two of them, while one slides to the other: the
/// line and the emphasis move along.
class PanelTabs extends StatelessWidget {
  const PanelTabs({
    required this.names,
    required this.position,
    required this.emphasis,
    required this.label,
    super.key,
  });

  final List<String> names;

  /// Which of [names] is current, from 0.
  final double position;

  /// How much the current one stands out, from 0, when none is, to 1.
  final double emphasis;

  /// What a screen reader says for the whole row, also when it changes.
  final String label;

  static const double height = 18;

  static const double _lineWidth = 40;
  static const double _lineHeight = 2;

  /// The key of the line under the current name, for tests.
  static const Key lineKey = Key('panel-tabs-line');

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final TextStyle style = theme.progressTimeTextStyle;
    final Color strong = theme.statusIconColor;
    return Semantics(
      label: label,
      liveRegion: true,
      excludeSemantics: true,
      child: Container(
        height: height,
        decoration: BoxDecoration(gradient: theme.titleBarGradient),
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            Row(
              children: <Widget>[
                for (final (int index, String name) in names.indexed)
                  Expanded(child: _name(name, _share(index), style, strong)),
              ],
            ),
            if (names.isNotEmpty)
              Align(
                // From the middle of the first name to that of the last.
                alignment: Alignment(
                  names.length == 1
                      ? 0
                      : _across(names.length, position).toDouble(),
                  1,
                ),
                child: FractionallySizedBox(
                  widthFactor: 1 / names.length,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Opacity(
                      opacity: emphasis,
                      child: Container(
                        key: lineKey,
                        width: _lineWidth,
                        height: _lineHeight,
                        color: strong,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Where a box as wide as one of [count] names goes for the one at
  /// [position], as an [Alignment.x].
  static double _across(int count, double position) =>
      lerpDouble(-1, 1, math.min(1, position / (count - 1)))!;

  /// How much the name at [index] is the current one, from 0 to 1.
  double _share(int index) =>
      (1 - (index - position).abs()).clamp(0, 1) * emphasis;

  static Widget _name(
    String name,
    double share,
    TextStyle style,
    Color strong,
  ) => Center(
    child: Text(
      name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      // Laid out to fit the screen, like the list rows.
      textScaler: TextScaler.noScaling,
      style: style.copyWith(
        color: Color.lerp(style.color, strong, share),
        fontWeight: share > 0.5 ? FontWeight.w600 : style.fontWeight,
      ),
    ),
  );
}
