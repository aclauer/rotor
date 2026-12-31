import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/history/listening_history.dart';
import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

/// Stats → History: the songs played over the last week, by day and then
/// by listening session, from the [ListeningHistory] Rotor keeps.
///
/// - History lists the days with plays, newest first: "Today",
///   "Yesterday", then the weekday and date. Each shows its song count.
/// - A day lists its sessions, newest first, named by their times. A
///   session ends where [HistoryRules.sessionGap] or more passes between
///   two plays.
/// - A session lists its songs in play order, with the artists, like other
///   song lists.
///
/// Opening History refreshes the history. The days show what is kept at
/// once and update when the refresh is in; the lists below a day show the
/// history as it was when the day's row was made.
abstract final class HistoryMenu {
  /// Stats → History.
  static const ListSpec history = ListSpec.source(
    title: 'History',
    source: _daysSource,
  );

  /// What History says when no songs were played in the kept week.
  static const String emptyMessage = 'No songs played this week';

  static ListSource _daysSource(BuildContext context) {
    final RotorSpotify? spotify = SpotifyScope.maybeOf(context);
    if (spotify == null) {
      return MessageListSource(
        const SpotifyNotLoggedIn(),
        SpotifyMenus.noSpotifyMessage,
      );
    }
    return HistoryDaysSource(spotify.history);
  }

  /// The rows of History for [days], as of [today] (a
  /// [HistoryRules.dateOf]).
  static List<ListItem> dayRows(List<HistoryDay> days, DateTime today) =>
      <ListItem>[
        for (final HistoryDay day in days)
          _dayRow(day, HistoryRules.dayLabel(day.date, today)),
      ];

  static ListItem _dayRow(HistoryDay day, String label) => ListItem(
    title: label,
    detail: HistoryRules.songCount(day.songCount),
    opens: ListSpec(
      title: label,
      items: <ListItem>[
        for (final HistorySession session in day.sessions) sessionRow(session),
      ],
    ),
  );

  /// A session's row: its times, with its song count, opening its songs.
  static ListItem sessionRow(HistorySession session) {
    final String label = HistoryRules.sessionLabel(session);
    return ListItem(
      title: label,
      detail: HistoryRules.songCount(session.plays.length),
      opens: ListSpec(title: label, items: songRows(session.plays)),
    );
  }

  /// The rows of a session's [plays], as in other song lists: the artists
  /// on the right. Selecting one plays the session in order from that song
  /// ([SpotifyMenus.playInList]), as a session has no Spotify URI.
  static List<ListItem> songRows(List<HistoryPlay> plays) {
    final List<SpotifyTrack> tracks = <SpotifyTrack>[
      for (final HistoryPlay play in plays) play.toTrack(),
    ];
    return <ListItem>[
      for (final SpotifyTrack track in tracks)
        SpotifyMenus.trackRow(
          track,
          play: () => SpotifyMenus.playInList(track, tracks),
        ),
    ];
  }
}

/// The rows of History: the [history]'s days, updated as it changes.
///
/// It refreshes the history when made, and again on a request after a
/// failure, at most once per [CachedList.defaultRetryGap]. A failure shows
/// below the kept days. At local midnight, the days are named again, so
/// "Today" moves on while the list is open.
class HistoryDaysSource extends ChangeNotifier implements ListSource {
  HistoryDaysSource(
    this.history, {
    this.retryGap = CachedList.defaultRetryGap,
    this.timer = Timer.new,
  }) {
    history.addListener(_changed);
    _value = _rows();
    _scheduleMidnight();
    unawaited(history.refresh());
  }

  Timer? _midnight;

  void _scheduleMidnight() {
    final DateTime now = history.clock().toLocal();
    final DateTime next = DateTime(now.year, now.month, now.day + 1);
    // A moment past midnight, so the new day has begun.
    _midnight = timer(next.difference(now) + const Duration(seconds: 1), () {
      _changed();
      _scheduleMidnight();
    });
  }

  final ListeningHistory history;

  /// How long after a failure a request doesn't try again, unless Spotify
  /// needs longer ([CachedList.waitAfter]).
  final Duration retryGap;

  /// Starts the timer that names the days again at midnight.
  final Timer Function(Duration duration, void Function() callback) timer;

  late ListRows _value;

  @override
  ListRows get value => _value;

  void _changed() {
    _value = _rows();
    notifyListeners();
  }

  ListRows _rows() {
    final List<HistoryPlay> plays = history.plays;
    // Without the user, it waits for one, unless loading the user failed.
    final bool loading =
        !history.isLoaded ||
        history.isRefreshing ||
        (!history.hasUser && history.error == null);
    final Object? error = loading ? null : history.error;
    if (plays.isEmpty) {
      if (loading) {
        return ListRows.loading;
      }
      if (error != null) {
        return ListRows(error: error, errorMessage: _message(error));
      }
      return const ListRows(emptyMessage: HistoryMenu.emptyMessage);
    }
    final DateTime today = HistoryRules.dateOf(history.clock());
    return ListRows(
      items: HistoryMenu.dayRows(HistoryRules.group(plays), today),
      isLoading: loading,
      error: error,
      errorMessage: error == null ? null : _message(error),
    );
  }

  static String? _message(Object error) => error is HistoryUserUnavailable
      ? HistoryUserUnavailable.message
      : libraryErrorMessage(error);

  @override
  void request(int count) {
    final DateTime? failedAt = history.failedAt;
    final Object? error = history.error;
    if (error == null || history.isRefreshing || failedAt == null) {
      return;
    }
    if (history.clock().difference(failedAt) >=
        CachedList.waitAfter(error, retryGap: retryGap)) {
      unawaited(history.refresh());
    } else {
      // Ignored for now: a new value lets a later turn try again.
      _value = _rows();
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _midnight?.cancel();
    history.removeListener(_changed);
    super.dispose();
  }
}
