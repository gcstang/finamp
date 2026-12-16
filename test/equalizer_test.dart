import 'dart:io';

import 'package:finamp/components/EqualizerSettingsScreen/equalizer_band_controls.dart'
    show formatFrequency;
import 'package:finamp/hive_registrar.g.dart';
import 'package:finamp/models/finamp_models.dart';
import 'package:finamp/models/locale_adapter.dart';
import 'package:finamp/models/theme_mode_adapter.dart';
import 'package:finamp/services/equalizer_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/adapters.dart';

FinampSettings buildSettings() => FinampSettings(
  downloadLocations: [],
  downloadLocationsMap: {},
  tabSortBy: {},
  tabSortOrder: {},
  homeScreenConfiguration: const FinampHomeScreenConfiguration(actions: [], sections: []),
  gridImageSize: 160,
  homeScreenImageSize: 160,
  deviceId: 'equalizer-test-fixture',
);

void main() {
  group('EqualizerState', () {
    late EqualizerState state;

    setUp(() {
      // Use a fresh instance rather than EqualizerState.instance so tests
      // don't leak into each other.
      state = EqualizerState();
    });

    tearDown(() {
      state.debugReset();
    });

    test('starts not ready but supported', () {
      expect(state.ready, isFalse);
      expect(state.supported, isTrue);
      expect(state.bands, isEmpty);
      expect(state.minDecibels, 0);
      expect(state.maxDecibels, 0);
    });

    test('setParameters makes it ready with bands and gain range', () {
      state.setParameters(
        bands: const [
          EqualizerBandInfo(index: 0, centerFrequencyHz: 60),
          EqualizerBandInfo(index: 1, centerFrequencyHz: 1000),
        ],
        minDecibels: -15,
        maxDecibels: 15,
      );

      expect(state.ready, isTrue);
      expect(state.supported, isTrue);
      expect(state.bands.length, 2);
      expect(state.bands[1].centerFrequencyHz, 1000);
      expect(state.minDecibels, -15);
      expect(state.maxDecibels, 15);
    });

    test('setParameters notifies listeners', () {
      var notifications = 0;
      state.addListener(() => notifications++);

      state.setParameters(
        bands: const [EqualizerBandInfo(index: 0, centerFrequencyHz: 60)],
        minDecibels: -15,
        maxDecibels: 15,
      );
      state.markUnsupported();

      expect(notifications, 2);
    });

    test('markUnsupported marks the device as unsupported', () {
      state.setParameters(
        bands: const [EqualizerBandInfo(index: 0, centerFrequencyHz: 60)],
        minDecibels: -15,
        maxDecibels: 15,
      );

      state.markUnsupported();

      expect(state.ready, isTrue);
      expect(state.supported, isFalse);
      expect(state.bands, isEmpty);
    });

    test('debugReset restores the initial state', () {
      state.setParameters(
        bands: const [EqualizerBandInfo(index: 0, centerFrequencyHz: 60)],
        minDecibels: -15,
        maxDecibels: 15,
      );

      state.debugReset();

      expect(state.ready, isFalse);
      expect(state.supported, isTrue);
      expect(state.bands, isEmpty);
    });
  });

  group('formatFrequency', () {
    test('formats sub-kilohertz frequencies as hertz', () {
      expect(formatFrequency(60), '60 Hz');
      expect(formatFrequency(230), '230 Hz');
      expect(formatFrequency(910), '910 Hz');
    });

    test('formats kilohertz frequencies, dropping trailing .0', () {
      expect(formatFrequency(1000), '1 kHz');
      expect(formatFrequency(14000), '14 kHz');
      expect(formatFrequency(3600), '3.6 kHz');
      expect(formatFrequency(7500), '7.5 kHz');
    });
  });

  group('equalizer settings persistence', () {
    late Directory directory;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('finamp-equalizer-');
      Hive.init(directory.path);
      if (!Hive.isAdapterRegistered(28)) {
        Hive.registerAdapters();
        Hive.registerAdapter(ThemeModeAdapter());
        Hive.registerAdapter(ColorAdapter());
        Hive.registerAdapter(LocaleAdapter());
      }
    });

    tearDown(() async {
      await Hive.close();
      await directory.delete(recursive: true);
    });

    test('new settings default to disabled with no band gains', () async {
      final settings = buildSettings();
      expect(settings.equalizerEnabled, isFalse);
      expect(settings.equalizerBandGains, isEmpty);

      // NOTE: no `bytes:` here on purpose — passing bytes makes hive_ce use
      // an in-memory backend (see StorageBackendMemory) that never reaches
      // disk, which would defeat the close/reopen round-trip below.
      final box = await Hive.openBox<FinampSettings>('FinampSettings');
      await box.put('FinampSettings', settings);
      await box.close();

      final reopened = await Hive.openBox<FinampSettings>('FinampSettings');
      final loaded = reopened.get('FinampSettings')!;
      expect(loaded.equalizerEnabled, isFalse);
      expect(loaded.equalizerBandGains, isEmpty);
    });

    test('per-band gains (including negatives) round-trip through Hive', () async {
      final settings = buildSettings()
        ..equalizerEnabled = true
        ..equalizerBandGains = <double>[-12.5, -3.0, 0.0, 4.5, 12.0];

      final box = await Hive.openBox<FinampSettings>('FinampSettings');
      await box.put('FinampSettings', settings);
      await box.close();

      final reopened = await Hive.openBox<FinampSettings>('FinampSettings');
      final loaded = reopened.get('FinampSettings')!;
      expect(loaded.equalizerEnabled, isTrue);
      expect(loaded.equalizerBandGains, <double>[-12.5, -3.0, 0.0, 4.5, 12.0]);
    });

    test('saved custom preset gains round-trip through Hive', () async {
      final settings = buildSettings()
        ..equalizerCustomGains = <double>[-2.5, 0.0, 1.5, -1.0, 0.5]
        ..equalizerActivePresetId = 'custom';

      final box = await Hive.openBox<FinampSettings>('FinampSettings');
      await box.put('FinampSettings', settings);
      await box.close();

      final reopened = await Hive.openBox<FinampSettings>('FinampSettings');
      final loaded = reopened.get('FinampSettings')!;
      expect(loaded.equalizerCustomGains, <double>[-2.5, 0.0, 1.5, -1.0, 0.5]);
      expect(loaded.equalizerActivePresetId, 'custom');
    });

    test('volume boost setting round-trips through Hive', () async {
      final settings = buildSettings()..volumeBoostDb = 3.5;

      final box = await Hive.openBox<FinampSettings>('FinampSettings');
      await box.put('FinampSettings', settings);
      await box.close();

      final reopened = await Hive.openBox<FinampSettings>('FinampSettings');
      final loaded = reopened.get('FinampSettings')!;
      expect(loaded.volumeBoostDb, 3.5);
    });

    test('constructed settings get the equalizer defaults', () {
      // This is what FinampSettings.create() and old-box deserialization
      // rely on: the generated adapter falls back to these defaults when
      // fields 167/168 are absent from the stored box.
      final settings = buildSettings();
      expect(settings.equalizerEnabled, DefaultSettings.equalizerEnabled);
      expect(settings.equalizerBandGains, DefaultSettings.equalizerBandGains);
    });
  });
}