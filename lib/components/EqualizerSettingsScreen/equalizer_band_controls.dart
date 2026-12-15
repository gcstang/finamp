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
class _VerticalEqualizerBandSlider extends ConsumerWidget {
  const _VerticalEqualizerBandSlider({
    required this.band,
    required this.minDecibels,
    required this.maxDecibels,
  });

  final EqualizerBandInfo band;
  final double minDecibels;
  final double maxDecibels;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final savedGains = ref.watch(finampSettingsProvider.equalizerBandGains);
    final gainDecibels =
        band.index < savedGains.length ? savedGains[band.index] : 0.0;
    final clampedGain = gainDecibels.clamp(minDecibels, maxDecibels);

    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            "${clampedGain >= 0 ? "+" : ""}${clampedGain.toStringAsFixed(1)} dB",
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
                  min: minDecibels,
                  max: maxDecibels,
                  value: clampedGain,
                  divisions: (maxDecibels - minDecibels) <= 0
                      ? null
                      : ((maxDecibels - minDecibels) * 2).round().clamp(1, 200),
                  label: "${clampedGain.toStringAsFixed(1)} dB",
                  onChanged: _setBandGain,
                ),
              ),
            ),
          ),
          GestureDetector(
            onLongPress: () => _setBandGain(0.0),
            child: Padding(
              padding: const EdgeInsets.only(top: 4.0),
              child: Text(
                formatFrequency(band.centerFrequencyHz),
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _setBandGain(double value) {
    // Settings are the source of truth: rebuild the list from the current
    // settings (padded with 0 dB up to this band's index) and write it back.
    final gains = List<double>.of(
      FinampSettingsHelper.finampSettings.equalizerBandGains,
    );
    while (gains.length <= band.index) {
      gains.add(0.0);
    }
    gains[band.index] = value;
    FinampSetters.setEqualizerBandGains(gains);
    // A manual edit means no preset represents these gains anymore.
    FinampSetters.setEqualizerActivePresetId('');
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
