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
///
/// A list with its own art ([listArt], from [ListSpec.art]) shows that
/// instead, for every row and while it has none.
class ListArtPanel extends StatelessWidget {
  const ListArtPanel({required this.item, this.listArt, super.key});

  /// The highlighted row, or null when the list has none.
  final ListItem? item;

  /// The image for the whole list, shown in place of any row's, or null.
  final ItemArt? listArt;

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
    if (listArt != null) {
      return listArt!.sourceFor(context, pixels);
    }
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
    return coverOf(playback, ref);
  }

  /// The Spotify cover [ref], loaded through [playback], or null without
  /// either. A cover loaded before shows at once.
  static ArtSource? coverOf(Playback? playback, String? ref) {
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

/// One Spotify cover, by its image reference, loaded through the
/// [Playback] above, as a row's or a list's art. A screen about the song
/// playing takes the cover when it opens, so it keeps that song's cover
/// after the track moves on.
class PlayerCoverArt implements ItemArt {
  const PlayerCoverArt(this.imageRef);

  /// The cover of what [player] has loaded now, or null when it has none.
  static PlayerCoverArt? of(PlayerState? player) {
    final String? ref = player != null && player.hasTrack
        ? player.imageRef
        : null;
    return ref == null ? null : PlayerCoverArt(ref);
  }

  /// Spotify's reference to the image.
  final String imageRef;

  @override
  ArtSource? sourceFor(BuildContext context, int pixels) =>
      ListArtPanel.coverOf(PlaybackScope.maybeOf(context), imageRef);
}
