import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/playback/spotify_playback.dart';
import 'package:rotor/src/playback/spotify_remote.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/spotify/spotify_auth_service.dart';
import 'package:rotor/src/spotify/spotify_config.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_profile.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';
import 'package:rotor/src/theme/font_licenses.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  registerFontLicenses();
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
  final RotorSpotify spotify = RotorSpotify(
    account: account,
    library: SpotifyWebLibrary(
      SpotifyWebApi(auth: auth, httpClient: httpClient),
    ),
  );
  // Where there's no Spotify bridge (Android for now), every command fails
  // with "Spotify isn't available on this device."
  final SpotifyPlayback playback = SpotifyPlayback(
    remote: MethodChannelSpotifyRemote(),
    auth: auth,
    clientId: SpotifyConfig.clientId,
    redirectUri: SpotifyConfig.redirectUri,
    appResumed: SpotifyPlayback.appResumes(),
  );
  unawaited(account.start());
  runApp(RotorApp(spotify: spotify, playback: playback));
}
