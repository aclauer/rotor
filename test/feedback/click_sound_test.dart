import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/feedback/click_sound.dart';

import '../../tool/click_sound.dart' as generator;

void main() {
  systemSoundTests();
  group('the committed click.wav', () {
    final Uint8List committed = File(generator.clickSoundPath)
        .readAsBytesSync();
    final ByteData data = ByteData.sublistView(committed);

    test('is a mono 16-bit PCM WAV at 44.1 kHz', () {
      expect(String.fromCharCodes(committed.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(committed.sublist(8, 12)), 'WAVE');
      expect(data.getUint16(20, Endian.little), 1, reason: 'PCM');
      expect(data.getUint16(22, Endian.little), 1, reason: 'mono');
      expect(data.getUint32(24, Endian.little), 44100);
      expect(data.getUint16(34, Endian.little), 16);
      expect(String.fromCharCodes(committed.sublist(36, 40)), 'data');
      expect(data.getUint32(40, Endian.little), committed.length - 44);
    });

    test('is short and soft', () {
      final int samples = (committed.length - 44) ~/ 2;
      expect(samples / 44100, lessThanOrEqualTo(0.015));
      int loudest = 0;
      for (int i = 0; i < samples; i++) {
        loudest = math.max(
          loudest,
          data.getInt16(44 + i * 2, Endian.little).abs(),
        );
      }
      expect(loudest / 32767, closeTo(generator.peak, 0.001));
      // It starts and ends silent, so it doesn't pop.
      expect(data.getInt16(44, Endian.little), 0);
      expect(data.getInt16(committed.length - 2, Endian.little), 0);
    });

    test('is what tool/click_sound.dart makes', () {
      // Run `dart run tool/click_sound.dart` after changing the script.
      final Uint8List generated = generator.clickWav();
      expect(committed.length, generated.length);
      expect(committed.sublist(0, 44), generated.sublist(0, 44));
      // Floating-point math may differ in the last bit between machines, so
      // a sample may be off by one.
      final ByteData expected = ByteData.sublistView(generated);
      for (int offset = 44; offset < committed.length; offset += 2) {
        expect(
          (data.getInt16(offset, Endian.little) -
                  expected.getInt16(offset, Endian.little))
              .abs(),
          lessThanOrEqualTo(1),
          reason: 'sample ${(offset - 44) ~/ 2}',
        );
      }
    });

    test('is the asset AudioClickSound plays', () {
      expect('assets/${AudioClickSound.asset}', generator.clickSoundPath);
    });
  });

  group('AudioClickSound', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    test('mixes with other apps instead of interrupting them', () {
      final AudioContext context = AudioClickSound.audioContext;

      // iOS: ambient mixes with other audio and obeys the silent switch.
      expect(context.iOS.category, AVAudioSessionCategory.ambient);
      // Android: no audio focus, so other apps are never paused or ducked.
      expect(context.android.audioFocus, AndroidAudioFocus.none);
      expect(
        context.android.usageType,
        AndroidUsageType.assistanceSonification,
      );
      expect(context.android.contentType, AndroidContentType.sonification);
    });

    test(
      'never throws when the sound can\'t play, and reports it once',
      () async {
        // No audio plugin runs in tests, so loading fails.
        final List<FlutterErrorDetails> errors = <FlutterErrorDetails>[];
        final FlutterExceptionHandler? onError = FlutterError.onError;
        FlutterError.onError = errors.add;
        addTearDown(() => FlutterError.onError = onError);
        final AudioClickSound sound = AudioClickSound();

        await sound.play();
        await sound.load();
        await sound.play();
        await sound.load();

        // The plugin also reports its own missing event channel.
        expect(
          errors.where(
            (FlutterErrorDetails error) => error.library == 'rotor click sound',
          ),
          hasLength(1),
        );
        await sound.dispose();
      },
    );

    group('with fake voices', () {
      late FakeClickVoices voices;
      late Duration now;
      late AudioClickSound sound;

      setUp(() {
        voices = FakeClickVoices();
        now = Duration.zero;
        sound = AudioClickSound(voices: voices, clock: () => now);
      });

      test('drops clicks until the sound has loaded', () async {
        await sound.play();
        await sound.play();
        expect(voices.loads, 1, reason: 'the first click starts loading');
        expect(voices.plays, 0);

        voices.loaded.complete();
        await sound.load();
        // The dropped clicks don't play late.
        expect(voices.plays, 0);

        now += const Duration(seconds: 1);
        await sound.play();
        expect(voices.plays, 1);
        expect(voices.loads, 1);
      });

      test('plays at most one click per minInterval', () async {
        voices.loaded.complete();
        await sound.load();

        // Three steps from one touch move: one click.
        await sound.play();
        await sound.play();
        await sound.play();
        expect(voices.plays, 1);

        now += AudioClickSound.minInterval - const Duration(milliseconds: 1);
        await sound.play();
        expect(voices.plays, 1);

        now += const Duration(milliseconds: 1);
        await sound.play();
        expect(voices.plays, 2);

        // Steps spaced further apart each click.
        for (int i = 0; i < 5; i++) {
          now += const Duration(milliseconds: 40);
          await sound.play();
        }
        expect(voices.plays, 7);
      });

      test('the limit is just over the clip\'s length', () {
        expect(
          AudioClickSound.minInterval,
          greaterThan(
            Duration(microseconds: (generator.durationMs * 1000).round()),
          ),
        );
        expect(
          AudioClickSound.minInterval,
          lessThanOrEqualTo(const Duration(milliseconds: 25)),
        );
      });

      test('a clock that goes backwards never silences the click', () async {
        voices.loaded.complete();
        await sound.load();
        now = const Duration(seconds: 5);
        await sound.play();

        now = const Duration(seconds: 1);
        await sound.play();

        expect(voices.plays, 2);
      });

      test('plays nothing after dispose', () async {
        voices.loaded.complete();
        await sound.load();
        await sound.dispose();

        now += const Duration(seconds: 1);
        await sound.play();

        expect(voices.plays, 0);
        expect(voices.disposed, isTrue);
      });

      test('reports a failed click once and keeps going', () async {
        final List<FlutterErrorDetails> errors = <FlutterErrorDetails>[];
        final FlutterExceptionHandler? onError = FlutterError.onError;
        FlutterError.onError = errors.add;
        addTearDown(() => FlutterError.onError = onError);
        voices.loaded.complete();
        await sound.load();
        voices.failPlays = true;

        await sound.play();
        now += const Duration(seconds: 1);
        await sound.play();

        expect(voices.plays, 2);
        expect(errors, hasLength(1));
      });
    });

    test('SilentClickSound plays nothing', () async {
      await const SilentClickSound().play();
    });
  });
}

