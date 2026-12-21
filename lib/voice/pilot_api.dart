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
    if (token == null) throw const VoiceError('ログインを確認');
    final proof = await voiceProof(() => FirebaseAppCheck.instance.getToken());
    if (closed && body['op'] != 'leave') throw const VoiceError('退出済み');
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
        if (jsonDecode(raw) case {'stage': 'appCheck'}) {
          throw const VoiceError('App Check拒否');
        }
        throw const VoiceError('所属・氏名を確認');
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
    if (body['op'] == 'preflight') {
      if (data['ready'] != true) throw const VoiceError('受付を確認');
      return data;
    }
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

// Never display raw SDK errors. They can include request details.
Future<String> voiceProof(Future<String?> Function() load) async {
  try {
    final proof = await load().timeout(const Duration(seconds: 8));
    if (proof == null || proof.isEmpty) throw const VoiceError('端末認証なし');
    return proof;
  } on FirebaseException catch (e) {
    throw switch (e.code) {
      'server-unreachable' => const VoiceError('認証通信エラー', retry: true),
      'invalid-configuration' => const VoiceError('端末認証設定'),
      'code-keychain' => const VoiceError('認証の保存エラー'),
      'code-unsupported' => const VoiceError('端末認証非対応'),
      _ => const VoiceError('端末認証失敗'),
    };
  } on TimeoutException {
    throw const VoiceError('認証時間超過', retry: true);
  } on VoiceError {
    rethrow;
  } catch (_) {
    throw const VoiceError('認証初期化失敗');
  }
}
