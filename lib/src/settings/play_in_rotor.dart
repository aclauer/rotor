import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/library/permission_prompt.dart';
import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/playback_message.dart';
import 'package:rotor/src/settings/rotor_settings.dart';

/// Settings → Play in Rotor: songs play in Rotor instead of the Spotify app.
///
/// Only iOS has a player for it. Elsewhere the row is hidden and the setting
/// counts as off, whatever is saved.
abstract final class PlayInRotor {
  static const String title = 'Play in Rotor';

  /// Shown when the login needs new permissions.
  static const String reason =
      'Rotor can play music itself. Spotify needs you to log in again.';

  /// The permissions Spotify's web player needs.
  static const Set<String> scopes = <String>{'streaming', 'user-read-email'};

  /// Whether this platform has a player.
  static bool get isAvailable => defaultTargetPlatform == TargetPlatform.iOS;

  static bool isOnIn(RotorSettings settings) =>
      isAvailable && settings[BoolSetting.playInRotor];

  /// The row in Settings.
  static ListItem get row => ListItem(
    title: title,
    toggles: BoolSetting.playInRotor,
    beforeTurningOn: _ensureAllowed,
    hidden: !isAvailable,
  );

  /// The row for the little player on the lock screen, which only shows for
  /// songs that play in Rotor.
  static ListItem get cardRow => ListItem(
    title: 'Lock Screen Card',
    toggles: BoolSetting.lockScreenCard,
    hidden: !isAvailable,
  );

  /// The logins that chose Not Now, which aren't asked again before the next
  /// launch.
  static final Expando<int> _declined = Expando<int>();

  /// Whether [request] plays an episode. Those stay in the Spotify app.
  static bool isEpisode(PlayRequest request) => switch (request) {
    PlayTrack(:final String uri) => _isEpisodeUri(uri),
    PlayInContext(:final String trackUri) ||
    PlayTrackList(:final String trackUri) => _isEpisodeUri(trackUri),
    PlayContext() || PlayShuffled() => false,
  };

  static bool _isEpisodeUri(String uri) => uri.startsWith('spotify:episode:');

  /// Before the setting turns on: asks for a new login if this one lacks a
  /// permission. Without a login there is nothing to ask, as a new one has
  /// them all.
  static Future<bool> _ensureAllowed(BuildContext context) async {
    final SpotifyAccount? account = SpotifyScope.maybeOf(context)?.account;
    return account == null ||
        !account.isLoggedIn ||
        (await _ask(context, account) ?? false);
  }

  /// Shown when a song was chosen from the library of the account before.
  static const String otherAccountMessage = 'New account. Choose again.';

  /// Before [request] plays: asks for a new login if the setting is on and
  /// this one lacks a permission. Answers whether to go on.
  ///
  /// After Not Now it goes on, in the Spotify app, and isn't asked again
  /// before the next launch or login. Going back plays nothing. After a login
  /// with another account it doesn't play either, and says so, as it was
  /// chosen from the library of the one before.
  static Future<bool> beforePlay(
    BuildContext context,
    PlayRequest request,
  ) async {
    final RotorSettings? settings = RotorSettings.maybeRead(context);
    final SpotifyAccount? account = SpotifyScope.maybeOf(context)?.account;
    if (settings == null ||
        account == null ||
        !isOnIn(settings) ||
        !account.isLoggedIn ||
        isEpisode(request) ||
        _declined[account] == account.session) {
      return true;
    }
    final int session = account.session;
    final String? user = account.profile?.id;
    final bool? isAllowed = await _ask(context, account);
    if (isAllowed != true) {
      if (isAllowed == false) {
        _declined[account] = session;
      }
      return isAllowed == false;
    }
    if (account.session == session) {
      return true;
    }
    await account.loadProfile();
    if (user != null && account.profile?.id == user) {
      return true;
    }
    if (context.mounted) {
      PlaybackMessage.show(context, otherAccountMessage);
    }
    return false;
  }

  static Future<bool?> _ask(BuildContext context, SpotifyAccount account) =>
      PermissionPrompt.ask(
        context,
        account: account,
        scopes: scopes,
        title: title,
        reason: reason,
      );
}
