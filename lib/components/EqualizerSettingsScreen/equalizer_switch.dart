import 'package:finamp/l10n/app_localizations.dart';
import 'package:finamp/services/finamp_settings_helper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class EqualizerSwitch extends ConsumerWidget {
  const EqualizerSwitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SwitchListTile.adaptive(
      title: Text(AppLocalizations.of(context)!.equalizerSwitchTitle),
      subtitle: Text(AppLocalizations.of(context)!.equalizerSwitchSubtitle),
      value: ref.watch(finampSettingsProvider.equalizerEnabled),
      onChanged: FinampSetters.setEqualizerEnabled,
    );
  }
}
