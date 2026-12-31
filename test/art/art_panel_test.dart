import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:rotor/src/art/art_cache.dart';
import 'package:rotor/src/art/art_panel.dart';
import 'package:rotor/src/art/item_art.dart';
import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/device_layout.dart';
import 'package:rotor/src/history/listening_history.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';
import 'package:rotor/src/stats/history_menu.dart';
import 'package:rotor/src/stats/stats_menu.dart';

import '../support/fake_art.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

/// Image URLs answered from [images]; others fail. Records every request.
class _FakeImages {
  final Map<String, Uint8List> images = <String, Uint8List>{};
  final List<String> requests = <String>[];

  Future<Uint8List> fetch(Uri url) async {
    requests.add(url.toString());
    final Uint8List? bytes = images[url.toString()];
    if (bytes == null) {
      throw http.ClientException('Not found', url);
    }
    return bytes;
  }
}

String _url(String name, int width) =>
    'https://images.example.test/${name.toLowerCase().replaceAll(' ', '-')}-$width.png';

/// Made-up images of [name] at 640, 300 and 64 pixels, widest first, as
/// Spotify lists them.
List<SpotifyImage> _images(String name) => <SpotifyImage>[
  for (final int width in <int>[640, 300, 64])
    SpotifyImage(url: _url(name, width), width: width, height: width),
];

/// A row with the images of [name], or none.
ListItem _row(String name, {bool hasImages = true}) => ListItem(
  title: name,
  detail: 'Artist',
  art: SpotifyArt(hasImages ? _images(name) : const <SpotifyImage>[]),
);

PlayerState _player({
  String imageRef = 'spotify:image:drive',
  bool isPaused = false,
}) => PlayerState(
  trackUri: 'spotify:track:drive',
  trackName: 'Drive',
  artistName: 'Someone',
  albumName: 'Roads',
  imageRef: imageRef,
  position: Duration.zero,
  duration: const Duration(minutes: 3),
  isPaused: isPaused,
);

final PlayerState _playing = _player();

Finder _image(String url) => find.byKey(ValueKey<String>(url));

