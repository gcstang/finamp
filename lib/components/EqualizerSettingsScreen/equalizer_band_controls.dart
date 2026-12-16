import 'dart:io';

import 'package:finamp/l10n/app_localizations.dart';
import 'package:finamp/services/equalizer_state.dart';
import 'package:finamp/services/finamp_settings_helper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'equalizer_preset_selector.dart';

/// The equalizer settings screen's band area: preset chips above vertical
/// per-band gain sliders, plus the device-state handling (initializing /
/// unsupported / non-Android).
///
/// Band count, center frequencies and the gain range come from the device
/// via [EqualizerState] (they are device-dependent); the gain values
/// themselves come from [FinampSettings.equalizerBandGains], which is the
/// source of truth.
class EqualizerBandControls extends ConsumerWidget {
  const EqualizerBandControls({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!Platform.isAndroid) {
      return EqualizerInfoTile(
        message: AppLocalizations.of(context)!.equalizerNotAvailableOnPlatform,
      );
    }

    final state = ref.watch(equalizerStateProvider);

    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        if (!state.ready) {
          return const EqualizerInfoTile(initializing: true);
        }
        if (!state.supported) {
          return EqualizerInfoTile(
            message: AppLocalizations.of(context)!.equalizerNotSupportedOnDevice,
          );
        }

        return Column(
          children: [
            const EqualizerPresetSelector(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4.0, vertical: 8.0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final band in state.bands)
                    _VerticalEqualizerBandSlider(
                      band: band,
                      minDecibels: state.minDecibels,
                      maxDecibels: state.maxDecibels,
                    ),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.restart_alt),
              title: Text(AppLocalizations.of(context)!.equalizerResetBandsTitle),
              onTap: () {
                FinampSetters.setEqualizerBandGains(
                  List<double>.filled(state.bands.length, 0.0),
                );
                // Flat gains don't represent any chosen preset.
                FinampSetters.setEqualizerActivePresetId('');
              },
            ),
          ],
        );
      },
    );
  }
}

/// A [ListTile]-sized placeholder shown while the equalizer is initializing
/// or when the device doesn't support one.
class EqualizerInfoTile extends StatelessWidget {
  const EqualizerInfoTile({super.key, this.message, this.initializing = false});

  final String? message;
  final bool initializing;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: initializing
          ? const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            )
          : const Icon(Icons.equalizer_rounded),
      title: Text(
        initializing
            ? AppLocalizations.of(context)!.equalizerInitializing
            : (message ?? ""),
      ),
    );
  }
}

/// One band's vertical gain slider: live dB readout on top, the slider in
/// the middle, and the band's frequency label at the bottom (long-press the
/// label to reset this band to 0 dB).
///
/// The vertical slider is a regular horizontal [Slider] inside a
/// [RotatedBox] — gestures and hit-testing rotate with it, and the slider's
/// semantics (including TalkBack's increase/decrease actions) keep working.
///
/// While dragging, the thumb is driven by local state instead of settings:
/// it tracks the finger exactly, settings are written at most every
/// [_liveFeedbackInterval] so the audio audibly follows the drag, and once
/// more when the drag ends. Deriving the thumb from the settings provider on
/// every tick would lag the gesture by the Hive write + rebuild round-trip,
/// which is what made the old slider feel jumpy.
class _VerticalEqualizerBandSlider extends ConsumerStatefulWidget {
  const _VerticalEqualizerBandSlider({
    required this.band,
    required this.minDecibels,
    required this.maxDecibels,
  });

  final EqualizerBandInfo band;
  final double minDecibels;
  final double maxDecibels;

  @override
  ConsumerState<_VerticalEqualizerBandSlider> createState() =>
      _VerticalEqualizerBandSliderState();
}

