import "package:flutter/foundation.dart";
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/voice/voice_session.dart';
import 'package:rowing_navigator/voice/rtc_link.dart';
import 'package:rowing_navigator/config/warning_audio_config.dart';
import 'package:audioplayers/audioplayers.dart';

class FakeAudio implements VoiceAudio {
  final gates = <bool>[];
  final tracks = <int>[];
  int closed = 0;
  bool broken = false;
  @override
  Future<void> microphone(bool on, {int track = 0}) async {
    if (broken) throw StateError('native');
    gates.add(on);
    if (on) tracks.add(track);
  }

  @override
  Future<void> close(Future<void> links) async {
    gates.add(false);
    await links;
    closed++;
  }
}

class FakeLink implements VoiceLink {
  FakeLink(this.name, this.events);
  final String name;
  final VoiceEvents events;
  final commands = <Json>[];
  String? replaced;
  bool closed = false, detached = false;
  Completer<void>? pending;
  @override
  String? get key => name;
  void room([Json extra = const {}]) => events.room({
        'people': [
          {'key': 'a', 'name': 'A', 'talk': 1},
          {'key': 'b', 'name': 'B', 'talk': 2}
        ],
        ...extra
      });
  @override
  Future<void> open({String? replaces}) async {
    replaced = replaces;
    await pending?.future;
    room();
  }

  @override
  Future<void> command(Json data) async => commands.add(data);
  @override
  void detach() => detached = true;
  @override
  Future<void> close() async => closed = true;
}

const lost = VoiceError('途切れ', retry: true);

