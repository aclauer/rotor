import 'dart:async';

import 'package:rotor/src/lyrics/lrclib.dart';

/// A [LyricsSource] that answers with [answer] and records the lookups.
///
/// The lyrics in tests are made up.
class FakeLyricsSource implements LyricsSource {
  FakeLyricsSource([this.answer = const LyricsText(LyricsKind.none)]);

  /// The answer for songs without one in [answers].
  LyricsText answer;

  /// Answers by song title.
  final Map<String, LyricsText> answers = <String, LyricsText>{};

  /// Thrown instead of answering, if set.
  Object? error;

  /// Answers wait for it, if set.
  Completer<void>? gate;

  /// The title of each song looked up, in order.
  final List<String> lookups = <String>[];

  @override
  Future<LyricsText> find(SongFacts song) async {
    lookups.add(song.title);
    await gate?.future;
    if (error case final Object error) {
      // ignore: only_throw_errors
      throw error;
    }
    return answers[song.title] ?? answer;
  }
}

/// An LRC file with [lines] made-up lines, one every [every] seconds from
/// [first].
String fakeLrc(int lines, {int first = 10, int every = 5}) {
  final StringBuffer text = StringBuffer();
  for (int i = 0; i < lines; i++) {
    final int at = first + i * every;
    final String minutes = '${at ~/ 60}'.padLeft(2, '0');
    final String seconds = '${at % 60}'.padLeft(2, '0');
    text.writeln('[$minutes:$seconds.00]Placeholder line ${i + 1}');
  }
  return text.toString();
}
