import 'package:flutter/foundation.dart';

import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

/// A Spotify Connect device, as `GET /me/player/devices` lists it.
@immutable
class SpotifyDevice {
  const SpotifyDevice({
    required this.id,
    required this.name,
    this.type = '',
    this.isActive = false,
    this.isRestricted = false,
  });

  /// Reads a device object, or returns null for JSON that isn't one: not
  /// an object, or without a name. A device without an ID is kept, since
  /// it can still be the active one.
  static SpotifyDevice? tryParse(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    final Object? name = json['name'];
    if (name is! String || name.isEmpty) {
      return null;
    }
    final Object? id = json['id'];
    final Object? type = json['type'];
    return SpotifyDevice(
      id: id is String && id.isNotEmpty ? id : null,
      name: name,
      type: type is String ? type : '',
      isActive: json['is_active'] == true,
      isRestricted: json['is_restricted'] == true,
    );
  }

  /// Spotify's ID for the device, or null when it gave none. Spotify keeps
  /// IDs only for a while, so they're read fresh rather than saved for long.
  final String? id;

  /// The name the user gave the device.
  final String name;

  /// Spotify's device type, such as `Computer` or `Speaker`, or empty.
  final String type;

  /// Whether the device is the one playing now.
  final bool isActive;

  /// Whether the device refuses Web API commands.
  final bool isRestricted;

  /// Whether playback can be moved to the device: it has an ID and takes
  /// Web API commands.
  bool get canTransfer => id != null && !isRestricted;

  /// A short name for [type], or null for an unknown type.
  String? get typeLabel => switch (type.toLowerCase()) {
    'computer' => 'Computer',
    'smartphone' => 'Phone',
    'tablet' => 'Tablet',
    'speaker' => 'Speaker',
    'tv' => 'TV',
    'avr' => 'Receiver',
    'stb' => 'Set-Top Box',
    'audiodongle' => 'Dongle',
    'gameconsole' => 'Console',
    'castvideo' || 'castaudio' => 'Cast',
    'automobile' => 'Car',
    'smartwatch' => 'Watch',
    _ => null,
  };

  /// A copy with [isActive] set.
  SpotifyDevice copyWith({bool? isActive}) => SpotifyDevice(
    id: id,
    name: name,
    type: type,
    isActive: isActive ?? this.isActive,
    isRestricted: isRestricted,
  );

  @override
  bool operator ==(Object other) =>
      other is SpotifyDevice &&
      other.id == id &&
      other.name == name &&
      other.type == type &&
      other.isActive == isActive &&
      other.isRestricted == isRestricted;

  @override
  int get hashCode => Object.hash(id, name, type, isActive, isRestricted);

  @override
  String toString() => 'SpotifyDevice($name, $type, id: $id)';
}

/// The user's Spotify Connect devices, and moving playback between them.
/// The real implementation is [SpotifyWebDevices]; tests use a fake.
///
/// Methods throw `SpotifyApiException`s and `SpotifyAuthException`s.
abstract interface class SpotifyDevices {
  /// The devices Spotify can see now, in Spotify's order.
  Future<List<SpotifyDevice>> devices();

  /// Whether something is playing now, on any device.
  Future<bool> isPlaying();

  /// Moves playback to the device [deviceId]. With [play], it plays there;
  /// otherwise it stays paused.
  Future<void> transfer(String deviceId, {required bool play});
}

/// [SpotifyDevices] backed by the Web API.
class SpotifyWebDevices implements SpotifyDevices {
  const SpotifyWebDevices(this.api);

  final SpotifyWebApi api;

  /// The `reason` of a 403 sent when the account needs Spotify Premium.
  static const String premiumRequiredReason = 'PREMIUM_REQUIRED';

  /// Runs [request], turning a 403 that asks for Premium into
  /// [SpotifyPremiumRequired].
  static Future<T> _premium<T>(Future<T> Function() request) async {
    try {
      return await request();
    } on SpotifyApiForbidden catch (error) {
      if (error.reason == premiumRequiredReason) {
        throw const SpotifyPremiumRequired();
      }
      rethrow;
    }
  }

  @override
  Future<List<SpotifyDevice>> devices() async {
    final Map<String, Object?> body = await _premium(
      () => api.getJson(api.endpoint('me/player/devices')),
    );
    final Object? devices = body['devices'];
    if (devices is! List<Object?>) {
      throw const SpotifyUnexpectedResponse();
    }
    return <SpotifyDevice>[
      for (final Object? device in devices) ?SpotifyDevice.tryParse(device),
    ];
  }

  @override
  Future<bool> isPlaying() async {
    // No Content means nothing is playing or paused anywhere.
    final Map<String, Object?>? body = await _premium(
      () => api.send('GET', api.endpoint('me/player')),
    );
    return body?['is_playing'] == true;
  }

  @override
  Future<void> transfer(String deviceId, {required bool play}) async {
    await _premium(
      () => api.send(
        'PUT',
        api.endpoint('me/player'),
        body: transferBody(deviceId, play: play),
      ),
    );
  }

  /// The body of `PUT /me/player`: Spotify takes exactly one device ID.
  static Map<String, Object?> transferBody(
    String deviceId, {
    required bool play,
  }) => <String, Object?>{
    'device_ids': <String>[deviceId],
    'play': play,
  };
}
