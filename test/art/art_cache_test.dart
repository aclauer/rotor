import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:rotor/src/art/art_cache.dart';

/// Answers each URL from [images], or throws for others, and records every
/// request.
class _FakeFetch {
  final Map<String, Uint8List> images = <String, Uint8List>{};
  final List<String> requests = <String>[];
  Completer<void>? gate;

  Future<Uint8List> call(Uri url) async {
    requests.add(url.toString());
    await gate?.future;
    final Uint8List? bytes = images[url.toString()];
    if (bytes == null) {
      throw http.ClientException('Not found', url);
    }
    return bytes;
  }
}

Uint8List _bytes(int length, [int value = 1]) =>
    Uint8List.fromList(List<int>.filled(length, value));

const String _a = 'https://images.example.test/a';
const String _b = 'https://images.example.test/b';
const String _c = 'https://images.example.test/c';

void main() {
  late _FakeFetch fetch;

  setUp(() => fetch = _FakeFetch());

  test('keeps a loaded image, so the next load asks nothing', () async {
    fetch.images[_a] = _bytes(10);
    final ArtCache cache = ArtCache(fetch: fetch.call);
    expect(cache.peek(_a), isNull);

    expect(await cache.load(_a), fetch.images[_a]);
    expect(await cache.load(_a), fetch.images[_a]);

    expect(fetch.requests, <String>[_a]);
    expect(cache.peek(_a), fetch.images[_a]);
  });

  test('two loads at once share one request', () async {
    fetch
      ..images[_a] = _bytes(10)
      ..gate = Completer<void>();
    final ArtCache cache = ArtCache(fetch: fetch.call);

    final Future<Uint8List?> first = cache.load(_a);
    final Future<Uint8List?> second = cache.load(_a);
    fetch.gate!.complete();

    expect(await first, fetch.images[_a]);
    expect(await second, fetch.images[_a]);
    expect(fetch.requests, <String>[_a]);
  });

  test('a failure gives null, is not kept, and is tried again', () async {
    final ArtCache cache = ArtCache(fetch: fetch.call);

    expect(await cache.load(_a), isNull);
    expect(cache.length, 0);
    fetch.images[_a] = _bytes(10);
    expect(await cache.load(_a), fetch.images[_a]);

    expect(fetch.requests, <String>[_a, _a]);
  });

  test('a URL that is not one gives null without a request', () async {
    final ArtCache cache = ArtCache(fetch: fetch.call);

    expect(await cache.load('not a url'), isNull);
    expect(fetch.requests, isEmpty);
  });

  test('drops the least recently used past the image limit', () async {
    fetch.images
      ..[_a] = _bytes(10)
      ..[_b] = _bytes(10)
      ..[_c] = _bytes(10);
    final ArtCache cache = ArtCache(fetch: fetch.call, maxEntries: 2);

    await cache.load(_a);
    await cache.load(_b);
    // A is now the most recently used.
    await cache.load(_a);
    await cache.load(_c);

    expect(cache.length, 2);
    expect(cache.peek(_a), isNotNull);
    expect(cache.peek(_b), isNull);
    expect(cache.peek(_c), isNotNull);
  });

  test('drops the least recently used past the byte limit', () async {
    fetch.images
      ..[_a] = _bytes(40)
      ..[_b] = _bytes(40)
      ..[_c] = _bytes(40);
    final ArtCache cache = ArtCache(fetch: fetch.call, maxBytes: 100);

    await cache.load(_a);
    await cache.load(_b);
    await cache.load(_c);

    expect(cache.bytes, 80);
    expect(cache.peek(_a), isNull);
    expect(cache.peek(_b), isNotNull);
    expect(cache.peek(_c), isNotNull);
  });

  test('an image over the byte limit is given but not kept', () async {
    fetch.images[_a] = _bytes(200);
    final ArtCache cache = ArtCache(fetch: fetch.call, maxBytes: 100);

    expect(await cache.load(_a), hasLength(200));
    expect(cache.length, 0);
  });

  test('clear forgets every image', () async {
    fetch.images[_a] = _bytes(10);
    final ArtCache cache = ArtCache(fetch: fetch.call);
    await cache.load(_a);

    cache.clear();

    expect(cache.length, 0);
    expect(cache.bytes, 0);
    await cache.load(_a);
    expect(fetch.requests, <String>[_a, _a]);
  });

  group('http', () {
    test('loads with a plain GET', () async {
      final List<http.Request> requests = <http.Request>[];
      final ArtCache cache = ArtCache.http(
        MockClient((http.Request request) async {
          requests.add(request);
          return http.Response.bytes(<int>[1, 2, 3], 200);
        }),
      );

      expect(await cache.load(_a), <int>[1, 2, 3]);
      expect(requests.single.method, 'GET');
      expect(requests.single.url.toString(), _a);
      expect(requests.single.headers.containsKey('Authorization'), isFalse);
    });

    test('an error status or an empty body gives null', () async {
      final ArtCache notFound = ArtCache.http(
        MockClient((_) async => http.Response('', 404)),
      );
      final ArtCache empty = ArtCache.http(
        MockClient((_) async => http.Response.bytes(<int>[], 200)),
      );

      expect(await notFound.load(_a), isNull);
      expect(await empty.load(_a), isNull);
    });
  });
}
