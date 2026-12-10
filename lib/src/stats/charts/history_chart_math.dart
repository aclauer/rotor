import 'package:intl/intl.dart';

import 'package:rotor/src/history/listening_history.dart';
import 'package:rotor/src/stats/charts/chart_data.dart';

DateTime _deviceLocalTime(DateTime utc) => utc.toLocal();

/// The data behind the Stats charts drawn from the listening history Rotor
/// keeps: pure functions of the plays and the time, so each chart can be
/// tested without a screen.
///
/// Every chart covers the last 7 days, today and the [HistoryRules.keepDays]
/// days before, by local calendar day in [LocalTime], which is the device's
/// time zone unless a test gives another. Plays outside those days are left
/// out. Days and sessions are [HistoryRules]', so the charts agree with
/// Stats → History.
abstract final class HistoryChartMath {
  /// The fixed span the history charts show above the chart.
  static const String span = 'Last 7 Days';

  /// What a history chart says when no songs were played in its days.
  static const String emptyMessage = 'No songs played this week';

  /// What [onRepeat] says when no song played more than once.
  static const String noRepeatsMessage = 'No songs played more than once';

  /// How many songs [onRepeat] shows.
  static const int repeatBars = 5;

  /// How many hours apart [timeOfDay] labels its columns.
  static const int hourLabelEvery = 6;

  /// The upper bounds of [sessions]' columns. The last column has none.
  static const List<Duration> sessionBounds = <Duration>[
    Duration(minutes: 15),
    Duration(minutes: 30),
    Duration(hours: 1),
    Duration(hours: 2),
  ];

  /// The local dates the charts cover at [now], oldest first, each a
  /// [HistoryRules.dateOf]: the [HistoryRules.keepDays] days before today,
  /// then today.
  static List<DateTime> days(
    DateTime now, {
    LocalTime localTime = _deviceLocalTime,
  }) {
    final DateTime today = HistoryRules.dateOf(now, localTime);
    return <DateTime>[
      for (int i = HistoryRules.keepDays; i >= 0; i--)
        DateTime.utc(today.year, today.month, today.day - i),
    ];
  }

  /// [plays] recorded on one of the [days] at [now], oldest first.
  static List<HistoryPlay> inWindow(
    Iterable<HistoryPlay> plays,
    DateTime now, {
    LocalTime localTime = _deviceLocalTime,
  }) {
    final List<DateTime> window = days(now, localTime: localTime);
    final DateTime first = window.first;
    final DateTime last = window.last;
    return <HistoryPlay>[
      for (final HistoryPlay play in plays)
        if (!HistoryRules.dateOf(play.playedAt, localTime).isBefore(first) &&
            !HistoryRules.dateOf(play.playedAt, localTime).isAfter(last))
          play,
    ]..sort((HistoryPlay a, HistoryPlay b) => a.playedAt.compareTo(b.playedAt));
  }

  /// Plays by the local hour they were recorded in, as 24 columns from
  /// midnight, labeled every [hourLabelEvery] hours. The busiest hour is
  /// highlighted: the earliest of equals. An hour that happens twice when
  /// the clocks go back counts both times; one skipped when they go
  /// forward has none.
  static ChartData timeOfDay(
    Iterable<HistoryPlay> plays,
    DateTime now, {
    LocalTime localTime = _deviceLocalTime,
  }) {
    final List<HistoryPlay> kept = inWindow(plays, now, localTime: localTime);
    if (kept.isEmpty) {
      return ChartData.empty(emptyMessage);
    }
    final List<int> counts = List<int>.filled(24, 0);
    for (final HistoryPlay play in kept) {
      counts[localTime(play.playedAt.toUtc()).hour]++;
    }
    final int top = _maxIndex(counts);
    return ChartData(
      style: ChartStyle.columns,
      bars: <ChartBar>[
        for (int hour = 0; hour < 24; hour++)
          ChartBar(
            label: hourLabel(hour),
            value: counts[hour].toDouble(),
            valueLabel: '${counts[hour]}',
          ),
      ],
      highlight: top,
      labelEvery: hourLabelEvery,
      caption:
          'Most at ${hourLabel(top)}: ${HistoryRules.songCount(counts[top])}',
    );
  }

  /// Plays on each of the last 7 days, oldest first, with the busiest day
  /// highlighted: the latest of equals.
  static ChartData byDay(
    Iterable<HistoryPlay> plays,
    DateTime now, {
    LocalTime localTime = _deviceLocalTime,
  }) {
    final List<HistoryDay> grouped = _group(plays, now, localTime);
    if (grouped.isEmpty) {
      return ChartData.empty(emptyMessage);
    }
    return _perDay(
      grouped,
      now,
      localTime,
      (HistoryDay day) => day.songCount,
      _count,
      HistoryRules.songCount,
    );
  }

