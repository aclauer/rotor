import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// A JSON object, as the Web API sends it.
typedef Json = Map<String, Object?>;

/// A made-up Spotify library: every name in it is invented.
///
/// Dates are relative to [now], so lists of recent songs always have some.
class FakeCatalog {
  FakeCatalog(this.now) {
    _build();
  }

  final DateTime now;

  static const String userId = 'made-up-listener';
  static const String userName = 'Test Listener';

  /// Every artist, by ID.
  final Map<String, Json> artists = <String, Json>{};

  /// Every album, by ID, without its songs.
  final Map<String, Json> albums = <String, Json>{};

  /// The songs of each album, by album ID, in album order.
  final Map<String, List<Json>> albumSongs = <String, List<Json>>{};

  /// Every song and episode, by URI.
  final Map<String, Json> tracks = <String, Json>{};

  /// The user's saved songs and albums, newest first, with `added_at`.
  final List<Json> savedSongs = <Json>[];
  final List<Json> savedAlbums = <Json>[];

  final List<Json> playlists = <Json>[];
  final Map<String, List<Json>> playlistSongs = <String, List<Json>>{};

  final List<Json> shows = <Json>[];
  final Map<String, List<Json>> episodes = <String, List<Json>>{};

  List<Json> get songs => <Json>[
    for (final Json track in tracks.values)
      if (track['type'] == 'track') track,
  ];

  /// The song called [name], from the first album that has it.
  Json song(String name) =>
      songs.firstWhere((Json song) => song['name'] == name);

  Json episode(String name) => tracks.values.firstWhere(
    (Json track) => track['type'] == 'episode' && track['name'] == name,
  );

  static String uriOf(Json item) => item['uri']! as String;
  static String nameOf(Json item) => item['name']! as String;

