import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/art/item_art.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The art panel beside a list: the image [source] names, or a placeholder.
///
/// The image is a square as wide as the panel, centered. The panel is
/// usually taller than wide, so above and below it the same image fills the
/// panel, soft and a little darker: the same decoded image blurred by
/// [backgroundBlur], under a [backgroundShade].
///
/// - **Loading.** The first source loads at once. A new source waits for
///   [debounce] without another change, so spinning past rows doesn't load
///   each one. Until the new image arrives, the old one stays.
/// - **First image.** Until the panel has shown an image, one already in
///   memory shows at once, with no wait and no fade, so a newly opened
///   screen doesn't start on the placeholder.
/// - **Fading.** Each new image after that, or the placeholder, fades in
///   over [fade].
/// - **Failures.** A source that can't load shows the placeholder. It's
///   tried again when [retry] notifies, such as when the playback state
///   changes, or when it's shown again later.
/// - **Placeholder.** With no source, or a failed one: the theme's
///   [RotorTheme.progressTrackColor] with a faint disc, as on Now Playing.
///
/// The panel is decoration: screen readers skip it.
class ArtPanel extends StatefulWidget {
  const ArtPanel({
    this.source,
    this.retry,
    this.debounce = defaultDebounce,
    this.fade = defaultFade,
    super.key,
  });

  /// The image to show, or null for the placeholder.
  final ArtSource? source;

  /// Tries a failed [source] again each time it notifies.
  final Listenable? retry;

  /// How long the source must stay the same before it loads.
  final Duration debounce;

  /// How long a new image takes to fade in.
  final Duration fade;

  /// About a tenth of a second past a step at a slow, steady turn, so a
  /// careful step shows its art right away and a spin loads none until it
  /// stops.
  static const Duration defaultDebounce = Duration(milliseconds: 150);

  /// The fade between images.
  static const Duration defaultFade = Duration(milliseconds: 200);

  /// The blur of the copy behind the square, in logical pixels.
  static const double backgroundBlur = 24;

  /// The shade over the copy behind the square.
  static const Color backgroundShade = Color(0x33000000);

  /// The key of the square image, for tests.
  static const Key imageKey = Key('art-panel-image');

  /// The key of the copy behind the square, for tests.
  static const Key backgroundKey = Key('art-panel-background');

  /// The key of the placeholder, for tests.
  static const Key placeholderKey = Key('art-panel-placeholder');

  @override
  State<ArtPanel> createState() => _ArtPanelState();
}

class _ArtPanelState extends State<ArtPanel> {
  // The source being shown or loaded.
  ArtSource? _target;
  // The source of _bytes.
  ArtSource? _shown;
  Uint8List? _bytes;
  // The target, when it couldn't load.
  ArtSource? _failed;
  Timer? _debounce;
  // Whether an image has been shown yet.
  bool _hasShownImage = false;
  // Whether the next change of image shows without a fade.
  bool _instant = false;

  @override
  void initState() {
    super.initState();
    widget.retry?.addListener(_retry);
    _show(widget.source);
  }