class _VerticalEqualizerBandSliderState
    extends ConsumerState<_VerticalEqualizerBandSlider> {
  /// How often an in-flight drag writes its value back to settings, so the
  /// equalizer audibly follows the finger without a Hive write per frame.
  static const Duration _liveFeedbackInterval = Duration(milliseconds: 120);

  /// The value being dragged, or null while the slider is idle. While set,
  /// this — not the settings value — drives the thumb and the dB readout.
  double? _dragValue;

  /// Wall-clock time of the last throttled settings write during the current
  /// drag; null forces the next [Slider.onChanged] to write immediately.
  int? _lastFeedbackWriteMs;

  @override
  Widget build(BuildContext context) {
    final savedGains = ref.watch(finampSettingsProvider.equalizerBandGains);
    final gainDecibels = widget.band.index < savedGains.length
        ? savedGains[widget.band.index]
        : 0.0;
    final clampedGain = gainDecibels.clamp(
      widget.minDecibels,
      widget.maxDecibels,
    );
    final displayedGain = _dragValue ?? clampedGain;

    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            "${displayedGain >= 0 ? "+" : ""}${displayedGain.toStringAsFixed(1)} dB",
            style: Theme.of(context).textTheme.labelMedium,
          ),
          SizedBox(
            height: 240,
            width: 48,
            // quarterTurns: -1 puts the slider's minimum at the bottom and
            // its maximum at the top, so "pushing up" boosts the band.
            //
            // The inactive track color is set explicitly: M3's default
            // (surfaceContainerHighest) is only a few RGB steps from
            // Finamp's near-black page background, which makes the track
            // effectively invisible. outlineVariant matches the volume
            // dial's track color for a consistent look across the page.
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                inactiveTrackColor: Theme.of(context).colorScheme.outlineVariant,
              ),
              child: RotatedBox(
                quarterTurns: -1,
                child: Slider(
                  min: widget.minDecibels,
                  max: widget.maxDecibels,
                  value: displayedGain,
                  // 0.1 dB grid: fine enough to feel continuous (a step is
                  // well under a pixel on the 240 px track) yet it keeps
                  // stored values on the same 0.1 dB rounding the presets
                  // use, so preset values no longer sit between snap points
                  // and get knocked off on the first drag.
                  divisions: (widget.maxDecibels - widget.minDecibels) <= 0
                      ? null
                      : ((widget.maxDecibels - widget.minDecibels) * 10)
                            .round()
                            .clamp(1, 1000),
                  label: "${displayedGain.toStringAsFixed(1)} dB",
                  onChanged: _onDragUpdate,
                  onChangeStart: _onDragStart,
                  onChangeEnd: _onDragEnd,
                ),
              ),
            ),
          ),
          GestureDetector(
            onLongPress: () => _commitBandGain(0.0),
            child: Padding(
              padding: const EdgeInsets.only(top: 4.0),
              child: Text(
                formatFrequency(widget.band.centerFrequencyHz),
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _onDragStart(double value) {
    setState(() {
      _dragValue = value;
      // Write the first movement immediately so the audio responds as soon
      // as the drag starts.
      _lastFeedbackWriteMs = null;
    });
  }

  void _onDragUpdate(double value) {
    setState(() => _dragValue = value);
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_lastFeedbackWriteMs == null ||
        now - _lastFeedbackWriteMs! >= _liveFeedbackInterval.inMilliseconds) {
      _lastFeedbackWriteMs = now;
      _commitBandGain(value);
    }
  }

  void _onDragEnd(double value) {
    setState(() => _dragValue = null);
    _commitBandGain(value);
  }

  /// Writes [value] to settings as this band's gain, rounded to the 0.1 dB
  /// grid the presets use. Settings are the source of truth: rebuild the
  /// list from the current settings (padded with 0 dB up to this band's
  /// index) and write it back.
  void _commitBandGain(double value) {
    final gains = List<double>.of(
      FinampSettingsHelper.finampSettings.equalizerBandGains,
    );
    while (gains.length <= widget.band.index) {
      gains.add(0.0);
    }
    gains[widget.band.index] =
        (value.clamp(widget.minDecibels, widget.maxDecibels) * 10)
            .roundToDouble() /
        10;
    FinampSetters.setEqualizerBandGains(gains);
    // A manual edit means no preset represents these gains anymore. The
    // setter always hits Hive, so skip it once the id is already cleared —
    // every throttled drag tick would otherwise double the writes.
    if (FinampSettingsHelper.finampSettings.equalizerActivePresetId != '') {
      FinampSetters.setEqualizerActivePresetId('');
    }
  }
}

/// Formats a band center frequency for display, e.g. `60 Hz`, `910 Hz`,
/// `3.6 kHz`, `14 kHz`.
String formatFrequency(double hertz) {
  if (hertz >= 1000) {
    final kilohertz = hertz / 1000;
    final formatted = kilohertz == kilohertz.roundToDouble()
        ? kilohertz.toStringAsFixed(0)
        : kilohertz.toStringAsFixed(1);
    return "$formatted kHz";
  }
  return "${hertz.round()} Hz";
}