  /// The minutes of music on each of the last 7 days, from the songs'
  /// lengths, oldest first, with the longest day highlighted: the latest of
  /// equals.
  static ChartData listeningTime(
    Iterable<HistoryPlay> plays,
    DateTime now, {
    LocalTime localTime = _deviceLocalTime,
  }) {
    final List<HistoryDay> grouped = _group(plays, now, localTime);
    if (grouped.isEmpty) {
      return ChartData.empty(emptyMessage);
    }
    return _perDay(
      grouped,
      now,
      localTime,
      (HistoryDay day) => _minutes(<HistoryPlay>[
        for (final HistorySession session in day.sessions) ...session.plays,
      ]),
      shortMinutes,
      longMinutes,
      spoken: spokenMinutes,
    );
  }

  /// The listening sessions of the last 7 days by length, in columns:
  /// under 15 minutes, 15–30, 30–60, 1–2 hours and 2 hours or more. A
  /// length on a bound counts in the column above it. The longest
  /// session's column is highlighted, and the caption gives its length,
  /// its day and when it started: the latest of equals.
  static ChartData sessions(
    Iterable<HistoryPlay> plays,
    DateTime now, {
    LocalTime localTime = _deviceLocalTime,
  }) {
    final List<HistoryDay> grouped = _group(plays, now, localTime);
    if (grouped.isEmpty) {
      return ChartData.empty(emptyMessage);
    }
    final List<int> counts = List<int>.filled(sessionBounds.length + 1, 0);
    HistorySession? longest;
    DateTime? longestDate;
    for (final HistoryDay day in grouped.reversed) {
      for (final HistorySession session in day.sessions.reversed) {
        counts[sessionColumn(_length(session))]++;
        if (longest == null || _length(session) >= _length(longest)) {
          longest = session;
          longestDate = day.date;
        }
      }
    }
    final Duration length = _length(longest!);
    final int top = sessionColumn(length);
    const List<String> labels = <String>[
      'Under 15 min',
      '15–30 min',
      '30–60 min',
      '1–2 hours',
      '2 hours or more',
    ];
    const List<String> shortLabels = <String>[
      '<15m',
      '15–30m',
      '30–60m',
      '1–2h',
      '2h+',
    ];
    final DateTime today = HistoryRules.dateOf(now, localTime);
    // Named by the day the session belongs to, which is always one of the
    // charts' days. A session whose first song started the day before
    // starts at that day's midnight, where sessions are split.
    final DateTime date = longestDate!;
    final DateTime started = localTime(longest.start.toUtc());
    final DateTime start =
        HistoryRules.dateOf(longest.start, localTime).isBefore(date)
        ? date
        : started;
    final String day = _dayName(date, today, short: true);
    return ChartData(
      style: ChartStyle.columns,
      bars: <ChartBar>[
        for (int i = 0; i < counts.length; i++)
          ChartBar(
            label: labels[i],
            shortLabel: shortLabels[i],
            value: counts[i].toDouble(),
            valueLabel: '${counts[i]}',
          ),
      ],
      highlight: top,
      caption:
          'Longest: ${longMinutes(_roundedMinutes(length))}, $day '
          '${DateFormat('h:mm a', 'en_US').format(start)}',
    );
  }

  /// The column of [sessions] a session of [length] counts in.
  static int sessionColumn(Duration length) {
    final int column = sessionBounds.indexWhere(
      (Duration bound) => length < bound,
    );
    return column < 0 ? sessionBounds.length : column;
  }

  /// The songs played most over the last 7 days, up to [repeatBars], each
  /// with its number of plays, counting only songs played more than once.
  /// A song is its track URI, named as it last played. Ties go to the song
  /// played most recently.
  static ChartData onRepeat(
    Iterable<HistoryPlay> plays,
    DateTime now, {
    LocalTime localTime = _deviceLocalTime,
  }) {
    final List<HistoryPlay> kept = inWindow(plays, now, localTime: localTime);
    if (kept.isEmpty) {
      return ChartData.empty(emptyMessage);
    }
    final Map<String, int> counts = <String, int>{};
    final Map<String, HistoryPlay> last = <String, HistoryPlay>{};
    for (final HistoryPlay play in kept) {
      counts[play.trackUri] = (counts[play.trackUri] ?? 0) + 1;
      last[play.trackUri] = play;
    }
    final List<String> repeated =
        <String>[
          for (final MapEntry<String, int> entry in counts.entries)
            if (entry.value > 1) entry.key,
        ]..sort((String a, String b) {
          final int byCount = counts[b]!.compareTo(counts[a]!);
          return byCount != 0
              ? byCount
              : last[b]!.playedAt.compareTo(last[a]!.playedAt);
        });
    if (repeated.isEmpty) {
      return ChartData.empty(noRepeatsMessage);
    }
    final List<ChartBar> bars = <ChartBar>[
      for (final String uri in repeated.take(repeatBars))
        ChartBar(
          label: last[uri]!.name,
          value: counts[uri]!.toDouble(),
          valueLabel: '${counts[uri]}',
        ),
    ];
    final String name = bars.first.label;
    return ChartData(
      style: ChartStyle.bars,
      bars: bars,
      highlight: 0,
      captionName: name,
      caption: '$name: ${counts[repeated.first]} plays',
    );
  }

