import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/settings/rotor_settings.dart';

/// Rotor's menus, from the main menu down.
///
/// The screens show whatever this tree says, so a menu is reordered or added
/// here, without new screen code. Items that don't do anything yet open an
/// [EmptySpec] with their name as the title.
abstract final class MenuTree {
  /// Music: the library.
  static const ListSpec music = ListSpec(
    title: 'Music',
    items: <ListItem>[
      ListItem(
        title: 'Playlists',
        opens: EmptySpec(title: 'Playlists'),
      ),
      ListItem(
        title: 'Artists',
        opens: EmptySpec(title: 'Artists'),
      ),
      ListItem(
        title: 'Albums',
        opens: EmptySpec(title: 'Albums'),
      ),
      ListItem(
        title: 'Songs',
        opens: EmptySpec(title: 'Songs'),
      ),
      ListItem(
        title: 'Liked Songs',
        opens: EmptySpec(title: 'Liked Songs'),
      ),
      ListItem(
        title: 'Search',
        opens: EmptySpec(title: 'Search'),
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

  /// Settings. Each row is a setting: toggles show On or Off, and the
  /// center button changes them.
  static const ListSpec settings = ListSpec(
    title: 'Settings',
    items: <ListItem>[
      ListItem(title: 'Haptics', toggles: BoolSetting.haptics),
      ListItem(title: 'Click Sound', toggles: BoolSetting.clickSound),
    ],
  );

  /// The main menu, the first screen.
  static const ListSpec main = ListSpec(
    title: 'Rotor',
    items: <ListItem>[
      ListItem(title: 'Music', opens: music),
      ListItem(
        title: 'Podcasts',
        opens: EmptySpec(title: 'Podcasts'),
      ),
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
      // Shown only while something is playing, which needs playback.
      ListItem(
        title: 'Now Playing',
        opens: EmptySpec(title: 'Now Playing'),
        hidden: true,
      ),
    ],
  );
}
