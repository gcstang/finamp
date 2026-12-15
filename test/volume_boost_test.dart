import 'package:finamp/utils/volume_boost.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('volume boost conversions', () {
    test('100% is unity (0 dB)', () {
      expect(volumeBoostPercentToDecibels(100), closeTo(0.0, 1e-9));
    });

    test('known percentages map to the expected decibel values', () {
      expect(volumeBoostPercentToDecibels(60), closeTo(-4.437, 0.001));
      expect(volumeBoostPercentToDecibels(150), closeTo(3.5218, 0.001));
      expect(volumeBoostPercentToDecibels(200), closeTo(6.0206, 0.001));
    });

    test('decibels convert back to percentages', () {
      expect(volumeBoostDecibelsToPercent(0), closeTo(100.0, 1e-9));
      expect(
        volumeBoostDecibelsToPercent(kVolumeBoostMaxDecibels),
        closeTo(398.1, 0.5),
      );
    });

    test('round-trips', () {
      for (final percent in <double>[
        60,
        80,
        100,
        125,
        150,
        250,
        398,
      ]) {
        final decibels = volumeBoostPercentToDecibels(percent);
        expect(
          volumeBoostDecibelsToPercent(decibels),
          closeTo(percent, 0.01),
          reason: 'round-trip $percent%',
        );
      }
    });

    test('clamps to the dial range (60% .. MAX)', () {
      final minDb = volumeBoostPercentToDecibels(kVolumeBoostMinPercent);
      expect(clampVolumeBoostDecibels(-50), minDb);
      expect(clampVolumeBoostDecibels(50), kVolumeBoostMaxDecibels);
      expect(clampVolumeBoostDecibels(3.5), 3.5);
    });

    test('quick levels cover attenuation, unity and boost', () {
      expect(kVolumeBoostQuickLevelPercents, <double>[60, 100, 150]);
      expect(
        volumeBoostPercentToDecibels(kVolumeBoostQuickLevelPercents.first),
        lessThan(0),
        reason: '60% attenuates',
      );
      expect(kVolumeBoostMaxDecibels, greaterThan(3.6), reason: 'MAX > 150%');
    });

    test('max boost stays within a proven LoudnessEnhancer ceiling', () {
      expect(kVolumeBoostMaxDecibels, lessThanOrEqualTo(20.0));
    });
  });
}
