import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_devices.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

import 'fakes.dart';

void main() {
  http.Response json(Object body, [int status = 200]) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), status);

  late List<http.Request> requests;

  /// Devices whose server answers every request with [respond].
  SpotifyWebDevices devices(http.Response Function(http.Request) respond) =>
      SpotifyWebDevices(
        SpotifyWebApi(
          auth: FakeSpotifyAuth(loggedIn: true),
          httpClient: MockClient((http.Request request) async {
            requests.add(request);
            return respond(request);
          }),
          delay: (_) async {},
        ),
      );

  setUp(() => requests = <http.Request>[]);

  group('parsing', () {
    test('reads a device object', () {
      expect(
        SpotifyDevice.tryParse(<String, Object?>{
          'id': 'abc',
          'is_active': true,
          'is_private_session': false,
          'is_restricted': false,
          'name': 'Kitchen Speaker',
          'type': 'Speaker',
          'volume_percent': 40,
          'supports_volume': true,
        }),
        const SpotifyDevice(
          id: 'abc',
          name: 'Kitchen Speaker',
          type: 'Speaker',
          isActive: true,
        ),
      );
    });

    test('keeps a device without an ID, which can take no transfer', () {
      final SpotifyDevice? device = SpotifyDevice.tryParse(<String, Object?>{
        'id': null,
        'is_active': true,
        'name': 'Living Room',
        'type': 'TV',
      });
      expect(device, isNotNull);
      expect(device!.id, isNull);
      expect(device.isActive, isTrue);
      expect(device.canTransfer, isFalse);
    });

    test('an empty ID counts as none', () {
      expect(
        SpotifyDevice.tryParse(<String, Object?>{'id': '', 'name': 'Desk'})!.id,
        isNull,
      );
    });

    test('keeps a restricted device, which can take no transfer', () {
      final SpotifyDevice device = SpotifyDevice.tryParse(<String, Object?>{
        'id': 'r1',
        'is_restricted': true,
        'name': 'Office',
        'type': 'Computer',
      })!;
      expect(device.isRestricted, isTrue);
      expect(device.canTransfer, isFalse);
    });

    test('skips JSON that is not a named device', () {
      expect(SpotifyDevice.tryParse(null), isNull);
      expect(SpotifyDevice.tryParse('device'), isNull);
      expect(SpotifyDevice.tryParse(<String, Object?>{'id': 'x'}), isNull);
      expect(
        SpotifyDevice.tryParse(<String, Object?>{'id': 'x', 'name': ''}),
        isNull,
      );
    });

    test('missing flags and type default to off and empty', () {
      final SpotifyDevice device = SpotifyDevice.tryParse(<String, Object?>{
        'id': 'x',
        'name': 'Desk',
        'is_active': 'yes',
      })!;
      expect(device.type, '');
      expect(device.typeLabel, isNull);
      expect(device.isActive, isFalse);
      expect(device.isRestricted, isFalse);
      expect(device.canTransfer, isTrue);
    });

    test('type labels ignore case and leave unknown types out', () {
      String? label(String type) =>
          SpotifyDevice(id: 'x', name: 'n', type: type).typeLabel;
      expect(label('Computer'), 'Computer');
      expect(label('Smartphone'), 'Phone');
      expect(label('speaker'), 'Speaker');
      expect(label('TV'), 'TV');
      expect(label('AVR'), 'Receiver');
      expect(label('CastAudio'), 'Cast');
      expect(label('Unknown'), isNull);
      expect(label('Hologram'), isNull);
    });
  });

  group('devices', () {
    test('GETs me/player/devices and skips bad entries', () async {
      final SpotifyWebDevices api = devices(
        (_) => json(<String, Object?>{
          'devices': <Object?>[
            <String, Object?>{'id': 'a', 'name': 'Phone', 'type': 'Smartphone'},
            null,
            <String, Object?>{'id': 'b'},
            <String, Object?>{'id': null, 'name': 'TV', 'is_active': true},
          ],
        }),
      );
      final List<SpotifyDevice> list = await api.devices();
      expect(requests.single.method, 'GET');
      expect(
        requests.single.url.toString(),
        'https://api.spotify.com/v1/me/player/devices',
      );
      expect(list.map((SpotifyDevice d) => d.name), <String>['Phone', 'TV']);
    });

    test('an empty list is no devices', () async {
      final SpotifyWebDevices api = devices(
        (_) => json(<String, Object?>{'devices': <Object?>[]}),
      );
      expect(await api.devices(), isEmpty);
    });

    test('a body without a devices list is unexpected', () async {
      final SpotifyWebDevices api = devices((_) => json(<String, Object?>{}));
      await expectLater(
        api.devices(),
        throwsA(isA<SpotifyUnexpectedResponse>()),
      );
    });

    test('a 403 that asks for Premium says so', () async {
      final SpotifyWebDevices api = devices(
        (_) => json(<String, Object?>{
          'error': <String, Object?>{
            'status': 403,
            'message': 'Player command failed: Premium required',
            'reason': SpotifyWebDevices.premiumRequiredReason,
          },
        }, 403),
      );
      await expectLater(api.devices(), throwsA(isA<SpotifyPremiumRequired>()));
    });

    test('another 403 is forbidden, and a 404 not found', () async {
      await expectLater(
        devices((_) => http.Response('', 403)).devices(),
        throwsA(isA<SpotifyApiForbidden>()),
      );
      await expectLater(
        devices((_) => http.Response('', 404)).devices(),
        throwsA(isA<SpotifyApiNotFound>()),
      );
    });

    test('a network failure is unreachable', () async {
      await expectLater(
        devices((_) => throw http.ClientException('offline')).devices(),
        throwsA(isA<SpotifyApiUnreachable>()),
      );
    });
  });

  group('isPlaying', () {
    test('reads is_playing from me/player', () async {
      final SpotifyWebDevices api = devices(
        (_) => json(<String, Object?>{'is_playing': true}),
      );
      expect(await api.isPlaying(), isTrue);
      expect(
        requests.single.url.toString(),
        'https://api.spotify.com/v1/me/player',
      );
    });

    test('No Content means nothing is playing', () async {
      final SpotifyWebDevices api = devices((_) => http.Response('', 204));
      expect(await api.isPlaying(), isFalse);
    });

    test('a paused player is not playing', () async {
      final SpotifyWebDevices api = devices(
        (_) => json(<String, Object?>{'is_playing': false}),
      );
      expect(await api.isPlaying(), isFalse);
    });
  });

  group('transfer', () {
    test('the body names one device and whether to play', () {
      expect(
        SpotifyWebDevices.transferBody('abc', play: true),
        <String, Object?>{
          'device_ids': <String>['abc'],
          'play': true,
        },
      );
      expect(
        SpotifyWebDevices.transferBody('abc', play: false)['play'],
        isFalse,
      );
    });

    test('PUTs the body as JSON to me/player', () async {
      final SpotifyWebDevices api = devices((_) => http.Response('', 204));
      await api.transfer('abc', play: false);
      final http.Request request = requests.single;
      expect(request.method, 'PUT');
      expect(request.url.toString(), 'https://api.spotify.com/v1/me/player');
      expect(request.headers['Content-Type'], startsWith('application/json'));
      expect(request.headers['Authorization'], 'Bearer fake-access-token');
      expect(jsonDecode(request.body), <String, Object?>{
        'device_ids': <Object?>['abc'],
        'play': false,
      });
    });

    test('any 2xx answer is success', () async {
      for (final int status in <int>[200, 202, 204]) {
        await devices((_) => http.Response('', status))
            .transfer('a', play: true);
      }
    });

    test('a 401 refreshes the token and sends the body again', () async {
      int calls = 0;
      final SpotifyWebDevices api = devices(
        (_) => http.Response('', ++calls == 1 ? 401 : 204),
      );
      await api.transfer('abc', play: true);
      expect(requests, hasLength(2));
      expect(jsonDecode(requests.last.body), <String, Object?>{
        'device_ids': <Object?>['abc'],
        'play': true,
      });
    });

    test('a 404 for a gone device is not found', () async {
      await expectLater(
        devices((_) => http.Response('', 404)).transfer('gone', play: false),
        throwsA(isA<SpotifyApiNotFound>()),
      );
    });

    test('a 403 that asks for Premium says so', () async {
      await expectLater(
        devices(
          (_) => json(<String, Object?>{
            'error': <String, Object?>{'reason': 'PREMIUM_REQUIRED'},
          }, 403),
        ).transfer('abc', play: true),
        throwsA(isA<SpotifyPremiumRequired>()),
      );
    });
  });
}
