import 'package:flutter/widgets.dart';

import 'package:rotor/src/extras/stopwatch_screen.dart';
import 'package:rotor/src/library/album_of_the_day.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/now_playing_menu.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/search/search_screen.dart';
import 'package:rotor/src/settings/about_menu.dart';
import 'package:rotor/src/settings/engraving_screen.dart';
import 'package:rotor/src/settings/play_in_rotor.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/settings/speakers_menu.dart';
import 'package:rotor/src/stats/stats_menu.dart';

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
      title: AlbumOfTheDay.title,
      opens: ListSpec.source(
        title: AlbumOfTheDay.title,
        source: AlbumOfTheDay.source,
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
    // The search screen has a text field, so it isn't a list spec.
    ListItem(title: 'Search', onSelect: SearchScreen.open, showsChevron: true),
  ];

  static ListSource _music(BuildContext context) =>
      SpotifyMenus.loginGate(context, (_) => StaticListSource(musicItems));

  /// Podcasts: the saved shows, once logged in.
  static const ListSpec podcasts = ListSpec.source(
    title: 'Podcasts',
    source: SpotifyMenus.podcasts,
  );

  /// Extras: small tools.
  static const ListSpec extras = ListSpec(
    title: 'Extras',
    items: <ListItem>[
      ListItem(title: 'Clock', opens: ClockSpec()),
      ListItem(title: StopwatchScreen.title, opens: stopwatch),
    ],
  );

  /// Extras → Stopwatch: the timer, then the logs of past runs.
  static const ListSpec stopwatch = ListSpec(
    title: StopwatchScreen.title,
    items: <ListItem>[
      // The timer is its own screen, not a list spec.
      ListItem(
        title: 'Timer',
        onSelect: StopwatchScreen.open,
        showsChevron: true,
      ),
      ListItem(
        title: 'Logs',
        opens: ListSpec.source(title: 'Logs', source: StopwatchLogs.logs),
      ),
    ],
  );

  /// Settings: About, the toggles, which show On or Off and change with the
  /// center button, Backlight, Sorting, Podcasts, Engraving, Speakers, then
  /// the Spotify account.
  static ListSpec get settings => ListSpec(
    title: 'Settings',
    items: <ListItem>[
      // First, as on the iPod.
      const ListItem(
        title: AboutMenu.title,
        opens: ListSpec.source(title: AboutMenu.title, source: AboutMenu.about),
      ),
      const ListItem(title: 'Haptics', toggles: BoolSetting.haptics),
      const ListItem(title: 'Click Sound', toggles: BoolSetting.clickSound),
      const ListItem(title: 'Large Text', toggles: BoolSetting.largeText),
      const ListItem(
        title: 'Backlight',
        showsChoiceOf: BacklightTimer.setting,
        opens: ListSpec(title: 'Backlight', items: backlightOptions),
      ),
      // Keeps the Live Activity current while locked. Its buttons only show
      // while this is on, since they need Rotor running in the background.
      const ListItem(
        title: 'Background Updates',
        toggles: BoolSetting.keepalive,
      ),
      PlayInRotor.cardRow,
      const ListItem(title: 'Sorting', opens: sorting),
      const ListItem(title: 'Podcasts', opens: podcastSettings),
      const ListItem(
        title: 'Similar Songs',
        showsChoiceOf: SwitchState.similarSongs,
        opens: similarSongs,
      ),
      // The engraving screen has text fields, so it isn't a list spec.
      const ListItem(
        title: EngravingScreen.title,
        onSelect: EngravingScreen.open,
        showsChevron: true,
      ),
      const ListItem(
        title: SpeakersMenu.title,
        opens: ListSpec.source(
          title: SpeakersMenu.title,
          source: SpeakersMenu.speakers,
        ),
      ),
      const ListItem(
        title: 'Spotify',
        opens: ListSpec.source(title: 'Spotify', source: SpotifyMenus.account),
      ),
      PlayInRotor.row,
    ],
  );

  /// Settings → Sorting: one row per list the user can sort, showing its
  /// order. Each opens the list's orders, with a check mark on the current
  /// one; the center button picks one.
  static const ListSpec sorting = ListSpec(
    title: 'Sorting',
    items: <ListItem>[
      ListItem(
        title: 'Songs',
        showsChoiceOf: SortedList.songs,
        opens: ListSpec.source(title: 'Songs', source: _songsSorts),
      ),
      ListItem(
        title: 'Albums',
        showsChoiceOf: SortedList.albums,
        opens: ListSpec.source(title: 'Albums', source: _albumsSorts),
      ),
      ListItem(
        title: 'Podcasts',
        showsChoiceOf: SortedList.podcasts,
        opens: ListSpec.source(title: 'Podcasts', source: _podcastsSorts),
      ),
    ],
  );

  /// Settings → Podcasts: Speed, showing the current speed. It opens the
  /// speeds, with a check mark on the current one; the center button picks
  /// one.
  static const ListSpec podcastSettings = ListSpec(
    title: 'Podcasts',
    items: <ListItem>[
      ListItem(
        title: 'Speed',
        showsChoiceOf: PodcastSpeed.setting,
        opens: ListSpec.source(title: 'Speed', source: _speeds),
      ),
    ],
  );

  /// Settings → Similar Songs: whether similar music follows a song from
  /// Search, and what is sent to find it.
  static const ListSpec similarSongs = ListSpec.source(
    title: 'Similar Songs',
    source: _similarSongs,
  );

  /// What [similarSongs] says is sent.
  static const String similarSongsNote =
      'After a song from Search, similar music plays. To find it, Rotor sends '
      "only the song's title and artist to ListenBrainz.";

  static ListSource _similarSongs(BuildContext context) =>
      const _SimilarSongsSource();

  /// The rows that choose the podcast speed.
  static List<ListItem> speedOptions() => <ListItem>[
    for (final PodcastSpeed speed in PodcastSpeed.values)
      ListItem(title: speed.label, chooses: speed),
  ];

  static ListSource _speeds(BuildContext context) =>
      StaticListSource(speedOptions());

  /// Settings → Backlight: how long the screen stays lit without input, with
  /// a check mark on the current choice.
  static const List<ListItem> backlightOptions = <ListItem>[
    ListItem(title: 'Always On', chooses: BacklightTimer.alwaysOn),
    ListItem(title: '10 Seconds', chooses: BacklightTimer.tenSeconds),
    ListItem(title: '30 Seconds', chooses: BacklightTimer.thirtySeconds),
    ListItem(title: '1 Minute', chooses: BacklightTimer.oneMinute),
  ];

  /// The rows that choose [list]'s order.
  static List<ListItem> sortOptions(SortedList list) => <ListItem>[
    for (final LibrarySort sort in list.options)
      ListItem(title: sort.label, chooses: SortChoice(list, sort)),
  ];

  static ListSource _songsSorts(BuildContext context) =>
      StaticListSource(sortOptions(SortedList.songs));

  static ListSource _albumsSorts(BuildContext context) =>
      StaticListSource(sortOptions(SortedList.albums));

  static ListSource _podcastsSorts(BuildContext context) =>
      StaticListSource(sortOptions(SortedList.podcasts));

  /// The main menu, the first screen.
  static const ListSpec main = ListSpec.source(title: 'Rotor', source: _main);

  /// The rows of [main]. Now Playing shows only while a track is loaded.
  static List<ListItem> get mainItems => <ListItem>[
    const ListItem(title: 'Music', opens: music),
    const ListItem(title: 'Podcasts', opens: podcasts),
    const ListItem(title: 'Stats', opens: StatsMenu.stats),
    const ListItem(title: 'Extras', opens: extras),
    ListItem(title: 'Settings', opens: settings),
    // Starts playback, so a play marker rather than a chevron.
    const ListItem(
      title: SpotifyMenus.shuffleSongsTitle,
      onSelect: SpotifyMenus.shuffleSongs,
      startsPlayback: true,
    ),
    // Shown only while a track is loaded.
    const ListItem(title: 'Now Playing', opens: NowPlayingSpec()),
  ];

  static ListSource _main(BuildContext context) =>
      NowPlayingGateSource(mainItems, PlaybackScope.maybeOf(context));
}

/// The switch of [MenuTree.similarSongs], with the note below it. It never
/// changes: the list screen follows the setting itself.
class _SimilarSongsSource implements ListSource {
  const _SimilarSongsSource();

  @override
  ListRows get value => const ListRows(
    items: <ListItem>[
      ListItem(title: 'After Search', toggles: BoolSetting.similarSongs),
    ],
    note: MenuTree.similarSongsNote,
  );

  @override
  void request(int count) {}

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}

  @override
  void dispose() {}
}
