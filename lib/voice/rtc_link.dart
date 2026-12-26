import 'dart:async';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'pilot_build.dart';
import 'rtc_audio.dart';
import 'voice_recorder.dart';
import 'voice_session.dart';
import 'voice_signal.dart';

// Passing null asks flutter_webrtc for extra audio/video receivers.
// Publish only the send-only transceiver. SFU offers add receivers later.
const _transceiversOnly = <String, dynamic>{};

Future<RTCSessionDescription> voiceOffer(RTCPeerConnection pc) async {
  final offer = await pc.createOffer(_transceiversOnly);
  // The server relies on this order: everyone first, then button 1 to 3.
  final media = (offer.sdp ?? '').split(RegExp('^(?=m=)', multiLine: true));
  bool ok(int i) {
    final lines = media[i + 1].split(RegExp(r'\r?\n'));
    return lines.first.startsWith('m=audio ') &&
        lines.contains('a=sendonly') &&
        lines.contains('a=mid:$i');
  }

  if (media.length != voiceTracks + 1 ||
      !Iterable<int>.generate(voiceTracks).every(ok)) {
    throw const VoiceError('音声経路を確認');
  }
  return offer;
}

class RtcLink implements VoiceLink {
  RtcLink(String uid, String team, this.audio, this.recorder, this.events,
      this.boat) {
    signal = VoiceSignal(
      url: Uri.parse(pilotUrl).resolve('/call'),
      uid: uid,
      team: team,
      prove: () => proveMember(uid, team),
      onMessage: _message,
      onOnline: (value) {
        _signalOk = value;
        _report();
      },
      onFailed: events.failed,
    );
  }
  final RtcAudio audio;
  final VoiceRecorder recorder;

  /// The native name of the connection. Known once a voice arrives.
  final _native = Completer<String>();

  /// Android finds a voice by its track, iOS by its mid.
  final _voices = <String, String>{};
  final VoiceEvents events;
  final String boat;
  late final VoiceSignal signal;
  RTCPeerConnection? _pc;
  Timer? _drop;
  bool _closed = false;
  bool _signalOk = true;
  bool _mediaOk = true;

  @override
  String? get key => signal.key;

  void _report() {
    if (!_closed) events.online(_signalOk && _mediaOk);
  }

  @override
  Future<void> open({String? replaces}) async {
    void check() {
      if (_closed) throw const VoiceError('退出済み');
    }

    await voiceStep('通話準備', prepareRtc);
    await signal.open();
    check();
    final pc = await voiceStep(
        '通話準備',
        () => createPeerConnection(
            {'sdpSemantics': 'unified-plan', 'iceServers': []}));
    if (_closed) await pc.dispose();
    check();
    _pc = pc;
    pc.onTrack = (e) {
      final id = (e.track as dynamic).peerConnectionId;
      if (id is String && !_native.isCompleted) _native.complete(id);
      if ((e.transceiver?.mid, e.track.id) case (final mid?, final track?)) {
        _voices[mid] = track;
      }
    };
    final mics = await audio.open();
    check();
    for (final mic in mics) {
      await voiceStep(
          '送信設定',
          () => pc.addTransceiver(
              track: mic,
              init: RTCRtpTransceiverInit(
                  direction: TransceiverDirection.SendOnly)));
    }
    final offer =
        await voiceStep('音声経路作成', () async => _local(pc, await voiceOffer(pc)));
    check();
    final answer = await signal.join(offer, replaces: replaces, boat: boat);
    check();
    await voiceStep(
        '音声応答設定',
        () => pc.setRemoteDescription(
            RTCSessionDescription(opusAnswer(answer), 'answer')));
    for (int i = 0; i < 100 && !_closed; i++) {
      if (await pc.getConnectionState() ==
          RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        pc.onConnectionState = _state;
        await signal.call({'op': 'ready'});
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    check();
    throw const VoiceError('RTC接続時間超過', retry: true);
  }

  // "Disconnected" often recovers by itself, so wait before rebuilding.
  void _state(RTCPeerConnectionState state) {
    if (_closed) return;
    switch (state) {
      case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
        _drop?.cancel();
        _mediaOk = true;
        _report();
      case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
        _mediaOk = false;
        _report();
        _drop?.cancel();
        _drop = Timer(const Duration(seconds: 8), _lostMedia);
        unawaited(signal.probe());
      case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
        _lostMedia();
      default:
        break;
    }
  }

  void _lostMedia() {
    if (!_closed) events.failed(const VoiceError('音声が途切れました', retry: true));
  }

  Future<void> _message(Json data) async {
    if (_closed) return;
    if (data['op'] == 'room') return events.room(data);
    if (data['op'] != 'offer') return;
    // The server sends the next offer only after this answer is accepted.
    try {
      final pc = _pc!;
      await pc.setRemoteDescription(
          RTCSessionDescription(data['sdp'] as String, 'offer'));
      final answer = await _local(pc, await pc.createAnswer(_transceiversOnly));
      await command({'op': 'answer', 'sdp': answer});
      // Older servers do not say whose voice it is. Then nothing is recorded.
      if (data['tracks'] case final List tracks when tracks.isNotEmpty) {
        unawaited(attempt(() async => recorder.attach(
            await _native.future, tracks.cast<Object?>(), _voices)));
      }
    } catch (_) {
      _lostMedia();
    }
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
  Future<void> command(Json data) async {
    if (!_closed) await signal.call(data);
  }

  @override
  void detach() {
    _closed = true;
    _drop?.cancel();
    signal.detach();
  }

  @override
  Future<void> close() async {
    _closed = true;
    _drop?.cancel();
    final leave = attempt(signal.close);
    if (_native.isCompleted) {
      final id = await _native.future;
      await attempt(() => recorder.detach(id));
    }
    final pc = _pc;
    if (pc != null) {
      await attempt(pc.close);
      await attempt(pc.dispose);
    }
    await leave;
  }
}

String opusAnswer(String sdp) {
  final id = RegExp(r'a=rtpmap:(\d+) opus/48000', caseSensitive: false)
      .firstMatch(sdp)?[1];
  if (id == null) throw const FormatException('Opus required');
  return sdp.replaceAllMapped(RegExp('a=fmtp:$id [^\\r\\n]*'), (m) {
    final base = m[0]!
        .replaceAll(RegExp(r';?(usedtx|maxaveragebitrate|stereo)=\d+'), '');
    return '$base;usedtx=1;maxaveragebitrate=32000;stereo=0';
  });
}
