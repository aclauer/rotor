import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import 'package:rotor/src/art/art_cache.dart';
import 'package:rotor/src/battery/plugin_battery_source.dart';
import 'package:rotor/src/feedback/click_sound.dart';
import 'package:rotor/src/history/history_store.dart';
import 'package:rotor/src/history/listening_history.dart';
import 'package:rotor/src/library/album_of_the_day.dart';
import 'package:rotor/src/library/library_warmer.dart';
import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/lyrics/lrclib.dart';
import 'package:rotor/src/lyrics/lyrics_library.dart';
import 'package:rotor/src/playback/now_playing_activity.dart';
import 'package:rotor/src/playback/spotify_playback.dart';
import 'package:rotor/src/playback/spotify_remote.dart';
import 'package:rotor/src/playback/spotify_web_player.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/settings/settings_store.dart';
import 'package:rotor/src/similar/listenbrainz.dart';
import 'package:rotor/src/similar/playable_songs.dart';
import 'package:rotor/src/similar/similar_playback.dart';
import 'package:rotor/src/similar/similar_songs.dart';
import 'package:rotor/src/spotify/spotify_auth_service.dart';
import 'package:rotor/src/spotify/spotify_config.dart';
import 'package:rotor/src/spotify/spotify_devices.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_profile.dart';
import 'package:rotor/src/spotify/spotify_search.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';
import 'package:rotor/src/theme/font_licenses.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerFontLicenses();
  final SettingsStore store = await openSettingsStore(<String>{
    ...RotorSettings.keys,
    ...PhoneDeviceCache.keys,
  });
  final RotorSettings settings = RotorSettings(store);
  final http.Client httpClient = http.Client();
  final SpotifyAuthService auth = SpotifyAuthService.fromEnvironment(
    httpClient: httpClient,
  );
  final SpotifyAccount account = SpotifyAccount(
    auth: auth,
    loadProfile: SpotifyProfileClient(
      auth: auth,
      httpClient: httpClient,
    ).fetchMe,
  );
  final SpotifyWebApi api = SpotifyWebApi(auth: auth, httpClient: httpClient);
  // Its own client, so a slow answer or a rate limit fails fast and playback
  // falls back to the Spotify app instead of waiting.
  final SpotifyWebApi playbackApi = SpotifyWebApi(
    auth: auth,
    httpClient: httpClient,
    requestTimeout: const Duration(milliseconds: 1500),
    maxRateLimitRetries: 0,
  );
  final RotorSpotify spotify = RotorSpotify(
    account: account,
    library: SpotifyWebLibrary(api),
    quickLibrary: SpotifyWebLibrary(playbackApi),
    search: SpotifyWebSearch(api),
    stats: SpotifyWebStats(api),
    art: ArtCache.http(httpClient),
    devices: SpotifyWebDevices(api),
    historyStore: SharedPreferencesHistoryStore(),
    albumOfTheDayStore: SharedPreferencesAlbumOfTheDayStore(),
  );
  final PhoneDeviceCache phoneDevice = PhoneDeviceCache(store)
    ..forgetOnLoginChange(account);
  // Where there's no Spotify bridge (Android), every command fails
  // with "Spotify isn't available on this device."
  late final NowPlayingActivityController activityController;
  final SpotifyPlayback playback = SpotifyPlayback(
    remote: MethodChannelSpotifyRemote(),
    auth: auth,
    clientId: SpotifyConfig.clientId,
    redirectUri: SpotifyConfig.redirectUri,
    appLifecycle: SpotifyPlayback.appLifecycleStates(),
    // The bridge stays connected in the background while the keepalive runs.
    staysConnectedInBackground: () => activityController.isKeepaliveRunning,
    webPlayer: SpotifyWebPlayer(api: playbackApi, devices: phoneDevice),
  );
  // Spotify plays episodes at the speed chosen in Settings, from the start
  // and whenever it changes.
  void followPodcastSpeed() =>
      playback.podcastSpeed = settings.podcastSpeed.value;
  followPodcastSpeed();
  settings.addListener(followPodcastSpeed);
  unawaited(account.start());
  final ValueNotifier<bool> loggedIn = ValueNotifier<bool>(account.isLoggedIn);
  account.addListener(() => loggedIn.value = account.isLoggedIn);
  final LyricsLibrary lyrics = LyricsLibrary(
    source: LrclibSource(httpClient),
    store: SharedPreferencesLyricsStore(),
    loggedIn: loggedIn,
  );
  // Until the first lifecycle change, counted as in the foreground: the
  // bridge checks again before it starts an activity.
  final ValueNotifier<bool> inForeground = ValueNotifier<bool>(true);
  AppLifecycleListener(
    onStateChange: (AppLifecycleState state) =>
        inForeground.value = state == AppLifecycleState.resumed,
  );
  activityController = NowPlayingActivityController(
    playback: playback,
    activity: const MethodChannelNowPlayingActivity(),
    keepalive: const MethodChannelBackgroundKeepalive(),
    settings: settings,
    loggedIn: loggedIn,
    inForeground: inForeground,
  );
  // Kept for the app's life, like the account they follow.
  final AppForeground foreground = AppForeground();
  LibraryWarmer(spotify: spotify, foreground: foreground).start();
  HistoryRefresher(
    history: spotify.history,
    login: account,
    isLoggedIn: () => account.isLoggedIn,
    foreground: foreground,
  ).start();
  final AudioClickSound clickSound = AudioClickSound();
  runApp(
    RotorApp(
      spotify: spotify,
      playback: SimilarPlayback(
        playback,
        source: ListenBrainzSource(httpClient),
        playable: (List<SimilarSong> songs, Cancellation cancelled) =>
            PlayableSongs.from(api, songs, cancelled),
        albumSongs: (String uri) =>
            PlayableSongs.ofAlbum(SpotifyWebLibrary(api), uri),
        changes: Listenable.merge(<Listenable>[settings, account]),
        isOn: () => settings[BoolSetting.similarSongs] && account.isLoggedIn,
      ),
      lyrics: lyrics,
      // Where the phone reports no battery, as in the iOS Simulator, the
      // title bar shows none.
      battery: PluginBatterySource(),
      settings: settings,
      clickSound: clickSound,
    ),
  );
  // Loads the sound and sets up the audio session after the first frame, so
  // it doesn't slow startup. Nobody turns the wheel that soon, so the first
  // click is still on time.
  WidgetsBinding.instance.addPostFrameCallback(
    (_) => unawaited(clickSound.load()),
  );
}
