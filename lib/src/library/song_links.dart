import 'package:flutter/widgets.dart';

import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

/// The ways from a song to its album and its artists.
///
/// A song may know them only by name, such as one the player describes.
/// [RotorSpotify.fullSong] finds them then.
abstract final class SongLinks {
  static const String albumTitle = 'Go to Album';
  static const String artistTitle = 'Go to Artist';

  /// The title of the list of a song's artists.
  static const String artistsListTitle = 'Artists';

  /// The album of [track], if its Spotify ID is known.
  static SpotifyAlbum? albumOf(SpotifyTrack track) =>
      (track.album?.id.isNotEmpty ?? false) ? track.album : null;

  /// The artists of [track], or none unless the Spotify IDs of all of them
  /// are known.
  static List<SpotifyArtist> artistsOf(SpotifyTrack track) =>
      track.artists.every((SpotifyArtist artist) => artist.id.isNotEmpty)
      ? track.artists
      : const <SpotifyArtist>[];

  /// The songs of [album], as the Albums list opens them.
  static ScreenSpec album(RotorSpotify spotify, SpotifyAlbum album) =>
      SpotifyMenus.albumRow(spotify)(album).opens!;

  /// The screen of [artist], as the Artists list opens it. A song's artists
  /// come without photos, so a followed one's is used when it's loaded.
  static ScreenSpec artist(RotorSpotify spotify, SpotifyArtist artist) =>
      SpotifyMenus.artistRow(spotify)(withPhoto(spotify, artist)).opens!;

  /// [artist] with the photo it has among the followed artists loaded so
  /// far, if it's one of them.
  static SpotifyArtist withPhoto(RotorSpotify spotify, SpotifyArtist artist) =>
      artist.images.isNotEmpty
      ? artist
      : spotify.followedArtists.items.firstWhere(
          (SpotifyArtist followed) => followed.id == artist.id,
          orElse: () => artist,
        );

  /// The screen of the only one of [artists], or a list to pick one from.
  static ScreenSpec artists(
    RotorSpotify spotify,
    List<SpotifyArtist> artists,
  ) => artists.length == 1
      ? artist(spotify, artists.single)
      : artistsList(spotify, artists);

  /// A list of a song's [artists], in its order. Selecting one runs
  /// [onSelect], or without it opens the artist's screen.
  static ListSpec artistsList(
    RotorSpotify spotify,
    List<SpotifyArtist> artists, {
    void Function(BuildContext context, SpotifyArtist artist)? onSelect,
  }) => ListSpec(
    title: artistsListTitle,
    items: <ListItem>[
      for (final SpotifyArtist artist in artists)
        _artistRow(spotify, withPhoto(spotify, artist), onSelect),
    ],
  );

  static ListItem _artistRow(
    RotorSpotify spotify,
    SpotifyArtist artist,
    void Function(BuildContext context, SpotifyArtist artist)? onSelect,
  ) {
    final ListItem row = SpotifyMenus.artistRow(spotify)(artist);
    return onSelect == null
        ? row
        : ListItem(
            title: row.title,
            art: row.art,
            onHold: row.onHold,
            onSelect: (BuildContext context) => onSelect(context, artist),
            showsChevron: true,
          );
  }
}
