import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../../config/warning_audio_config.dart';
import '../../../services/warning_audio_volume_settings_service.dart';
import '../../../theme/app_theme.dart';

/// 警告音の音量(アプリ内)のスライダー。実際の音量は端末の音量との掛け算になる。
///
/// 範囲と下限の理由は `warningAudioAppVolumeMin` を参照。
class WarningAudioVolumeControl extends HookWidget {
  const WarningAudioVolumeControl({
    super.key,
    required this.volume,
    required this.onChanged,
    this.name = '警告音',
  });

  final WarningAudioVolume volume;
  final Future<void> Function(double volume) onChanged;

  /// 読み上げに使う対象の名前。
  final String name;

  @override
  Widget build(BuildContext context) {
    final current = useValueListenable(volume);
    final percent = (current * 100).round();
    final divisions = ((warningAudioAppVolumeMax - warningAudioAppVolumeMin) /
            warningAudioAppVolumeStep)
        .round();
    return Row(
      children: [
        IconButton(
          tooltip: current == 0 ? '消音を解除' : '$nameを消音',
          icon: Icon(current == 0 ? Icons.volume_off : Icons.volume_up),
          color: current == 0 ? context.colors.warning : context.colors.primary,
          onPressed: () => onChanged(volume.toggled),
        ),
        Expanded(
          child: Slider(
            value: current,
            min: warningAudioAppVolumeMin,
            max: warningAudioAppVolumeMax,
            divisions: divisions,
            label: '$percent%',
            semanticFormatterCallback: (value) =>
                '$nameの音量 ${(value * 100).round()}%',
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 68,
          child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                '$percent%',
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: context.colors.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              )),
        ),
      ],
    );
  }
}
