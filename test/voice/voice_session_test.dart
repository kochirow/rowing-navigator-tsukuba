import "package:flutter/foundation.dart";
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/voice/voice_session.dart';
import 'package:rowing_navigator/voice/rtc_link.dart';
import 'package:rowing_navigator/config/warning_audio_config.dart';
import 'package:audioplayers/audioplayers.dart';

class FakeLink implements VoiceLink {
  final gates = <bool>[];
  final commands = <Json>[];
  final data = <String, dynamic>{
    'people': [
      {'key': 'a', 'name': 'A', 'talk': 1},
      {'key': 'b', 'name': 'B', 'talk': 2}
    ]
  };
  bool closed = false;
  Completer<void>? pending;
  @override
  Future<void> open() async {
    await pending?.future;
  }

  @override
  Future<void> microphone(bool on) async {
    gates.add(on);
  }

  @override
  Future<Json> poll() async => data;
  @override
  Future<void> command(Json data) async {
    commands.add(data);
  }

  @override
  Future<void> close() async {
    closed = true;
    gates.add(false);
  }
}

void main() {
  late FakeLink link;
  late VoiceSession s;
  late void Function() fail;
  int buzz = 0;
  setUp(() {
    buzz = 0;
    link = FakeLink();
    s = VoiceSession((f) {
      fail = f;
      return link;
    }, () => buzz++);
  });
  tearDown(() => s.dispose());

  testWidgets('retry shows only the safe stage and clears it on leave',
      (tester) async {
    link.pending = Completer<void>();
    final join = s.join();
    await tester.pump();
    try {
      await voiceStep('App Check認証', () async => throw StateError('private'));
    } catch (e) {
      link.pending!.completeError(e);
    }
    await join;
    expect(s.status, '再接続待ち');
    expect(s.notice, 'App Check認証');
    s.leave();
    expect(s.notice, isNull);
  });

  testWidgets('first pointer owns transmission, background cancels it',
      (tester) async {
    await s.join();
    expect(s.people.length, 2);
    s.down(1);
    s.down(2);
    s.up(2);
    expect(link.gates, [true]);
    s.visible(false);
    s.down(3);
    s.visible(true);
    expect(link.gates, [true, false]);
    expect(s.sending, isFalse);
    s.down(4);
    s.up(4);
    expect(link.gates, [true, false, true, false]);
    s.leave();
  });

  testWidgets('30, 60, 120 and release before restart', (tester) async {
    await s.join();
    s.down(4);
    await tester.pump(const Duration(seconds: 30));
    expect(s.seconds, 30);
    expect(buzz, 1);
    await tester.pump(const Duration(seconds: 30));
    expect(buzz, 2);
    await tester.pump(const Duration(seconds: 60));
    s.down(8);
    expect(link.gates, [true, false]);
    s.up(4);
    s.down(5);
    expect(s.sending, isTrue);
    s.leave();
  });

  testWidgets('stop applies to one press only', (tester) async {
    await s.join();
    s.down(1);
    s.up(1);
    s.down(2);
    link.data.addAll({'seq': 1, 'stoppedBy': 'A'});
    await tester.pump(const Duration(seconds: 1));
    expect(s.sending, isTrue);
    link.data['seq'] = 3;
    await tester.pump(const Duration(seconds: 1));
    expect(s.sending, isFalse);
    expect(s.notice, contains('A'));
    s.down(9);
    expect(s.sending, isFalse);
    s.up(2);
    s.down(10);
    expect(s.sending, isTrue);
    s.leave();
  });

  testWidgets('old transport cannot reopen mic after reconnect',
      (tester) async {
    await s.join();
    final old = link;
    final stale = fail;
    s.down(1);
    fail();
    expect(old.closed, isTrue);
    link = FakeLink();
    await tester.pump(const Duration(seconds: 5));
    stale();
    expect(s.ready, isTrue);
    expect(link.gates, isEmpty);
    s.leave();
  });

  testWidgets('leave during setup ignores late completion', (tester) async {
    link.pending = Completer();
    final joined = s.join();
    await tester.pump();
    s.leave();
    link.pending!.complete();
    await joined;
    expect(s.ready, isFalse);
    expect(link.closed, isTrue);
    s.leave();
  });

  test('Opus parameters do not alter other payloads', () {
    const sdp =
        'a=rtpmap:111 opus/48000/2\r\na=fmtp:111 minptime=10;useinbandfec=1\r\na=fmtp:112 x\r\n';
    expect(
        opusAnswer(sdp),
        contains(
            'useinbandfec=1;usedtx=1;maxaveragebitrate=32000;stereo=0\r\na=fmtp:112 x'));
  });

  test('warnings keep mixWithOthers and default playback outside calls', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    addTearDown(() => voiceAudioActive = false);
    expect(createWarningAudioContextConfig().buildIOS()!.category,
        AVAudioSessionCategory.playback);
    voiceAudioActive = true;
    final c = createWarningAudioContextConfig().buildIOS()!;
    expect(c.category, AVAudioSessionCategory.playAndRecord);
    expect(c.options, contains(AVAudioSessionOptions.mixWithOthers));
  });
}
