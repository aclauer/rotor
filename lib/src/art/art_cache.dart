import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Loads the encoded bytes of the image at a URL. Throws when it can't.
typedef ArtFetch = Future<Uint8List> Function(Uri url);

/// Images loaded from the web for the art panel, kept in memory by URL.
///
/// [load] never throws: a failure gives null and isn't kept, so the next
/// [load] of that URL tries again. Two loads of a URL at once share one
/// request. The most recently used images are kept, up to [maxEntries]
/// images and [maxBytes] bytes in all; an image larger than [maxBytes] is
/// shown but not kept.
class ArtCache {
  ArtCache({
    required this._fetch,
    this.maxEntries = 120,
    this.maxBytes = 12 * 1024 * 1024,
  });

  /// A cache that loads images with [client], a plain GET with no login,
  /// as Spotify's image URLs need none.
  factory ArtCache.http(
    http.Client client, {
    Duration timeout = const Duration(seconds: 10),
  }) => ArtCache(
    fetch: (Uri url) async {
      final http.Response response = await client.get(url).timeout(timeout);
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
        throw http.ClientException(
          'Image request failed: ${response.statusCode}',
          url,
        );
      }
      return response.bodyBytes;
    },
  );

  final ArtFetch _fetch;

  /// The most images kept.
  final int maxEntries;

  /// The most bytes kept, across all images.
  final int maxBytes;

  // Least recently used first.
  final LinkedHashMap<String, Uint8List> _images =
      LinkedHashMap<String, Uint8List>();
  final Map<String, Future<Uint8List?>> _loading =
      <String, Future<Uint8List?>>{};
  int _bytes = 0;

  /// How many images are kept, for tests.
  @visibleForTesting
  int get length => _images.length;

  /// How many bytes are kept, for tests.
  @visibleForTesting
  int get bytes => _bytes;

  /// The kept image at [url], or null, without loading it.
  Uint8List? peek(String url) => _images[url];

  /// The image at [url], from memory when it's kept, or else loaded. Null
  /// when it can't be loaded.
  Future<Uint8List?> load(String url) {
    final Uint8List? kept = _images.remove(url);
    if (kept != null) {
      // Now the most recently used.
      _images[url] = kept;
      return SynchronousFuture<Uint8List?>(kept);
    }
    final Future<Uint8List?>? loading = _loading[url];
    if (loading != null) {
      return loading;
    }
    final Future<Uint8List?> started = _start(url);
    _loading[url] = started;
    unawaited(started.whenComplete(() => _loading.remove(url)));
    return started;
  }

  Future<Uint8List?> _start(String url) async {
    Uint8List? bytes;
    try {
      final Uri? uri = Uri.tryParse(url);
      if (uri != null && uri.hasScheme) {
        bytes = await _fetch(uri);
      }
    } on Object {
      bytes = null;
    }
    if (bytes != null && bytes.isNotEmpty) {
      _keep(url, bytes);
      return bytes;
    }
    return null;
  }

  void _keep(String url, Uint8List bytes) {
    if (bytes.length > maxBytes) {
      return;
    }
    final Uint8List? old = _images.remove(url);
    if (old != null) {
      _bytes -= old.length;
    }
    _images[url] = bytes;
    _bytes += bytes.length;
    while (_images.length > maxEntries || _bytes > maxBytes) {
      final String oldest = _images.keys.first;
      _bytes -= _images.remove(oldest)!.length;
    }
  }

  /// Forgets every kept image. Loads under way still finish.
  void clear() {
    _images.clear();
    _bytes = 0;
  }
}
