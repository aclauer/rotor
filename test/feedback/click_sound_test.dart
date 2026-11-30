import 'dart:io';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/feedback/click_sound.dart';

import '../../tool/click_sound.dart' as generator;

void main() {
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

    test('SilentClickSound plays nothing', () async {
      await const SilentClickSound().play();
    });
  });
}
