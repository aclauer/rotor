import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/settings/settings_store.dart';

import '../support/fake_settings_store.dart';

void main() {
  test('haptics, the click sound and the keepalive are on by default', () {
    final RotorSettings settings = RotorSettings(FakeSettingsStore());

    expect(settings[BoolSetting.haptics], isTrue);
    expect(settings[BoolSetting.clickSound], isTrue);
    expect(settings[BoolSetting.keepalive], isTrue);
    expect(BoolSetting.haptics.defaultValue, isTrue);
    expect(BoolSetting.clickSound.defaultValue, isTrue);
    expect(BoolSetting.keepalive.defaultValue, isTrue);
  });

  test('large text is off by default', () {
    final RotorSettings settings = RotorSettings(FakeSettingsStore());

    expect(settings[BoolSetting.largeText], isFalse);
    expect(BoolSetting.largeText.defaultValue, isFalse);
  });

  test('the keys are stable', () {
    // Renaming a key would lose what users saved under the old one.
    expect(BoolSetting.haptics.key, 'haptics');
    expect(BoolSetting.clickSound.key, 'click_sound');
    expect(BoolSetting.similarSongs.key, 'similar_songs');
    expect(BoolSetting.keepalive.key, 'background_keepalive');
    expect(BoolSetting.largeText.key, 'large_text');
    expect(BoolSetting.playInRotor.key, 'play_in_rotor');
    expect(BoolSetting.lockScreenCard.key, 'lock_screen_card');
    expect(BoolSetting.keys, <String>{
      'haptics',
      'click_sound',
      'similar_songs',
      'background_keepalive',
      'large_text',
      'play_in_rotor',
      'lock_screen_card',
    });
  });

  test('reads what was saved', () {
    final RotorSettings settings = RotorSettings(
      FakeSettingsStore(<String, bool>{'haptics': false, 'click_sound': true}),
    );

    expect(settings[BoolSetting.haptics], isFalse);
    expect(settings[BoolSetting.clickSound], isTrue);
  });

  test('toggle flips a setting, notifies and saves it', () {
    final FakeSettingsStore store = FakeSettingsStore();
    final RotorSettings settings = RotorSettings(store);
    int notified = 0;
    settings.addListener(() => notified++);

    settings.toggle(BoolSetting.clickSound);

    expect(settings[BoolSetting.clickSound], isFalse);
    expect(settings[BoolSetting.haptics], isTrue);
    expect(notified, 1);
    expect(store.writes, <(String, bool)>[('click_sound', false)]);

    settings.toggle(BoolSetting.clickSound);

    expect(settings[BoolSetting.clickSound], isTrue);
    expect(notified, 2);
    expect(store.writes.last, ('click_sound', true));
  });

  test('setting the same value does nothing', () {
    final FakeSettingsStore store = FakeSettingsStore();
    final RotorSettings settings = RotorSettings(store);
    int notified = 0;
    settings.addListener(() => notified++);

    settings.set(BoolSetting.haptics, true);

    expect(notified, 0);
    expect(store.writes, isEmpty);
  });

  test('changes persist to the next launch', () {
    final FakeSettingsStore store = FakeSettingsStore();
    RotorSettings(store)
      ..toggle(BoolSetting.haptics)
      ..toggle(BoolSetting.clickSound);

    final RotorSettings relaunched = RotorSettings(store);

    expect(relaunched[BoolSetting.haptics], isFalse);
    expect(relaunched[BoolSetting.clickSound], isFalse);
  });

  test('a failed save reports the error and keeps the change', () async {
    final FakeSettingsStore store = FakeSettingsStore()..failWrites = true;
    final RotorSettings settings = RotorSettings(store);
    final List<FlutterErrorDetails> errors = <FlutterErrorDetails>[];
    final FlutterExceptionHandler? onError = FlutterError.onError;
    FlutterError.onError = errors.add;
    addTearDown(() => FlutterError.onError = onError);

    settings.toggle(BoolSetting.haptics);
    await Future<void>.delayed(Duration.zero);

    expect(settings[BoolSetting.haptics], isFalse);
    expect(errors, hasLength(1));
    expect(errors.single.exception, isStateError);
  });

  test('MemorySettingsStore keeps values', () async {
    final MemorySettingsStore store = MemorySettingsStore();
    expect(store.getBool('haptics'), isNull);

    await store.setBool('haptics', false);

    expect(store.getBool('haptics'), isFalse);
  });

  test('RotorSettings.inMemory starts at the defaults', () {
    final RotorSettings settings = RotorSettings.inMemory();
    for (final BoolSetting setting in BoolSetting.values) {
      expect(settings[setting], setting.defaultValue);
    }
  });

  group('sorting', () {
    test('the lists start in their default orders', () {
      final RotorSettings settings = RotorSettings(FakeSettingsStore());

      expect(settings.sortOf(SortedList.songs), LibrarySort.title);
      expect(settings.sortOf(SortedList.albums), LibrarySort.dateAdded);
      expect(settings.sortOf(SortedList.podcasts), LibrarySort.dateAdded);
    });

    test('the lists offer their orders', () {
      expect(SortedList.songs.options, <LibrarySort>[
        LibrarySort.title,
        LibrarySort.dateAdded,
        LibrarySort.releaseDate,
        LibrarySort.artist,
      ]);
      expect(SortedList.albums.options, SortedList.songs.options);
      expect(SortedList.podcasts.options, <LibrarySort>[
        LibrarySort.title,
        LibrarySort.dateAdded,
        LibrarySort.publisher,
      ]);
      for (final SortedList list in SortedList.values) {
        expect(list.options, contains(list.defaultSort));
      }
    });

    test('the keys and saved values are stable', () {
      // Renaming either would lose what users saved.
      expect(SortedList.keys, <String>{
        'sort_songs',
        'sort_albums',
        'sort_podcasts',
      });
      expect(LibrarySort.values.map((LibrarySort sort) => sort.value), <String>[
        'title',
        'date_added',
        'release_date',
        'artist',
        'publisher',
      ]);
      expect(RotorSettings.keys, <String>{
        ...BoolSetting.keys,
        'hold_hint_lists',
        'hold_hint_now_playing',
        ...SortedList.keys,
        'backlight',
        PodcastSpeed.key,
        'chart_range',
        'stopwatch_logs',
        'stopwatch_state',
        'serial_number',
        'engraving',
        'now_playing_panel',
      });
    });

    test('setSort changes the order, notifies and saves it', () {
      final FakeSettingsStore store = FakeSettingsStore();
      final RotorSettings settings = RotorSettings(store);
      int notified = 0;
      settings.addListener(() => notified++);

      settings.setSort(SortedList.songs, LibrarySort.artist);

      expect(settings.sortOf(SortedList.songs), LibrarySort.artist);
      expect(settings.sortOf(SortedList.albums), LibrarySort.dateAdded);
      expect(
        settings.isChosen(
          const SortChoice(SortedList.songs, LibrarySort.artist),
        ),
        isTrue,
      );
      expect(
        settings.isChosen(
          const SortChoice(SortedList.songs, LibrarySort.title),
        ),
        isFalse,
      );
      expect(notified, 1);
      expect(store.textWrites, <(String, String)>[('sort_songs', 'artist')]);

      settings.setSort(SortedList.songs, LibrarySort.artist);

      expect(notified, 1);
      expect(store.textWrites, hasLength(1));
    });

    test('orders persist to the next launch', () {
      final FakeSettingsStore store = FakeSettingsStore();
      RotorSettings(store)
        ..setSort(SortedList.albums, LibrarySort.releaseDate)
        ..setSort(SortedList.podcasts, LibrarySort.publisher);

      final RotorSettings relaunched = RotorSettings(store);

      expect(relaunched.sortOf(SortedList.albums), LibrarySort.releaseDate);
      expect(relaunched.sortOf(SortedList.podcasts), LibrarySort.publisher);
      expect(relaunched.sortOf(SortedList.songs), LibrarySort.title);
    });

    test('an unknown or unoffered saved order reads as the default', () {
      final RotorSettings settings = RotorSettings(
        FakeSettingsStore(const <String, bool>{}, <String, String>{
          'sort_songs': 'shuffled',
          'sort_podcasts': 'release_date',
        }),
      );

      expect(settings.sortOf(SortedList.songs), LibrarySort.title);
      expect(settings.sortOf(SortedList.podcasts), LibrarySort.dateAdded);
    });

    test('a failed save reports the error and keeps the order', () async {
      final FakeSettingsStore store = FakeSettingsStore()..failWrites = true;
      final RotorSettings settings = RotorSettings(store);
      final List<FlutterErrorDetails> errors = <FlutterErrorDetails>[];
      final FlutterExceptionHandler? onError = FlutterError.onError;
      FlutterError.onError = errors.add;
      addTearDown(() => FlutterError.onError = onError);

      settings.setSort(SortedList.songs, LibrarySort.releaseDate);
      await Future<void>.delayed(Duration.zero);

      expect(settings.sortOf(SortedList.songs), LibrarySort.releaseDate);
      expect(errors, hasLength(1));
    });

    test('MemorySettingsStore keeps text values', () async {
      final MemorySettingsStore store = MemorySettingsStore();
      expect(store.getString('sort_songs'), isNull);

      await store.setString('sort_songs', 'artist');

      expect(store.getString('sort_songs'), 'artist');
    });
  });

  group('backlight', () {
    test('is Always On by default', () {
      final RotorSettings settings = RotorSettings.inMemory();
      expect(settings.backlight, BacklightTimer.alwaysOn);
      expect(settings.backlight.timeout, isNull);
      expect(BacklightTimer.setting.labelIn(settings), 'Always On');
    });

    test('keeps its saved values and timeouts', () {
      expect(
        <(String, Duration?)>[
          for (final BacklightTimer timer in BacklightTimer.values)
            (timer.value, timer.timeout),
        ],
        <(String, Duration?)>[
          ('always_on', null),
          ('10_seconds', const Duration(seconds: 10)),
          ('30_seconds', const Duration(seconds: 30)),
          ('1_minute', const Duration(minutes: 1)),
        ],
      );
    });

    test('setBacklight changes it, notifies and saves it', () {
      final FakeSettingsStore store = FakeSettingsStore();
      final RotorSettings settings = RotorSettings(store);
      int notified = 0;
      settings.addListener(() => notified++);

      BacklightTimer.thirtySeconds.chooseIn(settings);

      expect(settings.backlight, BacklightTimer.thirtySeconds);
      expect(BacklightTimer.thirtySeconds.isChosenIn(settings), isTrue);
      expect(BacklightTimer.alwaysOn.isChosenIn(settings), isFalse);
      expect(BacklightTimer.setting.labelIn(settings), '30 Seconds');
      expect(notified, 1);
      expect(store.textWrites, <(String, String)>[('backlight', '30_seconds')]);

      settings.setBacklight(BacklightTimer.thirtySeconds);

      expect(notified, 1);
      expect(store.textWrites, hasLength(1));
    });

    test('persists to the next launch', () {
      final FakeSettingsStore store = FakeSettingsStore();
      RotorSettings(store).setBacklight(BacklightTimer.oneMinute);

      expect(RotorSettings(store).backlight, BacklightTimer.oneMinute);
    });

    test('an unknown saved value reads as the default', () {
      final RotorSettings settings = RotorSettings(
        FakeSettingsStore(const <String, bool>{}, <String, String>{
          'backlight': 'forever',
        }),
      );

      expect(settings.backlight, BacklightTimer.alwaysOn);
    });
  });

  group('podcast speed', () {
    test("leaves Spotify's speed by default", () {
      final RotorSettings settings = RotorSettings(FakeSettingsStore());

      expect(settings.podcastSpeed, PodcastSpeed.spotify);
      expect(settings.podcastSpeed.value, isNull);
      expect(PodcastSpeed.setting.labelIn(settings), "Spotify's Setting");
      // The saved text doesn't depend on the label.
      expect(PodcastSpeed.spotify.saved, 'spotify');
      expect(PodcastSpeed.normal.value, 1);
    });

    test('the key and saved values are stable', () {
      // Renaming either would lose what users saved.
      expect(PodcastSpeed.key, 'podcast_speed');
      expect(
        PodcastSpeed.values.map((PodcastSpeed speed) => speed.saved),
        <String>['spotify', '0.5', '0.8', '1.0', '1.2', '1.5', '2.0'],
      );
      expect(
        PodcastSpeed.values.map((PodcastSpeed speed) => speed.label),
        <String>[
          "Spotify's Setting",
          '0.5×',
          '0.8×',
          '1×',
          '1.2×',
          '1.5×',
          '2×',
        ],
      );
    });

    test('setPodcastSpeed changes the speed, notifies and saves it', () {
      final FakeSettingsStore store = FakeSettingsStore();
      final RotorSettings settings = RotorSettings(store);
      int notified = 0;
      settings.addListener(() => notified++);

      settings.setPodcastSpeed(PodcastSpeed.fast);

      expect(settings.podcastSpeed, PodcastSpeed.fast);
      expect(PodcastSpeed.fast.isChosenIn(settings), isTrue);
      expect(PodcastSpeed.spotify.isChosenIn(settings), isFalse);
      expect(PodcastSpeed.setting.labelIn(settings), '1.5×');
      expect(notified, 1);
      expect(store.textWrites, <(String, String)>[('podcast_speed', '1.5')]);

      settings.setPodcastSpeed(PodcastSpeed.fast);

      expect(notified, 1);
      expect(store.textWrites, hasLength(1));

      // Back to Spotify's own speed.
      settings.setPodcastSpeed(PodcastSpeed.spotify);

      expect(settings.podcastSpeed.value, isNull);
      expect(notified, 2);
      expect(store.textWrites.last, ('podcast_speed', 'spotify'));
    });

    test('a choice row picks its speed', () {
      final RotorSettings settings = RotorSettings(FakeSettingsStore());

      PodcastSpeed.half.chooseIn(settings);

      expect(settings.podcastSpeed, PodcastSpeed.half);
      expect(PodcastSpeed.half.isChosenIn(settings), isTrue);
    });

    test('the speed persists to the next launch', () {
      final FakeSettingsStore store = FakeSettingsStore();
      RotorSettings(store).setPodcastSpeed(PodcastSpeed.twice);

      expect(RotorSettings(store).podcastSpeed, PodcastSpeed.twice);
    });

    test("an unknown saved speed reads as Spotify's own", () {
      final RotorSettings settings = RotorSettings(
        FakeSettingsStore(const <String, bool>{}, <String, String>{
          'podcast_speed': '3.0',
        }),
      );

      expect(settings.podcastSpeed, PodcastSpeed.spotify);
    });

    test('1× stays a choice of its own', () {
      final FakeSettingsStore store = FakeSettingsStore();
      RotorSettings(store).setPodcastSpeed(PodcastSpeed.normal);

      expect(store.strings['podcast_speed'], '1.0');
      expect(RotorSettings(store).podcastSpeed, PodcastSpeed.normal);
      expect(RotorSettings(store).podcastSpeed.value, 1);
    });
  });
}
