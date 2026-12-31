import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/history/listening_history.dart';
import 'package:rotor/src/stats/charts/chart_data.dart';
import 'package:rotor/src/stats/charts/duration_text.dart';
import 'package:rotor/src/stats/charts/history_chart_math.dart';

/// A fixed time zone [hours] from UTC.
LocalTime _zone(int hours) =>
    (DateTime utc) => utc.add(Duration(hours: hours));

/// UTC-8 until [change], then UTC-7, or the other way round when [back].
LocalTime _dst(DateTime change, {bool back = false}) => (DateTime utc) {
  final bool before = utc.isBefore(change);
  final int hours = before == back ? -7 : -8;
  return utc.add(Duration(hours: hours));
};

/// A play of [name] recorded at [playedAt] (UTC), [minutes] long.
HistoryPlay _play(String name, DateTime playedAt, {int minutes = 3}) =>
    HistoryPlay(
      trackUri: 'spotify:track:${name.replaceAll(' ', '')}',
      name: name,
      artists: const <String>['Test Artist'],
      duration: Duration(minutes: minutes),
      playedAt: playedAt,
    );

/// In UTC: Thursday, December 10, 2026, noon.
final DateTime _now = DateTime.utc(2026, 12, 10, 12);
final LocalTime _utc = _zone(0);

List<String> _values(ChartData data) =>
    data.bars.map((ChartBar bar) => bar.valueLabel).toList();

