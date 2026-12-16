import 'dart:math' as math;

import 'package:finamp/services/equalizer_state.dart';

/// A single (frequency, gain) control point of an [EqualizerPreset].
class EqualizerEqPoint {
  final double frequencyHz;
  final double gainDecibels;

  const EqualizerEqPoint(this.frequencyHz, this.gainDecibels);
}

/// An equalizer preset: a curve defined by (frequency, gain) control points.
///
/// The gain for any band is found by interpolating between the control
/// points *logarithmically in frequency* (the way EQ curves are normally
/// drawn), which makes presets adapt to any device band layout — band count
/// and center frequencies vary between devices.
class EqualizerPreset {
  /// Stable identifier; also the key for the preset's localized name in the UI.
  final String id;

  /// Control points, ordered by increasing frequency.
  final List<EqualizerEqPoint> points;

  const EqualizerPreset(this.id, this.points);

  /// The gain in decibels this preset prescribes at [frequencyHz].
  ///
  /// Clamped to the first/last control point outside their range, rounded to
  /// 0.1 dB so stored values stay clean.
  double gainAtFrequency(double frequencyHz) {
    final points = this.points;
    if (frequencyHz <= points.first.frequencyHz) {
      return _round(points.first.gainDecibels);
    }
    if (frequencyHz >= points.last.frequencyHz) {
      return _round(points.last.gainDecibels);
    }
    for (var i = 0; i < points.length - 1; i++) {
      final a = points[i];
      final b = points[i + 1];
      if (frequencyHz >= a.frequencyHz && frequencyHz <= b.frequencyHz) {
        final t =
            (math.log(frequencyHz) - math.log(a.frequencyHz)) /
            (math.log(b.frequencyHz) - math.log(a.frequencyHz));
        return _round(a.gainDecibels + t * (b.gainDecibels - a.gainDecibels));
      }
    }
    return 0.0; // unreachable: frequency is within the point range above
  }

  static double _round(double value) => (value * 10).roundToDouble() / 10;
}

/// The presets offered in the equalizer settings, in display order.
///
/// All curves are *subtractive*: the most prominent band sits at 0 dB and the
/// other bands are cut down to it, rather than boosting bands above 0 dB.
/// Boost-style curves push peaks past 0 dBFS on already-loud masters, which
/// makes the device's audio chain (the vendor equalizer implements volume
/// management, and headphone DSPs often limit too) pull the whole signal down
/// to prevent clipping — the preset ends up sounding quieter than flat.
/// Subtractive curves keep the tonal shape without exceeding full scale, so
/// the level stays at the track's natural loudness.
///
/// The shapes are starting points, tuned by ear; adjust the control points
/// freely (just keep the highest point at or below 0 dB).
const kEqualizerPresets = <EqualizerPreset>[
  EqualizerPreset('rock', [
    EqualizerEqPoint(60, 0),
    EqualizerEqPoint(250, -2.5),
    EqualizerEqPoint(750, -4.5),
    EqualizerEqPoint(2500, -2),
    EqualizerEqPoint(8000, -0.5),
    EqualizerEqPoint(16000, -1),
  ]),
  EqualizerPreset('dance', [
    EqualizerEqPoint(60, 0),
    EqualizerEqPoint(200, -3),
    EqualizerEqPoint(600, -5),
    EqualizerEqPoint(2000, -3.5),
    EqualizerEqPoint(6000, -1.5),
    EqualizerEqPoint(16000, -1),
  ]),
  EqualizerPreset('flat', [
    EqualizerEqPoint(60, 0),
    EqualizerEqPoint(16000, 0),
  ]),
  EqualizerPreset('folk', [
    EqualizerEqPoint(60, -1),
    EqualizerEqPoint(250, 0),
    EqualizerEqPoint(900, -0.5),
    EqualizerEqPoint(3000, -1.5),
    EqualizerEqPoint(12000, -2.5),
  ]),
  EqualizerPreset('normal', [
    EqualizerEqPoint(60, 0),
    EqualizerEqPoint(300, -1),
    EqualizerEqPoint(1000, -1.5),
    EqualizerEqPoint(4000, -1),
    EqualizerEqPoint(12000, 0),
  ]),
  EqualizerPreset('pop', [
    EqualizerEqPoint(60, -1),
    EqualizerEqPoint(250, -2),
    EqualizerEqPoint(900, -3),
    EqualizerEqPoint(3000, 0),
    EqualizerEqPoint(9000, -0.5),
    EqualizerEqPoint(16000, -1),
  ]),
  EqualizerPreset('classical', [
    EqualizerEqPoint(60, -1),
    EqualizerEqPoint(250, -2),
    EqualizerEqPoint(1000, -2),
    EqualizerEqPoint(4000, -1.5),
    EqualizerEqPoint(12000, -0.5),
    EqualizerEqPoint(16000, 0),
  ]),
];

/// Evaluates [preset] for the device's [bands], returning one gain (dB) per
/// band, aligned with the band indices.
List<double> evaluateEqualizerPreset(
  EqualizerPreset preset,
  List<EqualizerBandInfo> bands,
) {
  return [
    for (final band in bands) preset.gainAtFrequency(band.centerFrequencyHz),
  ];
}

/// The preset whose curve matches [gains] for the given [bands], or `null`
/// when no preset matches (e.g. the user edited bands manually, or no gains
/// have been configured yet).
///
/// Comparison tolerance accounts for floating-point noise; gains are stored
/// rounded to 0.1 dB by [EqualizerPreset.gainAtFrequency].
EqualizerPreset? findActiveEqualizerPreset(
  List<double> gains,
  List<EqualizerBandInfo> bands, {
  double tolerance = 0.05,
}) {
  if (gains.isEmpty || bands.isEmpty) return null;
  for (final preset in kEqualizerPresets) {
    final expected = evaluateEqualizerPreset(preset, bands);
    if (expected.length != gains.length) continue;
    var matches = true;
    for (var i = 0; i < expected.length; i++) {
      if ((gains[i] - expected[i]).abs() > tolerance) {
        matches = false;
        break;
      }
    }
    if (matches) return preset;
  }
  return null;
}

/// Whether [gains] match the user's saved "Custom" preset gains.
///
/// Used to highlight the Custom chip, mirroring [findActiveEqualizerPreset]
/// for the built-in presets. Returns false when either list is empty (no
/// custom settings saved / no bands configured) or the lengths differ (e.g.
/// the custom settings were saved on a device with a different band count).
bool gainsMatchCustom(
  List<double> gains,
  List<double> savedCustomGains, {
  double tolerance = 0.05,
}) {
  if (gains.isEmpty || savedCustomGains.isEmpty) return false;
  if (gains.length != savedCustomGains.length) return false;
  for (var i = 0; i < gains.length; i++) {
    if ((gains[i] - savedCustomGains[i]).abs() > tolerance) return false;
  }
  return true;
}
