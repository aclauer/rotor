import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/lyrics/lyrics.dart';

/// Each line as its start in milliseconds and its words.
List<(int, String)>? _parse(String text) =>
    LyricsParser.parseSynced(text)
        ?.map((LyricsLine line) => (line.start!.inMilliseconds, line.text))
        .toList();

List<String> _plain(String text) =>
    LyricsParser.parsePlain(text).map((LyricsLine line) => line.text).toList();

void main() {
  group('synced', () {
    test('reads times with any number of decimals, or none', () {
      expect(
        _parse(
          '[00:01]one\n[00:02.5]two\n[00:03.25] three\n[00:04.125]four\n'
          '[00:05:50]five\n[1:06.00]six\n[100:00.00]seven',
        ),
        <(int, String)>[
          (1000, 'one'),
          (2500, 'two'),
          (3250, 'three'),
          (4125, 'four'),
          (5500, 'five'),
          (66000, 'six'),
          (6000000, 'seven'),
        ],
      );
    });

    test('a line with several times is sung at each', () {
      expect(
        _parse('[00:10.00][00:30.00] again\n[00:20.00]between'),
        <(int, String)>[(10000, 'again'), (20000, 'between'), (30000, 'again')],
      );
    });

    test('puts lines in order', () {
      expect(_parse('[00:20.00]b\n[00:10.00]a'), <(int, String)>[
        (10000, 'a'),
        (20000, 'b'),
      ]);
    });

    test('lines at the same time become one, in the order read', () {
      expect(_parse('[00:10.00]a\n[00:10.00]b\n[00:20.00]c'), <(int, String)>[
        (10000, 'a\nb'),
        (20000, 'c'),
      ]);
    });

    test('a positive offset shows lines earlier, never before the start', () {
      expect(
        _parse('[offset:+1500]\n[00:01.00]a\n[00:10.00]b'),
        <(int, String)>[(0, 'a'), (8500, 'b')],
      );
      expect(_parse('[offset: -500]\n[00:01.00]a'), <(int, String)>[
        (1500, 'a'),
      ]);
      expect(_parse('[offset:soon]\n[00:01.00]a'), <(int, String)>[
        (1000, 'a'),
      ]);
    });

    test('empty lines are breaks: one in a row, and none at the start', () {
      expect(
        _parse(
          '[00:00.00]\n[00:01.00]a\n\n[00:02.00]\n[00:03.00] \n[00:04.00]b\n'
          '[00:05.00]',
        ),
        <(int, String)>[(1000, 'a'), (2000, ''), (4000, 'b'), (5000, '')],
      );
    });

    test('leaves out tags, word times and extra spaces', () {
      expect(
        _parse(
          '﻿[ar:The Placeholders]\r\n[length: 03:22]\r\n'
          '[00:01.00]<00:01.00> made <00:01.50>  up\r\n',
        ),
        <(int, String)>[(1000, 'made up')],
      );
    });

    test('skips what is broken and keeps the rest', () {
      expect(
        _parse(
          '[00:75.00]no such second\n[00:xx]no time\n[00:01.00]a\n'
          '[00:02.00]b\n[00:03.00]c [not a time]\n[',
        ),
        <(int, String)>[(1000, 'a'), (2000, 'b'), (3000, 'c [not a time]')],
      );
    });

    test('text without usable times is not synced', () {
      expect(_parse(''), isNull);
      expect(_parse('just\nwords'), isNull);
      expect(_parse('[00:01.00]'), isNull);
      expect(_parse('[00:00.00]a\n[00:00.00]b\n[00:00.00]c'), isNull);
      expect(_parse('[00:01.00]a\nmore\nwords\nwithout'), isNull);
    });

    test('reads at most maxLines lines', () {
      final String text = <String>[
        for (int i = 0; i < LyricsParser.maxLines + 10; i++)
          '[${i ~/ 60}:${i % 60}]x',
      ].join('\n');
      expect(_parse(text), hasLength(LyricsParser.maxLines));
    });

    test('returns at most maxLines lines, however often each is sung', () {
      final String times = <String>[
        for (int i = 0; i < 100; i++) '[${i ~/ 60}:${i % 60}.%]',
      ].join();
      final String text = <String>[
        for (int i = 10; i < 60; i++) '${times.replaceAll('%', '$i')}x',
      ].join('\n');
      expect(_parse(text), hasLength(LyricsParser.maxLines));
    });

    test('cuts a line that is too long, also when lines become one', () {
      final String long = 'é😀' * LyricsParser.maxLineLength;
      for (final String text in <String>[
        '[00:01.00]$long',
        <String>[
          for (int i = 0; i < 50; i++) '[00:01.00]${'x' * 100}',
          '[00:02.00]y',
        ].join('\n'),
      ]) {
        final String line = _parse(text)!.first.$2;
        expect(line.runes, hasLength(LyricsParser.maxLineLength));
      }
      expect(_plain(long).single.runes, hasLength(LyricsParser.maxLineLength));
    });

    test('finds the line at a position', () {
      final SyncedLyrics lyrics = SyncedLyrics(
        LyricsParser.parseSynced('[00:01.00]a\n[00:02.00]b\n[00:03.00]c')!,
      );
      int at(int milliseconds) =>
          lyrics.indexAt(Duration(milliseconds: milliseconds));
      expect(at(0), -1);
      expect(at(999), -1);
      expect(at(1000), 0);
      expect(at(1999), 0);
      expect(at(2000), 1);
      expect(at(3000), 2);
      expect(at(999999), 2);
    });
  });

  test('plain text keeps its verses, without tags or times', () {
    expect(_plain('\n\n[ar:x]\n[00:01.00]a\n b  c \n\n\n\nd\n\n'), <String>[
      'a',
      'b c',
      '',
      'd',
    ]);
    expect(_plain(' \n\n'), isEmpty);
  });
}
