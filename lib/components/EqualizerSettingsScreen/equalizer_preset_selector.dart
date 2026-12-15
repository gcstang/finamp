import 'package:finamp/components/global_snackbar.dart';
import 'package:finamp/l10n/app_localizations.dart';
import 'package:finamp/services/equalizer_state.dart';
import 'package:finamp/services/finamp_settings_helper.dart';
import 'package:finamp/utils/equalizer_presets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Horizontal row of preset chips above the band sliders.
///
/// Built-in presets (Rock, Dance, Flat, ...): tapping a chip computes that
/// preset's curve for the device's bands and writes the gains into the
/// settings, which is the same path the manual sliders use.
///
/// The **Custom** chip sits first in the row and remembers the user's own
/// band settings:
/// - **Long-press** saves the current band gains as the custom preset
///   (`FinampSettings.equalizerCustomGains`), which is stored separately
///   from the live gains — switching presets or editing bands never
///   overwrites it.
/// - **Tap** re-applies the saved custom gains.
///
/// Which chip is highlighted is *persisted user intent*
/// ([FinampSettings.equalizerActivePresetId]), not derived from the gains:
/// a saved Custom can be curve-identical to a built-in preset (e.g. Rock),
/// and only the user's last action tells them apart. The id is set on chip
/// tap / Custom save, and cleared when bands are edited manually or reset
/// (see [EqualizerBandControls]).
class EqualizerPresetSelector extends ConsumerWidget {
  const EqualizerPresetSelector({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(equalizerStateProvider);
    if (!state.ready || !state.supported || state.bands.isEmpty) {
      // Bands aren't known yet (or aren't supported): nothing to evaluate.
      return const SizedBox.shrink();
    }

    final gains = ref.watch(finampSettingsProvider.equalizerBandGains);
    final savedCustomGains = ref.watch(finampSettingsProvider.equalizerCustomGains);
    final activePresetId = ref.watch(finampSettingsProvider.equalizerActivePresetId);

    return SizedBox(
      height: 64,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12.0),
        children: [
          _CustomPresetChip(
            savedCustomGains: savedCustomGains,
            currentGains: gains,
            selected: activePresetId == _customPresetId,
          ),
          for (final preset in kEqualizerPresets)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4.0),
              child: Center(
                child: ChoiceChip(
                  label: Text(presetName(preset.id, AppLocalizations.of(context)!)),
                  selected: activePresetId == preset.id,
                  onSelected: (_) {
                    FinampSetters.setEqualizerBandGains(
                      evaluateEqualizerPreset(preset, state.bands),
                    );
                    FinampSetters.setEqualizerActivePresetId(preset.id);
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Id used for the saved-Custom preset (stored in
  /// [FinampSettings.equalizerActivePresetId] when it is selected).
  static const _customPresetId = 'custom';

  static String presetName(String id, AppLocalizations l10n) => switch (id) {
    'rock' => l10n.equalizerPresetRock,
    'dance' => l10n.equalizerPresetDance,
    'flat' => l10n.equalizerPresetFlat,
    'folk' => l10n.equalizerPresetFolk,
    'normal' => l10n.equalizerPresetNormal,
    'pop' => l10n.equalizerPresetPop,
    'classical' => l10n.equalizerPresetClassical,
    _ => id,
  };
}

class _CustomPresetChip extends ConsumerWidget {
  const _CustomPresetChip({
    required this.savedCustomGains,
    required this.currentGains,
    required this.selected,
  });

  /// The gains saved as the user's custom preset (empty = nothing saved).
  final List<double> savedCustomGains;

  /// The currently applied band gains.
  final List<double> currentGains;

  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4.0),
      child: Center(
        child: GestureDetector(
          // Long-press: save the current band gains as the custom preset.
          onLongPress: () {
            if (currentGains.isEmpty) {
              GlobalSnackbar.message((context) => l10n.equalizerCustomEmptyHint);
              return;
            }
            FinampSetters.setEqualizerCustomGains(List<double>.of(currentGains));
            FinampSetters.setEqualizerActivePresetId('custom');
            GlobalSnackbar.message((context) => l10n.equalizerCustomSaved);
          },
          child: ChoiceChip(
            label: Text(l10n.equalizerPresetCustom),
            selected: selected,
            // Tap: re-apply the saved custom gains.
            onSelected: (_) {
              if (savedCustomGains.isEmpty) {
                GlobalSnackbar.message((context) => l10n.equalizerCustomEmptyHint);
                return;
              }
              FinampSetters.setEqualizerBandGains(List<double>.of(savedCustomGains));
              FinampSetters.setEqualizerActivePresetId('custom');
            },
          ),
        ),
      ),
    );
  }
}
