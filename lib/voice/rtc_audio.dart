import 'dart:async';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../config/warning_audio_config.dart';
import 'voice_session.dart';
import 'voice_sound.dart';

class RtcAudio implements VoiceAudio {
  MediaStream? _stream;
  MediaStreamTrack? _mic;
  int _use = 0;
  bool _active = false;

  /// Returns the muted microphone. Reuses it when a link is rebuilt.
  Future<MediaStreamTrack> open() async {
    final ready = _mic;
    if (ready != null) return ready;
    final use = ++_use;
    void check() {
      if (use != _use) throw const VoiceError('退出済み');
    }

    _active = voiceAudioActive = true;
    unawaited(VoiceSound.open());
    await voiceStep(
        '音声設定',
        () => Helper.setAppleAudioIOMode(AppleAudioIOMode.localAndRemote,
            preferSpeakerOutput: true));
    check();
    final MediaStream stream;
    try {
      stream = await navigator.mediaDevices.getUserMedia({
        'video': false,
        'audio': {
          'echoCancellation': true,
          'noiseSuppression': true,
          'autoGainControl': true
        }
      });
    } catch (_) {
      throw const VoiceError('マイク設定を確認');
    }
    final mic = stream.getAudioTracks().single;
    mic.enabled = false;
    if (use != _use) {
      await mic.stop();
      await stream.dispose();
    }
    check();
    _stream = stream;
    _mic = mic;
    await voiceStep('マイク消音', () => microphone(false));
    check();
    return mic;
  }

  @override
  Future<void> microphone(bool enabled) async {
    final mic = _mic;
    if (mic == null) return;
    unawaited(VoiceSound.talk(enabled));
    // One platform call per edge. Helper.setMicrophoneMute also writes
    // track.enabled *after* an await, which could undo a later release.
    await WebRTC.invokeMethod(
            'setMicrophoneMute', {'trackId': mic.id, 'mute': !enabled})
        .timeout(const Duration(seconds: 1));
  }

  @override
  Future<void> close(Future<void> links) async {
    _use++;
    voiceAudioActive = false;
    final mic = _mic;
    final stream = _stream;
    if (mic != null) {
      unawaited(attempt(() => microphone(false)));
      unawaited(attempt(mic.stop));
    }
    _mic = null;
    _stream = null;
    await links;
    // Refused before the microphone was needed. Leave the app's audio alone.
    if (!_active) return;
    _active = false;
    unawaited(VoiceSound.close());
    if (stream != null) await attempt(stream.dispose);
    await attempt(
        () => Helper.setAppleAudioIOMode(AppleAudioIOMode.remoteOnly));
  }
}

/// Continue releasing the remaining resources even if a plugin fails.
Future<void> attempt(Future<void> Function() run) async {
  try {
    await run().timeout(const Duration(seconds: 2));
  } catch (_) {
    // Nothing else can be done for this resource.
  }
}
