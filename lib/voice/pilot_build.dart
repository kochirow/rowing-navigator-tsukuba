import 'package:flutter/foundation.dart';

const pilotUrl = String.fromEnvironment('VOICE_P1_URL');

bool get voicePilotEnabled => allowsVoicePilot(
      release: kReleaseMode,
      ios: !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS,
      endpoint: pilotUrl,
    );

bool allowsVoicePilot({
  required bool release,
  required bool ios,
  required String endpoint,
}) {
  if (release || !ios) return false;
  final uri = Uri.tryParse(endpoint);
  return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
}
