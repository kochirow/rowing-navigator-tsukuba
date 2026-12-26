import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:rowing_navigator/voice/rtc_audio.dart';
import 'package:rowing_navigator/voice/rtc_link.dart';
import 'package:rowing_navigator/voice/voice_session.dart';

String line(int i) =>
    'm=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=mid:$i\r\na=sendonly\r\n';
final audio = 'v=0\r\n${[for (int i = 0; i < 4; i++) line(i)].join()}';
const extra =
    'm=audio 9\r\na=mid:1\r\na=recvonly\r\nm=video 9\r\na=mid:2\r\na=recvonly\r\n';

class OfferPeer implements RTCPeerConnection {
  OfferPeer(this.sdp);
  final String sdp;

  @override
  Future<RTCSessionDescription> createOffer(
      [Map<String, dynamic>? constraints]) async {
    return RTCSessionDescription(
        constraints == null ? audio + extra : sdp, 'offer');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  // Android's setMicrophoneMute acts on the whole phone. Using it for an
  // individual talk would let everyone hear it.
  test('Android opens and silences only the chosen track', () {
    for (final mute in [true, false]) {
      final (method, arguments) = muteCall('mic-2', mute, android: true);
      expect(method, 'mediaStreamTrackSetEnable');
      expect(arguments, {'trackId': 'mic-2', 'enabled': !mute});
    }
    final (method, arguments) = muteCall('mic-2', true, android: false);
    expect(method, 'setMicrophoneMute');
    expect(arguments, {'trackId': 'mic-2', 'mute': true});
  });

  test('publish avoids implicit audio and video receivers', () async {
    final peer = OfferPeer(audio);
    expect((await peer.createOffer()).sdp, contains('m=video'));
    expect((await voiceOffer(peer)).sdp, audio);
  });

  test('reject unexpected media before contacting the worker', () async {
    for (final sdp in [
      audio + extra,
      audio.replaceFirst('sendonly', 'sendrecv'),
      audio.replaceFirst('mid:0', 'mid:1'),
      audio.replaceFirst(line(3), ''),
      audio.replaceFirst('${line(1)}${line(2)}', '${line(2)}${line(1)}'),
      ''
    ]) {
      await expectLater(voiceOffer(OfferPeer(sdp)), throwsA(isA<VoiceError>()));
    }
  });
}
