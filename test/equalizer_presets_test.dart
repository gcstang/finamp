import 'dart:math' as math;

import 'package:finamp/services/equalizer_state.dart';
import 'package:finamp/utils/equalizer_presets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The classic 5-band layout reported by the test device (and most AOSP
/// devices): 60 / 230 / 910 / 3600 / 14000 Hz.
const canonicalBands = <EqualizerBandInfo>[
  EqualizerBandInfo(index: 0, centerFrequencyHz: 60),
  EqualizerBandInfo(index: 1, centerFrequencyHz: 230),
  EqualizerBandInfo(index: 2, centerFrequencyHz: 910),
  EqualizerBandInfo(index: 3, centerFrequencyHz: 3600),
  EqualizerBandInfo(index: 4, centerFrequencyHz: 14000),
];

EqualizerPreset presetById(String id) =>
    kEqualizerPresets.firstWhere((p) => p.id == id);

void main() {
  group('equalizer presets', () {
    test('contains exactly the requested presets, in display order', () {
      expect(
        kEqualizerPresets.map((p) => p.id).toList(),
        <String>['rock', 'dance', 'flat', 'folk', 'normal', 'pop', 'classical'],
      );
    });

    test('flat evaluates to 0 dB at every frequency', () {
      final flat = presetById('flat');
      for (final hz in <double>[20, 60, 440, 1000, 14000, 20000]) {
        expect(flat.gainAtFrequency(hz), 0.0, reason: 'flat at $hz Hz');
      }
    });

    test('rock is a V-shape: bass and treble above the mids', () {
      final gains = evaluateEqualizerPreset(presetById('rock'), canonicalBands);
      expect(gains[0], greaterThan(gains[2]), reason: 'bass above mids');
      expect(gains[4], greaterThan(gains[2]), reason: 'treble above mids');
    });

    test('frequencies outside the control points clamp to the endpoints', () {
      final rock = presetById('rock');
      expect(rock.gainAtFrequency(10), rock.points.first.gainDecibels);
      expect(rock.gainAtFrequency(24000), rock.points.last.gainDecibels);
    });

    test('interpolates logarithmically between control points', () {
      final rock = presetById('rock');
      // The geometric mean of two adjacent control-point frequencies is the
      // logarithmic midpoint, so the gain must be the average of theirs.
      final a = rock.points[0];
      final b = rock.points[1];
      final geometricMean = math.sqrt(a.frequencyHz * b.frequencyHz);
      expect(
        rock.gainAtFrequency(geometricMean),
        closeTo((a.gainDecibels + b.gainDecibels) / 2, 0.06),
      );
    });

    test('all preset gains stay within a typical +/-15 dB device range', () {
      for (final preset in kEqualizerPresets) {
        for (final gain in evaluateEqualizerPreset(preset, canonicalBands)) {
          expect(
            gain.abs(),
            lessThanOrEqualTo(15.0),
            reason: '${preset.id} gain $gain out of range',
          );
        }
      }
    });

    test('no preset boosts any band above 0 dB (subtractive curves)', () {
      // Boosting above 0 dBFS makes the device's audio chain pull the whole
      // signal down (clipping prevention), which sounds like the preset is
      // quieter. Keep every curve's peak at or below 0 dB.
      for (final preset in kEqualizerPresets) {
        for (final point in preset.points) {
          expect(
            point.gainDecibels,
            lessThanOrEqualTo(0.0),
            reason: '${preset.id} boosts ${point.gainDecibels} dB above 0',
          );
        }
      }
    });

    test('evaluation produces one gain per band, index-aligned', () {
      final gains = evaluateEqualizerPreset(presetById('pop'), canonicalBands);
      expect(gains.length, canonicalBands.length);
    });
  });

  group('findActiveEqualizerPreset', () {
    test('matches an applied preset', () {
      final gains = evaluateEqualizerPreset(presetById('rock'), canonicalBands);
      expect(findActiveEqualizerPreset(gains, canonicalBands)?.id, 'rock');
    });

    test('returns null after a manual edit', () {
      final gains = List<double>.of(
        evaluateEqualizerPreset(presetById('rock'), canonicalBands),
      );
      gains[2] = gains[2] + 1.0;
      expect(findActiveEqualizerPreset(gains, canonicalBands), isNull);
    });

    test('returns null when no gains are configured', () {
      expect(findActiveEqualizerPreset(<double>[], canonicalBands), isNull);
    });

    test('detects flat when every band is zero', () {
      final zeros = List<double>.filled(canonicalBands.length, 0.0);
      expect(findActiveEqualizerPreset(zeros, canonicalBands)?.id, 'flat');
    });
  });

  group('gainsMatchCustom', () {
    const saved = <double>[-2.5, 0.0, 1.5, -1.0, 0.5];

    test('matches identical gains', () {
      expect(gainsMatchCustom(saved, saved), isTrue);
    });

    test('matches within tolerance', () {
      final nearly = List<double>.of(saved);
      nearly[2] = saved[2] + 0.03;
      expect(gainsMatchCustom(nearly, saved), isTrue);
    });

    test('does not match edited gains', () {
      final edited = List<double>.of(saved);
      edited[0] = saved[0] + 1.0;
      expect(gainsMatchCustom(edited, saved), isFalse);
    });

    test('does not match when nothing is saved', () {
      expect(gainsMatchCustom(saved, <double>[]), isFalse);
    });

    test('does not match when no gains are configured', () {
      expect(gainsMatchCustom(<double>[], saved), isFalse);
    });

    test('does not match across different band counts', () {
      expect(gainsMatchCustom(saved.sublist(0, 3), saved), isFalse);
    });
  });
}
