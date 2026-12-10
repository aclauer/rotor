import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/art/item_art.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The art panel beside a list: the image [source] names, or a placeholder.
///
/// The image is a square as wide as the panel, centered. The panel is
/// usually taller than wide, so above and below it the same image fills the
/// panel, soft and a little darker: the decoded image drawn [softWidth]
/// pixels across under a [backgroundShade], once per cover, then scaled up
/// smoothly. Decoded images are cached by [ArtSource.key].
///
/// - **Loading.** The first source loads at once. A new source waits for
///   [debounce] without another change, so spinning past rows doesn't load
///   each one. Until the new image arrives, the old one stays.
/// - **First image.** Until the panel has shown an image, one already in
///   memory shows at once, with no wait and no fade, so a newly opened
///   screen doesn't start on the placeholder.
/// - **Fading.** Each new image after that, or the placeholder, fades in
///   over [fade].
/// - **Failures.** A source that can't load, or bytes that aren't an image,
///   show the placeholder. A failed source is tried again when it's shown
///   again, even before the wait ends, and after a frame in which [retry]
///   notified and the source stayed the same.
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

  /// How many pixels across the soft copy behind the square is drawn.
  static const int softWidth = 16;

  /// How much taller than wide the panel must be to show the soft copy.
  /// Below this, the square fills about all of it.
  static const double squareEnough = 1.05;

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
  // Whether a retry waits for the next frame.
  bool _retryScheduled = false;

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
      if (_failed != null && _failed == widget.source) {
        _show(widget.source);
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

  // A notice can come just before the widget gets a new source, such as a
  // new track's cover, so the retry waits for the frame and checks the
  // source still is the one that failed.
  void _retry() {
    if (_failed == null || _retryScheduled) {
      return;
    }
    _retryScheduled = true;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) {
        _retryScheduled = false;
        final ArtSource? failed = _failed;
        if (mounted &&
            failed != null &&
            failed == _target &&
            failed == widget.source &&
            _debounce == null) {
          _show(failed);
        }
      })
      ..ensureVisualUpdate();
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
        : _Cover(
            key: ValueKey<String>(shown.key),
            url: shown.key,
            bytes: bytes,
          );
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

/// The image as a centered square over a soft copy that fills the rest.
///
/// The soft copy is the decoded image drawn once into [ArtPanel.softWidth]
/// pixels across, with [ArtPanel.backgroundShade] over it, then scaled up
/// to the panel with smooth filtering. It's made again only when the cover
/// or the panel's shape changes, and not at all on an about square panel.
class _Cover extends StatefulWidget {
  const _Cover({required this.url, required this.bytes, super.key});

  /// Names the image, for the image cache.
  final String url;
  final Uint8List bytes;

  @override
  State<_Cover> createState() => _CoverState();
}

class _CoverState extends State<_Cover> {
  late _ArtImage _image;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  ImageInfo? _info;
  bool _failed = false;
  ui.Image? _soft;
  int? _softHeight;

  @override
  void initState() {
    super.initState();
    _image = _ArtImage(widget.url, widget.bytes);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(_Cover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _image = _ArtImage(widget.url, widget.bytes);
      _resolve();
    }
  }

  void _resolve() {
    final ImageStream stream = _image.resolve(
      createLocalImageConfiguration(context),
    );
    if (stream.key == _stream?.key) {
      return;
    }
    _stopListening();
    _stream = stream;
    final ImageStreamListener listener = ImageStreamListener(
      (ImageInfo info, bool synchronousCall) {
        _info?.dispose();
        _dropSoft();
        if (!mounted) {
          info.dispose();
          return;
        }
        setState(() {
          _info = info;
          _failed = false;
        });
      },
      onError: (Object error, StackTrace? stack) {
        if (mounted) {
          setState(() => _failed = true);
        }
      },
    );
    _listener = listener;
    stream.addListener(listener);
  }

  void _stopListening() {
    final ImageStreamListener? listener = _listener;
    if (listener != null) {
      _stream?.removeListener(listener);
    }
    _listener = null;
  }

  void _dropSoft() {
    _soft?.dispose();
    _soft = null;
    _softHeight = null;
  }

  @override
  void dispose() {
    _stopListening();
    _info?.dispose();
    _dropSoft();
    super.dispose();
  }

  /// The soft copy for a panel of [size], made when it's missing or the
  /// panel's shape changed, or null on an about square panel.
  ui.Image? _softFor(Size size) {
    final ui.Image? image = _info?.image;
    if (image == null ||
        size.isEmpty ||
        size.height < size.width * ArtPanel.squareEnough) {
      return null;
    }
    const int width = ArtPanel.softWidth;
    final int height = math.max(1, (width * size.height / size.width).round());
    if (_soft != null && _softHeight == height) {
      return _soft;
    }
    _dropSoft();
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(recorder);
    final Rect bounds = Rect.fromLTWH(
      0,
      0,
      width.toDouble(),
      height.toDouble(),
    );
    paintImage(
      canvas: canvas,
      rect: bounds,
      image: image,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.medium,
    );
    canvas.drawRect(bounds, Paint()..color = ArtPanel.backgroundShade);
    final ui.Picture picture = recorder.endRecording();
    _soft = picture.toImageSync(width, height);
    _softHeight = height;
    picture.dispose();
    return _soft;
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return const _Placeholder(key: ArtPanel.placeholderKey);
    }
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final ui.Image? soft = _softFor(constraints.biggest);
            if (soft == null) {
              return const SizedBox.shrink();
            }
            return RawImage(
              key: ArtPanel.backgroundKey,
              image: soft,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
            );
          },
        ),
        Center(
          child: AspectRatio(
            aspectRatio: 1,
            child: Image(
              key: ArtPanel.imageKey,
              image: _image,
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

/// Encoded image bytes, decoded once per [url] in the image cache, however
/// many copies of the bytes there are.
@immutable
class _ArtImage extends ImageProvider<_ArtImage> {
  const _ArtImage(this.url, this.bytes);

  final String url;
  final Uint8List bytes;

  @override
  Future<_ArtImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_ArtImage>(this);

  @override
  ImageStreamCompleter loadImage(_ArtImage key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(_decode(key, decode));

  static Future<ImageInfo> _decode(
    _ArtImage key,
    ImageDecoderCallback decode,
  ) async {
    final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(
      key.bytes,
    );
    final ui.Codec codec = await decode(buffer);
    try {
      final ui.FrameInfo frame = await codec.getNextFrame();
      return ImageInfo(image: frame.image, debugLabel: key.url);
    } finally {
      codec.dispose();
    }
  }

  @override
  bool operator ==(Object other) => other is _ArtImage && other.url == url;

  @override
  int get hashCode => url.hashCode;

  @override
  String toString() => '_ArtImage($url)';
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
