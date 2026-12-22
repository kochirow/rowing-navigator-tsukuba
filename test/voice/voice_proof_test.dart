import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/voice/voice_signal.dart';
import 'package:rowing_navigator/voice/voice_session.dart';

void main() {
  test('requires proof from the SDK', () async {
    expect(await voiceProof(() async => 'sdk'), 'sdk');
    for (final value in [null, '']) {
      await expectLater(
          voiceProof(() async => value), throwsA(isA<VoiceError>()));
    }
  });
  test('only transient Firebase errors retry, without showing SDK details',
      () async {
    for (final code in [
      'invalid-configuration',
      'server-unreachable',
      'code-keychain',
      'unknown'
    ]) {
      await expectLater(
          voiceProof(() async => throw FirebaseException(
              plugin: 'app-check', code: code, message: 'sensitive')),
          throwsA(isA<VoiceError>()
              .having((e) => e.retry, 'retry', code == 'server-unreachable')
              .having(
                  (e) => e.message, 'message', isNot(contains('sensitive')))));
    }
  });
}
