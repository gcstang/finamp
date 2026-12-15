import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Static information about a single equalizer band on this device.
///
/// Band count, center frequencies and the supported gain range are
/// device-dependent (they come from `android.media.audiofx.Equalizer`), so
/// the equalizer UI reads them from [EqualizerState] instead of assuming a
/// fixed band layout.
class EqualizerBandInfo {
  /// Zero-based band index. This is also the index used in
  /// `FinampSettings.equalizerBandGains`.
  final int index;

  /// The band's center frequency in hertz (e.g. 60, 230, 910, 3600, 14000).
  final double centerFrequencyHz;

  const EqualizerBandInfo({
    required this.index,
    required this.centerFrequencyHz,
  });
}

/// Bridges device-dependent equalizer state from the audio background task
/// (`MusicPlayerBackgroundTask`) to the settings UI.
///
/// Gain values themselves live in `FinampSettings` (the source of truth);
/// this only carries what the device reports: which bands exist, their
/// center frequencies, the supported gain range, and whether an equalizer
/// engine is available at all.
class EqualizerState extends ChangeNotifier {
  /// Process-wide instance, mutated by the audio background task.
  static final EqualizerState instance = EqualizerState();

  bool _ready = false;
  bool _supported = true;
  List<EqualizerBandInfo> _bands = const [];
  double _minDecibels = 0;
  double _maxDecibels = 0;

  /// Whether the platform's equalizer parameters have been received yet.
  ///
  /// This resolves shortly after startup, when the player's platform is
  /// first activated (queue restore), not at construction time.
  bool get ready => _ready;

  /// False when the device has no equalizer engine (creating the effect
  /// threw natively). The UI should then hide/disable the band controls.
  bool get supported => _supported;

  /// Bands reported by the device, in index order.
  List<EqualizerBandInfo> get bands => _bands;

  /// Minimum gain in decibels supported by the device's equalizer.
  double get minDecibels => _minDecibels;

  /// Maximum gain in decibels supported by the device's equalizer.
  double get maxDecibels => _maxDecibels;

  /// Called by the background task once the platform's equalizer parameters
  /// are known.
  void setParameters({
    required List<EqualizerBandInfo> bands,
    required double minDecibels,
    required double maxDecibels,
  }) {
    _ready = true;
    _supported = true;
    _bands = bands;
    _minDecibels = minDecibels;
    _maxDecibels = maxDecibels;
    notifyListeners();
  }

  /// Called by the background task when the device turned out not to support
  /// an equalizer (effect creation threw).
  void markUnsupported() {
    _ready = true;
    _supported = false;
    _bands = const [];
    notifyListeners();
  }

  /// Restores the initial state. Only for tests.
  @visibleForTesting
  void debugReset() {
    _ready = false;
    _supported = true;
    _bands = const [];
    _minDecibels = 0;
    _maxDecibels = 0;
    notifyListeners();
  }
}

/// Exposes [EqualizerState.instance] to the widget tree.
///
/// A plain [Provider] (not `ChangeNotifierProvider`) on purpose: the
/// instance outlives any provider scope and is mutated from outside the
/// widget tree, so riverpod must not dispose it. Widgets observe it with
/// `ListenableBuilder`/`AnimatedBuilder`.
final equalizerStateProvider = Provider<EqualizerState>((ref) => EqualizerState.instance);