void systemSoundTests() {
  group('SystemSoundClickVoices', () {
    const MethodChannel channel = MethodChannel(
      SystemSoundClickVoices.channelName,
    );
    late List<MethodCall> calls;
    late bool loads;

    setUp(() {
      calls = <MethodCall>[];
      loads = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            calls.add(call);
            return call.method == 'load' ? loads : null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('loads the click asset, then plays it once per click', () async {
      final SystemSoundClickVoices voices = SystemSoundClickVoices();

      await voices.load();
      await voices.play();
      await voices.play();
      await voices.dispose();

      expect(calls.map((MethodCall call) => call.method), <String>[
        'load',
        'play',
        'play',
        'dispose',
      ]);
      expect(calls.first.arguments, <String, Object>{
        'asset': 'assets/sounds/click.wav',
      });
    });

    test('a failed load throws, so the click stays off', () async {
      loads = false;

      await expectLater(SystemSoundClickVoices().load(), throwsStateError);
    });

    test('AudioClickSound plays system sounds on iOS', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final AudioClickSound sound = AudioClickSound();

      await sound.load();
      await sound.play();

      expect(calls.map((MethodCall call) => call.method), <String>[
        'load',
        'play',
      ]);
      // Reset before the test ends: the override must not outlive it.
      debugDefaultTargetPlatformOverride = null;
    });
  });
}

/// [ClickVoices] that count clicks. Loading finishes when the test
/// completes [loaded].
class FakeClickVoices implements ClickVoices {
  final Completer<void> loaded = Completer<void>();
  int loads = 0;
  int plays = 0;
  bool failPlays = false;
  bool disposed = false;

  @override
  Future<void> load() {
    loads++;
    return loaded.future;
  }

  @override
  Future<void> play() async {
    plays++;
    if (failPlays) {
      throw StateError('No audio output');
    }
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}
