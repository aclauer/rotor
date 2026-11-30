import 'package:flutter/widgets.dart';

import 'package:rotor/src/art/art_panel.dart';
import 'package:rotor/src/art/item_art.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/playback/playback.dart';

/// The art panel of a list screen, for its highlighted [item]:
///
/// - a row with [ListItem.art], such as a song, album, artist, playlist or
///   show: its image, the smallest at least as wide as the panel, or the
///   placeholder when it has none;
/// - any other row, such as in the main menu: the cover of what Spotify
///   has loaded, from the [Playback] above, or the placeholder when
///   nothing is loaded;
/// - no row, while a list loads: the placeholder.
class ListArtPanel extends StatelessWidget {
  const ListArtPanel({required this.item, super.key});

  /// The highlighted row, or null when the list has none.
  final ListItem? item;

  @override
  Widget build(BuildContext context) {
    final Playback? playback = PlaybackScope.maybeOf(context);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final int pixels =
            (constraints.maxWidth *
                    (MediaQuery.maybeDevicePixelRatioOf(context) ?? 1))
                .ceil();
        // Always the same widgets, so the panel keeps its image and its
        // wait between kinds of rows.
        return ListenableBuilder(
          listenable: Listenable.merge(<Listenable?>[playback?.state]),
          builder: (BuildContext context, _) => ArtPanel(
            source: _source(context, pixels, playback),
            retry: playback?.state,
          ),
        );
      },
    );
  }

  ArtSource? _source(BuildContext context, int pixels, Playback? playback) {
    final ListItem? item = this.item;
    if (item == null) {
      return null;
    }
    final ItemArt? art = item.art;
    if (art != null) {
      return art.sourceFor(context, pixels);
    }
    return nowPlayingCover(playback);
  }

  /// The cover of the track [playback] has loaded, or null when there's
  /// none.
  static ArtSource? nowPlayingCover(Playback? playback) {
    final PlayerState? player = playback?.state.value.player;
    final String? ref = player != null && player.hasTrack
        ? player.imageRef
        : null;
    if (playback == null || ref == null) {
      return null;
    }
    return ArtSource(
      key: 'spotify-cover:$ref',
      load: () => playback.fetchImage(ref),
    );
  }
}
