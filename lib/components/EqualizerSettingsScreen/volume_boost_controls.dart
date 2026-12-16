import 'dart:io';
import 'dart:math' as math;

import 'package:finamp/l10n/app_localizations.dart';
import 'package:finamp/services/finamp_settings_helper.dart';
import 'package:finamp/utils/volume_boost.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Volume boost dial and quick-level buttons for the equalizer screen.
///
/// The boost rides on the LoudnessEnhancer effect — the same one volume
/// normalization uses — so this is Android-only and only shown while that
/// effect is available (`useAndroidGainEffect`). 100% is unity (0 dB);
/// 60% attenuates; 150% and MAX boost. The boost is applied on top of the
/// per-track normalization gain by `MusicPlayerBackgroundTask`.
class VolumeBoostControls extends ConsumerWidget {
  const VolumeBoostControls({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!Platform.isAndroid ||
        !ref.watch(finampSettingsProvider.useAndroidGainEffect)) {
      return const SizedBox.shrink();
    }

    final boostDb = clampVolumeBoostDecibels(
      ref.watch(finampSettingsProvider.volumeBoostDb),
    );

    // Lift the page background by a fixed overlay so this area always reads
    // as a distinct panel. surfaceContainerHighest is deliberately avoided:
    // in Finamp's dark scheme it sits only a few RGB steps from the surface
    // (and from pure black in the AMOLED theme), so it doesn't read as a
    // separate area.
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final panelColor = Color.alphaBlend(
      isDark
          ? Colors.white.withValues(alpha: 0.10)
          : Colors.black.withValues(alpha: 0.05),
      scheme.surface,
    );

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0),
      padding: const EdgeInsets.symmetric(vertical: 12.0),
      decoration: BoxDecoration(
        color: panelColor,
        borderRadius: BorderRadius.circular(16.0),
      ),
      child: Column(
        children: [
          Text(
            AppLocalizations.of(context)!.volumeBoostTitle,
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 4),
          _VolumeBoostDial(
            decibels: boostDb,
            onChanged: FinampSetters.setVolumeBoostDb,
          ),
          const SizedBox(height: 4),
          _VolumeBoostLevelButtons(
            decibels: boostDb,
            onSelected: FinampSetters.setVolumeBoostDb,
          ),
        ],
      ),
    );
  }
}

/// Rotary-style volume dial: a 270° arc with a gap at the bottom, a knob
/// dot, and the current level shown as a percentage in the middle. Drag
/// horizontally (right = boost) to adjust — horizontal on purpose so it
/// doesn't fight the page's vertical scrolling for drags.
class _VolumeBoostDial extends StatelessWidget {
  const _VolumeBoostDial({required this.decibels, required this.onChanged});

  final double decibels;
  final ValueChanged<double> onChanged;

  static const double _diameter = 190;
  static final double _minDb =
      volumeBoostPercentToDecibels(kVolumeBoostMinPercent);
  static const double _maxDb = kVolumeBoostMaxDecibels;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fraction = ((decibels - _minDb) / (_maxDb - _minDb)).clamp(0.0, 1.0);
    final percent = volumeBoostDecibelsToPercent(decibels);

    return Semantics(
      value: '${percent.round()}%',
      increasedValue: '${(percent + 5).round()}%',
      decreasedValue: '${(percent - 5).round()}%',
      onIncrease: () => onChanged(clampVolumeBoostDecibels(decibels + 0.5)),
      onDecrease: () => onChanged(clampVolumeBoostDecibels(decibels - 0.5)),
      child: GestureDetector(
        // Drag right = boost; ~240px covers the full range. Horizontal drag
        // on purpose: a vertical drag here would fight the screen's vertical
        // scrolling for the gesture arena (unpredictably), and the band
        // sliders below behave the same way.
        onHorizontalDragUpdate: (details) {
          final dbPerPixel = (_maxDb - _minDb) / 240.0;
          // Read the *current* value synchronously from the Hive box, not
          // from the (async-rebuilt) widget property: during a fast drag,
          // several events arrive per rebuild cycle and each must accumulate
          // from the true current level, or most of the movement is lost.
          final currentDb =
              FinampSettingsHelper.finampSettings.volumeBoostDb;
          onChanged(
            clampVolumeBoostDecibels(currentDb + details.delta.dx * dbPerPixel),
          );
        },
        child: SizedBox(
          width: _diameter,
          height: _diameter,
          child: Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(
                size: const Size.square(_diameter),
                painter: _DialPainter(
                  fraction: fraction,
                  trackColor: theme.colorScheme.outlineVariant,
                  activeColor: theme.colorScheme.primary,
                  knobColor: theme.colorScheme.primary,
                ),
              ),
              Text(
                '${percent.round()}%',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DialPainter extends CustomPainter {
  const _DialPainter({
    required this.fraction,
    required this.trackColor,
    required this.activeColor,
    required this.knobColor,
  });

  final double fraction;
  final Color trackColor;
  final Color activeColor;
  final Color knobColor;

  /// 135° start with a 270° sweep — the classic knob layout, gap at the
  /// bottom.
  static const double _startAngle = math.pi * 0.75;
  static const double _sweep = math.pi * 1.5;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 10;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;

    stroke.color = trackColor;
    canvas.drawArc(rect, _startAngle, _sweep, false, stroke);

    if (fraction > 0) {
      stroke.color = activeColor;
      canvas.drawArc(rect, _startAngle, _sweep * fraction, false, stroke);
    }

    final angle = _startAngle + _sweep * fraction;
    final knobCenter = center + Offset(math.cos(angle), math.sin(angle)) * radius;
    canvas.drawCircle(knobCenter, 7, Paint()..color = knobColor);
  }

  @override
  bool shouldRepaint(covariant _DialPainter oldDelegate) =>
      oldDelegate.fraction != fraction ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.activeColor != activeColor ||
      oldDelegate.knobColor != knobColor;
}

/// Quick-level buttons below the dial: 60% / 100% / 150% / MAX. The active
/// segment is derived from the current level, so dragging the dial to a
/// non-quick value deselects everything.
class _VolumeBoostLevelButtons extends StatelessWidget {
  const _VolumeBoostLevelButtons({
    required this.decibels,
    required this.onSelected,
  });

  final double decibels;
  final ValueChanged<double> onSelected;

  @override
  Widget build(BuildContext context) {
    final levels = <String, double>{
      '60%': volumeBoostPercentToDecibels(60),
      '100%': 0.0,
      '150%': volumeBoostPercentToDecibels(150),
      'MAX': kVolumeBoostMaxDecibels,
    };

    String? selectedLabel;
    for (final entry in levels.entries) {
      if ((entry.value - decibels).abs() <= 0.05) {
        selectedLabel = entry.key;
        break;
      }
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24.0),
      child: SegmentedButton<String>(
        segments: [
          for (final label in levels.keys)
            ButtonSegment(value: label, label: Text(label)),
        ],
        selected: selectedLabel == null ? const <String>{} : {selectedLabel},
        // Required: the dial can be dragged to a level that isn't one of the
        // quick levels, and SegmentedButton asserts on an empty selection
        // unless this is set.
        emptySelectionAllowed: true,
        onSelectionChanged: (selection) => onSelected(levels[selection.first]!),
        showSelectedIcon: false,
      ),
    );
  }
}
