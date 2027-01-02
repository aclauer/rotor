import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/spotify_remote.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = MethodChannel('test/spotify_remote');
  final List<MethodCall> calls = <MethodCall>[];
  late MethodChannelSpotifyRemote remote;

  void answer(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) {
          calls.add(call);
          return handler(call);
        });
  }

  setUp(() {
    calls.clear();
    remote = MethodChannelSpotifyRemote(methods: channel);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('sends each command with its arguments', () async {
    answer((MethodCall call) async => null);
    final Uri redirect = Uri.parse('rotor-dev://callback');

    await remote.connect(
      clientId: 'client',
      redirectUri: redirect,
      accessToken: 'token',
    );
    await remote.authorize(
      clientId: 'client',
      redirectUri: redirect,
      playUri: 'spotify:track:a',
    );
    await remote.play('spotify:playlist:p');
    await remote.playInContext('spotify:album:b', 4);
    await remote.pause();
    await remote.resume();
    await remote.skipNext();
    await remote.skipPrevious();
    await remote.cancelAuthorization();
    await remote.disconnect();

    expect(calls.map((MethodCall call) => call.method), <String>[
      'connect',
      'authorize',
      'play',
      'playInContext',
      'pause',
      'resume',
      'skipNext',
      'skipPrevious',
      'cancelAuthorization',
      'disconnect',
    ]);
    expect(calls[0].arguments, <String, Object?>{
      'clientId': 'client',
      'redirectUri': 'rotor-dev://callback',
      'accessToken': 'token',
    });
    expect(calls[1].arguments, <String, Object?>{
      'clientId': 'client',
      'redirectUri': 'rotor-dev://callback',
      'playUri': 'spotify:track:a',
    });
    expect(calls[2].arguments, <String, Object?>{'uri': 'spotify:playlist:p'});
    expect(calls[3].arguments, <String, Object?>{
      'contextUri': 'spotify:album:b',
      'index': 4,
    });
  });

  test('reads answers', () async {
    answer(
      (MethodCall call) async => switch (call.method) {
        'isSpotifyInstalled' => true,
        'canPlayOnDemand' => false,
        'authorize' => false,
        'getPlayerState' => <String, Object?>{
          'trackUri': 'spotify:track:a',
          'trackName': 'Song',
          'artistName': 'Singer',
          'albumName': 'Record',
          'imageId': 'spotify:image:abc',
          'durationMs': 180000,
          'positionMs': 1500,
          'isPaused': true,
          'isEpisode': false,
          'contextUri': 'spotify:playlist:p',
          'contextTitle': 'Mix',
          'playbackSpeed': 1.5,
          'canSeek': false,
          'isShuffling': true,
        },
        _ => null,
      },
    );

    expect(await remote.isSpotifyInstalled(), isTrue);
    expect(
      await remote.authorize(
        clientId: 'client',
        redirectUri: Uri.parse('rotor-dev://callback'),
        playUri: '',
      ),
      isFalse,
    );
    expect(await remote.canPlayOnDemand(), isFalse);
    expect(
      await remote.playerState(),
      const PlayerState(
        trackUri: 'spotify:track:a',
        trackName: 'Song',
        artistName: 'Singer',
        albumName: 'Record',
        imageRef: 'spotify:image:abc',
        duration: Duration(minutes: 3),
        position: Duration(milliseconds: 1500),
        isPaused: true,
        contextUri: 'spotify:playlist:p',
        contextTitle: 'Mix',
        playbackSpeed: 1.5,
        canSeek: false,
        isShuffling: true,
      ),
    );
  });

  test('seeks to a position in milliseconds', () async {
    answer((MethodCall call) async => null);

    await remote.seekTo(61500);

    expect(calls.single.method, 'seekTo');
    expect(calls.single.arguments, <String, Object?>{'positionMs': 61500});
  });

  test('turns shuffle on and off', () async {
    answer((MethodCall call) async => null);

    await remote.setShuffle(true);
    await remote.setShuffle(false);

    expect(calls.map((MethodCall call) => call.method), <String>[
      'setShuffle',
      'setShuffle',
    ]);
    expect(calls[0].arguments, <String, Object?>{'enabled': true});
    expect(calls[1].arguments, <String, Object?>{'enabled': false});
  });

  test('sets the podcast speed', () async {
    answer((MethodCall call) async => null);

    await remote.setPodcastPlaybackSpeed(1.5);
    await remote.setPodcastPlaybackSpeed(1);

    expect(calls.map((MethodCall call) => call.method), <String>[
      'setPodcastPlaybackSpeed',
      'setPodcastPlaybackSpeed',
    ]);
    expect(calls[0].arguments, <String, Object?>{'speed': 1.5});
    expect(calls[1].arguments, <String, Object?>{'speed': 1.0});
  });

  test('a refused podcast speed fails as requestFailed', () async {
    answer(
      (MethodCall call) async => throw PlatformException(
        code: 'requestFailed',
        message: 'Spotify offers no podcast speeds.',
      ),
    );

    await expectLater(
      remote.setPodcastPlaybackSpeed(1.5),
      throwsA(
        isA<SpotifyRemoteException>().having(
          (SpotifyRemoteException e) => e.error,
          'error',
          SpotifyRemoteError.requestFailed,
        ),
      ),
    );
  });

  test('fetches an image as bytes', () async {
    final Uint8List png = Uint8List.fromList(<int>[1, 2, 3]);
    answer((MethodCall call) async => png);

    expect(await remote.fetchImage('spotify:image:abc', 384), png);
    expect(calls.single.method, 'fetchImage');
    expect(calls.single.arguments, <String, Object?>{
      'imageId': 'spotify:image:abc',
      'size': 384,
    });
  });

  test('an image the bridge answers empty fails', () async {
    answer((MethodCall call) async => null);

    await expectLater(
      remote.fetchImage('spotify:image:abc', 384),
      throwsA(
        isA<SpotifyRemoteException>().having(
          (SpotifyRemoteException e) => e.error,
          'error',
          SpotifyRemoteError.requestFailed,
        ),
      ),
    );
  });

  test('turns bridge errors into SpotifyRemoteExceptions', () async {
    answer(
      (MethodCall call) async => throw PlatformException(
        code: (call.arguments as Map<Object?, Object?>)['uri']! as String,
      ),
    );

    for (final SpotifyRemoteError error in <SpotifyRemoteError>[
      SpotifyRemoteError.notInstalled,
      SpotifyRemoteError.cancelled,
      SpotifyRemoteError.contextFailed,
      SpotifyRemoteError.connectionLost,
    ]) {
      await expectLater(
        remote.play(error.name),
        throwsA(
          isA<SpotifyRemoteException>().having(
            (SpotifyRemoteException e) => e.error,
            'error',
            error,
          ),
        ),
      );
    }
    await expectLater(
      remote.play('somethingNew'),
      throwsA(
        isA<SpotifyRemoteException>().having(
          (SpotifyRemoteException e) => e.error,
          'error',
          SpotifyRemoteError.unknown,
        ),
      ),
    );
  });

  test('without a bridge, every call is unavailable', () async {
    await expectLater(
      remote.isSpotifyInstalled(),
      throwsA(
        isA<SpotifyRemoteException>().having(
          (SpotifyRemoteException e) => e.error,
          'error',
          SpotifyRemoteError.unavailable,
        ),
      ),
    );
  });

  group('PlayerState.tryParse', () {
    test('rejects anything without a track URI', () {
      expect(PlayerState.tryParse(null), isNull);
      expect(PlayerState.tryParse('state'), isNull);
      expect(PlayerState.tryParse(<String, Object?>{'trackName': 'x'}), isNull);
    });

    test('fills in missing fields', () {
      expect(
        PlayerState.tryParse(<String, Object?>{
          'trackUri': 'spotify:episode:e',
          'imageId': '',
          'isEpisode': true,
          'contextUri': '',
        }),
        const PlayerState(
          trackUri: 'spotify:episode:e',
          trackName: '',
          artistName: '',
          albumName: '',
          position: Duration.zero,
          duration: Duration.zero,
          isPaused: false,
          isEpisode: true,
        ),
      );
    });

    test('a state that leaves out seeking allows it, at normal speed', () {
      final PlayerState state = PlayerState.tryParse(<String, Object?>{
        'trackUri': 'spotify:track:a',
      })!;

      expect(state.canSeek, isTrue);
      expect(state.isShuffling, isNull);
      expect(state.playbackSpeed, 1);
      expect(state.reportedAt, isNull);
      expect(state.hasTrack, isTrue);
    });

    test('an empty track URI means no track', () {
      expect(
        PlayerState.tryParse(<String, Object?>{'trackUri': ''})!.hasTrack,
        isFalse,
      );
    });
  });
}
