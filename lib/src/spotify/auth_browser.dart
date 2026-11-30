import 'package:flutter/services.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import 'package:rotor/src/spotify/spotify_auth.dart';

/// Opens a sign-in page and waits for the redirect back to the app.
abstract interface class AuthBrowser {
  /// Opens [url] and returns the URL Spotify redirected to, whose scheme is
  /// [callbackScheme].
  ///
  /// Throws [SpotifyLoginCancelled] when the user closes the page.
  Future<Uri> authenticate(Uri url, {required String callbackScheme});
}

/// An [AuthBrowser] using the system auth session: `ASWebAuthenticationSession`
/// on iOS and Custom Tabs on Android.
///
/// The redirect is caught by the session itself, so other apps registering
/// the same scheme can't intercept it.
class SystemAuthBrowser implements AuthBrowser {
  const SystemAuthBrowser();

  @override
  Future<Uri> authenticate(Uri url, {required String callbackScheme}) async {
    try {
      final String result = await FlutterWebAuth2.authenticate(
        url: url.toString(),
        callbackUrlScheme: callbackScheme,
      );
      return Uri.parse(result);
    } on PlatformException catch (error) {
      if (error.code == 'CANCELED') {
        throw const SpotifyLoginCancelled();
      }
      throw SpotifyAuthFailed(
        'Could not open the Spotify login page (${error.code}).',
      );
    }
  }
}
