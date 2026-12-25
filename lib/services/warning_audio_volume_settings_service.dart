import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/warning_audio_config.dart';

/// アプリ内の警告音量(端末内設定)。
///
/// 読み書きに失敗しても既定(100%)へ倒し、航行や警告を止めない。
/// AccountDataDeletionService の SharedPreferences 全消去対象。
class WarningAudioVolumeSettingsService {
  WarningAudioVolumeSettingsService(
      [this._volumeKey = 'warning_audio_app_volume_v1']);

  /// 通話の声の音量も、別の名前で同じ決まりに従って保存する。
  final String _volumeKey;

  Future<double> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = normalizeWarningAudioAppVolume(prefs.getDouble(_volumeKey));
      return saved > 0 ? saved : warningAudioAppVolumeDefault;
    } catch (_) {
      return warningAudioAppVolumeDefault;
    }
  }

  Future<void> save(double volume) async {
    final next = normalizeWarningAudioAppVolume(volume);
    if (next == 0) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_volumeKey, next);
    } catch (_) {
      // 保存できなくても今回の音量は変わっている。次回の起動で
      // 100% へ戻るだけなので、航行を止めてまで知らせる価値はない。
    }
  }
}

/// どの画面で消音しても同じ音量に戻せるよう、航行画面で共有する。
class WarningAudioVolume extends ValueNotifier<double> {
  WarningAudioVolume() : super(warningAudioAppVolumeDefault);

  double? _lastAudible;
  bool _edited = false;

  double get toggled =>
      value == 0 ? (_lastAudible ?? warningAudioAppVolumeDefault) : 0;

  @override
  set value(double input) {
    _edited = true;
    final next = normalizeWarningAudioAppVolume(input);
    if (next > 0) _lastAudible = next;
    super.value = next;
  }

  // 設定の読込中に操作されたら利用者の選択を優先する。
  void initialize(double saved) {
    if (!_edited) {
      value = saved;
    } else if (value == 0 && _lastAudible == null) {
      _lastAudible = saved;
    }
  }
}
