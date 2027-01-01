import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/art/item_art.dart';
import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/now_playing_menu.dart';
import 'package:rotor/src/playback/playback.dart';

/// Shuffling a whole artist, playlist or album: the row that does it, on the
/// screen of each and in the options of its row.
///
/// Spotify shuffles it by its URI, so Rotor needs none of its songs. Which
/// songs of an artist it plays is up to Spotify.
abstract final class ShuffleList {
  static const String title = 'Shuffle';

  /// Whether the item with Spotify URI [uri] can be shuffled: an artist, a
  /// playlist or an album.
  static bool canShuffle(String uri) =>
      uri.startsWith('spotify:artist:') ||
      uri.startsWith('spotify:playlist:') ||
      uri.startsWith('spotify:album:');

  /// The row that plays [uri] shuffled and opens Now Playing, with [art] in
  /// the art panel, or runs [onSelect] instead. Holding the center button on
  /// it runs [onHold], or without one does nothing: it never starts music.
  static ListItem row(
    String uri, {
    ItemArt? art,
    void Function(BuildContext context)? onSelect,
    void Function(BuildContext context)? onHold,
  }) => ListItem(
    title: title,
    art: art,
    onSelect:
        onSelect ??
        (BuildContext context) =>
            unawaited(playAndOpenNowPlaying(context, PlayRequest.shuffle(uri))),
    onHold: onHold,
    ignoresHold: true,
    startsPlayback: true,
  );
}

/// The rows of [source] with [row] above them, for the list of an artist, a
/// playlist or an album.
///
/// [row] shows only above rows, while [account] is logged in, and not above
/// a single one, which has nothing to shuffle. It comes and goes with a new
/// [ListRows.order], so the highlight starts over rather than land on the
/// row next to the one it was on.
///
/// With [startsBelow], the highlight starts on the row below [row], so a press
/// right away does what it does without [row].
class ShuffleListSource extends ChangeNotifier implements ListSource {
  ShuffleListSource(
    this.source,
    this.row, {
    required this.account,
    this.startsBelow = false,
  }) {
    source.addListener(_changed);
    account.addListener(_changed);
    _value = _rows();
  }

  /// Where the rows below [row] come from. Disposed with this source.
  final ListSource source;

  /// The Shuffle row.
  final ListItem row;

  final SpotifyAccount account;

  /// Whether the highlight starts below [row] rather than on it.
  final bool startsBelow;

  bool _shows = false;
  late ListRows _value;

  @override
  ListRows get value => _value;

  @override
  void request(int count) => source.request(count);

  void _changed() {
    _value = _rows();
    notifyListeners();
  }

  ListRows _rows() {
    final ListRows rows = source.value;
    final int count = rows.items.length;
    // One row with more on their way is the start of a longer list.
    _shows =
        account.isLoggedIn &&
        count > 0 &&
        (_shows || count > 1 || rows.isLoading);
    return ListRows(
      items: _shows
          ? List<ListItem>.unmodifiable(<ListItem>[row, ...rows.items])
          : rows.items,
      isLoading: rows.isLoading,
      error: rows.error,
      errorMessage: rows.errorMessage,
      emptyMessage: rows.emptyMessage,
      order: rows.order * 2 + (_shows ? 1 : 0),
      start: _shows && startsBelow ? 1 : 0,
    );
  }

  @override
  void dispose() {
    source
      ..removeListener(_changed)
      ..dispose();
    account.removeListener(_changed);
    super.dispose();
  }
}
