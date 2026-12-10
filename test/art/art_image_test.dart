import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/art/art_image.dart';

import '../support/fake_art.dart';

void main() {
  /// Decodes with the engine's decoder for the rest of the test.
  void useEngineDecoder() {
    final ArtDecoder? previous = ArtImage.debugDecoder;
    ArtImage.debugDecoder = null;
    addTearDown(() => ArtImage.debugDecoder = previous);
  }

  /// Resolves [image] on real time and waits until its stream gives an
  /// image or an error, so no decode outlives the test.
  Future<ImageInfo> resolve(WidgetTester tester, ArtImage image) async {
    final Object result = (await tester.runAsync<Object>(() {
      final Completer<Object> done = Completer<Object>();
      final ImageStream stream = image.resolve(ImageConfiguration.empty);
      final ImageStreamListener listener = ImageStreamListener(
        (ImageInfo info, bool synchronousCall) => done.complete(info),
        onError: (Object error, StackTrace? stack) => done.complete(error),
      );
      stream.addListener(listener);
      return done.future.whenComplete(() => stream.removeListener(listener));
    }))!;
    if (result is ImageInfo) {
      return result;
    }
    throw result;
  }

  testWidgets('the engine decodes the bytes', (WidgetTester tester) async {
    useEngineDecoder();
    final Uint8List bytes = await fakeArt(tester, size: 24);

    final ImageInfo info = await resolve(tester, ArtImage('one', bytes));

    expect(info.image.width, 24);
    expect(info.image.height, 24);
    expect(info.debugLabel, 'one');
    info.dispose();
  });

  testWidgets('bytes that are not an image fail', (WidgetTester tester) async {
    useEngineDecoder();
    final Uint8List bytes = Uint8List.fromList('<html></html>'.codeUnits);

    await expectLater(
      resolve(tester, ArtImage('junk', bytes)),
      throwsA(isNotNull),
    );
  });

  testWidgets('a test decoder replaces the engine', (
    WidgetTester tester,
  ) async {
    final Uint8List bytes = await fakeArt(tester, size: 24);
    final List<Uint8List> decoded = <Uint8List>[];
    final ArtDecoder? previous = ArtImage.debugDecoder;
    ArtImage.debugDecoder = (Uint8List encoded) {
      decoded.add(encoded);
      return FakeArtDecoder.decode(encoded);
    };
    addTearDown(() => ArtImage.debugDecoder = previous);

    final ImageInfo info = await resolve(tester, ArtImage('one', bytes));

    expect(decoded, <Uint8List>[bytes]);
    expect(info.image.width, 24);
    info.dispose();
  });

  test('images with the same name are the same image', () {
    final Uint8List a = Uint8List.fromList(<int>[1]);
    final Uint8List b = Uint8List.fromList(<int>[2]);

    expect(ArtImage('one', a), ArtImage('one', b));
    expect(ArtImage('one', a).hashCode, ArtImage('one', b).hashCode);
    expect(ArtImage('one', a), isNot(ArtImage('two', a)));
  });
}
