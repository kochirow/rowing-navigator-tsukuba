import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/voice/pilot_build.dart';

void main() {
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