  void _build() {
    const List<(String, List<(String, int, int)>)> library =
        <(String, List<(String, int, int)>)>[
          (
            'The Paper Lanterns',
            <(String, int, int)>[
              ('Harbour Lights', 2019, 9),
              ('Slow Tide', 2022, 7),
            ],
          ),
          ('Marlow & Finch', <(String, int, int)>[('Kitchen Radio', 2016, 11)]),
          (
            'Océane Brûlée',
            <(String, int, int)>[('Été sans fin: Édition de minuit', 2021, 8)],
          ),
          (
            'Vector Gardens',
            <(String, int, int)>[
              ('Greenhouse Protocol', 2024, 10),
              ('Seedling', 2020, 1),
            ],
          ),
          ('Tin Roof Quartet', <(String, int, int)>[('Rain Check', 1998, 6)]),
          ('9 Volt Choir', <(String, int, int)>[('Low Battery', 2011, 12)]),
          (
            'Dr. Hollis Wren and the Extraordinarily Long Band Name',
            <(String, int, int)>[
              (
                'A Complete and Unabridged History of the Songs We Never '
                    'Finished',
                2005,
                14,
              ),
            ],
          ),
        ];
    const List<String> first = <String>[
      'Amber', 'Borrowed', 'Copper', 'Distant', 'Evening', 'Folded', 'Glass',
      'Hollow', 'Inland', 'Junebug', 'Kerosene', 'Lantern', 'Morning', //
      'Northern', 'Orchard', 'Quiet', 'Rust', 'Silver', 'Tangled', 'Umber',
      'Velvet', 'Winter', 'Yellow', 'Zinc',
    ];
    const List<String> second = <String>[
      'Avenue', 'Bridges', 'Causeway', 'Dial Tone', 'Engine', 'Ferry', //
      'Gravity', 'Hours', 'Island', 'Junction', 'Kites', 'Letters', 'Machine',
    ];
    int number = 0;
    for (final (String name, List<(String, int, int)> records) in library) {
      final String artistId = 'artist${artists.length + 1}';
      final Json artist = <String, Object?>{
        'id': artistId,
        'uri': 'spotify:artist:$artistId',
        'name': name,
        'type': 'artist',
        'images': _images(artistId),
      };
      artists[artistId] = artist;
      for (final (String title, int year, int count) in records) {
        final String albumId = 'album${albums.length + 1}';
        final Json album = <String, Object?>{
          'id': albumId,
          'uri': 'spotify:album:$albumId',
          'name': title,
          'type': 'album',
          'album_type': count == 1 ? 'single' : 'album',
          'artists': <Json>[_brief(artist)],
          'images': _images(albumId),
          'total_tracks': count,
          'release_date': '$year-03-14',
        };
        albums[albumId] = album;
        albumSongs[albumId] = <Json>[
          for (int i = 0; i < count; i++)
            _song(
              album,
              // Coprime steps, so names don't repeat.
              '${first[number * 5 % first.length]} '
              '${second[number++ % second.length]}',
              i + 1,
            ),
        ];
      }
    }

    final List<Json> all = songs;
    // Out of album order, so the saved order differs from every album's.
    for (int i = 0; i < all.length; i++) {
      savedSongs.add(<String, Object?>{
        'added_at': _iso(now.subtract(Duration(days: i * 3, hours: 1))),
        'track': all[i * 7 % all.length],
      });
    }
    int saved = 0;
    for (final Json album in albums.values) {
      if (album['album_type'] == 'album') {
        savedAlbums.add(<String, Object?>{
          'added_at': _iso(now.subtract(Duration(days: 10 * ++saved))),
          'album': album,
        });
      }
    }

    void playlist(String name, List<Json> items, {bool owned = true}) {
      final String id = 'playlist${playlists.length + 1}';
      playlists.add(<String, Object?>{
        'id': id,
        'uri': 'spotify:playlist:$id',
        'name': name,
        'type': 'playlist',
        'owner': <String, Object?>{
          'id': owned ? userId : 'someone-else',
          'display_name': owned ? userName : 'Someone Else',
        },
        'images': _images(id),
        'items': <String, Object?>{'total': items.length},
        'collaborative': false,
      });
      playlistSongs[id] = items;
    }

    playlist('Rainy Commute', <Json>[all[30], all[4], all[52], all[17]]);
    playlist('Twice Around', <Json>[all[2], all[9], all[2], all[21]]);
    playlist('Someone Else’s Mix', <Json>[all[40], all[41]], owned: false);
    playlist('Empty Box', <Json>[]);

    _show('The Lost Umbrella', <(String, int, Duration?, bool)>[
      ('Episode 3: The Turnstile', 42, null, false),
      ('Episode 2: Platform Nine', 38, const Duration(minutes: 12), false),
      ('Episode 1: Left on the Bench', 35, null, true),
    ]);
    _show('Two Minute Maps', <(String, int, Duration?, bool)>[
      ('A Very Short Atlas', 2, null, false),
    ]);
  }

  Json _song(Json album, String name, int trackNumber) {
    final String id = 'song${tracks.length + 1}';
    final Json song = <String, Object?>{
      'id': id,
      'uri': 'spotify:track:$id',
      'name': name,
      'type': 'track',
      'duration_ms': 1000 * (150 + tracks.length * 37 % 160),
      'artists': album['artists'],
      'album': album,
      'track_number': trackNumber,
      'disc_number': 1,
      'explicit': tracks.length % 9 == 4,
      'is_playable': true,
    };
    tracks[uriOf(song)] = song;
    return song;
  }

