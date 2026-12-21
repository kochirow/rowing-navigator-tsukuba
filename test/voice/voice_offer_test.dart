import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:rowing_navigator/voice/rtc_link.dart';
import 'package:rowing_navigator/voice/voice_session.dart';

const audio =
    'v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=mid:0\r\na=sendonly\r\n';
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
      ''
    ]) {
      await expectLater(voiceOffer(OfferPeer(sdp)), throwsA(isA<VoiceError>()));
    }
  });
}
