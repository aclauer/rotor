import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// The art of a list row, such as an album cover, for the art panel.
///
/// Rows of Spotify items have art, even when the item has no image; menu
/// rows don't. See `ListArtPanel`.
abstract interface class ItemArt {
  /// The image to show for the row in a panel [pixels] physical pixels
  /// wide, or null for the placeholder. [context] is the list screen's, so
  /// the art can find what loads it above the screen.
  ArtSource? sourceFor(BuildContext context, int pixels);
}

/// One image the art panel can show: a [key] that names it, such as its
/// URL, and how to [load] it.
///
/// Two sources with the same [key] are the same image.
@immutable
class ArtSource {
  const ArtSource({required this.key, required this.load, this.peek});

  /// Names the image. The panel loads a new one only when the key changes.
  final String key;

  /// Loads the encoded image bytes, or gives null when it can't. Never
  /// throws.
  final Future<Uint8List?> Function() load;

  /// The bytes when they're already in memory, so the panel can show them
  /// at once, or null.
  final Uint8List? Function()? peek;

  @override
  bool operator ==(Object other) => other is ArtSource && other.key == key;

  @override
  int get hashCode => key.hashCode;

  @override
  String toString() => 'ArtSource($key)';
}