void main() {
  late _FakeImages images;
  late FakePlayback playback;

  setUp(() {
    images = _FakeImages();
    playback = FakePlayback();
  });

  /// The app on a list of [rows], on an iPhone 17 Pro at 2x, where the
  /// panel is about 143 pt (286 px) wide, so the 300 px image fits.
  Future<void> start(
    WidgetTester tester,
    List<ListItem> rows, {
    DeviceLayout layout = DeviceLayout.classic,
  }) async {
    usePhone(tester, iPhone17Pro, devicePixelRatio: 2);
    await tester.pumpWidget(
      RotorApp(
        root: ListSpec(title: 'Songs', items: rows),
        layout: layout,
        haptics: FakeHaptics(),
        playback: playback,
        spotify: fakeSpotify(art: ArtCache(fetch: images.fetch)),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Builds the frame after a turn, which starts the wait.
  Future<void> turn(WidgetTester tester, int steps) async {
    await turnWheel(tester, steps, settle: false);
    await tester.pump();
  }

  /// Lets the highlight rest past the wait, the image load and the fade.
  Future<void> rest(WidgetTester tester) async {
    await tester.pump(ArtPanel.defaultDebounce);
    await tester.pumpAndSettle();
  }

  Future<void> loadAll(WidgetTester tester, List<String> names) async {
    for (final String name in names) {
      images.images[_url(name, 300)] = await fakeArt(tester);
    }
  }

  testWidgets(
    'shows the highlighted row\'s image, the smallest as wide as the panel',
    (WidgetTester tester) async {
      await loadAll(tester, <String>['one']);
      await start(tester, <ListItem>[_row('one')]);

      final double width = tester.getSize(find.byType(ArtPanel)).width * 2;
      expect(width, inExclusiveRange(64, 300));
      expect(images.requests, <String>[_url('one', 300)]);
      expect(_image(_url('one', 300)), findsOneWidget);
      expect(find.byKey(ArtPanel.imageKey), findsOneWidget);
      expect(find.byKey(ArtPanel.placeholderKey), findsNothing);
    },
  );

  testWidgets('the image is a centered square as wide as the panel', (
    WidgetTester tester,
  ) async {
    await loadAll(tester, <String>['one']);
    await start(tester, <ListItem>[_row('one')]);

    final Rect panel = tester.getRect(find.byKey(ListScreen.artPanelKey));
    final Rect image = tester.getRect(find.byKey(ArtPanel.imageKey));
    expect(image.width, closeTo(panel.width, 0.01));
    expect(image.height, closeTo(panel.width, 0.01));
    expect(image.center.dy, closeTo(panel.center.dy, 0.01));
    expect(panel.height, greaterThan(panel.width));
  });

  testWidgets('behind the square, a small shaded copy fills the panel', (
    WidgetTester tester,
  ) async {
    await loadAll(tester, <String>['one']);
    await start(tester, <ListItem>[_row('one')]);
    await decodeArt(tester);

    final Rect panel = tester.getRect(find.byKey(ListScreen.artPanelKey));
    final Finder background = find.byKey(ArtPanel.backgroundKey);
    expect(tester.getRect(background), panel);
    final RawImage copy = tester.widget<RawImage>(background);
    expect(copy.image!.width, ArtPanel.softWidth);
    expect(
      copy.image!.height,
      (ArtPanel.softWidth * panel.height / panel.width).round(),
    );
    expect(copy.fit, BoxFit.cover);
    expect(copy.filterQuality, FilterQuality.medium);
    // No filter or blend: it draws the same with every renderer.
    expect(find.byType(ImageFiltered), findsNothing);
    expect(copy.color, isNull);
    expect(copy.colorBlendMode, isNull);
    // Under the square.
    final List<Key?> order = find
        .descendant(
          of: find.byKey(ListScreen.artPanelKey),
          matching: find.byWidgetPredicate(
            (Widget widget) =>
                widget.key == ArtPanel.backgroundKey ||
                widget.key == ArtPanel.imageKey,
          ),
        )
        .evaluate()
        .map((Element e) => e.widget.key)
        .toList();
    expect(order, <Key?>[ArtPanel.backgroundKey, ArtPanel.imageKey]);
  });

  testWidgets('the soft copy is darker than the image', (
    WidgetTester tester,
  ) async {
    images.images[_url('one', 300)] = await fakeArt(
      tester,
      from: const Color(0xFFFFFFFF),
      to: const Color(0xFFFFFFFF),
    );
    await start(tester, <ListItem>[_row('one')]);
    await decodeArt(tester);

    final ui.Image copy = tester
        .widget<RawImage>(find.byKey(ArtPanel.backgroundKey))
        .image!;
    final ByteData pixels = (await tester.runAsync<ByteData?>(
      copy.toByteData,
    ))!;
    // White under the shade.
    final int expected = (255 * (1 - ArtPanel.backgroundShade.a)).round();
    expect(pixels.getUint8(0), closeTo(expected, 2));
    expect(pixels.getUint8(1), closeTo(expected, 2));
    expect(pixels.getUint8(2), closeTo(expected, 2));
  });

  testWidgets('the soft copy is made once per cover', (
    WidgetTester tester,
  ) async {
    await loadAll(tester, <String>['one', 'two']);
    await start(tester, <ListItem>[_row('one'), _row('two')]);
    await decodeArt(tester);
    final ui.Image first = tester
        .widget<RawImage>(find.byKey(ArtPanel.backgroundKey))
        .image!;

    // Frames that don't change the cover, such as a press or a wait,
    // keep it.
    await turn(tester, 1);
    await tester.pump(const Duration(milliseconds: 50));
    await turn(tester, -1);
    await rest(tester);
    await tester.pump(const Duration(seconds: 1));

    expect(
      tester
          .widget<RawImage>(find.byKey(ArtPanel.backgroundKey))
          .image!
          .isCloneOf(first),
      isTrue,
    );
  });

  testWidgets('no soft copy on an about square panel', (
    WidgetTester tester,
  ) async {
    final Uint8List bytes = await fakeArt(tester);
    Future<void> show(Size size) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox.fromSize(
              size: size,
              child: ArtPanel(
                source: ArtSource(
                  key: 'square',
                  load: () async => bytes,
                  peek: () => bytes,
                ),
              ),
            ),
          ),
        ),
      );
      await decodeArt(tester);
    }

    await show(const Size(120, 122));
    expect(find.byKey(ArtPanel.imageKey), findsOneWidget);
    expect(find.byKey(ArtPanel.backgroundKey), findsNothing);

    await show(const Size(120, 300));
    expect(find.byKey(ArtPanel.backgroundKey), findsOneWidget);
  });

  testWidgets('a spin back and forth loads only where it rests', (
    WidgetTester tester,
  ) async {
    final List<String> names = <String>['a', 'b', 'c', 'd', 'e', 'f'];
    await loadAll(tester, names);
    await start(tester, <ListItem>[
      for (final String name in names) _row(name),
    ]);
    images.requests.clear();

    for (int i = 0; i < 4; i++) {
      await turn(tester, 1);
      await tester.pump(const Duration(milliseconds: 40));
    }
    for (int i = 0; i < 2; i++) {
      await turn(tester, -1);
      await tester.pump(const Duration(milliseconds: 40));
    }
    await turn(tester, 3);
    await rest(tester);

    expect(images.requests, <String>[_url('f', 300)]);
  });

  testWidgets('waits for the highlight to rest before loading', (
    WidgetTester tester,
  ) async {
    await loadAll(tester, <String>['one', 'two', 'three', 'four']);
    await start(tester, <ListItem>[
      _row('one'),
      _row('two'),
      _row('three'),
      _row('four'),
    ]);
    images.requests.clear();

    // Three rows at once, like a fast spin.
    await turn(tester, 3);
    await tester.pump(
      ArtPanel.defaultDebounce - const Duration(milliseconds: 10),
    );

    expect(images.requests, isEmpty);
    // The old image stays meanwhile.
    expect(_image(_url('one', 300)), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 10));
    await tester.pumpAndSettle();

    // Only the row it stopped on.
    expect(images.requests, <String>[_url('four', 300)]);
    expect(_image(_url('four', 300)), findsOneWidget);
    expect(_image(_url('one', 300)), findsNothing);
  });

  testWidgets('each step restarts the wait', (WidgetTester tester) async {
    await loadAll(tester, <String>['one', 'two', 'three']);
    await start(tester, <ListItem>[_row('one'), _row('two'), _row('three')]);
    images.requests.clear();

    await turn(tester, 1);
    await tester.pump(const Duration(milliseconds: 100));
    await turn(tester, 1);
    await tester.pump(const Duration(milliseconds: 100));

    expect(images.requests, isEmpty);

    await rest(tester);

    expect(images.requests, <String>[_url('three', 300)]);
  });

  testWidgets('going back before the wait ends loads nothing', (
    WidgetTester tester,
  ) async {
    await loadAll(tester, <String>['one', 'two']);
    await start(tester, <ListItem>[_row('one'), _row('two')]);
    images.requests.clear();

    await turn(tester, 1);
    await tester.pump(const Duration(milliseconds: 50));
    await turn(tester, -1);
    await rest(tester);

    expect(images.requests, isEmpty);
    expect(_image(_url('one', 300)), findsOneWidget);
  });

  testWidgets('a row shown before comes from the cache', (
    WidgetTester tester,
  ) async {
    await loadAll(tester, <String>['one', 'two']);
    await start(tester, <ListItem>[_row('one'), _row('two')]);

    await turn(tester, 1);
    await rest(tester);
    await turn(tester, -1);
    await tester.pump(ArtPanel.defaultDebounce);

    // In memory, so it's there on the first frame after the wait.
    expect(_image(_url('one', 300)), findsOneWidget);
    await tester.pumpAndSettle();
    expect(images.requests, <String>[_url('one', 300), _url('two', 300)]);
  });

  testWidgets('fades from one image to the next', (WidgetTester tester) async {
    await loadAll(tester, <String>['one', 'two']);
    await start(tester, <ListItem>[_row('one'), _row('two')]);

    await turn(tester, 1);
    await tester.pump(ArtPanel.defaultDebounce);
    await tester.pump();
    await tester.pump(ArtPanel.defaultFade ~/ 2);

    // Both, halfway.
    expect(_image(_url('one', 300)), findsOneWidget);
    expect(_image(_url('two', 300)), findsOneWidget);

    await tester.pumpAndSettle();
    expect(_image(_url('one', 300)), findsNothing);
  });

  testWidgets('an image that fails to load shows the placeholder', (
    WidgetTester tester,
  ) async {
    await loadAll(tester, <String>['one']);
    // 'broken' has no image to answer with.
    await start(tester, <ListItem>[_row('one'), _row('broken')]);

    await turn(tester, 1);
    await rest(tester);

    expect(images.requests.last, _url('broken', 300));
    expect(find.byKey(ArtPanel.placeholderKey), findsOneWidget);
    expect(find.byKey(ArtPanel.imageKey), findsNothing);
  });

  testWidgets('going back to a failed row before the wait ends tries again', (
    WidgetTester tester,
  ) async {
    await loadAll(tester, <String>['one', 'two']);
    // 'flaky' fails until it has an image to answer with.
    await start(tester, <ListItem>[_row('one'), _row('flaky'), _row('two')]);
    await turn(tester, 1);
    await rest(tester);
    expect(find.byKey(ArtPanel.placeholderKey), findsOneWidget);

    images.images[_url('flaky', 300)] = await fakeArt(tester);
    await turn(tester, 1);
    await tester.pump(const Duration(milliseconds: 50));
    await turn(tester, -1);
    await rest(tester);

    expect(images.requests, <String>[
      _url('one', 300),
      _url('flaky', 300),
      _url('flaky', 300),
    ]);
    expect(_image(_url('flaky', 300)), findsOneWidget);
    expect(find.byKey(ArtPanel.placeholderKey), findsNothing);
  });

  testWidgets('bytes that are not an image show the placeholder', (
    WidgetTester tester,
  ) async {
    images.images[_url('junk', 300)] = Uint8List.fromList(
      '<html></html>'.codeUnits,
    );
    await start(tester, <ListItem>[_row('junk')]);

    await decodeArt(tester);

    expect(find.byKey(ArtPanel.placeholderKey), findsOneWidget);
    expect(find.byKey(ArtPanel.imageKey), findsNothing);
    expect(find.byKey(ArtPanel.backgroundKey), findsNothing);
  });

  testWidgets('a row with no images shows the placeholder', (
    WidgetTester tester,
  ) async {
    await start(tester, <ListItem>[_row('bare', hasImages: false)]);

    expect(images.requests, isEmpty);
    expect(find.byKey(ArtPanel.placeholderKey), findsOneWidget);
  });

  testWidgets('a library row never shows what is playing', (
    WidgetTester tester,
  ) async {
    playback.images[_playing.imageRef!] = await fakeArt(tester);
    playback.report(_playing);
    await start(tester, <ListItem>[_row('bare', hasImages: false)]);

    expect(playback.imageRequests, isEmpty);
    expect(find.byKey(ArtPanel.placeholderKey), findsOneWidget);
  });

  group('menus', () {
    final List<ListItem> menu = <ListItem>[
      const ListItem(title: 'Music'),
      const ListItem(title: 'Settings'),
    ];

    testWidgets('show the cover of what is playing', (
      WidgetTester tester,
    ) async {
      playback.images[_playing.imageRef!] = await fakeArt(tester);
      playback.report(_playing);
      await start(tester, menu);

      expect(playback.imageRequests, <String>[_playing.imageRef!]);
      expect(_image('spotify-cover:${_playing.imageRef}'), findsOneWidget);

      // The same cover on every row: nothing new to load.
      await turn(tester, 1);
      await rest(tester);
      expect(playback.imageRequests, hasLength(1));
      expect(_image('spotify-cover:${_playing.imageRef}'), findsOneWidget);
    });

    testWidgets(
      'a failed cover is not asked for again after the track changes',
      (WidgetTester tester) async {
        playback.report(_playing);
        await start(tester, menu);
        expect(find.byKey(ArtPanel.placeholderKey), findsOneWidget);
        expect(playback.imageRequests, <String>[_playing.imageRef!]);

        final PlayerState next = _player(imageRef: 'spotify:image:next');
        playback.images[next.imageRef!] = await fakeArt(tester);
        playback.report(next);
        await tester.pump();
        await tester.pump(ArtPanel.defaultDebounce);
        await tester.pumpAndSettle();

        expect(playback.imageRequests, <String>[
          _playing.imageRef!,
          next.imageRef!,
        ]);
        expect(_image('spotify-cover:${next.imageRef}'), findsOneWidget);
      },
    );

    testWidgets('a newly opened menu shows the cover on its first frame', (
      WidgetTester tester,
    ) async {
      playback.images[_playing.imageRef!] = await fakeArt(tester);
      playback.report(_playing);
      usePhone(tester, iPhone17Pro, devicePixelRatio: 2);
      await tester.pumpWidget(
        RotorApp(haptics: FakeHaptics(), playback: playback),
      );
      await tester.pumpAndSettle();

      // Music, without letting the screen settle.
      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
      await tester.pump();

      final Finder music = find.byWidgetPredicate(
        (Widget widget) => widget is ListScreen && widget.spec.title == 'Music',
      );
      expect(music, findsOneWidget);
      expect(
        find.descendant(of: music, matching: find.byKey(ArtPanel.imageKey)),
        findsOneWidget,
      );
      expect(find.byKey(ArtPanel.placeholderKey), findsNothing);
      // From memory: no new request.
      expect(playback.imageRequests, hasLength(1));

      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(ArtPanel.placeholderKey), findsNothing);
    });

    testWidgets('show the placeholder when nothing is playing', (
      WidgetTester tester,
    ) async {
      await start(tester, menu);

      expect(playback.imageRequests, isEmpty);
      expect(find.byKey(ArtPanel.placeholderKey), findsOneWidget);
    });

    testWidgets('follow a new track', (WidgetTester tester) async {
      playback.images[_playing.imageRef!] = await fakeArt(tester);
      playback.images['spotify:image:next'] = await fakeArt(tester);
      playback.report(_playing);
      await start(tester, menu);

      playback.report(_player(imageRef: 'spotify:image:next'));
      await tester.pump();
      await rest(tester);

      expect(_image('spotify-cover:spotify:image:next'), findsOneWidget);
    });

    testWidgets('ask again for a cover that failed when the state changes', (
      WidgetTester tester,
    ) async {
      playback.report(_playing);
      await start(tester, menu);
      expect(find.byKey(ArtPanel.placeholderKey), findsOneWidget);

      playback.images[_playing.imageRef!] = await fakeArt(tester);
      playback.report(_player(isPaused: true));
      await tester.pumpAndSettle();

      expect(playback.imageRequests, hasLength(2));
      expect(_image('spotify-cover:${_playing.imageRef}'), findsOneWidget);
    });
  });

  testWidgets('no panel and no loading with the art panel off', (
    WidgetTester tester,
  ) async {
    await loadAll(tester, <String>['one']);
    playback.report(_playing);
    await start(tester, <ListItem>[
      _row('one'),
      const ListItem(title: 'Music'),
    ], layout: DeviceLayout.classic.copyWith(showsArtPanel: false));
    await turn(tester, 1);
    await rest(tester);

    expect(find.byType(ArtPanel), findsNothing);
    expect(images.requests, isEmpty);
    expect(playback.imageRequests, isEmpty);
  });

  testWidgets('screen readers skip the panel', (WidgetTester tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await loadAll(tester, <String>['one']);
    await start(tester, <ListItem>[_row('one')]);

    expect(
      tester.getSemantics(find.byType(ArtPanel)),
      isNot(matchesSemantics(isImage: true)),
    );
    expect(find.bySemanticsLabel('Album art'), findsNothing);
    semantics.dispose();
  });

  group('rows', () {
    List<SpotifyImage> imagesOf(ListItem row) =>
        (row.art! as SpotifyArt).images;

    test('Spotify items carry their images', () {
      final List<SpotifyImage> cover = _images('cover');
      final RotorSpotify spotify = fakeSpotify();
      final SpotifyTrack track = SpotifyTrack(
        id: 't',
        uri: 'spotify:track:t',
        name: 'Song',
        duration: const Duration(minutes: 3),
        images: cover,
      );

      expect(imagesOf(SpotifyMenus.trackRow(track)), cover);
      expect(
        imagesOf(
          SpotifyMenus.albumRow(spotify)(
            SpotifyAlbum(
              id: 'a',
              uri: 'spotify:album:a',
              name: 'A',
              images: cover,
            ),
          ),
        ),
        cover,
      );
      expect(
        imagesOf(
          SpotifyMenus.artistRow(spotify)(
            SpotifyArtist(
              id: 'r',
              uri: 'spotify:artist:r',
              name: 'R',
              images: cover,
            ),
          ),
        ),
        cover,
      );
      expect(
        imagesOf(
          StatsMenu.artistRow(spotify)(
            SpotifyRanked<SpotifyArtist>(
              1,
              SpotifyArtist(
                id: 'r',
                uri: 'spotify:artist:r',
                name: 'R',
                images: cover,
              ),
            ),
          ),
        ),
        cover,
      );
      final SpotifyPlaylist playlist = SpotifyPlaylist(
        id: 'p',
        uri: 'spotify:playlist:p',
        name: 'P',
        images: cover,
      );
      expect(imagesOf(SpotifyMenus.playlistRow(spotify)(playlist)), cover);
      expect(imagesOf(SpotifyMenus.unreadablePlaylist(playlist)), cover);
      expect(
        imagesOf(StatsMenu.trackRow(SpotifyRanked<SpotifyTrack>(1, track))),
        cover,
      );
      expect(
        imagesOf(
          StatsMenu.playRow(
            SpotifyPlay(track: track, playedAt: DateTime.utc(2026)),
            DateTime.utc(2026),
          ),
        ),
        cover,
      );
    });

    test('History songs carry the cover kept with the play', () {
      final SpotifyImage cover = _images('cover').first;
      final HistoryPlay play = HistoryPlay(
        trackUri: 'spotify:track:t',
        name: 'Song',
        artists: const <String>['Artist'],
        duration: const Duration(minutes: 3),
        playedAt: DateTime.utc(2026),
        image: cover,
      );
      expect(
        imagesOf(HistoryMenu.songRows(<HistoryPlay>[play]).single).single.url,
        cover.url,
      );
    });

    test('menu rows have no art', () {
      expect(const ListItem(title: 'Music').art, isNull);
    });
  });

  group('golden', () {
    useThresholdGoldenComparator();

    Future<void> decode(WidgetTester tester) => decodeArt(tester);

    testWidgets(
      'Classic list with album art on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        images.images[_url('Night Drive', 300)] = await fakeArt(
          tester,
          from: const Color(0xFFF3A26B),
          to: const Color(0xFF5A3FA0),
        );
        await start(tester, <ListItem>[
          for (final String name in <String>[
            'Morning Light',
            'Night Drive',
            'Paper Boats',
            'Slow River',
            'Static',
          ])
            _row(name),
        ]);
        await turn(tester, 1);
        await rest(tester);
        await decode(tester);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/art_panel_list_iphone_17_pro_402x874.png'),
        );
      },
    );

    testWidgets(
      'Classic main menu with the playing cover on a small phone',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        final Uint8List cover = await fakeArt(
          tester,
          from: const Color(0xFF7FD1C7),
          to: const Color(0xFF2D5F8A),
        );
        playback.images[_playing.imageRef!] = cover;
        playback.report(_playing);
        usePhone(tester, smallPhone, devicePixelRatio: 2);
        await tester.pumpWidget(
          RotorApp(haptics: FakeHaptics(), playback: playback),
        );
        await tester.pumpAndSettle();
        await decode(tester);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/art_panel_main_menu_small_375x667.png'),
        );
      },
    );
  });
}