  void _show(String name, List<(String, int, Duration?, bool)> list) {
    final String id = 'show${shows.length + 1}';
    final Json show = <String, Object?>{
      'id': id,
      'uri': 'spotify:show:$id',
      'name': name,
      'type': 'show',
      'publisher': 'Imaginary Audio',
      'images': _images(id),
      'total_episodes': list.length,
    };
    shows.add(show);
    final List<Json> all = episodes[id] = <Json>[];
    for (final (String title, int minutes, Duration? stoppedAt, bool finished)
        in list) {
      final String episodeId = 'episode${tracks.length + 1}';
      final Json episode = <String, Object?>{
        'id': episodeId,
        'uri': 'spotify:episode:$episodeId',
        'name': title,
        'type': 'episode',
        'duration_ms': Duration(minutes: minutes).inMilliseconds,
        'images': _images(id),
        'show': show,
        'is_playable': true,
        'resume_point': <String, Object?>{
          'fully_played': finished,
          'resume_position_ms': stoppedAt?.inMilliseconds ?? 0,
        },
      };
      tracks[uriOf(episode)] = episode;
      all.add(episode);
    }
  }

  static Json _brief(Json artist) => <String, Object?>{
    'id': artist['id'],
    'uri': artist['uri'],
    'name': artist['name'],
    'type': 'artist',
  };

  static List<Json> _images(String seed) => <Json>[
    for (final int size in <int>[300, 64])
      <String, Object?>{
        'url': 'https://art.invalid/$seed/$size.png',
        'width': size,
        'height': size,
      },
  ];

  static String _iso(DateTime time) => time.toUtc().toIso8601String();
}

/// A made-up square cover as PNG bytes: two colors and a disc, all picked
/// from [seed], so each album looks different and always the same.
Uint8List fakeCover(String seed, {int size = 300}) =>
    _covers.putIfAbsent('$seed/$size', () {
      final math.Random random = math.Random(
        seed.codeUnits.fold<int>(7, (int hash, int unit) => hash * 31 + unit),
      );
      List<int> color() => <int>[
        for (int i = 0; i < 3; i++) 40 + random.nextInt(200),
      ];
      final List<int> top = color();
      final List<int> bottom = color();
      final List<int> disc = color();
      final double cx = size * (0.3 + random.nextDouble() * 0.4);
      final double cy = size * (0.3 + random.nextDouble() * 0.4);
      final double radius = size * (0.15 + random.nextDouble() * 0.2);
      final Uint8List rows = Uint8List(size * (size * 3 + 1));
      int at = 0;
      for (int y = 0; y < size; y++) {
        // Each row starts with its filter type: none.
        rows[at++] = 0;
        final double t = y / size;
        for (int x = 0; x < size; x++) {
          final double dx = x - cx;
          final double dy = y - cy;
          final bool inside = dx * dx + dy * dy < radius * radius;
          for (int c = 0; c < 3; c++) {
            rows[at++] = inside
                ? disc[c]
                : (top[c] + (bottom[c] - top[c]) * t).round();
          }
        }
      }
      final BytesBuilder png = BytesBuilder()
        ..add(<int>[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
      void chunk(String type, List<int> data) {
        final List<int> body = <int>[...type.codeUnits, ...data];
        png
          ..add(_uint32(data.length))
          ..add(body)
          ..add(_uint32(_crc(body)));
      }

      // 8 bits per channel, RGB, no interlacing.
      chunk('IHDR', <int>[..._uint32(size), ..._uint32(size), 8, 2, 0, 0, 0]);
      chunk('IDAT', zlib.encode(rows));
      chunk('IEND', const <int>[]);
      return png.toBytes();
    });

final Map<String, Uint8List> _covers = <String, Uint8List>{};

List<int> _uint32(int value) => <int>[
  value >> 24 & 0xff,
  value >> 16 & 0xff,
  value >> 8 & 0xff,
  value & 0xff,
];

int _crc(List<int> bytes) {
  int crc = 0xffffffff;
  for (final int byte in bytes) {
    crc ^= byte;
    for (int bit = 0; bit < 8; bit++) {
      crc = crc & 1 == 1 ? crc >> 1 ^ 0xedb88320 : crc >> 1;
    }
  }
  return crc ^ 0xffffffff;
}
