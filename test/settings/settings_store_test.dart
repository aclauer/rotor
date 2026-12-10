import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/settings/settings_store.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

/// A device store that can't be read, as when the platform fails.
final class _BrokenPreferences extends InMemorySharedPreferencesAsync {
  _BrokenPreferences() : super.empty();

  @override
  Future<Map<String, Object>> getPreferences(
    GetPreferencesParameters parameters,
    SharedPreferencesOptions options,
  ) => throw StateError('The store is locked');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferencesAsyncPlatform? original;

  setUp(() {
    original = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  tearDown(() => SharedPreferencesAsyncPlatform.instance = original);

  group('SharedPreferencesSettingsStore', () {
    test('saves every setting and reads it back after reopening', () async {
      final SharedPreferencesSettingsStore store =
          await SharedPreferencesSettingsStore.open(BoolSetting.keys);
      for (final BoolSetting setting in BoolSetting.values) {
        expect(store.getBool(setting.key), isNull);
        await store.setBool(setting.key, !setting.defaultValue);
      }

      final SharedPreferencesSettingsStore reopened =
          await SharedPreferencesSettingsStore.open(BoolSetting.keys);

      for (final BoolSetting setting in BoolSetting.values) {
        expect(reopened.getBool(setting.key), !setting.defaultValue);
      }
    });

    test('saves text and removes it', () async {
      const Set<String> keys = <String>{'device'};
      final SharedPreferencesSettingsStore store =
          await SharedPreferencesSettingsStore.open(keys);
      expect(store.getString('device'), isNull);
      await store.setString('device', 'phone-1');

      final SharedPreferencesSettingsStore reopened =
          await SharedPreferencesSettingsStore.open(keys);
      expect(reopened.getString('device'), 'phone-1');

      await reopened.setString('device', null);
      expect(
        (await SharedPreferencesSettingsStore.open(keys)).getString('device'),
        isNull,
      );
    });

    test('RotorSettings on it persist across a relaunch', () async {
      RotorSettings(await SharedPreferencesSettingsStore.open(BoolSetting.keys))
          .toggle(BoolSetting.clickSound);
      // Let the save reach the platform.
      await Future<void>.delayed(Duration.zero);

      final RotorSettings relaunched = RotorSettings(
        await SharedPreferencesSettingsStore.open(BoolSetting.keys),
      );

      expect(relaunched[BoolSetting.clickSound], isFalse);
      expect(relaunched[BoolSetting.haptics], isTrue);
    });

    test('sort orders persist across a relaunch', () async {
      RotorSettings(
        await SharedPreferencesSettingsStore.open(RotorSettings.keys),
      ).setSort(SortedList.songs, LibrarySort.releaseDate);
      // Let the save reach the platform.
      await Future<void>.delayed(Duration.zero);

      final RotorSettings relaunched = RotorSettings(
        await SharedPreferencesSettingsStore.open(RotorSettings.keys),
      );

      expect(relaunched.sortOf(SortedList.songs), LibrarySort.releaseDate);
      expect(relaunched.sortOf(SortedList.albums), LibrarySort.dateAdded);
    });

    test('a saved order that isn\'t text reads as the default', () async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData(<String, Object>{
            'sort_songs': true,
          });
      final SharedPreferencesSettingsStore store =
          await SharedPreferencesSettingsStore.open(RotorSettings.keys);

      expect(store.getString('sort_songs'), isNull);
      expect(RotorSettings(store).sortOf(SortedList.songs), LibrarySort.title);
    });

    test('only reads and writes the keys it was opened with', () async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData(<String, Object>{
            'haptics': false,
            'other': true,
          });
      final SharedPreferencesSettingsStore store =
          await SharedPreferencesSettingsStore.open(<String>{'haptics'});

      expect(store.getBool('haptics'), isFalse);
      expect(() => store.getBool('other'), throwsArgumentError);
      expect(() => store.setBool('other', true), throwsArgumentError);
    });
  });

  group('openSettingsStore', () {
    test('opens the device store', () async {
      final SettingsStore store = await openSettingsStore(RotorSettings.keys);

      expect(store, isA<SharedPreferencesSettingsStore>());
    });

    test(
      'falls back to the defaults in memory if the device store fails',
      () async {
        SharedPreferencesAsyncPlatform.instance = _BrokenPreferences();
        final List<FlutterErrorDetails> errors = <FlutterErrorDetails>[];
        final FlutterExceptionHandler? onError = FlutterError.onError;
        FlutterError.onError = errors.add;
        addTearDown(() => FlutterError.onError = onError);

        final SettingsStore store = await openSettingsStore(RotorSettings.keys);

        expect(store, isA<MemorySettingsStore>());
        expect(errors, hasLength(1));
        expect(errors.single.exception, isStateError);
        final RotorSettings settings = RotorSettings(store);
        for (final BoolSetting setting in BoolSetting.values) {
          expect(settings[setting], setting.defaultValue);
        }
      },
    );
  });
}
