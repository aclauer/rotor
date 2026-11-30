import 'package:flutter/foundation.dart';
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
        if (playback == null) {
          return ArtPanel(source: _source(context, pixels, null));
        }
        // The same widgets for every kind of row, so the panel keeps its
        // image and its wait between them.
        return ValueListenableBuilder<PlaybackState>(
          valueListenable: playback.state,
          builder: (BuildContext context, _, _) => ArtPanel(
            source: _source(context, pixels, playback),
            retry: playback.state,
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

  // The last cover each playback loaded, so a newly opened menu shows it
  // on its first frame instead of fading in from the placeholder.
  static final Expando<_LastCover> _lastCovers = Expando<_LastCover>(
    'last cover',
  );

  /// The cover of the track [playback] has loaded, or null when there's
  /// none. The last one loaded is kept, so it shows at once.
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
      load: () async {
        final Uint8List? bytes = await playback.fetchImage(ref);
        if (bytes != null) {
          _lastCovers[playback] = (ref: ref, bytes: bytes);
        }
        return bytes;
      },
      peek: () {
        final _LastCover? last = _lastCovers[playback];
        return last != null && last.ref == ref ? last.bytes : null;
      },
    );
  }
}

typedef _LastCover = ({String ref, Uint8List bytes});
