import 'dart:typed_data';
import 'dart:ui';

/// The three transport icons printed on the click wheel.
enum TransportIcon {
  /// A bar, then two left-pointing triangles.
  previous,

  /// Two right-pointing triangles, then a bar.
  next,

  /// A right-pointing triangle, then two vertical bars.
  playPause,
}

/// The icons are drawn on a grid where they are 12 units tall. Draw them at
/// another size with the `scale` of [transportIconPath].
const double kTransportIconHeight = 12;

/// The width of [icon] on the 12-unit-tall grid.
double transportIconWidth(TransportIcon icon) => switch (icon) {
  TransportIcon.previous || TransportIcon.next => 16,
  TransportIcon.playPause => 18.6,
};

/// The filled outline of [icon], centered on [center] and [scale] times the
/// size of the 12-unit grid.
Path transportIconPath(
  TransportIcon icon, {
  required Offset center,
  double scale = 1,
}) {
  final Path unit = switch (icon) {
    TransportIcon.next => _next(),
    TransportIcon.previous => _next().transform(_mirror),
    TransportIcon.playPause => _playPause(),
  };
  final double width = transportIconWidth(icon);
  final Float64List matrix = Float64List(16)
    ..[0] = scale
    ..[5] = scale
    ..[10] = 1
    ..[15] = 1
    ..[12] = center.dx - width / 2 * scale
    ..[13] = center.dy - kTransportIconHeight / 2 * scale;
  return unit.transform(matrix);
}

// Mirrors the 16-unit-wide next icon left to right: x -> 16 - x.
final Float64List _mirror = Float64List(16)
  ..[0] = -1
  ..[5] = 1
  ..[10] = 1
  ..[15] = 1
  ..[12] = 16;

Path _triangle(double left) => Path()
  ..moveTo(left, 0)
  ..lineTo(left + 7, 6)
  ..lineTo(left, 12)
  ..close();

Path _next() => Path()
  ..addPath(_triangle(0), Offset.zero)
  ..addPath(_triangle(7), Offset.zero)
  ..addRect(const Rect.fromLTWH(14, 0, 2, 12));

Path _playPause() => Path()
  ..addPath(_triangle(0), Offset.zero)
  ..addRect(const Rect.fromLTWH(11, 0, 2.6, 12))
  ..addRect(const Rect.fromLTWH(16, 0, 2.6, 12));
