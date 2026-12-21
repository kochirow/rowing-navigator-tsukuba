import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../services/team_service.dart';
import 'pilot_build.dart';
import 'voice_session.dart';

class PilotApi {
  PilotApi(this.uid, this.team, this.failed);
  final String uid, team;
  final void Function() failed;
  final _client = HttpClient();
  final _clock = Stopwatch()..start();
  Duration _until = Duration.zero;
  Timer? _lease;
  String? key;
  bool closed = false;

  Future<Json> call(Json body) => voiceStep(
      '通信応答エラー', () => _request(body).timeout(const Duration(seconds: 9)));

  Future<Json> _request(Json body) async {
    final user = FirebaseAuth.instance.currentUser;
    final member = TeamService.activeMembership;
    if (user == null ||
        user.uid != uid ||
        member?.teamId != team ||
        member?.userId != uid) {
      throw const VoiceError('所属を再確認');
    }
    final token = await voiceStep('ログイン認証', () => user.getIdToken());
    final proof = pilotLaunchProof(
          profilePilot: useVoiceProfileDebugProvider,
          environment: Platform.environment,
        ) ??
        await voiceStep(
            'App Check認証', () => FirebaseAppCheck.instance.getToken());
    if (token == null || proof == null) throw const VoiceError('認証を確認');
    final bytes = utf8
        .encode(jsonEncode({...body, 'uid': uid, 'team': team, 'key': key}));
    final start = _clock.elapsed;
    final request = await voiceStep(
        'サーバー接続', () => _client.postUrl(Uri.parse(pilotUrl).resolve('/call')));
    request.followRedirects = false;
    request.headers.set('Authorization', 'Bearer $token');
    request.headers.set('X-Firebase-AppCheck', proof);
    request.headers.contentType = ContentType.json;
    request.contentLength = bytes.length;
    request.add(bytes);
    final response = await request.close();
    final raw = await utf8.decoder.bind(response).join();
    switch (response.statusCode) {
      case 403:
        throw const VoiceError('所属・氏名・認証を確認');
      case 429:
        throw const VoiceError('上限停止・翌期再確認');
      case 503:
        throw const VoiceError('試験期限・残量を確認');
      case 200:
        break;
      default:
        throw VoiceError('HTTP ${response.statusCode}', retry: true);
    }
    final data = jsonDecode(raw) as Json;
    final until = start + Duration(milliseconds: data['lease'] as int);
    if (!closed && until > _until) {
      _until = until;
      _lease?.cancel();
      _lease = Timer(until - _clock.elapsed, failed);
    }
    return data;
  }

  Future<void> close() async {
    closed = true;
    _lease?.cancel();
    try {
      if (key != null) {
        await call({'op': 'leave'}).timeout(const Duration(seconds: 2));
      }
    } finally {
      _client.close(force: true);
    }
  }
}
