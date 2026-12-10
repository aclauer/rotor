import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/library/library_sort.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

SpotifyArtist _artist(String name) =>
    SpotifyArtist(id: name, uri: 'spotify:artist:$name', name: name);

SpotifyAlbum _album(
  String name, {
  String artist = 'Artist',
  String? releaseDate,
  String? id,
}) => SpotifyAlbum(
  id: id ?? name,
  uri: 'spotify:album:${id ?? name}',
  name: name,
  artists: <SpotifyArtist>[_artist(artist)],
  releaseDate: releaseDate,
);

SpotifyTrack _song(
  String name, {
  String artist = 'Artist',
  SpotifyAlbum? album,
  int? disc,
  int? track,
}) => SpotifyTrack(
  id: name,
  uri: 'spotify:track:$name',
  name: name,
  duration: const Duration(minutes: 3),
  artists: <SpotifyArtist>[_artist(artist)],
  album: album,
  discNumber: disc,
  trackNumber: track,
);

SpotifyShow _show(String name, {String? publisher}) => SpotifyShow(
  id: name,
  uri: 'spotify:show:$name',
  name: name,
  publisher: publisher,
);

/// [items] in [order], as labels. Checks that comparing items one pair at
/// a time gives the same order as sorting by precomputed keys.
List<String> _sorted<T>(
  List<T> items,
  LibraryOrder<T> order,
  String Function(T item) label,
) {
  final List<String> byKeys = order
      .sortedIndexes(items)
      .map((int i) => label(items[i]))
      .toList();
  final List<String> byPairs = (List<T>.of(
    items,
  )..sort(order.compare)).map(label).toList();
  expect(byPairs, byKeys);
  return byKeys;
}

List<String> _songs(List<SpotifyTrack> songs, LibrarySort sort) =>
    _sorted(songs, LibrarySorting.songs(sort)!, (SpotifyTrack s) => s.name);

List<String> _albums(List<SpotifyAlbum> albums, LibrarySort sort) =>
    _sorted(albums, LibrarySorting.albums(sort)!, (SpotifyAlbum a) => a.name);

List<String> _podcasts(List<SpotifyShow> shows, LibrarySort sort) =>
    _sorted(shows, LibrarySorting.podcasts(sort)!, (SpotifyShow s) => s.name);

