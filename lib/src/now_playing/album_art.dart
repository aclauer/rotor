import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/art/art_image.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The cover image Spotify identifies as [imageRef], from the [Playback]
/// above, filling a square with slightly rounded corners.
///
/// Until it loads, or when there's none, it shows a plain square. When
/// [imageRef] changes, the old cover stays until the new one arrives. A
/// cover that couldn't load, such as while not connected, is asked for
/// again when the playback state next changes.
class AlbumArt extends StatefulWidget {
  const AlbumArt({required this.imageRef, super.key});

  /// [PlayerState.imageRef] of the track, or null for none.
  final String? imageRef;

  /// The key of the loaded image, for tests.
  static const Key imageKey = Key('album-art-image');

  @override
  State<AlbumArt> createState() => _AlbumArtState();
}

class _AlbumArtState extends State<AlbumArt> {
  Playback? _playback;
  Uint8List? _bytes;
  String? _shown;
  String? _loading;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final Playback? playback = PlaybackScope.maybeOf(context);
    if (playback != _playback) {
      _playback?.state.removeListener(_reload);
      _playback = playback?..state.addListener(_reload);
      _reload();
    }
  }

  @override
  void didUpdateWidget(AlbumArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageRef != widget.imageRef) {
      _reload();
    }
  }

  @override
  void dispose() {
    _playback?.state.removeListener(_reload);
    super.dispose();
  }

  void _reload() => unawaited(_load());

  Future<void> _load() async {
    final String? ref = widget.imageRef;
    final Playback? playback = _playback;
    if (ref == null || playback == null) {
      if (_bytes != null) {
        setState(() {
          _bytes = null;
          _shown = null;
        });
      }
      return;
    }
    if (ref == _shown || ref == _loading) {
      return;
    }
    _loading = ref;
    final Uint8List? bytes = await playback.fetchImage(ref);
    if (!mounted || _loading != ref) {
      return;
    }
    _loading = null;
    if (widget.imageRef != ref) {
      // The track changed while it loaded.
      _reload();
      return;
    }
    setState(() {
      _bytes = bytes;
      _shown = bytes == null ? null : ref;
    });
  }

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final Uint8List? bytes = _bytes;
    final String? shown = _shown;
    final BorderRadius radius = BorderRadius.circular(3);
    return Semantics(
      image: true,
      label: 'Album art',
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: theme.progressTrackBorderColor, width: 0.5),
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: bytes == null || shown == null
              ? ColoredBox(color: theme.progressTrackColor)
              : Image(
                  key: AlbumArt.imageKey,
                  image: ArtImage('album-art:$shown', bytes),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  filterQuality: FilterQuality.medium,
                  excludeFromSemantics: true,
                ),
        ),
      ),
    );
  }
}
