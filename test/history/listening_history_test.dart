import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/history/history_store.dart';
import 'package:rotor/src/history/listening_history.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../spotify/fakes.dart';
import '../support/fake_spotify_stats.dart';

/// A made-up play of [name], recorded at [playedAt].
HistoryPlay _play(
  String name,
  DateTime playedAt, {
  Duration duration = const Duration(minutes: 3),
}) => HistoryPlay(
  trackUri: 'spotify:track:$name',
  name: name,
  artists: const <String>['Test Artist'],
  duration: duration,
  playedAt: playedAt,
);

SpotifyPlay _spotifyPlay(String name, DateTime playedAt, {String? context}) =>
    SpotifyPlay(
      track: fakeTrack(name),
      playedAt: playedAt,
      contextUri: context,
    );

/// A fixed time zone [hours] from UTC.
LocalTime _zone(int hours) =>
    (DateTime utc) => utc.add(Duration(hours: hours));

List<String> _names(Iterable<HistoryPlay> plays) =>
    plays.map((HistoryPlay play) => play.name).toList();

void main() {
  group('grouping by day', () {
    test('splits at local midnight, newest day first', () {
      // 23:50 and 00:10 in UTC-8.
      final List<HistoryPlay> plays = <HistoryPlay>[
        _play('Before Midnight', DateTime.utc(2026, 12, 9, 7, 50)),
        _play('After Midnight', DateTime.utc(2026, 12, 9, 8, 10)),
      ];

      final List<HistoryDay> days = HistoryRules.group(
        plays,
        localTime: _zone(-8),
      );

      expect(days.map((HistoryDay day) => day.date), <DateTime>[
        DateTime.utc(2026, 12, 9),
        DateTime.utc(2026, 12, 8),
      ]);
      expect(_names(days[0].sessions.single.plays), <String>['After Midnight']);
      expect(_names(days[1].sessions.single.plays), <String>[
        'Before Midnight',
      ]);
    });

    test('the same plays fall on other days in other time zones', () {
      final List<HistoryPlay> plays = <HistoryPlay>[
        _play('A', DateTime.utc(2026, 12, 9, 7, 50)),
        _play('B', DateTime.utc(2026, 12, 9, 8, 10)),
      ];

      // In UTC both are on the 9th; in UTC+9, 16:50 and 17:10 on the 9th;
      // in UTC-8, they straddle midnight.
      expect(HistoryRules.group(plays, localTime: _zone(0)), hasLength(1));
      expect(HistoryRules.group(plays, localTime: _zone(9)), hasLength(1));
      expect(HistoryRules.group(plays, localTime: _zone(-8)), hasLength(2));
      expect(
        HistoryRules.group(plays, localTime: _zone(-12)).first.date,
        DateTime.utc(2026, 12, 8),
      );
      expect(
        HistoryRules.group(plays, localTime: _zone(14)).first.date,
        DateTime.utc(2026, 12, 9),
      );
    });

    test('a session running past midnight is split into both days', () {
      final List<HistoryPlay> plays = <HistoryPlay>[
        _play('Late', DateTime.utc(2026, 12, 8, 23, 55)),
        _play('Later', DateTime.utc(2026, 12, 9, 0, 1)),
      ];

      final List<HistoryDay> days = HistoryRules.group(
        plays,
        localTime: _zone(0),
      );

      expect(days, hasLength(2));
      expect(days.map((HistoryDay day) => day.songCount), <int>[1, 1]);
    });

    test('counts every song of a day, across its sessions', () {
      final DateTime t = DateTime.utc(2026, 12, 9, 10);
      final List<HistoryDay> days = HistoryRules.group(<HistoryPlay>[
        _play('A', t),
        _play('B', t.add(const Duration(minutes: 4))),
        _play('C', t.add(const Duration(hours: 3))),
      ], localTime: _zone(0));

      expect(days.single.songCount, 3);
      expect(days.single.sessions, hasLength(2));
      // Newest session first, songs in play order.
      expect(_names(days.single.sessions[0].plays), <String>['C']);
      expect(_names(days.single.sessions[1].plays), <String>['A', 'B']);
    });

    test('the device time zone is the default', () {
      final DateTime local = DateTime(2026, 12, 9, 0, 30);
      expect(
        HistoryRules.dateOf(local.toUtc()),
        DateTime.utc(local.year, local.month, local.day),
      );
    });
  });

  group('sessions', () {
    final DateTime t = DateTime.utc(2026, 12, 9, 20);

    // B is 3 minutes long, so it starts [gap] after A ends.
    List<int> sizes(Duration gap) => HistoryRules.sessions(<HistoryPlay>[
      _play('A', t),
      _play('B', t.add(gap + const Duration(minutes: 3))),
    ]).map((HistorySession s) => s.plays.length).toList();

    test('a gap of exactly 30 minutes starts a new session', () {
      expect(sizes(const Duration(minutes: 30)), <int>[1, 1]);
    });

    test('a gap just under 30 minutes stays in the session', () {
      expect(sizes(const Duration(minutes: 29, seconds: 59)), <int>[2]);
      expect(
        sizes(const Duration(minutes: 30) - const Duration(milliseconds: 1)),
        <int>[2],
      );
    });

    test('a gap just over 30 minutes starts a new session', () {
      expect(sizes(const Duration(minutes: 30, seconds: 1)), <int>[1, 1]);
    });

    test('a long song is not idle time', () {
      final List<HistorySession> sessions = HistoryRules.sessions(<HistoryPlay>[
        _play('A', t),
        // 35 minutes long, started as A ended.
        _play(
          'Long Mix',
          t.add(const Duration(minutes: 35)),
          duration: const Duration(minutes: 35),
        ),
        _play('C', t.add(const Duration(minutes: 38))),
      ]);
      expect(sessions.single.plays, hasLength(3));
    });

    test('a song that seems to start before the previous ended is no gap', () {
      // Skipped early: recorded a minute after A, but 10 minutes long.
      final HistoryPlay a = _play('A', t);
      final HistoryPlay skipped = _play(
        'Skipped',
        t.add(const Duration(minutes: 1)),
        duration: const Duration(minutes: 10),
      );
      expect(HistoryRules.idleBefore(skipped, a), Duration.zero);
      expect(
        HistoryRules.sessions(<HistoryPlay>[a, skipped]).single.plays,
        hasLength(2),
      );
    });

    test('the gap counts from the previous play, not the first', () {
      final List<HistorySession> sessions = HistoryRules.sessions(<HistoryPlay>[
        for (int i = 0; i < 5; i++)
          _play('$i', t.add(Duration(minutes: 20 * i))),
      ]);
      expect(sessions.single.plays, hasLength(5));
    });
  });

  group('labels', () {
    final DateTime today = DateTime.utc(2026, 12, 9);

    test('days are Today, Yesterday, then the weekday and date', () {
      expect(HistoryRules.dayLabel(today, today), 'Today');
      expect(
        HistoryRules.dayLabel(DateTime.utc(2026, 12, 8), today),
        'Yesterday',
      );
      expect(
        HistoryRules.dayLabel(DateTime.utc(2026, 12, 7), today),
        'Monday, Dec 7',
      );
      expect(
        HistoryRules.dayLabel(DateTime.utc(2026, 12, 3), today),
        'Thursday, Dec 3',
      );
    });

    test('Yesterday works across a month and a year', () {
      expect(
        HistoryRules.dayLabel(
          DateTime.utc(2026, 12, 31),
          DateTime.utc(2027, 1, 1),
        ),
        'Yesterday',
      );
    });

    test('a session is named by its local times', () {
      final HistorySession session = HistorySession(<HistoryPlay>[
        // Started at 8:14 PM in UTC-8.
        _play('A', DateTime.utc(2026, 12, 10, 4, 17)),
        _play('B', DateTime.utc(2026, 12, 10, 5, 2)),
      ]);

      expect(
        HistoryRules.sessionLabel(session, localTime: _zone(-8)),
        '8:14 PM – 9:02 PM',
      );
      expect(
        HistoryRules.sessionLabel(session, localTime: _zone(0)),
        '4:14 AM – 5:02 AM',
      );
    });

    test('a session within one minute shows one time', () {
      final HistorySession session = HistorySession(<HistoryPlay>[
        _play(
          'Short',
          DateTime.utc(2026, 12, 9, 12, 0, 40),
          duration: const Duration(seconds: 35),
        ),
      ]);
      expect(
        HistoryRules.sessionLabel(session, localTime: _zone(0)),
        '12:00 PM',
      );
    });

    test('song counts', () {
      expect(HistoryRules.songCount(1), '1 song');
      expect(HistoryRules.songCount(14), '14 songs');
    });
  });

  group('cover', () {
    SpotifyPlay withCover() => SpotifyPlay(
      track: SpotifyTrack(
        id: 'a',
        uri: 'spotify:track:a',
        name: 'A',
        duration: const Duration(minutes: 3),
        images: const <SpotifyImage>[
          SpotifyImage(url: 'https://i.example.test/640', width: 640),
          SpotifyImage(url: 'https://i.example.test/300', width: 300),
          SpotifyImage(url: 'https://i.example.test/64', width: 64),
        ],
      ),
      playedAt: DateTime.utc(2026, 12, 1, 9),
    );

    test('a play keeps the name of its album', () {
      final HistoryPlay play = HistoryPlay.fromSpotify(
        SpotifyPlay(
          track: SpotifyTrack(
            id: 'a',
            uri: 'spotify:track:a',
            name: 'A',
            duration: const Duration(minutes: 3),
            album: SpotifyAlbum(id: 'b', uri: 'spotify:album:b', name: 'B'),
          ),
          playedAt: DateTime.utc(2026, 12, 1, 9),
        ),
      );
      expect(play.toTrack().album?.name, 'B');
    });

    test('keeps the smallest cover as wide as the art panel', () {
      final HistoryPlay play = HistoryPlay.fromSpotify(withCover());
      expect(play.image?.url, 'https://i.example.test/640');
      expect(play.toTrack().images.single.url, 'https://i.example.test/640');
    });

    test('a song with no cover keeps none', () {
      final HistoryPlay play = HistoryPlay.fromSpotify(
        _spotifyPlay('B', DateTime.utc(2026, 12, 1, 9)),
      );
      expect(play.image, isNull);
      expect(play.toTrack().images, isEmpty);
      expect(play.toJson().containsKey('image'), isFalse);
    });

    test('is saved and read back', () {
      final HistoryPlay play = HistoryPlay.fromSpotify(withCover());
      final HistoryPlay? read = HistoryPlay.tryParse(
        jsonDecode(jsonEncode(play.toJson())),
      );
      expect(read, play);
      expect(read!.image!.url, 'https://i.example.test/640');
      expect(read.image!.width, 640);
    });

    test('a saved play without one reads as having none', () {
      final Map<String, Object?> json = HistoryPlay.fromSpotify(
        withCover(),
      ).toJson()..remove('image');
      final HistoryPlay? read = HistoryPlay.tryParse(json);
      expect(read, isNotNull);
      expect(read!.image, isNull);
    });
  });

  group('merging', () {
    final DateTime t = DateTime.utc(2026, 12, 9, 12);

    test('overlapping fetches keep each play once, oldest first', () {
      final List<HistoryPlay> first = <HistoryPlay>[
        _play('A', t),
        _play('B', t.add(const Duration(minutes: 3))),
      ];
      final List<HistoryPlay> second = <HistoryPlay>[
        _play('C', t.add(const Duration(minutes: 6))),
        _play('B', t.add(const Duration(minutes: 3))),
      ];

      expect(_names(HistoryRules.merge(first, second)), <String>[
        'A',
        'B',
        'C',
      ]);
    });

    test('the same song played twice is two plays', () {
      expect(
        HistoryRules.merge(
          <HistoryPlay>[_play('A', t)],
          <HistoryPlay>[_play('A', t.add(const Duration(minutes: 3)))],
        ),
        hasLength(2),
      );
    });

    test('two songs at the same time are two plays', () {
      expect(
        HistoryRules.merge(
          <HistoryPlay>[_play('A', t)],
          <HistoryPlay>[_play('B', t)],
        ),
        hasLength(2),
      );
    });
  });

  group('pruning', () {
    // Local times, so the day boundaries hold in any time zone.
    final DateTime now = DateTime(2026, 12, 9, 12).toUtc();

    test('keeps today and the whole 6 days before, and drops older', () {
      expect(HistoryRules.oldestKept(now), DateTime(2026, 12, 3).toUtc());
      final List<HistoryPlay> plays = <HistoryPlay>[
        _play('Too Old', DateTime(2026, 12, 2, 23, 59, 59, 999).toUtc()),
        _play('Just In', DateTime(2026, 12, 3).toUtc()),
        _play('Recent', now.subtract(const Duration(hours: 1))),
      ];

      expect(_names(HistoryRules.prune(plays, now)), <String>[
        'Just In',
        'Recent',
      ]);
    });
  });

  group('cursor', () {
    test('is the newest play, or null without plays', () {
      final DateTime t = DateTime.utc(2026, 12, 9, 12);
      expect(HistoryRules.cursor(const <HistoryPlay>[]), isNull);
      expect(
        HistoryRules.cursor(<HistoryPlay>[
          _play('B', t.add(const Duration(minutes: 3))),
          _play('A', t),
        ]),
        t.add(const Duration(minutes: 3)),
      );
    });
  });

  group('the saved document', () {
    test('round-trips every field', () {
      final HistoryPlay full = HistoryPlay(
        trackUri: 'spotify:track:abc',
        name: 'Fixture Anthem',
        artists: const <String>['The Placeholders', 'Mock Orchestra'],
        album: 'Made-Up Hits',
        duration: const Duration(milliseconds: 215000),
        playedAt: DateTime.utc(2026, 12, 9, 12, 0, 0, 123),
        contextUri: 'spotify:playlist:pl001',
        explicit: true,
      );
      final HistoryPlay bare = _play('Bare', DateTime.utc(2026, 12, 9, 13));

      final (String? user, List<HistoryPlay> plays) = ListeningHistory.decode(
        ListeningHistory.encode('me', <HistoryPlay>[full, bare]),
      );

      expect(user, 'me');
      expect(plays, <HistoryPlay>[full, bare]);
      expect(plays.first.playedAt.isUtc, isTrue);
    });

    test('keeps whether a song is explicit', () {
      final HistoryPlay play = HistoryPlay.fromSpotify(
        SpotifyPlay(
          track: SpotifyTrack(
            id: 'a',
            uri: 'spotify:track:a',
            name: 'A',
            duration: const Duration(minutes: 3),
            explicit: true,
          ),
          playedAt: DateTime.utc(2026, 12, 9),
        ),
      );
      expect(play.explicit, isTrue);

      final HistoryPlay read = HistoryPlay.tryParse(play.toJson())!;
      expect(read, play);
      expect(read.toTrack().explicit, isTrue);
    });

    test('a play saved without the explicit mark reads as not explicit', () {
      final HistoryPlay play = _play('A', DateTime.utc(2026, 12, 9));
      final Map<String, Object?> saved = play.toJson();
      expect(saved, isNot(contains('explicit')));

      final HistoryPlay read = HistoryPlay.tryParse(saved)!;
      expect(read, play);
      expect(read.toTrack().explicit, isFalse);
    });

    test('skips plays it cannot read', () {
      const String document =
          '{"version":1,"plays":[{"uri":"spotify:track:a","name":"A",'
          '"artists":[],"durationMs":1000,"playedAt":1795939200000},'
          '{"uri":3},null,"text"]}';

      final (String? user, List<HistoryPlay> plays) = ListeningHistory.decode(
        document,
      );

      expect(user, isNull);
      expect(_names(plays), <String>['A']);
    });

    test('rejects text that is not a history', () {
      for (final String document in <String>[
        '',
        'not json',
        '[]',
        '{"version":2,"plays":[]}',
        '{"version":1}',
      ]) {
        expect(
          () => ListeningHistory.decode(document),
          throwsFormatException,
          reason: document,
        );
      }
    });
  });

  group('SharedPreferencesHistoryStore', () {
    late SharedPreferencesAsyncPlatform? original;

    setUp(() {
      original = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
    });

    tearDown(() => SharedPreferencesAsyncPlatform.instance = original);

    test('reads back what it wrote', () async {
      final SharedPreferencesHistoryStore store =
          SharedPreferencesHistoryStore();
      expect(await store.read(), isNull);

      await store.write('{"version":1,"plays":[]}');

      expect(
        await SharedPreferencesHistoryStore().read(),
        '{"version":1,"plays":[]}',
      );
    });
  });

  group('ListeningHistory', () {
    late DateTime now;
    late FakeSpotifyStats stats;
    late MemoryHistoryStore store;
    String? user;
    late List<Object> errors;

    ListeningHistory history() => ListeningHistory(
      fetch: stats.recentlyPlayed,
      store: store,
      userId: () => user,
      onError: errors.add,
      clock: () => now,
    );

    setUp(() {
      now = DateTime.utc(2026, 12, 9, 12);
      store = MemoryHistoryStore();
      user = 'me';
      errors = <Object>[];
      stats = FakeSpotifyStats(
        plays: <SpotifyPlay>[
          _spotifyPlay(
            'B',
            now.subtract(const Duration(minutes: 10)),
            context: 'spotify:album:x',
          ),
          _spotifyPlay('A', now.subtract(const Duration(minutes: 20))),
        ],
      );
    });

    test('the first refresh seeds the history with the last plays', () async {
      final ListeningHistory h = history();

      await h.refresh();

      expect(stats.loads, <String>['recentlyPlayed']);
      expect(_names(h.plays), <String>['A', 'B']);
      expect(h.plays.last.contextUri, 'spotify:album:x');
      expect(store.document, isNotNull);
    });

    test('later refreshes ask only for plays after the newest kept', () async {
      final ListeningHistory h = history();
      await h.refresh();
      final DateTime newest = now.subtract(const Duration(minutes: 10));
      stats.plays = <SpotifyPlay>[_spotifyPlay('C', now), ...stats.plays];

      await h.refresh();

      expect(
        stats.loads.last,
        'recentlyPlayed after ${newest.millisecondsSinceEpoch}',
      );
      expect(_names(h.plays), <String>['A', 'B', 'C']);
    });

    test('plays sent again are not added twice', () async {
      final ListeningHistory h = history();
      await h.refresh();
      // A fetch that overlaps what is kept, as with an inclusive cursor.
      final ListeningHistory again = ListeningHistory(
        fetch: ({DateTime? after}) async => stats.plays,
        store: store,
        clock: () => now,
      );

      await again.refresh();

      expect(_names(again.plays), <String>['A', 'B']);
    });

    test('reads what was saved, after a restart', () async {
      await history().refresh();
      stats.plays = const <SpotifyPlay>[];

      final ListeningHistory restarted = history();
      await restarted.load();

      expect(restarted.isLoaded, isTrue);
      expect(_names(restarted.plays), <String>['A', 'B']);
    });

    test('drops plays from before the last 7 days as time passes', () async {
      // Local times: A late one night, B just after midnight.
      now = DateTime(2026, 12, 9, 12).toUtc();
      stats.plays = <SpotifyPlay>[
        _spotifyPlay('B', DateTime(2026, 12, 9, 0, 10).toUtc()),
        _spotifyPlay('A', DateTime(2026, 12, 8, 23, 50).toUtc()),
      ];
      await history().refresh();
      // The last 7 days now start on the 9th.
      now = DateTime(2026, 12, 15, 12).toUtc();
      stats.plays = const <SpotifyPlay>[];

      final ListeningHistory later = history();
      await later.load();
      expect(_names(later.plays), <String>['B']);

      await later.refresh();
      expect(_names(later.plays), <String>['B']);
      expect(_names(ListeningHistory.decode(store.document!).$2), <String>[
        'B',
      ]);
    });

    test('a corrupt document starts a new history', () async {
      store.document = '{"version":1,"plays":[{"uri":';
      final ListeningHistory h = history();

      await h.load();
      expect(h.plays, isEmpty);
      expect(h.isLoaded, isTrue);

      await h.refresh();
      expect(stats.loads, <String>['recentlyPlayed']);
      expect(_names(h.plays), <String>['A', 'B']);
      expect(ListeningHistory.decode(store.document!).$2, hasLength(2));
    });

    test('a store that fails to read starts a new history', () async {
      final ListeningHistory h = ListeningHistory(
        fetch: stats.recentlyPlayed,
        store: _BrokenStore(),
        clock: () => now,
      );

      await h.refresh();

      // Saving failed too, but the plays are kept for the session.
      expect(_names(h.plays), <String>['A', 'B']);
      expect(h.error, isNull);
    });

    test('another user starts a new history', () async {
      await history().refresh();
      user = 'someone else';
      stats.plays = <SpotifyPlay>[_spotifyPlay('Theirs', now)];

      final ListeningHistory h = history();
      await h.refresh();

      expect(stats.loads.last, 'recentlyPlayed');
      expect(_names(h.plays), <String>['Theirs']);
      expect(ListeningHistory.decode(store.document!).$1, 'someone else');
    });

    test('waits for the user before fetching or showing plays', () async {
      await history().refresh();
      user = null;

      // A cold start: the profile isn't loaded yet.
      final ListeningHistory h = history();
      await h.refresh();
      expect(stats.loads, hasLength(1));
      expect(h.hasUser, isFalse);
      expect(h.plays, isEmpty);

      user = 'me';
      h.userChanged();
      await pumpEventQueue();

      expect(stats.loads, hasLength(2));
      expect(stats.loads.last, startsWith('recentlyPlayed after'));
      expect(_names(h.plays), <String>['A', 'B']);
    });

    test('a user switch on a cold start drops the old plays', () async {
      await history().refresh();
      user = null;
      final ListeningHistory h = history();
      await h.refresh();
      stats.plays = <SpotifyPlay>[_spotifyPlay('Theirs', now)];

      user = 'someone else';
      // Shown as nobody's until the refresh is in.
      expect(h.plays, isEmpty);
      h.userChanged();
      await pumpEventQueue();

      expect(stats.loads.last, 'recentlyPlayed');
      expect(_names(h.plays), <String>['Theirs']);
    });

    test('plays saved for no user count as another user', () async {
      store.document = ListeningHistory.encode(null, <HistoryPlay>[
        _play('Unowned', now.subtract(const Duration(hours: 1))),
      ]);
      final ListeningHistory h = history();

      await h.refresh();

      expect(stats.loads, <String>['recentlyPlayed']);
      expect(_names(h.plays), <String>['A', 'B']);
      expect(ListeningHistory.decode(store.document!).$1, 'me');
    });

    test('a login change keeps the saved plays for the same user', () async {
      final ListeningHistory h = history();
      await h.refresh();
      final String saved = store.document!;

      h.loginChanged();
      user = null;
      expect(h.plays, isEmpty);
      user = 'me';

      expect(_names(h.plays), <String>['A', 'B']);
      expect(store.document, saved);
    });

    test('a login change hides the plays from another user', () async {
      final ListeningHistory h = history();
      await h.refresh();

      h.loginChanged();
      user = 'someone else';

      expect(h.plays, isEmpty);
    });

    for (final bool loginChangeFirst in <bool>[true, false]) {
      test(
        'the refresh wanted at login runs once the user is known '
        '(login change ${loginChangeFirst ? 'before' : 'after'} the refresh)',
        () async {
          final ListeningHistory h = history();
          user = null;
          if (loginChangeFirst) {
            h.loginChanged();
          }
          await h.refresh();
          if (!loginChangeFirst) {
            h.loginChanged();
          }
          expect(stats.loads, isEmpty);

          user = 'me';
          h.userChanged();
          await pumpEventQueue();

          expect(stats.loads, <String>['recentlyPlayed']);
          expect(_names(h.plays), <String>['A', 'B']);
        },
      );
    }

    test('a user load from an older login sets no error', () async {
      final Completer<void> oldLoad = Completer<void>();
      final ListeningHistory h = ListeningHistory(
        fetch: stats.recentlyPlayed,
        store: store,
        userId: () => user,
        loadUser: () => oldLoad.future,
        clock: () => now,
      );
      user = null;
      final Future<void> waiting = h.refresh();
      await pumpEventQueue();
      expect(h.isRefreshing, isTrue);

      h.loginChanged();
      expect(h.isRefreshing, isFalse);
      oldLoad.complete();
      await waiting;

      expect(h.error, isNull);
      expect(h.isRefreshing, isFalse);
    });

    test('asks for the user, and reports when it fails to load', () async {
      int loads = 0;
      final ListeningHistory h = ListeningHistory(
        fetch: stats.recentlyPlayed,
        store: store,
        userId: () => user,
        // Fails once, as offline, then loads.
        loadUser: () async {
          loads++;
          if (loads > 1) {
            user = 'me';
          }
        },
        clock: () => now,
      );
      user = null;

      await h.refresh();

      expect(loads, 1);
      expect(h.error, isA<HistoryUserUnavailable>());
      expect(h.isRefreshing, isFalse);
      expect(stats.loads, isEmpty);

      await h.refresh();
      await pumpEventQueue();

      expect(loads, 2);
      expect(stats.loads, <String>['recentlyPlayed']);
      expect(h.error, isNull);
      expect(_names(h.plays), <String>['A', 'B']);
    });

    test('a refresh after a cancel fetches again', () async {
      final ListeningHistory h = history();
      stats.gate = Completer<void>();
      final Future<void> first = h.refresh();
      await Future<void>.delayed(Duration.zero);

      h.cancel();
      final Future<void> second = h.refresh();
      expect(second, isNot(same(first)));
      stats.gate!.complete();
      await second;

      expect(stats.loads, hasLength(2));
      expect(_names(h.plays), <String>['A', 'B']);
    });

    test('refreshes asked for while one runs share it', () async {
      final ListeningHistory h = history();
      stats.gate = Completer<void>();

      final Future<void> first = h.refresh();
      final Future<void> second = h.refresh();
      expect(h.isRefreshing, isTrue);
      stats.gate!.complete();
      await Future.wait(<Future<void>>[first, second]);

      expect(stats.loads, hasLength(1));
      expect(h.isRefreshing, isFalse);
    });

    test('a failed refresh keeps the plays and reports the error', () async {
      final ListeningHistory h = history();
      await h.refresh();
      stats.error = const SpotifyApiUnreachable('offline');
      now = now.add(const Duration(minutes: 1));

      await h.refresh();

      expect(_names(h.plays), <String>['A', 'B']);
      expect(h.error, isA<SpotifyApiUnreachable>());
      expect(h.failedAt, now);
      expect(errors, hasLength(1));
    });

    test('a refresh cancelled while it runs is dropped', () async {
      final ListeningHistory h = history();
      stats.gate = Completer<void>();

      final Future<void> refresh = h.refresh();
      await Future<void>.delayed(Duration.zero);
      h.cancel();
      stats.gate!.complete();
      await refresh;

      expect(h.plays, isEmpty);
      expect(store.document, isNull);
    });
  });

  group('HistoryRefresher', () {
    late FakeSpotifyStats stats;
    late ListeningHistory history;
    late ChangeNotifier login;
    late bool loggedIn;
    late ValueNotifier<bool> foreground;

    setUp(() {
      stats = FakeSpotifyStats();
      history = ListeningHistory(
        fetch: stats.recentlyPlayed,
        store: MemoryHistoryStore(),
      );
      login = ChangeNotifier();
      loggedIn = true;
      foreground = ValueNotifier<bool>(true);
    });

    Future<void> settle() => Future<void>.delayed(Duration.zero);

    test(
      'refreshes at start, on returning to the foreground, and on login',
      () async {
        final HistoryRefresher refresher = HistoryRefresher(
          history: history,
          login: login,
          isLoggedIn: () => loggedIn,
          foreground: foreground,
        )..start();
        await settle();
        expect(stats.loads, hasLength(1));

        foreground.value = false;
        await settle();
        expect(stats.loads, hasLength(1));
        foreground.value = true;
        await settle();
        expect(stats.loads, hasLength(2));

        loggedIn = false;
        login.notifyListeners();
        await settle();
        loggedIn = true;
        login.notifyListeners();
        await settle();
        expect(stats.loads, hasLength(3));

        // Other login changes while logged in don't refresh again.
        login.notifyListeners();
        await settle();
        expect(stats.loads, hasLength(3));

        refresher.dispose();
      },
    );

    test('does nothing while logged out', () async {
      loggedIn = false;
      HistoryRefresher(
        history: history,
        login: login,
        isLoggedIn: () => loggedIn,
        foreground: foreground,
      ).start();
      foreground.value = false;
      foreground.value = true;
      await settle();
      expect(stats.loads, isEmpty);
    });
  });
}

/// A store whose reads and writes fail, as when the platform fails.
class _BrokenStore implements HistoryStore {
  @override
  Future<String?> read() => throw StateError('The store is locked');

  @override
  Future<void> write(String document) =>
      throw StateError('The store is locked');
}
