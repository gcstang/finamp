import 'dart:math' as math;

/// Maximum volume boost in decibels offered by the equalizer screen's dial.
///
/// +12 dB (~400%) is a proven ceiling for
/// `android.media.audiofx.LoudnessEnhancer` (community volume-boosters cap
/// at +12..+20 dB). The effect compresses peaks that exceed the platform's
/// sample range, so boosting does not hard-clip.
const kVolumeBoostMaxDecibels = 12.0;

/// The dial's lower bound, as a volume percentage (60%).
const kVolumeBoostMinPercent = 60.0;

/// Quick-select levels offered as buttons below the dial, in percent.
/// MAX is handled separately via [kVolumeBoostMaxDecibels].
const kVolumeBoostQuickLevelPercents = <double>[60.0, 100.0, 150.0];

/// Converts a volume percentage (100 = unity, no change) to decibels.
double volumeBoostPercentToDecibels(double percent) =>
    20.0 * (math.log(percent / 100.0) / math.ln10);

/// Converts decibels to a volume percentage (inverse of the above).
double volumeBoostDecibelsToPercent(double decibels) =>
    100.0 * math.pow(10.0, decibels / 20.0);

/// Clamps [decibels] into the dial's supported range (60% .. MAX).
double clampVolumeBoostDecibels(double decibels) => decibels.clamp(
  volumeBoostPercentToDecibels(kVolumeBoostMinPercent),
  kVolumeBoostMaxDecibels,
);
