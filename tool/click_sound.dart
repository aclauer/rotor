// Synthesizes Rotor's click sound and writes it to assets/sounds/click.wav.
//
// Run from the repository root after changing the sound:
//
//   dart run tool/click_sound.dart
//
// The click is made from scratch here, not recorded or copied: a short
// damped tone, a softer low "body" and a burst of filtered noise, each
// fading out within a few milliseconds. The noise comes from a fixed seed,
// so the output is the same on every run. A test checks that the committed
// file matches.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Where the sound is written, relative to the repository root.
const String clickSoundPath = 'assets/sounds/click.wav';

/// Samples per second.
const int sampleRate = 44100;

/// The length of the sound.
const double durationMs = 12;

/// The loudest sample, as a share of full scale. Kept low so the click is
/// soft next to music.
const double peak = 0.3;

void main() {
  File(clickSoundPath)
    ..createSync(recursive: true)
    ..writeAsBytesSync(clickWav());
  stdout.writeln('Wrote $clickSoundPath');
}

/// The click's samples, from -1 to 1.
List<double> clickSamples() {
  final int count = (sampleRate * durationMs / 1000).round();
  final _Noise noise = _Noise(0x5eed);
  final List<double> samples = List<double>.filled(count, 0);
  double previousNoise = 0;
  for (int i = 0; i < count; i++) {
    final double t = i / sampleRate;
    final double ms = t * 1000;

    // The tick: a bright tone that dies away in about 3 ms.
    final double tone = math.sin(2 * math.pi * 3150 * t) * math.exp(-ms / 0.9);

    // The body: a quieter, lower tone that lasts a little longer.
    final double body = math.sin(2 * math.pi * 1100 * t) * math.exp(-ms / 1.8);

    // The edge: white noise, high-passed by taking the difference of
    // samples, gone in about 1 ms.
    final double white = noise.next();
    final double edge = (white - previousNoise) / 2 * math.exp(-ms / 0.35);
    previousNoise = white;

    samples[i] = 0.55 * tone + 0.25 * body + 0.2 * edge;
  }

  // A 0.2 ms fade in and a 2 ms fade out, so neither end pops.
  final int fadeIn = (sampleRate * 0.0002).round();
  final int fadeOut = (sampleRate * 0.002).round();
  for (int i = 0; i < fadeIn; i++) {
    samples[i] *= i / fadeIn;
  }
  for (int i = 0; i < fadeOut; i++) {
    samples[count - 1 - i] *= i / fadeOut;
  }

  // Scale to the target peak.
  final double loudest = samples.fold<double>(
    0,
    (double max, double sample) => math.max(max, sample.abs()),
  );
  return <double>[for (final double sample in samples) sample / loudest * peak];
}

/// The click as a mono, 16-bit PCM WAV file.
Uint8List clickWav() {
  final List<double> samples = clickSamples();
  final int dataBytes = samples.length * 2;
  final ByteData bytes = ByteData(44 + dataBytes);

  void ascii(int offset, String text) {
    for (int i = 0; i < text.length; i++) {
      bytes.setUint8(offset + i, text.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  bytes.setUint32(4, 36 + dataBytes, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  bytes
    ..setUint32(16, 16, Endian.little) // fmt chunk size
    ..setUint16(20, 1, Endian.little) // PCM
    ..setUint16(22, 1, Endian.little) // mono
    ..setUint32(24, sampleRate, Endian.little)
    ..setUint32(28, sampleRate * 2, Endian.little) // bytes per second
    ..setUint16(32, 2, Endian.little) // bytes per frame
    ..setUint16(34, 16, Endian.little); // bits per sample
  ascii(36, 'data');
  bytes.setUint32(40, dataBytes, Endian.little);
  for (int i = 0; i < samples.length; i++) {
    final int value = (samples[i] * 32767).round().clamp(-32768, 32767);
    bytes.setInt16(44 + i * 2, value, Endian.little);
  }
  return bytes.buffer.asUint8List();
}

/// White noise from -1 to 1, from a fixed seed.
///
/// A small linear congruential generator, written out so the output never
/// changes with the Dart SDK's `Random`.
class _Noise {
  _Noise(this._state);

  int _state;

  double next() {
    _state = (_state * 1103515245 + 12345) & 0x7fffffff;
    return _state / 0x3fffffff - 1;
  }
}
