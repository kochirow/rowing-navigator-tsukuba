import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/voice/pilot_build.dart';

void main() {
  test('only an opted-in profile pilot can use the launcher proof', () {
    const env = {
      'VOICE_P1_APP_CHECK': 'temporary-proof',
      'FIRAAppCheckDebugToken': 'never-send-this',
    };
    expect(pilotLaunchProof(profilePilot: false, environment: env), isNull);
    expect(pilotLaunchProof(profilePilot: true, environment: env),
        'temporary-proof');
    for (final value in [null, '']) {
      expect(
          pilotLaunchProof(profilePilot: true, environment: {
            'FIRAAppCheckDebugToken': 'never-send-this',
            if (value != null) 'VOICE_P1_APP_CHECK': value,
          }),
          isNull);
    }
  });

  test('only configured non-release iOS builds expose the voice pilot', () {
    const url = 'https://voice.invalid';
    expect(allowsVoicePilot(release: false, ios: true, endpoint: url), isTrue);
    expect(allowsVoicePilot(release: true, ios: true, endpoint: url), isFalse);
    expect(
        allowsVoicePilot(release: false, ios: false, endpoint: url), isFalse);
    for (final endpoint in ['', 'https://', 'http://voice.invalid']) {
      expect(allowsVoicePilot(release: false, ios: true, endpoint: endpoint),
          isFalse);
    }
    expect(useVoiceProfileDebugProvider, isFalse);
  });
}
