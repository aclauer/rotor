import 'package:flutter/foundation.dart';

/// One line of a song's lyrics, and when it's sung.
@immutable
class LyricsLine {
  const LyricsLine(this.text, {this.start});

  /// The words, or empty for a break between verses.
  final String text;

  /// How far into the song the line starts, or null in lyrics without
  /// times.
  final Duration? start;

  /// Whether the line is a break, with no words.
  bool get isBreak => text.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is LyricsLine && other.text == text && other.start == start;

  @override
  int get hashCode => Object.hash(text, start);
}

/// What a lookup found for a song.
@immutable
sealed class Lyrics {
  const Lyrics();
}

/// Lyrics whose lines each have a start time, in order.
final class SyncedLyrics extends Lyrics {
  const SyncedLyrics(this.lines);

  /// The lines, earliest first. Every one has a [LyricsLine.start].
  final List<LyricsLine> lines;

  /// The index of the line sung at [position]: the last one that has
  /// started, or -1 before the first.
  int indexAt(Duration position) {
    int low = 0;
    int high = lines.length;
    while (low < high) {
      final int middle = (low + high) ~/ 2;
      if (lines[middle].start! <= position) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low - 1;
  }
}

/// Lyrics without times.
final class PlainLyrics extends Lyrics {
  const PlainLyrics(this.lines);

  final List<LyricsLine> lines;
}

/// The song has no words.
final class InstrumentalLyrics extends Lyrics {
  const InstrumentalLyrics();
}

/// No lyrics match the song.
final class NoLyrics extends Lyrics {
  const NoLyrics();
}

/// Reads lyrics text: the LRC format, and plain text.
///
/// An LRC line starts with one or more times, such as `[01:23.45]`, and its
/// words are sung at each of them. A line of another tag, such as `[ar:…]`,
/// describes the file; `[offset:…]` moves every time by that many
/// milliseconds, a positive one making the words show earlier.
abstract final class LyricsParser {
  static final RegExp _time = RegExp(
    r'\[\s*(\d{1,3})\s*:\s*(\d{1,2})(?:[.:,](\d{1,6}))?\s*\]',
  );
  static final RegExp _tag = RegExp(r'^\[\s*([a-zA-Z#][^:\]]*):([^\]]*)\]$');
  static final RegExp _wordTime = RegExp(r'<\s*\d{1,3}:\d{1,2}(?:[.:,]\d+)?>');
  static final RegExp _lineBreak = RegExp(r'\r\n|\r|\n');
  static final RegExp _spaces = RegExp(r'\s+');

  /// The most lines read, and the most returned, since a line read can be
  /// sung many times. Laying more out could freeze the app.
  static const int maxLines = 500;

  /// The most characters of a line returned. The rest is cut off.
  static const int maxLineLength = 500;

  // The most characters of a line read, times and tags included.
  static const int _maxRawLength = 4000;

  /// The lines of the LRC file [text] in the order they're sung, or null
  /// when it has no usable times.
  ///
  /// Lines may come in any order. Lines at the same time become one. Breaks
  /// in a row become one, and one before the first words is dropped. A line
  /// without a time is left out; when most have none, or every time is the
  /// same, the file doesn't count as synced.
  static List<LyricsLine>? parseSynced(String text) {
    final List<({Duration start, String words, int order})> timed =
        <({Duration start, String words, int order})>[];
    int offset = 0;
    int untimed = 0;
    int wordy = 0;
    for (final String raw in _linesOf(text)) {
      final String line = raw.trim();
      final List<Duration> starts = <Duration>[];
      int end = 0;
      bool isTimed = false;
      while (true) {
        final Match? match = _time.matchAsPrefix(line, end);
        if (match == null) {
          break;
        }
        isTimed = true;
        final Duration? start = _startOf(match);
        if (start != null) {
          starts.add(start);
        }
        end = match.end;
        while (end < line.length && line[end].trim().isEmpty) {
          end++;
        }
      }
      if (!isTimed) {
        final Match? tag = _tag.firstMatch(line);
        if (tag == null) {
          untimed += line.isEmpty ? 0 : 1;
        } else if (tag.group(1)!.trim().toLowerCase() == 'offset') {
          offset = int.tryParse(tag.group(2)!.trim()) ?? offset;
        }
        continue;
      }
      final String words = _clean(line.substring(end));
      if (words.isNotEmpty) {
        starts.isEmpty ? untimed++ : wordy++;
      }
      for (final Duration start in starts) {
        if (timed.length >= maxLines) {
          break;
        }
        timed.add((start: start, words: words, order: timed.length));
      }
    }
    if (wordy == 0 || untimed > wordy) {
      return null;
    }
    // The order they were read in settles ties: a list's sort may not.
    timed.sort((a, b) {
      final int byStart = a.start.compareTo(b.start);
      return byStart != 0 ? byStart : a.order.compareTo(b.order);
    });
    if (wordy > 1 && timed.first.start == timed.last.start) {
      return null;
    }
    final List<LyricsLine> lines = <LyricsLine>[];
    for (final (:Duration start, :String words, order: _) in timed) {
      final Duration moved = start - Duration(milliseconds: offset);
      final Duration at = moved.isNegative ? Duration.zero : moved;
      final LyricsLine? last = lines.lastOrNull;
      if (words.isEmpty) {
        if (last != null && !last.isBreak && last.start != at) {
          lines.add(LyricsLine('', start: at));
        }
      } else if (last != null && last.start == at) {
        lines.last = LyricsLine(
          last.isBreak ? words : _cut('${last.text}\n$words'),
          start: at,
        );
      } else {
        lines.add(LyricsLine(words, start: at));
      }
    }
    return List<LyricsLine>.unmodifiable(lines);
  }

  /// The lines of [text], without any LRC tags. Empty when it has no words.
  static List<LyricsLine> parsePlain(String text) {
    final List<LyricsLine> lines = <LyricsLine>[];
    for (final String raw in _linesOf(text)) {
      final String line = raw.trim();
      if (_tag.hasMatch(line)) {
        continue;
      }
      final String words = _clean(line.replaceAll(_time, ''));
      if (words.isNotEmpty || (lines.isNotEmpty && !lines.last.isBreak)) {
        lines.add(LyricsLine(words));
      }
    }
    if (lines.isNotEmpty && lines.last.isBreak) {
      lines.removeLast();
    }
    return List<LyricsLine>.unmodifiable(lines);
  }

  static Iterable<String> _linesOf(String text) => text
      .replaceAll('\uFEFF', '')
      .split(_lineBreak)
      .take(maxLines)
      .map((String line) => _cut(line, _maxRawLength));

  static String _clean(String words) =>
      _cut(words.replaceAll(_wordTime, '').replaceAll(_spaces, ' ').trim());

  /// The first [length] characters of [text], never half of one.
  static String _cut(String text, [int length = maxLineLength]) =>
      text.length <= length
      ? text
      : String.fromCharCodes(text.runes.take(length));

  static Duration? _startOf(Match match) {
    final int seconds = int.parse(match.group(2)!);
    if (seconds >= 60) {
      return null;
    }
    // Digits after the point are a fraction, whatever their number.
    final String fraction = (match.group(3) ?? '').padRight(6, '0');
    return Duration(
      minutes: int.parse(match.group(1)!),
      seconds: seconds,
      microseconds: int.parse(fraction),
    );
  }
}
