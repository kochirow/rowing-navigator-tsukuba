import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../config/warning_audio_config.dart';
import 'voice_session.dart';
import 'voice_sound.dart';

/// One for everyone and one per individual button. Separate tracks, so opening
/// one can never be heard on another.
const voiceTracks = 4;

bool get _android => defaultTargetPlatform == TargetPlatform.android;

/// Must run before any other WebRTC call. On Android the voice plays like the
/// warnings do. In a phone's call mode, some models lower other sounds. Echo
/// and noise are then left to WebRTC, as the phone's own handling needs that
/// mode.
Future<void> prepareRtc() async {
  if (!_android) return;
  await WebRTC.initialize(options: {
    'androidUseHardwareAudioProcessing': false,
    'androidAudioConfiguration': AndroidAudioConfiguration(
      androidAudioAttributesUsageType: AndroidAudioAttributesUsageType.media,
      androidAudioAttributesContentType:
          AndroidAudioAttributesContentType.speech,
    ).toMap(),
  });
}

/// Opens or silences one track only. On Android `setMicrophoneMute` ignores the
/// track and acts on the whole phone, so an individual talk would open the
/// track for everyone as well.
@visibleForTesting
(String, Map<String, Object?>) muteCall(String? track, bool mute,
        {required bool android}) =>
    android
        ? ('mediaStreamTrackSetEnable', {'trackId': track, 'enabled': !mute})
        : ('setMicrophoneMute', {'trackId': track, 'mute': mute});

class RtcAudio implements VoiceAudio {
  final _streams = <MediaStream>[];
  List<MediaStreamTrack>? _mics;
  int _use = 0;
  bool _active = false;

  /// Returns the muted tracks. Reuses them when a link is rebuilt.
  Future<List<MediaStreamTrack>> open() async {
    final ready = _mics;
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
    final mics = <MediaStreamTrack>[];
    while (mics.length < voiceTracks) {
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
      _streams.add(stream);
      mics.add(mic);
      await voiceStep('マイク消音', () => _mute(mic, true));
      check();
    }
    return _mics = mics;
  }

  // One platform call per edge. Helper.setMicrophoneMute also writes
  // track.enabled *after* an await, which could undo a later release.
  static Future<void> _mute(MediaStreamTrack mic, bool mute) {
    final (method, arguments) = muteCall(mic.id, mute, android: _android);
    return WebRTC.invokeMethod(method, arguments)
        .timeout(const Duration(seconds: 1));
  }

  @override
  Future<void> microphone(bool enabled, {int track = 0}) async {
    final mics = _mics;
    if (mics == null) return;
    unawaited(VoiceSound.talk(enabled));
    if (enabled) return _mute(mics[track], false);
    await Future.wait([for (final mic in mics) _mute(mic, true)]);
  }

  @override
  Future<void> close(Future<void> links) async {
    _use++;
    voiceAudioActive = false;
    final streams = [..._streams];
    unawaited(attempt(() => microphone(false)));
    for (final stream in streams) {
      unawaited(attempt(stream.getAudioTracks().single.stop));
    }
    _mics = null;
    _streams.clear();
    await links;
    // Refused before the microphone was needed. Leave the app's audio alone.
    if (!_active) return;
    _active = false;
    unawaited(VoiceSound.close());
    for (final stream in streams) {
      await attempt(stream.dispose);
    }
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