void main() {
  group('indexLetter', () {
    test('is the capital first letter, ignoring case and an article', () {
      expect(LibrarySorting.indexLetter('apple'), 'A');
      expect(LibrarySorting.indexLetter('Zebra'), 'Z');
      expect(LibrarySorting.indexLetter('The Beatles'), 'B');
      expect(LibrarySorting.indexLetter('the national'), 'N');
      expect(LibrarySorting.indexLetter('  mango'), 'M');
      expect(LibrarySorting.indexLetter('Theory'), 'T');
      expect(LibrarySorting.indexLetter('The'), 'T');
      expect(LibrarySorting.indexLetter('A Tribe Called Quest'), 'T');
      expect(LibrarySorting.indexLetter('An Horse'), 'H');
      expect(LibrarySorting.indexLetter('A'), 'A');
      // Accents fold to the base letter.
      expect(LibrarySorting.indexLetter('Émilie'), 'E');
      expect(LibrarySorting.indexLetter('Ólafur Arnalds'), 'O');
      expect(LibrarySorting.indexLetter('Ægis'), 'A');
    });

    test('digits, symbols and missing names are "#"', () {
      expect(LibrarySorting.indexLetter('1989'), '#');
      expect(LibrarySorting.indexLetter('(What\'s the Story)'), '#');
      expect(LibrarySorting.indexLetter('!!!'), '#');
      expect(LibrarySorting.indexLetter('\u{1F600} smile'), '#');
      expect(LibrarySorting.indexLetter(''), '#');
      expect(LibrarySorting.indexLetter('   '), '#');
      expect(LibrarySorting.indexLetter(null), '#');
      expect(LibrarySorting.indexLetter('坂本龍一'), '#');
    });

    test('alphabetical orders file items by the name they sort by', () {
      final SpotifyTrack song = _song('The Zoo', artist: 'The Abbots');
      final SpotifyAlbum album = _album('Yellow', artist: 'Blue');
      expect(LibrarySorting.songTitles.letterOf!(song), 'Z');
      expect(LibrarySorting.songArtists.letterOf!(song), 'A');
      expect(LibrarySorting.albumTitles.letterOf!(album), 'Y');
      expect(LibrarySorting.albumArtists.letterOf!(album), 'B');
      expect(
        LibrarySorting.podcastTitles.letterOf!(_show('Quiet', publisher: 'Ra')),
        'Q',
      );
      expect(
        LibrarySorting.podcastPublishers.letterOf!(
          _show('Quiet', publisher: 'Ra'),
        ),
        'R',
      );
      expect(LibrarySorting.artistNames.letterOf!(_artist('The Cure')), 'C');
    });

    test('date orders have no letters', () {
      expect(LibrarySorting.songReleaseDates.letterOf, isNull);
      expect(LibrarySorting.albumReleaseDates.letterOf, isNull);
    });
  });

  test('sortKey folds accents to the base letter', () {
    expect(LibrarySorting.sortKey('Émilie Simon'), 'emilie simon');
    expect(LibrarySorting.sortKey('The Ångström'), 'angstrom');
    expect(LibrarySorting.sortKey('Straße'), 'strasse');
  });

  test('"#" names sort last, after Z, whatever their characters', () {
    final List<SpotifyArtist> artists = <SpotifyArtist>[
      _artist('Zed'),
      _artist('~tilde'),
      _artist('Émilie'),
      _artist(''),
      _artist('Delta'),
      _artist('\u{1F600} smile'),
      _artist('1975'),
      _artist('{curly}'),
      _artist('坂本龍一'),
    ];
    final List<String> names = LibrarySorting.artistNames
        .sortedIndexes(artists)
        .map((int i) => artists[i].name)
        .toList();
    expect(names.take(3), <String>['Delta', 'Émilie', 'Zed']);
    expect(names.skip(3), hasLength(6));
    expect(names.skip(3).map(LibrarySorting.indexLetter), everyElement('#'));
  });

  test('Artists sort by name, ignoring case and a leading article', () {
    final List<SpotifyArtist> artists = <SpotifyArtist>[
      _artist('the Cure'),
      _artist('ABBA'),
      _artist('The Beatles'),
      _artist('1975'),
      _artist('A Tribe Called Quest'),
      _artist('An Horse'),
      _artist('Anthrax'),
    ];
    expect(
      LibrarySorting.artistNames
          .sortedIndexes(artists)
          .map((int i) => artists[i].name),
      <String>[
        'ABBA',
        'Anthrax',
        'The Beatles',
        'the Cure',
        'An Horse',
        'A Tribe Called Quest',
        '1975',
      ],
    );
  });

  group('sortKey', () {
    test('ignores case and a leading "The ", "A " or "An "', () {
      expect(LibrarySorting.sortKey('The Beatles'), 'beatles');
      expect(LibrarySorting.sortKey('THE  Who'), 'who');
      expect(LibrarySorting.sortKey('Abba'), 'abba');
      expect(LibrarySorting.sortKey('A Day in the Life'), 'day in the life');
      expect(LibrarySorting.sortKey('an Ending'), 'ending');
      expect(LibrarySorting.sortKey('À Bout de Souffle'), 'a bout de souffle');
    });

    test('drops an article only before a letter', () {
      expect(LibrarySorting.sortKey('A & W'), 'a & w');
      expect(LibrarySorting.sortKey('A 1 Song'), 'a 1 song');
      expect(LibrarySorting.sortKey('The 1975'), 'the 1975');
      expect(LibrarySorting.sortKey('An  Échelle'), 'echelle');
      expect(LibrarySorting.indexLetter('A & W'), 'A');
      expect(LibrarySorting.indexLetter('A 1 Song'), 'A');
      expect(LibrarySorting.indexLetter('The 1975'), 'T');
    });

    test('drops only one article', () {
      expect(LibrarySorting.sortKey('The A Team'), 'a team');
      expect(LibrarySorting.sortKey('A The'), 'the');
    });

    test('keeps an article alone and words that only start with one', () {
      expect(LibrarySorting.sortKey('The'), 'the');
      expect(LibrarySorting.sortKey('Theory'), 'theory');
      expect(LibrarySorting.sortKey('Them'), 'them');
      expect(LibrarySorting.sortKey('A'), 'a');
      expect(LibrarySorting.sortKey('An'), 'an');
      expect(LibrarySorting.sortKey('Anthem'), 'anthem');
      expect(LibrarySorting.sortKey('A-ha'), 'a-ha');
    });
  });

  test('Date Added keeps Spotify\'s order', () {
    for (final LibrarySort sort in LibrarySort.values) {
      if (sort == LibrarySort.dateAdded) {
        expect(LibrarySorting.songs(sort), isNull);
        expect(LibrarySorting.albums(sort), isNull);
        expect(LibrarySorting.podcasts(sort), isNull);
      }
    }
  });

  test('only offered orders have comparisons', () {
    for (final SortedList list in SortedList.values) {
      for (final LibrarySort sort in LibrarySort.values) {
        final bool compares = switch (list) {
          SortedList.songs => LibrarySorting.songs(sort) != null,
          SortedList.albums => LibrarySorting.albums(sort) != null,
          SortedList.podcasts => LibrarySorting.podcasts(sort) != null,
        };
        if (compares) {
          expect(list.options, contains(sort));
        }
      }
    }
  });

  group('Songs', () {
    test('by title: case and "The " ignored, ties by artist', () {
      expect(
        _songs(<SpotifyTrack>[
          _song('Zebra'),
          _song('The Middle', artist: 'Bea'),
          _song('apple'),
          _song('Middle', artist: 'Ann'),
          _song('Banana'),
        ], LibrarySort.title),
        <String>['apple', 'Banana', 'Middle', 'The Middle', 'Zebra'],
      );
    });

    test('by release date: newest first, missing dates last', () {
      expect(
        _songs(<SpotifyTrack>[
          _song('No Album'),
          _song('Old', album: _album('A', releaseDate: '1999-01-01')),
          _song('Undated', album: _album('B')),
          _song('New', album: _album('C', releaseDate: '2024-06-01')),
          _song('Year Only', album: _album('D', releaseDate: '2024')),
          _song('also New', album: _album('E', releaseDate: '2024-06-01')),
        ], LibrarySort.releaseDate),
        <String>['also New', 'New', 'Year Only', 'Old', 'No Album', 'Undated'],
      );
    });

    test('by artist: A–Z ignoring "The ", then album and track order', () {
      final SpotifyAlbum help = _album('Help!', artist: 'The Beatles');
      final SpotifyAlbum abbey = _album('Abbey Road', artist: 'The Beatles');
      expect(
        _songs(<SpotifyTrack>[
          _song('Yesterday', artist: 'The Beatles', album: help, track: 13),
          _song('Waterloo', artist: 'ABBA'),
          _song('Help!', artist: 'The Beatles', album: help, track: 1),
          _song('Something', artist: 'the beatles', album: abbey, track: 2),
          _song('Come Together', artist: 'The Beatles', album: abbey, track: 1),
          _song('Creep', artist: 'Radiohead'),
          _song('Untitled', artist: ''),
        ], LibrarySort.artist),
        <String>[
          // A missing artist files under "#", after every letter.
          'Waterloo',
          'Come Together',
          'Something',
          'Help!',
          'Yesterday',
          'Creep',
          'Untitled',
        ],
      );
    });

    test('by artist: discs in order, songs without numbers by title', () {
      final SpotifyAlbum album = _album('Double');
      expect(
        _songs(<SpotifyTrack>[
          _song('Two-One', album: album, disc: 2, track: 1),
          _song('One-Two', album: album, disc: 1, track: 2),
          _song('Zed', album: album),
          _song('One-One', album: album, disc: 1, track: 1),
          _song('Alpha', album: album),
        ], LibrarySort.artist),
        <String>['One-One', 'One-Two', 'Two-One', 'Alpha', 'Zed'],
      );
    });

    test('by artist: albums with the same title stay apart', () {
      final SpotifyAlbum first = _album('Hits', id: 'a');
      final SpotifyAlbum second = _album('Hits', id: 'b');
      expect(
        _songs(<SpotifyTrack>[
          _song('B1', album: second, track: 1),
          _song('A2', album: first, track: 2),
          _song('B2', album: second, track: 2),
          _song('A1', album: first, track: 1),
        ], LibrarySort.artist),
        <String>['A1', 'A2', 'B1', 'B2'],
      );
    });
  });

  group('Albums', () {
    test('by title: case and "The " ignored, ties by artist', () {
      expect(
        _albums(<SpotifyAlbum>[
          _album('the wall', artist: 'Pink Floyd'),
          _album('Abbey Road'),
          _album('Wall', artist: 'Alpha'),
          _album('blue'),
        ], LibrarySort.title),
        <String>['Abbey Road', 'blue', 'Wall', 'the wall'],
      );
    });

    test('by release date: newest first, missing dates last', () {
      expect(
        _albums(<SpotifyAlbum>[
          _album('Undated'),
          _album('Old', releaseDate: '1970'),
          _album('New', releaseDate: '2020-03-01'),
          _album('Mid', releaseDate: '1995-07'),
        ], LibrarySort.releaseDate),
        <String>['New', 'Mid', 'Old', 'Undated'],
      );
    });

    test('a zero release date counts as missing', () {
      expect(
        _albums(<SpotifyAlbum>[
          _album('Zero', releaseDate: '0000'),
          _album('Old', releaseDate: '1970'),
          _album('Zero Day', releaseDate: '0000-00-00'),
        ], LibrarySort.releaseDate),
        <String>['Old', 'Zero', 'Zero Day'],
      );
      expect(
        _albums(<SpotifyAlbum>[
          _album('Zero', releaseDate: '0000'),
          _album('Old', releaseDate: '1970'),
        ], LibrarySort.artist),
        <String>['Old', 'Zero'],
      );
    });

    test('equal albums keep their order', () {
      final List<SpotifyAlbum> albums = <SpotifyAlbum>[
        _album('Same', id: 'b'),
        _album('Same', id: 'a'),
        _album('Same', id: 'c'),
      ];
      expect(LibrarySorting.albumTitles.sortedIndexes(albums), <int>[0, 1, 2]);
    });

    test('by artist: A–Z ignoring "The ", each oldest first', () {
      expect(
        _albums(<SpotifyAlbum>[
          _album('Abbey Road', artist: 'The Beatles', releaseDate: '1969'),
          _album('OK Computer', artist: 'Radiohead', releaseDate: '1997'),
          _album('Undated', artist: 'the beatles'),
          _album('Help!', artist: 'The Beatles', releaseDate: '1965-08-06'),
          _album('Arrival', artist: 'ABBA', releaseDate: '1976'),
        ], LibrarySort.artist),
        <String>['Arrival', 'Help!', 'Abbey Road', 'Undated', 'OK Computer'],
      );
    });
  });

  group('Podcasts', () {
    test('by title: case and "The " ignored, ties by publisher', () {
      expect(
        _podcasts(<SpotifyShow>[
          _show('The Daily', publisher: 'NYT'),
          _show('artful'),
          _show('Daily', publisher: 'Another'),
          _show('Zed'),
        ], LibrarySort.title),
        <String>['artful', 'Daily', 'The Daily', 'Zed'],
      );
    });

    test('by publisher: A–Z ignoring "The ", missing last, then title', () {
      expect(
        _podcasts(<SpotifyShow>[
          _show('Nobody'),
          _show('Zulu', publisher: 'The Ringer'),
          _show('Alpha', publisher: 'the ringer'),
          _show('Mid', publisher: 'NPR'),
        ], LibrarySort.publisher),
        <String>['Mid', 'Alpha', 'Zulu', 'Nobody'],
      );
    });
  });
}