  @override
  void didUpdateWidget(ArtPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.retry != widget.retry) {
      oldWidget.retry?.removeListener(_retry);
      widget.retry?.addListener(_retry);
    }
    if (widget.source == oldWidget.source) {
      return;
    }
    _debounce?.cancel();
    _debounce = null;
    // Back to what's showing or loading before the wait ended: nothing to
    // do, unless it failed, which counts as showing it again.
    if (widget.source == _target) {
      if (_failed != null && _failed == _target) {
        _show(_failed);
      }
      return;
    }
    // The first image, already in memory: no reason to wait.
    if (!_hasShownImage && widget.source?.peek?.call() != null) {
      _show(widget.source);
      return;
    }
    _debounce = Timer(widget.debounce, () {
      _debounce = null;
      _show(widget.source);
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    widget.retry?.removeListener(_retry);
    super.dispose();
  }

  void _retry() {
    final ArtSource? failed = _failed;
    if (failed != null && failed == _target && _debounce == null) {
      _show(failed);
    }
  }

  void _show(ArtSource? source) {
    _target = source;
    _failed = null;
    if (source == null) {
      _set(null, null);
      return;
    }
    final Uint8List? kept = source.peek?.call();
    if (kept != null) {
      _instant = !_hasShownImage;
      _set(source, kept);
      return;
    }
    unawaited(_load(source));
  }

  Future<void> _load(ArtSource source) async {
    final Uint8List? bytes = await source.load();
    if (!mounted || _target != source) {
      return;
    }
    if (bytes == null) {
      _failed = source;
      _set(null, null);
    } else {
      _set(source, bytes);
    }
  }

  void _set(ArtSource? source, Uint8List? bytes) {
    if (identical(bytes, _bytes) && source == _shown) {
      return;
    }
    setState(() {
      _shown = source;
      _bytes = bytes;
      _hasShownImage |= bytes != null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final Uint8List? bytes = _bytes;
    final ArtSource? shown = _shown;
    final Widget child = bytes == null || shown == null
        ? const _Placeholder(key: ArtPanel.placeholderKey)
        : _Cover(key: ValueKey<String>(shown.key), bytes: bytes);
    final bool instant = _instant;
    _instant = false;
    // Its own layer, so moving the highlight doesn't repaint it.
    return RepaintBoundary(
      child: ExcludeSemantics(
        child: ClipRect(
          child: AnimatedSwitcher(
            duration: instant ? Duration.zero : widget.fade,
            layoutBuilder: (Widget? current, List<Widget> previous) => Stack(
              fit: StackFit.expand,
              children: <Widget>[...previous, ?current],
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// The image as a centered square over a soft, stretched copy that fills
/// the rest.
class _Cover extends StatelessWidget {
  const _Cover({required this.bytes, super.key});

  final Uint8List bytes;

  @override
  Widget build(BuildContext context) {
    final MemoryImage image = MemoryImage(bytes);
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        // The copy reuses the square's decoded image and blurs it as it
        // draws. Decoding a second, much smaller copy can stall on some
        // renderers, and a color blended into an image draws differently
        // across them; a blur and a plain fill draw alike everywhere.
        ImageFiltered(
          key: ArtPanel.backgroundKey,
          imageFilter: ui.ImageFilter.blur(
            sigmaX: ArtPanel.backgroundBlur,
            sigmaY: ArtPanel.backgroundBlur,
            tileMode: TileMode.clamp,
          ),
          child: Image(
            image: image,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            filterQuality: FilterQuality.low,
            excludeFromSemantics: true,
            errorBuilder: _placeholder,
          ),
        ),
        // A little darker, so the square stands out.
        const ColoredBox(color: ArtPanel.backgroundShade),
        Center(
          child: AspectRatio(
            aspectRatio: 1,
            child: Image(
              key: ArtPanel.imageKey,
              image: image,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
              excludeFromSemantics: true,
              errorBuilder: _placeholder,
            ),
          ),
        ),
      ],
    );
  }

  // Bytes that aren't an image, such as a web page, show the placeholder.
  static Widget _placeholder(
    BuildContext context,
    Object error,
    StackTrace? stack,
  ) => const _Placeholder(key: ArtPanel.placeholderKey);
}

/// The panel with no image: a plain fill with a faint disc in the middle.
class _Placeholder extends StatelessWidget {
  const _Placeholder({super.key});

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    return ColoredBox(
      color: theme.progressTrackColor,
      child: CustomPaint(
        painter: _DiscPainter(color: theme.progressTrackBorderColor),
      ),
    );
  }
}

/// A ring with a dot in the middle, centered, sized to the panel's width.
class _DiscPainter extends CustomPainter {
  const _DiscPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final double side = math.min(size.width, size.height);
    final Offset center = size.center(Offset.zero);
    canvas
      ..drawCircle(
        center,
        side * 0.25,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      )
      ..drawCircle(center, side * 0.06, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_DiscPainter oldDelegate) => oldDelegate.color != color;
}
