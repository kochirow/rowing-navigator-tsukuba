import 'dart:io' show Platform;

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

// Only a local Xcode launch supplies the debug provider's token.
// Ordinary Profile launches and distribution builds keep App Attest.
bool get useVoiceProfileDebugProvider =>
    kProfileMode &&
    voicePilotEnabled &&
    (Platform.environment['FIRAAppCheckDebugToken']?.isNotEmpty ?? false);

// The local launcher exchanges the debug credential with Firebase on the Mac.
// Only the pilot Worker receives this short-lived proof and verifies its JWT.
String? pilotLaunchProof({
  required bool profilePilot,
  required Map<String, String> environment,
}) {
  if (!profilePilot) return null;
  final proof = environment['VOICE_P1_APP_CHECK'];
  return proof == null || proof.isEmpty ? null : proof;
}