void main() {
  late List<FakeLink> links;
  late FakeAudio audio;
  late VoiceSession s;
  Completer<void>? pending;
  int buzz = 0, calls = 0;
  FakeLink link() => links.last;
  setUp(() {
    buzz = calls = 0;
    pending = null;
    links = [];
    audio = FakeAudio();
    s = VoiceSession((events) {
      links.add(FakeLink('k${links.length}', events)..pending = pending);
      return links.last;
    }, audio, () => buzz++, called: () => calls++);
  });
  tearDown(() => s.dispose());

  testWidgets('retry shows only the safe stage and clears it on leave',
      (tester) async {
    pending = Completer<void>();
    final join = s.join();
    await tester.pump();
    try {
      await voiceStep('App Check認証', () async => throw StateError('private'));
    } catch (e) {
      pending!.completeError(e);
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
    expect(audio.gates, [true]);
    s.visible(false);
    s.down(3);
    s.visible(true);
    expect(audio.gates, [true, false]);
    expect(s.sending, isFalse);
    s.down(4);
    s.up(4);
    expect(audio.gates, [true, false, true, false]);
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
    expect(audio.gates, [true, false]);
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
    link().room({'seq': 1, 'stoppedBy': 'A'});
    expect(s.sending, isTrue);
    link().room({'seq': 3, 'stoppedBy': 'A'});
    expect(s.sending, isFalse);
    expect(s.notice, contains('A'));
    s.down(9);
    expect(s.sending, isFalse);
    s.up(2);
    s.down(10);
    expect(s.sending, isTrue);
    s.leave();
  });

  testWidgets(
      'short outage keeps the link, stops sending and needs a new press',
      (tester) async {
    await s.join();
    s.down(1);
    link().events.online(false);
    expect(audio.gates, [true, false]);
    expect(s.ready, isFalse);
    expect(s.people, hasLength(2));
    link().events.online(true);
    expect(s.ready, isTrue);
    expect(s.sending, isFalse);
    // The release is repeated, because the first one may have been lost.
    expect(link().commands.last, {'op': 'press', 'seq': 3, 'down': false});
    s.down(1);
    expect(s.sending, isFalse);
    s.up(1);
    s.down(2);
    expect(s.sending, isTrue);
    expect(links, hasLength(1));
    expect(link().closed, isFalse);
    s.leave();
  });

  testWidgets('a lost link is replaced before it closes, even while locked',
      (tester) async {
    await s.join();
    s.down(1);
    final old = link();
    s.visible(false);
    pending = Completer<void>();
    old.events.failed(lost);
    expect(old.detached, isTrue);
    await tester.pump();
    await tester.pump(Duration.zero);
    expect(links, hasLength(2));
    expect(link().replaced, 'k0');
    expect(old.closed, isFalse);
    expect(audio.closed, 0);
    pending!.complete();
    await tester.pump();
    expect(s.ready, isTrue);
    expect(old.closed, isTrue);
    old.events.failed(lost);
    old.events.online(false);
    expect(s.ready, isTrue);
    expect(s.sending, isFalse);
    expect(audio.gates, [true, false]);
    s.leave();
  });

  testWidgets('a failed mute cuts the microphone and link without waiting',
      (tester) async {
    await s.join();
    s.down(1);
    audio.broken = true;
    pending = Completer<void>();
    s.up(1);
    await tester.pump();
    // Released before any replacement exists, never kept for a fast recovery.
    expect(links.first.closed, isTrue);
    expect(audio.closed, 1);
    expect(s.sending, isFalse);
    expect(s.ready, isFalse);
    s.down(2);
    expect(s.sending, isFalse);
    audio.broken = false;
    await tester.pump(const Duration(seconds: 1));
    expect(links, hasLength(2));
    expect(link().replaced, isNull);
    pending!.complete();
    await tester.pump();
    expect(s.ready, isTrue);
    expect(s.sending, isFalse);
    s.leave();
  });

  testWidgets('a failed mute during a lost connection also cuts the microphone',
      (tester) async {
    await s.join();
    s.down(1);
    audio.broken = true;
    link().events.failed(lost);
    await tester.pump();
    expect(links.first.closed, isTrue);
    expect(audio.closed, 1);
    s.leave();
  });

  testWidgets('a late mute failure cannot restart a call after leave',
      (tester) async {
    await s.join();
    s.down(1);
    audio.broken = true;
    s.up(1);
    s.leave();
    await tester.pump(const Duration(minutes: 1));
    expect(s.joined, isFalse);
    expect(links, hasLength(1));
    expect(audio.closed, 1);
  });

  testWidgets('keeps retrying a long outage until leave', (tester) async {
    await s.join();
    link().events.failed(lost);
    pending = Completer<void>()..future.ignore();
    pending!.completeError(lost);
    await tester.pump(const Duration(minutes: 5));
    expect(links.length, greaterThan(8));
    expect(s.joined, isTrue);
    expect(links.first.closed, isFalse);
    expect(links.skip(1).every((l) => l.closed), isTrue);
    s.leave();
    await tester.pump();
    expect(links.first.closed, isTrue);
    expect(audio.closed, 1);
    final count = links.length;
    await tester.pump(const Duration(minutes: 5));
    expect(links, hasLength(count));
  });

  testWidgets('the call follows navigation, but not against a manual leave',
      (tester) async {
    s.follow(active: true, boat: '4+');
    await tester.pump();
    expect(s.ready, isTrue);
    expect(s.boat, '4+');
    s.follow(active: true, boat: '8+');
    expect(link().commands.last, {'op': 'boat', 'boat': '8+'});
    s.leave();
    s.follow(active: true, boat: '8+');
    s.visible(false);
    s.visible(true);
    await tester.pump();
    expect(s.joined, isFalse);
    s.follow(active: false, boat: '');
    s.follow(active: true, boat: '4+');
    await tester.pump();
    expect(s.ready, isTrue);
    s.down(1);
    s.follow(active: false, boat: '');
    expect(s.joined, isFalse);
    expect(audio.gates.last, isFalse);
    await tester.pump();
    expect(links.every((l) => l.closed), isTrue);
  });

  testWidgets('a boat chosen while connecting is sent afterwards',
      (tester) async {
    pending = Completer<void>();
    unawaited(s.join());
    await tester.pump();
    s.follow(active: true, boat: '4+');
    expect(link().commands, isEmpty);
    pending!.complete();
    await tester.pump();
    expect(link().commands.single, {'op': 'boat', 'boat': '4+'});
    s.leave();
  });

  testWidgets('a start behind the lock screen joins when the app returns',
      (tester) async {
    s.visible(false);
    s.follow(active: true, boat: '4+');
    await tester.pump();
    expect(links, isEmpty);
    s.visible(true);
    await tester.pump();
    expect(s.ready, isTrue);
    s.leave();
  });

  testWidgets('a phone call stops sending, then listening returns by itself',
      (tester) async {
    await s.join();
    s.down(1);
    s.interrupted();
    expect(s.sending, isFalse);
    s.down(2);
    expect(s.sending, isFalse);
    expect(s.joined, isTrue);
    // The microphone is still refused at first, both during and after.
    pending = Completer<void>()..future.ignore();
    pending!.completeError(const VoiceError('マイク設定を確認'));
    link().events.failed(lost);
    await tester.pump(const Duration(seconds: 2));
    expect(s.joined, isTrue);
    s.interruptionEnded();
    await tester.pump(const Duration(milliseconds: 500));
    expect(s.joined, isTrue);
    pending = null;
    await tester.pump(const Duration(seconds: 5));
    expect(s.ready, isTrue);
    expect(s.sending, isFalse);
    s.down(3);
    expect(s.sending, isTrue);
    s.leave();
  });

  testWidgets('an interruption without an end recovers with the app',
      (tester) async {
    await s.join();
    s.visible(false);
    s.interrupted();
    s.interruptionEnded();
    expect(links, hasLength(1));
    s.visible(true);
    await tester.pump(const Duration(seconds: 1));
    expect(s.ready, isTrue);
    expect(links, hasLength(2));
    expect(links.first.closed, isTrue);
    s.leave();
  });

  Json slot(int slot, String id, {bool armed = true, bool ready = true}) => {
        'slot': slot,
        'id': id,
        'armed': armed,
        'ready': ready,
        'names': ['4+ A']
      };

  testWidgets('an individual talk opens only the track of its button',
      (tester) async {
    await s.join();
    s.choose(s.people.take(1));
    expect(link().commands.last, {
      'op': 'group',
      'to': ['a']
    });
    link().room({
      'slots': [slot(1, 'g', armed: false, ready: false)]
    });
    expect(link().commands.last, {'op': 'arm', 'slot': 1, 'id': 'g'});
    s.down(1, to: s.buttons.single);
    expect(s.sending, isFalse);
    link().room({
      'slots': [slot(1, 'g')]
    });
    // Too soon after the names appeared.
    s.down(1, to: s.buttons.single);
    expect(s.sending, isFalse);
    await tester.pump(const Duration(seconds: 1));
    s.down(1, to: s.buttons.single);
    expect(audio.tracks, [2]);
    expect(link().commands.last,
        {'op': 'press', 'seq': 1, 'down': true, 'slot': 1, 'group': 'g'});
    s.down(2);
    expect(audio.tracks, [2]);
    s.up(1);
    expect(link().commands.last, {'op': 'press', 'seq': 2, 'down': false});
    s.down(3);
    expect(audio.tracks, [2, 0]);
    expect(link().commands.last, {'op': 'press', 'seq': 3, 'down': true});
    s.leave();
    expect(s.buttons, isEmpty);
  });

  testWidgets('a held button is not given to another group', (tester) async {
    await s.join();
    link().room({
      'slots': [slot(0, 'g')]
    });
    await tester.pump(const Duration(seconds: 1));
    final old = s.buttons.single;
    s.down(1, to: old);
    final sent = link().commands.length;
    link().room({
      'slots': [slot(0, 'h', armed: false, ready: false)]
    });
    expect(link().commands, hasLength(sent));
    expect(s.buttons.single.id, 'g');
    s.up(1);
    link().room({
      'slots': [slot(0, 'h', armed: false, ready: false)]
    });
    expect(link().commands.last, {'op': 'arm', 'slot': 0, 'id': 'h'});
    link().room({
      'slots': [slot(0, 'h')]
    });
    await tester.pump(const Duration(seconds: 1));
    // A finger still on the old button must not reach the new group.
    s.down(2, to: old);
    expect(s.sending, isFalse);
    s.leave();
  });

  testWidgets('an individual call is announced once per talk', (tester) async {
    Json talk(int? n) => {
          'people': [
            {'key': 'a', 'name': 'A', 'talk': n, 'direct': n != null}
          ]
        };
    await s.join();
    expect(calls, 0);
    link().room(talk(5));
    link().room(talk(5));
    expect(calls, 1);
    link().room(talk(null));
    link().room(talk(7));
    expect(calls, 2);
    s.leave();
  });

  testWidgets('people are shown with their boat', (tester) async {
    await s.join();
    link().room({
      'people': [
        {'key': 'a', 'name': '後藤', 'boat': '4+', 'talk': null}
      ]
    });
    expect(s.people.single.name, '4+ 後藤');
    s.leave();
  });

  testWidgets('a refusal ends the call and releases audio', (tester) async {
    await s.join();
    link().events.failed(const VoiceError('上限停止・翌期再確認'));
    await tester.pump(const Duration(minutes: 1));
    expect(s.joined, isFalse);
    expect(s.status, '上限停止・翌期再確認');
    expect(audio.closed, 1);
    expect(links, hasLength(1));
  });

  testWidgets('leave during setup ignores late completion', (tester) async {
    pending = Completer();
    final joined = s.join();
    await tester.pump();
    s.leave();
    pending!.complete();
    await joined;
    expect(s.ready, isFalse);
    expect(link().closed, isTrue);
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

  test('Opus parameters are set on every published track', () {
    const line = 'm=audio 9\r\na=rtpmap:111 opus/48000/2\r\na=fmtp:111 x\r\n';
    expect('usedtx=1'.allMatches(opusAnswer(line * 4)), hasLength(4));
  });

  test('warnings keep mixWithOthers and default playback outside calls', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    addTearDown(() => voiceAudioActive = false);
    final before = createWarningAudioContext().iOS;
    expect(before.category, AVAudioSessionCategory.playback);
    expect(before.options, {AVAudioSessionOptions.mixWithOthers});
    voiceAudioActive = true;
    final c = createWarningAudioContext().iOS;
    expect(c.category, AVAudioSessionCategory.playAndRecord);
    // Applied to the whole app before every warning. Without allowBluetooth,
    // the first warning in a call moves all sound from earphones to the speaker.
    expect(c.options, {
      AVAudioSessionOptions.mixWithOthers,
      AVAudioSessionOptions.defaultToSpeaker,
      AVAudioSessionOptions.allowBluetooth,
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    // On Android a call must not change how warnings play at all.
    final during = createWarningAudioContext().android;
    voiceAudioActive = false;
    expect(during, createWarningAudioContext().android);
    expect(during.isSpeakerphoneOn, isFalse);
    expect(during.audioFocus, AndroidAudioFocus.none);
  });
}
