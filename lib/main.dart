import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/spotify/spotify_auth_service.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_login_gate.dart';
import 'package:rotor/src/spotify/spotify_profile.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';
import 'package:rotor/src/stats/stats_menu.dart';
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
  final SpotifyWebApi api = SpotifyWebApi(auth: auth, httpClient: httpClient);
  final RotorSpotify spotify = RotorSpotify(
    account: account,
    library: SpotifyWebLibrary(api),
  );
  unawaited(account.start());
  final SpotifyLoginGate gate = SpotifyLoginGate(auth)..start();
  runApp(
    SpotifyLoginGateScope(
      gate: gate,
      child: SpotifyStatsScope(
        stats: SpotifyWebStats(api),
        child: RotorApp(spotify: spotify),
      ),
    ),
  );
}
