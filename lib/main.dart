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
import 'package:rotor/src/playback/connect_playback.dart';
import 'package:rotor/src/playback/home_widget.dart';
import 'package:rotor/src/playback/now_playing_activity.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/playback_switch.dart';
import 'package:rotor/src/playback/rotor_playback.dart';
import 'package:rotor/src/playback/spotify_playback.dart';
import 'package:rotor/src/playback/spotify_remote.dart';
import 'package:rotor/src/playback/spotify_web_player.dart';
import 'package:rotor/src/playback/web_player.dart';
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
import 'package:rotor/src/spotify/spotify_queue.dart';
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
  final ArtCache art = ArtCache.http(httpClient);
  final RotorSpotify spotify = RotorSpotify(
    account: account,
    library: SpotifyWebLibrary(api),
    quickLibrary: SpotifyWebLibrary(playbackApi),
    search: SpotifyWebSearch(api),
    stats: SpotifyWebStats(api),
    art: art,
    devices: SpotifyWebDevices(api),
    queue: SpotifyWebQueue(
      api,
      // Its own client: it never waits after a rate limit, so a song isn't
      // added long after it was asked for, but it leaves a weak signal time
      // to answer, since an unanswered song may have been added or not.
      commands: SpotifyWebApi(
        auth: auth,
        httpClient: httpClient,
        requestTimeout: const Duration(seconds: 5),
        maxRateLimitRetries: 0,
      ),
    ),
    historyStore: SharedPreferencesHistoryStore(),
    albumOfTheDayStore: SharedPreferencesAlbumOfTheDayStore(),
  );
  final PhoneDeviceCache phoneDevice = PhoneDeviceCache(store)
    ..forgetOnLoginChange(account);
  // Where there's no Spotify bridge (Android), every command fails
  // with "Spotify isn't available on this device."
  late final NowPlayingActivityController activityController;
  final SpotifyPlayback spotifyApp = SpotifyPlayback(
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
      spotifyApp.podcastSpeed = settings.podcastSpeed.value;
  followPodcastSpeed();
  settings.addListener(followPodcastSpeed);
  final Future<void> loginLoaded = account.start();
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
  // Playing in Rotor itself, or on a speaker: nothing here is used while the
  // setting is off.
  final SpotifyWebApi deviceApi = SpotifyWebApi(
    auth: auth,
    httpClient: httpClient,
    requestTimeout: const Duration(seconds: 4),
    maxRateLimitRetries: 0,
  );
  final SpotifyWebPlayer devicePlayer = SpotifyWebPlayer(
    api: deviceApi,
    devices: phoneDevice,
    timeout: RotorPlayback.playTimeout,
    triesCollections: true,
  );
  final PlaybackSwitch playback = PlaybackSwitch(
    spotifyApp: spotifyApp,
    releaseSpotifyApp: spotifyApp.release,
    showSpotifyApp: spotifyApp.showWhatPlays,
    refreshSpotifyApp: spotifyApp.refresh,
    rotor: RotorPlayback(
      player: WebViewWebPlayer(),
      web: devicePlayer,
      devices: SpotifyWebDevices(deviceApi),
      accessToken: auth.accessToken,
      loadImage: art.load,
      inForeground: inForeground,
      beforeLoad: () async {
        // The hold first, so it's never later than what ends it.
        final Future<void> held = activityController.hold();
        // The page needs the app's window, and the first screen comes first.
        await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
        await held.timeout(PlaybackSwitch.holdTimeout, onTimeout: () {});
      },
    ),
    connect: ConnectPlayback(
      api: deviceApi,
      covers: art,
      playOn:
          (
            PlayRequest request,
            String deviceId, {
            required bool Function() isWanted,
          }) async {
            await devicePlayer.playOrThrow(
              request,
              deviceId,
              isWanted: isWanted,
            );
            return true;
          },
      inForeground: inForeground,
    ),
    playsInRotor: PlaysInRotor(settings: settings, account: account),
    inForeground: inForeground,
    hold: () => activityController.hold(),
    letGo: () => activityController.release(),
  );
  activityController = NowPlayingActivityController(
    playback: playback,
    activity: const MethodChannelNowPlayingActivity(),
    keepalive: const MethodChannelBackgroundKeepalive(),
    settings: settings,
    loggedIn: loggedIn,
    inForeground: inForeground,
    controls: spotifyApp.hasCommands,
    playsHere: playback.playsHere,
  );
  // What every button goes through, in the app, on the widget and on the lock
  // screen card, so a press counts the same wherever it comes from.
  final Playback pressed = SimilarPlayback(
    playback,
    source: ListenBrainzSource(httpClient),
    playable: (List<SimilarSong> songs, Cancellation cancelled) =>
        PlayableSongs.from(api, songs, cancelled),
    albumSongs: (String uri) =>
        PlayableSongs.ofAlbum(SpotifyWebLibrary(api), uri),
    changes: Listenable.merge(<Listenable>[settings, account]),
    isOn: () => settings[BoolSetting.similarSongs] && account.isLoggedIn,
  );
  final MethodChannelHomeWidget homeWidget = MethodChannelHomeWidget();
  // Kept for the app's life, like the playback it follows.
  HomeWidgetController(
    playback: pressed,
    widget: homeWidget,
    loggedIn: loggedIn,
    refresh: playback.refresh,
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
      playback: pressed,
      lyrics: lyrics,
      // Where the phone reports no battery, as in the iOS Simulator, the
      // title bar shows none.
      battery: PluginBatterySource(),
      settings: settings,
      clickSound: clickSound,
      nowPlayingRequests: homeWidget.taps,
    ),
  );
  // Music may play in Spotify already. Asked after the first frame, so it
  // doesn't slow startup, and once the login tells who is in charge.
  WidgetsBinding.instance.addPostFrameCallback(
    (_) => unawaited(loginLoaded.then((_) => playback.showWhatPlays())),
  );
  // Loads the sound and sets up the audio session after the first frame, so
  // it doesn't slow startup. Nobody turns the wheel that soon, so the first
  // click is still on time.
  WidgetsBinding.instance.addPostFrameCallback(
    (_) => unawaited(clickSound.load()),
  );
}
