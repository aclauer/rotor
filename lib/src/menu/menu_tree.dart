import 'package:flutter/widgets.dart';

import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/now_playing_menu.dart';
import 'package:rotor/src/playback/playback.dart';

/// Rotor's menus, from the main menu down.
///
/// The screens show whatever this tree says, so a menu is reordered or added
/// here, without new screen code. Items that don't do anything yet open an
/// [EmptySpec] with their name as the title.
abstract final class MenuTree {
  /// Music: the Spotify library, once logged in. Logged out, it has one
  /// row that starts the login.
  static const ListSpec music = ListSpec.source(title: 'Music', source: _music);

  /// The rows of [music] while logged in.
  static const List<ListItem> musicItems = <ListItem>[
    ListItem(
      title: 'Playlists',
      opens: ListSpec.source(
        title: 'Playlists',
        source: SpotifyMenus.playlists,
      ),
    ),
    ListItem(
      title: 'Artists',
      opens: ListSpec.source(title: 'Artists', source: SpotifyMenus.artists),
    ),
    ListItem(
      title: 'Albums',
      opens: ListSpec.source(title: 'Albums', source: SpotifyMenus.albums),
    ),
    ListItem(
      title: 'Songs',
      opens: ListSpec.source(title: 'Songs', source: SpotifyMenus.songs),
    ),
    ListItem(
      title: 'Liked Songs',
      opens: ListSpec.source(
        title: 'Liked Songs',
        source: SpotifyMenus.likedSongs,
      ),
    ),
    ListItem(
      title: 'Search',
      opens: EmptySpec(title: 'Search'),
    ),
  ];

  static ListSource _music(BuildContext context) =>
      SpotifyMenus.loginGate(context, (_) => StaticListSource(musicItems));

  /// Podcasts: the saved shows, once logged in.
  static const ListSpec podcasts = ListSpec.source(
    title: 'Podcasts',
    source: SpotifyMenus.podcasts,
  );

  /// Settings.
  static const ListSpec settings = ListSpec(
    title: 'Settings',
    items: <ListItem>[
      ListItem(
        title: 'Spotify',
        opens: ListSpec.source(title: 'Spotify', source: SpotifyMenus.account),
      ),
    ],
  );

  /// Extras: small tools.
  static const ListSpec extras = ListSpec(
    title: 'Extras',
    items: <ListItem>[
      ListItem(
        title: 'Clock',
        opens: EmptySpec(title: 'Clock'),
      ),
    ],
  );

  /// The main menu, the first screen.
  static const ListSpec main = ListSpec.source(title: 'Rotor', source: _main);

  /// The rows of [main]. Now Playing shows only while a track is loaded.
  static const List<ListItem> mainItems = <ListItem>[
    ListItem(title: 'Music', opens: music),
    ListItem(title: 'Podcasts', opens: podcasts),
    ListItem(
      title: 'Stats',
      opens: EmptySpec(title: 'Stats'),
    ),
    ListItem(title: 'Extras', opens: extras),
    ListItem(title: 'Settings', opens: settings),
    // Starts playback, so no chevron.
    ListItem(
      title: 'Shuffle Songs',
      opens: EmptySpec(title: 'Shuffle Songs'),
      showsChevron: false,
    ),
    // Shown only while a track is loaded.
    ListItem(title: 'Now Playing', opens: NowPlayingSpec()),
  ];

  static ListSource _main(BuildContext context) =>
      NowPlayingGateSource(mainItems, PlaybackScope.maybeOf(context));
}
