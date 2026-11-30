import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/spotify/spotify_auth_service.dart';
import 'package:rotor/src/spotify/spotify_login_gate.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';
import 'package:rotor/src/stats/stats_menu.dart';
import 'package:rotor/src/theme/font_licenses.dart';

void main() {
  registerFontLicenses();
  final http.Client httpClient = http.Client();
  final SpotifyAuthService auth = SpotifyAuthService.fromEnvironment(
    httpClient: httpClient,
  );
  final SpotifyWebApi api = SpotifyWebApi(auth: auth, httpClient: httpClient);
  final SpotifyLoginGate gate = SpotifyLoginGate(auth)..start();
  runApp(
    // Above the app, so every screen on its navigator can find them.
    SpotifyLoginGateScope(
      gate: gate,
      child: SpotifyStatsScope(
        stats: SpotifyWebStats(api),
        child: const RotorApp(),
      ),
    ),
  );
}
