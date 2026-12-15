import 'package:finamp/components/finamp_app_bar_back_button.dart';
import 'package:finamp/l10n/app_localizations.dart';
import 'package:finamp/services/finamp_settings_helper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../components/EqualizerSettingsScreen/equalizer_band_controls.dart';
import '../components/EqualizerSettingsScreen/equalizer_switch.dart';
import '../components/EqualizerSettingsScreen/volume_boost_controls.dart';

/// Equalizer settings (Android only — the equalizer effect itself is only
/// available on Android; see docs/equalizer-research.md).
class EqualizerSettingsScreen extends ConsumerWidget {
  const EqualizerSettingsScreen({super.key});
  static const routeName = "/settings/equalizer";

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(
        title: Text(AppLocalizations.of(context)!.equalizerSettingsTitle),
        leading: FinampAppBarBackButton(),
        actions: [
          FinampSettingsHelper.makeSettingsResetButtonWithDialog(context, () {
            FinampSettingsHelper.resetEqualizerSettings();
          }),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 200.0),
        children: const [
          EqualizerSwitch(),
          EqualizerBandControls(),
          VolumeBoostControls(),
        ],
      ),
    );
  }
}
