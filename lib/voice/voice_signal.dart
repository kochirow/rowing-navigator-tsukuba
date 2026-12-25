import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../services/team_service.dart';
import 'voice_session.dart';

typedef VoiceProof = ({String auth, String proof});

/// Control channel of one audio session. Losing it does not touch the audio:
/// it reconnects with the same key until the server lease runs out.
class VoiceSignal {
  VoiceSignal({
    required this.url,
    required this.uid,
    required this.team,
    required this.prove,
    required this.onMessage,
    required this.onOnline,
    required this.onFailed,
    this.beatEvery = const Duration(seconds: 10),
    this.replyLimit = const Duration(seconds: 5),
    this.resumeDelay = const Duration(seconds: 1),
  });

  final Uri url;
  final String uid, team;
  final Future<VoiceProof> Function() prove;
  final Future<void> Function(Json) onMessage;
  final void Function(bool) onOnline;

  /// The session cannot continue. A [VoiceError.retry] error may be rebuilt.
  final void Function(VoiceError) onFailed;
  final Duration beatEvery, replyLimit, resumeDelay;

  String? key;
  final _clock = Stopwatch()..start();
  final _waiting = <int, Completer<Json>>{};
  WebSocket? _socket;
  Timer? _beat, _lease;
  int _id = 0;
  bool _closed = false;
  bool _online = false;

  /// Checks login, attestation, membership and the trial window.
  Future<void> open() async {
    _attach(await _connect());
    _online = true;
  }

  /// Publishes [sdp] and returns the answer. Renewals start here.
  Future<String> join(String sdp, {String? replaces, String boat = ''}) async {
    final start = _clock.elapsed;
    final data = await call({
      'op': 'join',
      'sdp': sdp,
      'boat': boat,
      if (replaces != null) 'replaces': replaces
    }, limit: const Duration(seconds: 12));
    key = data['key'] as String;
    _extend(start, data['lease'] as int);
    _schedule(beatEvery);
    return data['sdp'] as String;
  }

  Future<Json> call(Json body, {Duration? limit}) async {
    final socket = _socket;
    if (socket == null || _closed) {
      throw const VoiceError('通信の再接続中', retry: true);
    }
    final id = ++_id;
    final reply = Completer<Json>();
    _waiting[id] = reply;
    socket.add(jsonEncode({...body, 'id': id}));
    final Json data;
    try {
      data = await reply.future.timeout(limit ?? replyLimit);
    } on TimeoutException {
      // A silent path, such as after a Wi-Fi to cellular switch.
      _lost(socket);
      throw const VoiceError('通信応答なし', retry: true);
    } finally {
      _waiting.remove(id);
    }
    final status = data['status'] as int;
    if (status != 200) throw voiceStatus(status);
    return data;
  }

  /// Renews the lease now. Also finds out quickly whether the path is dead.
  Future<void> probe() async {
    if (key == null || _socket == null || _closed) return;
    _beat?.cancel();
    final start = _clock.elapsed;
    try {
      final id = await prove();
      final data =
          await call({'op': 'beat', 'auth': id.auth, 'proof': id.proof});
      _extend(start, data['lease'] as int);
      _setOnline(true);
      _schedule(beatEvery);
    } on VoiceError catch (e) {
      if (_closed) return;
      if (!_refused(e)) {
        // An outage or a failed token refresh. The lease limits the wait.
        _schedule(resumeDelay * 3);
      } else {
        _fail(e);
      }
    }
  }

  // Only the server's own answer ends a running session early.
  static bool _refused(VoiceError e) =>
      e.status != null && (!e.retry || e.status == 409);

  void _schedule(Duration after) {
    _beat?.cancel();
    if (!_closed) _beat = Timer(after, probe);
  }

  void _extend(Duration start, int milliseconds) {
    if (_closed) return;
    _lease?.cancel();
    _lease = Timer(
        start + Duration(milliseconds: milliseconds) - _clock.elapsed,
        () => _fail(const VoiceError('通信が途切れました', retry: true)));
  }

  void _setOnline(bool value) {
    if (_online == value || _closed) return;
    _online = value;
    onOnline(value);
  }

  void _fail(VoiceError error) {
    if (_closed) return;
    detach();
    onFailed(error);
  }