void main() {
  group('the window', () {
    test('covers today and the 6 days before, oldest first', () {
      expect(HistoryChartMath.days(_now, localTime: _utc), <DateTime>[
        for (int day = 4; day <= 10; day++) DateTime.utc(2026, 12, day),
      ]);
    });

    test('leaves out plays before the first day and after today', () {
      final List<HistoryPlay> plays = <HistoryPlay>[
        _play('Too Old', DateTime.utc(2026, 12, 3, 23, 59)),
        _play('First Day', DateTime.utc(2026, 12, 4)),
        _play('Today', DateTime.utc(2026, 12, 10, 23, 59)),
        _play('Tomorrow', DateTime.utc(2026, 12, 11)),
      ];

      expect(
        HistoryChartMath.inWindow(
          plays,
          _now,
          localTime: _utc,
        ).map((HistoryPlay play) => play.name),
        <String>['First Day', 'Today'],
      );
    });

    test('follows the local day', () {
      // 06:00 UTC on the 4th is the 3rd in UTC-8.
      final List<HistoryPlay> plays = <HistoryPlay>[
        _play('Early', DateTime.utc(2026, 12, 4, 6)),
      ];

      expect(
        HistoryChartMath.inWindow(plays, _now, localTime: _utc),
        hasLength(1),
      );
      expect(
        HistoryChartMath.inWindow(plays, _now, localTime: _zone(-8)),
        isEmpty,
      );
    });

    test('every chart says so when nothing played', () {
      final List<HistoryPlay> old = <HistoryPlay>[
        _play('Too Old', DateTime.utc(2026, 12, 1)),
      ];
      for (final ChartData data in <ChartData>[
        HistoryChartMath.timeOfDay(old, _now, localTime: _utc),
        HistoryChartMath.byDay(old, _now, localTime: _utc),
        HistoryChartMath.listeningTime(old, _now, localTime: _utc),
        HistoryChartMath.sessions(old, _now, localTime: _utc),
        HistoryChartMath.onRepeat(old, _now, localTime: _utc),
      ]) {
        expect(data.isEmpty, isTrue);
        expect(data.caption, 'No songs played this week');
      }
    });
  });

  group('Time of Day', () {
    test('counts plays by local hour in 24 columns, labeled every 6', () {
      final ChartData data = HistoryChartMath.timeOfDay(
        <HistoryPlay>[
          _play('A', DateTime.utc(2026, 12, 9, 22, 5)),
          _play('B', DateTime.utc(2026, 12, 9, 22, 50)),
          _play('C', DateTime.utc(2026, 12, 10, 22, 10)),
          _play('D', DateTime.utc(2026, 12, 10, 7)),
        ],
        _now,
        localTime: _utc,
      );

      expect(data.style, ChartStyle.columns);
      expect(data.bars, hasLength(24));
      expect(data.labelEvery, 6);
      expect(data.bars.first.label, '12 AM');
      expect(data.bars[12].label, '12 PM');
      expect(data.bars[22].label, '10 PM');
      expect(data.bars[22].valueLabel, '3');
      expect(data.bars[7].valueLabel, '1');
      expect(data.highlight, 22);
      expect(data.caption, 'Most at 10 PM: 3 songs');
    });

    test('plays either side of midnight fall in 11 PM and 12 AM', () {
      final ChartData data = HistoryChartMath.timeOfDay(
        <HistoryPlay>[
          _play('Before', DateTime.utc(2026, 12, 9, 23, 59)),
          _play('After', DateTime.utc(2026, 12, 10, 0, 1)),
          _play('After Too', DateTime.utc(2026, 12, 10, 0, 30)),
        ],
        _now,
        localTime: _utc,
      );

      expect(data.bars[23].valueLabel, '1');
      expect(data.bars[0].valueLabel, '2');
      expect(data.caption, 'Most at 12 AM: 2 songs');
    });

    test('uses the local hour', () {
      final ChartData data = HistoryChartMath.timeOfDay(
        <HistoryPlay>[_play('A', DateTime.utc(2026, 12, 10, 4))],
        _now,
        localTime: _zone(-8),
      );

      expect(data.caption, 'Most at 8 PM: 1 song');
    });

    test('ties go to the earliest hour', () {
      final ChartData data = HistoryChartMath.timeOfDay(
        <HistoryPlay>[
          _play('Late', DateTime.utc(2026, 12, 10, 21)),
          _play('Early', DateTime.utc(2026, 12, 10, 9)),
        ],
        _now,
        localTime: _utc,
      );

      expect(data.highlight, 9);
    });

    test('the repeated hour when the clocks go back counts twice', () {
      // At 09:00 UTC the clocks go back from 2 AM (UTC-7) to 1 AM (UTC-8).
      final DateTime change = DateTime.utc(2026, 11, 1, 9);
      final ChartData data = HistoryChartMath.timeOfDay(
        <HistoryPlay>[
          _play('First 1:30', DateTime.utc(2026, 11, 1, 8, 30)),
          _play('Second 1:30', DateTime.utc(2026, 11, 1, 9, 30)),
        ],
        DateTime.utc(2026, 11, 2, 20),
        localTime: _dst(change, back: true),
      );

      expect(data.bars[1].valueLabel, '2');
      expect(data.caption, 'Most at 1 AM: 2 songs');
    });

    test('the skipped hour when the clocks go forward has none', () {
      // At 10:00 UTC the clocks go forward from 2 AM (UTC-8) to 3 AM
      // (UTC-7).
      final DateTime change = DateTime.utc(2026, 3, 8, 10);
      final ChartData data = HistoryChartMath.timeOfDay(
        <HistoryPlay>[
          _play('Before', DateTime.utc(2026, 3, 8, 9, 59)),
          _play('After', DateTime.utc(2026, 3, 8, 10, 1)),
        ],
        DateTime.utc(2026, 3, 9, 20),
        localTime: _dst(change),
      );

      expect(data.bars[1].valueLabel, '1');
      expect(data.bars[2].valueLabel, '0');
      expect(data.bars[3].valueLabel, '1');
    });
  });

  group('By Day', () {
    test('counts plays on each of the 7 days, oldest first', () {
      final ChartData data = HistoryChartMath.byDay(
        <HistoryPlay>[
          _play('Monday', DateTime.utc(2026, 12, 7, 10)),
          _play('Yesterday 1', DateTime.utc(2026, 12, 9, 10)),
          _play('Yesterday 2', DateTime.utc(2026, 12, 9, 20)),
          _play('Today', DateTime.utc(2026, 12, 10, 9)),
        ],
        _now,
        localTime: _utc,
      );

      expect(data.style, ChartStyle.columns);
      expect(data.bars.map((ChartBar bar) => bar.label), <String>[
        'Friday, Dec 4',
        'Saturday, Dec 5',
        'Sunday, Dec 6',
        'Monday, Dec 7',
        'Tuesday, Dec 8',
        'Yesterday',
        'Today',
      ]);
      expect(data.bars.map((ChartBar bar) => bar.drawnLabel), <String>[
        'Fri',
        'Sat',
        'Sun',
        'Mon',
        'Tue',
        'Wed',
        'Today',
      ]);
      expect(_values(data), <String>['0', '0', '0', '1', '0', '2', '1']);
      expect(data.highlight, 5);
      expect(data.caption, 'Most yesterday: 2 songs');
    });

    test('names an older busiest day by its weekday', () {
      final ChartData data = HistoryChartMath.byDay(
        <HistoryPlay>[
          _play('A', DateTime.utc(2026, 12, 7, 10)),
          _play('B', DateTime.utc(2026, 12, 7, 11)),
        ],
        _now,
        localTime: _utc,
      );

      expect(data.caption, 'Most on Monday: 2 songs');
    });

    test('ties go to the latest day', () {
      final ChartData data = HistoryChartMath.byDay(
        <HistoryPlay>[
          _play('A', DateTime.utc(2026, 12, 5, 10)),
          _play('B', DateTime.utc(2026, 12, 10, 10)),
        ],
        _now,
        localTime: _utc,
      );

      expect(data.highlight, 6);
      expect(data.caption, 'Most today: 1 song');
    });

    test('counts by the local day', () {
      // 03:00 UTC on the 10th is the evening of the 9th in UTC-8.
      final ChartData data = HistoryChartMath.byDay(
        <HistoryPlay>[_play('Evening', DateTime.utc(2026, 12, 10, 3))],
        _now,
        localTime: _zone(-8),
      );

      expect(data.caption, 'Most yesterday: 1 song');
    });

    test('a day the clocks change on is still one day', () {
      final DateTime change = DateTime.utc(2026, 11, 1, 9);
      final ChartData data = HistoryChartMath.byDay(
        <HistoryPlay>[
          _play('Midnight', DateTime.utc(2026, 11, 1, 7, 30)),
          _play('Late', DateTime.utc(2026, 11, 2, 7, 30)),
        ],
        DateTime.utc(2026, 11, 2, 20),
        localTime: _dst(change, back: true),
      );

      expect(data.bars.last.label, 'Today');
      expect(data.bars[5].label, 'Yesterday');
      expect(data.bars[5].valueLabel, '2');
      expect(data.bars.first.label, 'Tuesday, Oct 27');
    });
  });

  group('Listening Time', () {
    test('adds up the songs’ lengths on each day', () {
      final ChartData data = HistoryChartMath.listeningTime(
        <HistoryPlay>[
          _play('Long', DateTime.utc(2026, 12, 8, 10), minutes: 70),
          _play('Long Too', DateTime.utc(2026, 12, 8, 12), minutes: 65),
          _play('Short', DateTime.utc(2026, 12, 10, 9), minutes: 4),
        ],
        _now,
        localTime: _utc,
      );

      expect(_values(data), <String>['0', '0', '0', '0', '2h 15m', '0', '4m']);
      expect(data.bars[4].value, 135);
      expect(data.caption, 'Most on Tuesday: 2 h 15 min');
    });

    test('names whole hours without minutes', () {
      expect(DurationText.long(120), '2 h');
      expect(DurationText.short(60), '1h');
      expect(DurationText.long(59), '59 min');
      expect(DurationText.short(0), '0');
    });

    test('reads the minutes in full', () {
      expect(DurationText.spoken(0), '0 minutes');
      expect(DurationText.spoken(1), '1 minute');
      expect(DurationText.spoken(45), '45 minutes');
      expect(DurationText.spoken(60), '1 hour');
      expect(DurationText.spoken(61), '1 hour 1 minute');
      expect(DurationText.spoken(125), '2 hours 5 minutes');

      final ChartData data = HistoryChartMath.listeningTime(
        <HistoryPlay>[
          _play('Long', DateTime.utc(2026, 12, 10, 9), minutes: 125),
        ],
        _now,
        localTime: _utc,
      );

      expect(data.bars.last.valueLabel, '2h 5m');
      expect(data.bars.last.spokenValue, '2 hours 5 minutes');
      expect(
        data.semanticsLabel,
        contains(
          'Tuesday, Dec 8: 0 minutes, Yesterday: 0 minutes, '
          'Today: 2 hours 5 minutes.',
        ),
      );
    });
  });

  group('Sessions', () {
    /// A session of [count] back-to-back 3-minute songs ending at [end].
    List<HistoryPlay> session(String name, DateTime end, int count) =>
        <HistoryPlay>[
          for (int i = count - 1; i >= 0; i--)
            _play('$name $i', end.subtract(Duration(minutes: 3 * i))),
        ];

    test('counts sessions by length, the longest highlighted', () {
      final ChartData data = HistoryChartMath.sessions(
        <HistoryPlay>[
          // 6, 24, 45 and 150 minutes.
          ...session('Short', DateTime.utc(2026, 12, 5, 9), 2),
          ...session('Half', DateTime.utc(2026, 12, 6, 9), 8),
          ...session('Hour', DateTime.utc(2026, 12, 7, 9), 15),
          ...session('Marathon', DateTime.utc(2026, 12, 8, 22, 30), 50),
        ],
        _now,
        localTime: _utc,
      );

      expect(data.bars.map((ChartBar bar) => bar.drawnLabel), <String>[
        '<15m',
        '15–30m',
        '30–60m',
        '1–2h',
        '2h+',
      ]);
      expect(data.bars.first.label, 'Under 15 minutes');
      expect(_values(data), <String>['1', '1', '1', '0', '1']);
      expect(data.highlight, 4);
      expect(data.caption, 'Longest: 2 h 30 min, Tue 8:00 PM');
      expect(
        data.semanticsLabel,
        endsWith('. Longest: 2 hours 30 minutes, Tuesday 8:00 PM'),
      );
    });

    test('measures a session between the times History shows', () {
      // Starts at 10:59:50 and ends at 1:38:10: 2 h 38 min 20 s, but
      // History shows 10:59 AM – 1:38 PM, so the length is 2 h 39 min.
      final List<HistoryPlay> plays = <HistoryPlay>[
        _play('First', DateTime.utc(2026, 12, 10, 11, 2, 50)),
        for (int i = 1; i <= 51; i++)
          _play('Song $i', DateTime.utc(2026, 12, 10, 11, 2, 50 + 180 * i)),
        _play('Last', DateTime.utc(2026, 12, 10, 13, 38, 10)),
      ];
      final HistorySession session = HistoryRules.group(
        plays,
        localTime: _utc,
      ).single.sessions.single;
      expect(
        HistoryRules.sessionLabel(session, localTime: _utc),
        '10:59 AM – 1:38 PM',
      );
      expect(session.end.difference(session.start).inSeconds, 9500);
      expect(HistoryRules.sessionMinutes(session), 159);

      final ChartData data = HistoryChartMath.sessions(
        plays,
        _now,
        localTime: _utc,
      );
      expect(data.caption, 'Longest: 2 h 39 min, Today 10:59 AM');
      expect(
        data.semanticsLabel,
        endsWith('. Longest: 2 hours 39 minutes, Today 10:59 AM'),
      );
    });

    test('counts a session in its column by the shown length', () {
      // 14 min 30 s between the songs' starts and ends, but 10:00 to
      // 10:15 as shown: 15 minutes, which counts in the second column.
      final ChartData data = HistoryChartMath.sessions(
        <HistoryPlay>[
          _play('First', DateTime.utc(2026, 12, 10, 10, 3, 50)),
          _play('Last', DateTime.utc(2026, 12, 10, 10, 15, 20)),
        ],
        _now,
        localTime: _utc,
      );
      expect(_values(data), <String>['0', '1', '0', '0', '0']);
      expect(data.caption, 'Longest: 15 min, Today 10:00 AM');
    });

    test('a length on a bound counts in the column above', () {
      expect(HistoryChartMath.sessionColumn(const Duration(minutes: 15)), 1);
      expect(
        HistoryChartMath.sessionColumn(
          const Duration(minutes: 14, seconds: 59),
        ),
        0,
      );
      expect(HistoryChartMath.sessionColumn(const Duration(minutes: 30)), 2);
      expect(HistoryChartMath.sessionColumn(const Duration(hours: 1)), 3);
      expect(HistoryChartMath.sessionColumn(const Duration(minutes: 119)), 3);
      expect(HistoryChartMath.sessionColumn(const Duration(hours: 2)), 4);
    });

    test('splits sessions as History does', () {
      // 30 minutes idle between them: two sessions of 3 minutes.
      final ChartData data = HistoryChartMath.sessions(
        <HistoryPlay>[
          _play('First', DateTime.utc(2026, 12, 10, 9)),
          _play('Second', DateTime.utc(2026, 12, 10, 9, 33)),
        ],
        _now,
        localTime: _utc,
      );

      expect(_values(data), <String>['2', '0', '0', '0', '0']);
      expect(data.caption, 'Longest: 3 min, Today 9:30 AM');
    });

    test('a session past midnight is named by its own day, from midnight', () {
      // The first song started at 23:59 on the 3rd, before the charts'
      // days; the session belongs to Friday the 4th.
      final ChartData data = HistoryChartMath.sessions(
        <HistoryPlay>[_play('Early', DateTime.utc(2026, 12, 4, 0, 2))],
        _now,
        localTime: _utc,
      );

      expect(data.caption, 'Longest: 3 min, Fri 12:00 AM');
    });

    test('ties go to the latest session', () {
      final ChartData data = HistoryChartMath.sessions(
        <HistoryPlay>[
          _play('Earlier', DateTime.utc(2026, 12, 9, 9)),
          _play('Later', DateTime.utc(2026, 12, 9, 18)),
        ],
        _now,
        localTime: _utc,
      );

      expect(data.caption, 'Longest: 3 min, Yesterday 5:57 PM');
      // Yesterday, as History names it, and the same read aloud.
      expect(
        data.semanticsLabel,
        endsWith('. Longest: 3 minutes, Yesterday 5:57 PM'),
      );
    });
  });

  group('On Repeat', () {
    test('ranks songs played more than once by plays', () {
      final ChartData data = HistoryChartMath.onRepeat(
        <HistoryPlay>[
          for (int i = 0; i < 4; i++)
            _play('Loop', DateTime.utc(2026, 12, 9, 10, i * 5)),
          for (int i = 0; i < 2; i++)
            _play('Twice', DateTime.utc(2026, 12, 8, 10, i * 5)),
          _play('Once', DateTime.utc(2026, 12, 10, 10)),
        ],
        _now,
        localTime: _utc,
      );

      expect(data.style, ChartStyle.bars);
      expect(data.bars.map((ChartBar bar) => bar.label), <String>[
        'Loop',
        'Twice',
      ]);
      expect(_values(data), <String>['4', '2']);
      expect(data.highlight, 0);
      expect(data.captionName, 'Loop');
      expect(data.caption, 'Loop: 4 plays');
    });

    test('shows the top 5, ties going to the song played last', () {
      final ChartData data = HistoryChartMath.onRepeat(
        <HistoryPlay>[
          for (int song = 0; song < 7; song++)
            for (int i = 0; i < 2; i++)
              _play('Song $song', DateTime.utc(2026, 12, 9, song, i * 5)),
        ],
        _now,
        localTime: _utc,
      );

      expect(data.bars.map((ChartBar bar) => bar.label), <String>[
        'Song 6',
        'Song 5',
        'Song 4',
        'Song 3',
        'Song 2',
      ]);
    });

    test('counts a song by its URI and names it as it last played', () {
      final ChartData data = HistoryChartMath.onRepeat(
        <HistoryPlay>[
          _play('Renamed', DateTime.utc(2026, 12, 9, 9)),
          HistoryPlay(
            trackUri: 'spotify:track:Renamed',
            name: 'Renamed (Remastered)',
            artists: const <String>['Test Artist'],
            duration: const Duration(minutes: 3),
            playedAt: DateTime.utc(2026, 12, 9, 10),
          ),
        ],
        _now,
        localTime: _utc,
      );

      expect(data.caption, 'Renamed (Remastered): 2 plays');
    });

    test('says so when no song played twice', () {
      final ChartData data = HistoryChartMath.onRepeat(
        <HistoryPlay>[
          _play('A', DateTime.utc(2026, 12, 9, 9)),
          _play('B', DateTime.utc(2026, 12, 9, 10)),
        ],
        _now,
        localTime: _utc,
      );

      expect(data.isEmpty, isTrue);
      expect(data.caption, 'No songs played more than once');
    });

    test('leaves out plays before the window', () {
      final ChartData data = HistoryChartMath.onRepeat(
        <HistoryPlay>[
          _play('A', DateTime.utc(2026, 12, 1, 9)),
          _play('A', DateTime.utc(2026, 12, 9, 10)),
        ],
        _now,
        localTime: _utc,
      );

      expect(data.isEmpty, isTrue);
    });
  });

  test('a screen reader reads each column’s full label', () {
    final ChartData data = HistoryChartMath.byDay(
      <HistoryPlay>[_play('A', DateTime.utc(2026, 12, 10, 9))],
      _now,
      localTime: _utc,
    );

    expect(
      data.semanticsLabel,
      startsWith('Friday, Dec 4: 0, Saturday, Dec 5: 0'),
    );
    expect(data.semanticsLabel, endsWith('Today: 1. Most today: 1 song'));
  });
}
