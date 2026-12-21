import 'dart:async';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../config/warning_audio_config.dart';
import 'pilot_api.dart';
import 'voice_session.dart';

// Passing null asks flutter_webrtc for extra audio/video receivers.
// Publish only the send-only transceiver. SFU offers add receivers later.
const _transceiversOnly = <String, dynamic>{};

Future<RTCSessionDescription> voiceOffer(RTCPeerConnection pc) async {
  final offer = await pc.createOffer(_transceiversOnly);
  final lines = offer.sdp?.split(RegExp(r'\r?\n')) ?? const <String>[];
  final media = lines.where((line) => line.startsWith('m='));
  if (media.length != 1 ||
      !media.single.startsWith('m=audio ') ||
      !lines.contains('a=sendonly') ||
      !lines.contains('a=mid:0')) {
    throw const VoiceError('音声経路を確認');
  }
  return offer;
}

class RtcLink implements VoiceLink {
  RtcLink(String uid, String team, this.failed)
      : api = PilotApi(uid, team, failed);
  final void Function() failed;
  final PilotApi api;
  RTCPeerConnection? _pc;
  MediaStream? _stream;
  MediaStreamTrack? _mic;
  bool _closed = false;

  @override
  Future<void> microphone(bool enabled) async {
    if (enabled && _closed) return;
    // One platform call per edge. Helper.setMicrophoneMute also writes
    // track.enabled *after* an await, which could undo a later release.
    await WebRTC.invokeMethod(
            'setMicrophoneMute', {'trackId': _mic!.id, 'mute': !enabled})
        .timeout(const Duration(seconds: 1));
  }

  @override
  Future<void> open() async {
    await api.call({'op': 'preflight'});
    if (_closed) return;
    final pc = await voiceStep(
        '通話準備',
        () => createPeerConnection(
            {'sdpSemantics': 'unified-plan', 'iceServers': []}));
    if (_closed) return pc.dispose();
    _pc = pc;
    voiceAudioActive = true;
    await voiceStep(
        '音声設定',
        () => Helper.setAppleAudioIOMode(AppleAudioIOMode.localAndRemote,
            preferSpeakerOutput: true));
    if (_closed) return;
    MediaStream stream;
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
    if (_closed) {
      for (final track in stream.getTracks()) {
        await track.stop();
      }
      return stream.dispose();
    }
    _stream = stream;
    _mic = stream.getAudioTracks().single;
    _mic!.enabled = false;
    await voiceStep('マイク消音', () => microphone(false));
    if (_closed) return;
    await voiceStep(
        '送信設定',
        () => pc.addTransceiver(
            track: _mic!,
            init: RTCRtpTransceiverInit(
                direction: TransceiverDirection.SendOnly)));
    final offer =
        await voiceStep('音声経路作成', () async => _local(pc, await voiceOffer(pc)));
    if (_closed) return;
    final data = await api.call({'op': 'join', 'sdp': offer});
    if (_closed) return;
    api.key = data['key'] as String;
    await voiceStep(
        '音声応答設定',
        () => pc.setRemoteDescription(
            RTCSessionDescription(opusAnswer(data['sdp']), 'answer')));
    for (int i = 0; i < 100 && !_closed; i++) {
      if (await pc.getConnectionState() ==
          RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        pc.onConnectionState = (state) {
          if (!_closed &&
              (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
                  state ==
                      RTCPeerConnectionState
                          .RTCPeerConnectionStateDisconnected)) {
            failed();
          }
        };
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw const VoiceError('RTC接続時間超過', retry: true);
  }

  Future<String> _local(
      RTCPeerConnection pc, RTCSessionDescription desc) async {
    await pc.setLocalDescription(desc);
    for (int i = 0; i < 60 && !_closed; i++) {
      if (await pc.getIceGatheringState() ==
          RTCIceGatheringState.RTCIceGatheringStateComplete) {
        return (await pc.getLocalDescription())!.sdp!;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw TimeoutException('ICE');
  }

  @override
  Future<Json> poll() async {
    final data = await api.call({'op': 'poll'});
    if (!_closed && data['sdp'] != null) {
      final pc = _pc!;
      await pc
          .setRemoteDescription(RTCSessionDescription(data['sdp'], 'offer'));
      final answer = await _local(pc, await pc.createAnswer(_transceiversOnly));
      if (!_closed) await command({'op': 'answer', 'sdp': answer});
    }
    return data;
  }

  @override
  Future<void> command(Json data) async {
    if (!_closed) await api.call(data);
  }

  @override
  Future<void> close() async {
    _closed = true;
    if (_pc != null) voiceAudioActive = false;
    Future<void> attempt(Future<void> Function() f) async {
      try {
        await f().timeout(const Duration(seconds: 2));
      } catch (_) {
        // Continue releasing remaining resources even if a plugin fails.
      }
    }

    final leave = attempt(api.close);
    if (_mic != null) {
      unawaited(attempt(() => microphone(false)));
      unawaited(attempt(_mic!.stop));
    }
    if (_pc != null) {
      await attempt(_pc!.close);
      await attempt(_pc!.dispose);
    }
    if (_stream != null) await attempt(_stream!.dispose);
    if (_pc != null) {
      await attempt(
          () => Helper.setAppleAudioIOMode(AppleAudioIOMode.remoteOnly));
    }
    await leave;
  }
}

String opusAnswer(String sdp) {
  final id = RegExp(r'a=rtpmap:(\d+) opus/48000', caseSensitive: false)
      .firstMatch(sdp)?[1];
  if (id == null) throw const FormatException('Opus required');
  return sdp.replaceFirstMapped(RegExp('a=fmtp:$id [^\\r\\n]*'), (m) {
    final base = m[0]!
        .replaceAll(RegExp(r';?(usedtx|maxaveragebitrate|stereo)=\d+'), '');
    return '$base;usedtx=1;maxaveragebitrate=32000;stereo=0';
  });
}