  Future<WebSocket> _connect() async {
    final id = await prove();
    final pending = WebSocket.connect(
      url.replace(scheme: url.scheme == 'http' ? 'ws' : 'wss').toString(),
      headers: {
        'Authorization': id.auth,
        'X-Firebase-AppCheck': id.proof,
        'X-Voice-Uid': uid,
        'X-Voice-Team': team,
        if (key != null) 'X-Voice-Key': key!,
      },
    );
    try {
      final socket = await pending.timeout(const Duration(seconds: 9));
      if (!_closed) return socket;
      unawaited(socket.close());
      throw const VoiceError('退出済み');
    } on TimeoutException {
      // Do not leave a late connection attached to this session.
      unawaited(pending.then((s) => s.close(), onError: (Object _) {}));
      throw const VoiceError('サーバー接続', retry: true);
    } on WebSocketException catch (e) {
      throw voiceStatus(e.httpStatusCode ?? 0);
    } on IOException {
      throw const VoiceError('サーバー接続', retry: true);
    }
  }

  void _attach(WebSocket socket) {
    _socket = socket;
    socket.listen((raw) {
      if (socket != _socket || raw is! String) return;
      final data = jsonDecode(raw) as Json;
      final id = data['id'];
      if (id != null) {
        final reply = _waiting[id];
        if (reply != null && !reply.isCompleted) reply.complete(data);
      } else if (data['op'] == 'reset') {
        _fail(const VoiceError('音声をつなぎ直します', retry: true));
      } else {
        unawaited(onMessage(data));
      }
    }, onError: (Object _) => _lost(socket), onDone: () => _lost(socket));
  }

  void _lost(WebSocket socket) {
    if (socket != _socket) return;
    _socket = null;
    _beat?.cancel();
    final code = socket.closeCode ?? 0;
    unawaited(socket.close().catchError((Object _) {}));
    for (final reply in _waiting.values) {
      if (!reply.isCompleted) {
        reply.completeError(const VoiceError('通信が途切れました', retry: true));
      }
    }
    if (_closed) return;
    if (code >= 4400 && code < 4600) return _fail(voiceStatus(code - 4000));
    if (key == null) {
      return _fail(const VoiceError('通信が途切れました', retry: true));
    }
    _setOnline(false);
    unawaited(_resume());
  }

  Future<void> _resume() async {
    for (int i = 0; !_closed && _socket == null; i++) {
      if (i > 0) await Future<void>.delayed(resumeDelay * (i > 5 ? 5 : i));
      if (_closed) return;
      try {
        _attach(await _connect());
        await probe();
        return;
      } on VoiceError catch (e) {
        if (_closed) return;
        if (_refused(e)) return _fail(e);
      }
    }
  }

  /// Stops signaling at once without telling the server.
  void detach() {
    _closed = true;
    _beat?.cancel();
    _lease?.cancel();
    final socket = _socket;
    _socket = null;
    if (socket != null) {
      unawaited(socket.close().catchError((Object _) {}));
    }
  }

  /// Leaves the call, then closes. The server lease covers a lost message.
  Future<void> close() async {
    try {
      if (!_closed && key != null && _socket != null) {
        _beat?.cancel();
        await call({'op': 'leave'}, limit: const Duration(seconds: 2));
      }
    } on VoiceError {
      // Already unreachable.
    } finally {
      detach();
    }
  }
}

VoiceError voiceStatus(int status) => switch (status) {
      401 => const VoiceError('App Check拒否', status: 401),
      403 => const VoiceError('所属・氏名を確認', status: 403),
      429 => const VoiceError('今月の通話上限に達しました', status: 429),
      503 => const VoiceError('通話は停止中です', status: 503),
      _ => VoiceError(status == 0 ? 'サーバー接続' : 'HTTP $status',
          retry: true, status: status),
    };

/// Login and attestation for the member who is active right now.
Future<VoiceProof> proveMember(String uid, String team) async {
  final user = FirebaseAuth.instance.currentUser;
  final member = TeamService.activeMembership;
  if (user == null ||
      user.uid != uid ||
      member?.teamId != team ||
      member?.userId != uid) {
    throw const VoiceError('所属を再確認');
  }
  final token = await voiceStep(
      'ログイン認証', () => user.getIdToken().timeout(const Duration(seconds: 8)));
  if (token == null) throw const VoiceError('ログインを確認');
  final proof = await voiceProof(() => FirebaseAppCheck.instance.getToken());
  return (auth: 'Bearer $token', proof: proof);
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
