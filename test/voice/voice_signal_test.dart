import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/voice/voice_session.dart';
import 'package:rowing_navigator/voice/voice_signal.dart';

/// Real local WebSocket server standing in for the Worker.
class Server {
  Server(this.http) {
    http.listen((request) async {
      keys.add(request.headers.value('X-Voice-Key'));
      if (refuse != null) {
        request.response.statusCode = refuse!;
        return unawaited(request.response.close());
      }
      final socket = await WebSocketTransformer.upgrade(request);
      sockets.add(socket);
      socket.listen((raw) {
        final data = jsonDecode(raw as String) as Json;
        ops.add(data['op'] as String);
        if (mute) return;
        socket.add(jsonEncode({
          'id': data['id'],
          'status': data['op'] == 'beat' ? beatStatus : 200,
          'lease': lease,
          'key': 'k',
          'sdp': 'v=0',
        }));
      });
    });
  }
  final HttpServer http;
  final keys = <String?>[];
  final ops = <String>[];
  final sockets = <WebSocket>[];
  int? refuse;
  int beatStatus = 200;
  int lease = 3000;
  bool mute = false;
}

void main() {
  late Server server;
  late VoiceSignal signal;
  final online = <bool>[];
  final failures = <VoiceError>[];
  final messages = <Json>[];

  Future<void> until(bool Function() done) async {
    for (int i = 0; i < 400 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue);
  }

  setUp(() async {
    online.clear();
    failures.clear();
    messages.clear();
    server = Server(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    signal = VoiceSignal(
      url: Uri.parse('http://127.0.0.1:${server.http.port}/call'),
      uid: 'u',
      team: 't',
      prove: () async => (auth: 'Bearer a', proof: 'p'),
      onMessage: (data) async => messages.add(data),
      onOnline: online.add,
      onFailed: failures.add,
      beatEvery: const Duration(milliseconds: 100),
      replyLimit: const Duration(milliseconds: 200),
      resumeDelay: const Duration(milliseconds: 50),
    );
  });
  tearDown(() async {
    signal.detach();
    await server.http.close(force: true);
  });

  test('a dropped connection resumes with its key and reports both edges',
      () async {
    await signal.open();
    expect(await signal.join('v=0'), 'v=0');
    await server.sockets.single.close();
    await until(() => online.length == 2);
    expect(online, [false, true]);
    expect(server.keys, [null, 'k']);
    expect(failures, isEmpty);
    server.sockets.last.add('{"op":"room"}');
    await until(() => messages.isNotEmpty);
  });

  test('a silent path is detected and replaced', () async {
    await signal.open();
    await signal.join('v=0');
    server.mute = true;
    await until(() => online.contains(false));
    server.mute = false;
    await until(() => online.last);
    expect(failures, isEmpty);
  });

  test('an unreachable server ends the session when the lease runs out',
      () async {
    server.lease = 600;
    await signal.open();
    await signal.join('v=0');
    server.refuse = 502;
    await server.sockets.single.close();
    await until(() => failures.isNotEmpty);
    expect(failures.single.retry, isTrue);
    expect(server.keys.length, greaterThan(2));
  });

  test('refusals end the session without endless resuming', () async {
    for (final (status, retry) in [(409, true), (503, false), (403, false)]) {
      server.refuse = null;
      failures.clear();
      final other = VoiceSignal(
          url: signal.url,
          uid: 'u',
          team: 't',
          prove: signal.prove,
          onMessage: signal.onMessage,
          onOnline: (_) {},
          onFailed: failures.add,
          resumeDelay: signal.resumeDelay);
      await other.open();
      await other.join('v=0');
      server.refuse = status;
      await server.sockets.last.close();
      await until(() => failures.isNotEmpty);
      expect(failures.single.retry, retry);
      expect(failures.single.status, status);
    }
  });

  test('a backend outage during renewal does not end the session', () async {
    await signal.open();
    await signal.join('v=0');
    server.beatStatus = 502;
    await until(() => server.ops.where((op) => op == 'beat').length >= 2);
    server.beatStatus = 200;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(failures, isEmpty);
    expect(online, isEmpty);
  });

  test('server hang-up codes keep their meaning', () async {
    await signal.open();
    await signal.join('v=0');
    await server.sockets.single.close(4429);
    await until(() => failures.isNotEmpty);
    expect(failures.single.status, 429);
    expect(failures.single.retry, isFalse);
  });

  test('leaving tells the server once and ignores later events', () async {
    await signal.open();
    await signal.join('v=0');
    await signal.close();
    expect(server.ops.where((op) => op == 'leave').length, 1);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(online, isEmpty);
    expect(failures, isEmpty);
    expect(server.keys.length, 1);
  });
}
