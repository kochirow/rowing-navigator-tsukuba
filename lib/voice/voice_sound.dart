import 'dart:async';

import 'package:flutter/services.dart';

import '../services/warning_audio_volume_settings_service.dart';

/// 通話の声の音量。警告音と同じく、0%は今回だけで次回は元の音量に戻る。
class VoiceVolume {
  VoiceVolume._();
  static final instance = VoiceVolume._();

  final value = WarningAudioVolume();
  final _settings = WarningAudioVolumeSettingsService('voice_app_volume_v1');
  Future<void>? _loaded;

  Future<void> load() => _loaded ??= _settings.load().then(value.initialize);

  Future<void> set(double next) async {
    value.value = next;
    await Future.wait([VoiceSound.volume(value.value), _settings.save(next)]);
  }
}

/// 端末側の音の加工(音圧・風の低減)。使えなくても通話は続ける。
class VoiceSound {
  static const _channel = MethodChannel('rowing/voice-sound');

  static Future<Object?> _call(String method, [Object? value]) async {
    try {
      return await _channel
          .invokeMethod<Object?>(method, value)
          .timeout(const Duration(seconds: 1));
    } catch (_) {
      return null;
    }
  }

  static Future<void> open() async {
    await VoiceVolume.instance.load();
    await _call('open');
    await volume(VoiceVolume.instance.value.value);
  }

  static Future<void> volume(double value) => _call('volume', value);

  static Future<void> talk(bool on) => _call('talk', on);

  /// 個別に呼ばれたことを知らせる短い合図。
  static Future<void> called() => _call('called');

  static Future<void> close() => _call('close');

  /// 試験中に、加工が実際に動いているかを確かめるための一行。
  static Future<String> summary() async {
    final s = await _call('stats');
    if (s is! Map) return '音の加工: 使えません';
    final time = (s['isolationBlocks'] ?? 0) == 0
        ? ''
        : '平均${(s['isolationAverageMs'] as num).toStringAsFixed(1)}'
            '・最大${(s['isolationWorstMs'] as num).toStringAsFixed(1)}ミリ秒';
    // Android は WebRTC 標準の雑音低減を使う。
    final isolation = s['isolationBuiltIn'] == true
        ? '標準の雑音低減'
        : s['isolationFailed'] == true
            ? '停止(エラー)'
            : s['isolationStopped'] == true
                ? '停止(処理が間に合わない) $time'
                : s['isolationReady'] != true
                    ? '準備中'
                    : time.isEmpty
                        ? '待機中'
                        : time;
    return '音圧の調整 ${s['renderSeconds']}秒・割れ止め '
        '${((s['limitedPermille'] as num) / 10).toStringAsFixed(1)}%\n'
        '風の低減 $isolation';
  }
}