  /// An hour of the day, such as "12 AM" or "3 PM".
  static String hourLabel(int hour) {
    final int twelve = hour % 12 == 0 ? 12 : hour % 12;
    return '$twelve ${hour < 12 ? 'AM' : 'PM'}';
  }

  /// [minutes] for a column's value, such as "45m" or "2h 5m", or "0"
  /// for none.
  static String shortMinutes(int minutes) {
    if (minutes == 0) {
      return '0';
    }
    if (minutes < 60) {
      return '${minutes}m';
    }
    final int rest = minutes % 60;
    return rest == 0 ? '${minutes ~/ 60}h' : '${minutes ~/ 60}h ${rest}m';
  }

  /// [minutes] as read aloud, such as "1 minute" or "2 hours 5 minutes".
  static String spokenMinutes(int minutes) {
    String unit(int count, String name) =>
        count == 1 ? '1 $name' : '$count ${name}s';
    final int hours = minutes ~/ 60;
    final int rest = minutes % 60;
    if (hours == 0) {
      return unit(rest, 'minute');
    }
    return rest == 0
        ? unit(hours, 'hour')
        : '${unit(hours, 'hour')} ${unit(rest, 'minute')}';
  }

  /// [minutes] for a caption, such as "45 min" or "2 h 5 min".
  static String longMinutes(int minutes) {
    if (minutes < 60) {
      return '$minutes min';
    }
    final int rest = minutes % 60;
    return rest == 0 ? '${minutes ~/ 60} h' : '${minutes ~/ 60} h $rest min';
  }

  /// The plays in the charts' days, grouped by [HistoryRules.group].
  static List<HistoryDay> _group(
    Iterable<HistoryPlay> plays,
    DateTime now,
    LocalTime localTime,
  ) => HistoryRules.group(
    inWindow(plays, now, localTime: localTime),
    localTime: localTime,
  );

  /// A columns chart of [value] for each of the last 7 days, the latest of
  /// the largest highlighted.
  static ChartData _perDay(
    List<HistoryDay> grouped,
    DateTime now,
    LocalTime localTime,
    int Function(HistoryDay day) value,
    String Function(int value) valueLabel,
    String Function(int value) captionValue, {
    String Function(int value)? spoken,
  }) {
    final Map<DateTime, HistoryDay> byDate = <DateTime, HistoryDay>{
      for (final HistoryDay day in grouped) day.date: day,
    };
    final List<DateTime> window = days(now, localTime: localTime);
    final DateTime today = window.last;
    final List<int> values = <int>[
      for (final DateTime date in window)
        byDate[date] == null ? 0 : value(byDate[date]!),
    ];
    int top = 0;
    for (int i = 1; i < values.length; i++) {
      if (values[i] >= values[top]) {
        top = i;
      }
    }
    final String when = switch (today.difference(window[top]).inDays) {
      0 => 'today',
      1 => 'yesterday',
      _ => 'on ${_dayName(window[top], today)}',
    };
    return ChartData(
      style: ChartStyle.columns,
      bars: <ChartBar>[
        for (int i = 0; i < window.length; i++)
          ChartBar(
            label: HistoryRules.dayLabel(window[i], today),
            shortLabel: _dayName(window[i], today, short: true),
            value: values[i].toDouble(),
            valueLabel: valueLabel(values[i]),
            spokenValue: spoken?.call(values[i]),
          ),
      ],
      highlight: top,
      caption: 'Most $when: ${captionValue(values[top])}',
    );
  }

  /// A day's name within the last 7 days: "Today", "Yesterday", or the
  /// weekday, such as "Monday", or "Mon" when [short]. [date] and [today]
  /// are [HistoryRules.dateOf]s.
  static String _dayName(DateTime date, DateTime today, {bool short = false}) {
    final int daysAgo = today.difference(date).inDays;
    if (daysAgo == 0) {
      return 'Today';
    }
    if (daysAgo == 1 && !short) {
      return 'Yesterday';
    }
    return DateFormat(short ? 'EEE' : 'EEEE', 'en_US').format(date);
  }

  /// How long [session] ran: from about when its first song started to
  /// its last play.
  static Duration _length(HistorySession session) =>
      session.end.difference(session.start);

  static int _roundedMinutes(Duration length) =>
      (length.inSeconds / 60).round();

  /// The total length of [plays], in whole minutes.
  static int _minutes(Iterable<HistoryPlay> plays) => _roundedMinutes(
    plays.fold(
      Duration.zero,
      (Duration total, HistoryPlay play) => total + play.duration,
    ),
  );

  static String _count(int count) => '$count';

  /// The index of the largest count; the first of equals.
  static int _maxIndex(List<int> counts) {
    int top = 0;
    for (int i = 1; i < counts.length; i++) {
      if (counts[i] > counts[top]) {
        top = i;
      }
    }
    return top;
  }
}
