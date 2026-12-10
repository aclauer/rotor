import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import 'package:rotor/src/spotify/spotify_auth_service.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_login_debug_screen.dart';
import 'package:rotor/src/spotify/spotify_profile.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';
import 'package:rotor/src/theme/font_licenses.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// A debug entry point for trying the Spotify login and library loading on
/// a phone, without the rest of Rotor.
///
/// ```sh
/// flutter run -t lib/main_spotify_login.dart \
///   --dart-define-from-file=dart_defines.json
/// ```
///
/// `dart_defines.json` holds `{"SPOTIFY_CLIENT_ID": "<id>"}` and is
/// git-ignored, like every `dart_defines*.json` file.
void main() {
  registerFontLicenses();
  final http.Client httpClient = http.Client();
  final SpotifyAuthService auth = SpotifyAuthService.fromEnvironment(
    httpClient: httpClient,
  );
  final SpotifyProfileClient profiles = SpotifyProfileClient(
    auth: auth,
    httpClient: httpClient,
  );
  final SpotifyLibrary library = SpotifyWebLibrary(
    SpotifyWebApi(auth: auth, httpClient: httpClient),
  );
  runApp(
    RotorThemeScope(
      theme: RotorTheme.classic,
      child: WidgetsApp(
        title: 'Rotor',
        color: RotorTheme.classic.screenBackground,
        debugShowCheckedModeBanner: false,
        builder: (BuildContext context, Widget? child) =>
            SpotifyLoginDebugScreen(
              auth: auth,
              loadProfile: profiles.fetchMe,
              library: library,
            ),
      ),
    ),
  );
}
