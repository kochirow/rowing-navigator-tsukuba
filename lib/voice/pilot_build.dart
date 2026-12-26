import 'package:flutter/foundation.dart';

const pilotUrl = String.fromEnvironment('VOICE_P1_URL');

bool get voicePilotEnabled => allowsVoicePilot(
      release: kReleaseMode,
      mobile: !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.iOS ||
              defaultTargetPlatform == TargetPlatform.android),
      endpoint: pilotUrl,
    );

bool allowsVoicePilot({
  required bool release,
  required bool mobile,
  required String endpoint,
}) {
  if (release || !mobile) return false;
  final uri = Uri.tryParse(endpoint);
  return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
}
