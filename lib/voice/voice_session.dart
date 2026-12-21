import 'dart:async';

import 'package:flutter/foundation.dart';

typedef Json = Map<String, dynamic>;
typedef Speaker = ({String key, String name, int? talk});

class VoiceError implements Exception {
  const VoiceError(this.message, {this.retry = false});
  final bool retry;
  final String message;
}

// Only display fixed labels. SDK exceptions can include credentials or SDP.
Future<T> voiceStep<T>(String label, Future<T> Function() run) async {
  try {
    return await run();
  } on VoiceError {
    rethrow;
  } catch (_) {
    throw VoiceError(label, retry: true);
  }
}

abstract interface class VoiceLink {
  Future<void> open();
  Future<Json> poll();
  Future<void> command(Json data);
  Future<void> microphone(bool enabled);
  Future<void> close();
}

/// One instance per map. A new transport cannot inherit a held pointer.
class VoiceSession extends ChangeNotifier {
  VoiceSession(this.create, this.vibrate);
  final VoiceLink Function(void Function() failed) create;
  final VoidCallback vibrate;
  VoiceLink? _link;
  Timer? _tick, _poll, _retry;
  int? _pointer;
  int _seq = 0;
  int _attempt = 0;
  bool _disposed = false;
  bool foreground = true;
  bool sending = false;
  bool ready = false;
  int seconds = 0;
  String status = '通話に参加';
  String? notice;
  List<Speaker> people = const [];
  Future<void>? _closing;

  bool get joined => _link != null || _retry != null;
  void _update() {
    if (!_disposed) notifyListeners();
  }

  Future<void> join() async {
    if (joined || _disposed || !foreground) return;
    status = _attempt == 0 ? '接続中' : '再接続中';
    notice = null;
    late final VoiceLink link;
    link = create(() => _fail(link));
    _link = link;
    _update();
    try {
      await _closing;
      if (link != _link) return;
      await link.open().timeout(const Duration(seconds: 40));
      await _refresh(link);
    } catch (e) {
      _fail(link, e);
    }
  }

  Future<void> _refresh(VoiceLink link) async {
    if (link != _link) return;
    try {
      final data = await link.poll();
      if (link != _link) return;
      people = [
        for (final p in data['people'])
          (
            key: p['key'] as String,
            name: p['name'] as String,
            talk: p['talk'] as int?
          )
      ];
      if (sending && people.isEmpty) _stop('相手が退出しました');
      if (sending && data['seq'] == _seq && data['stoppedBy'] != null) {
        _stop('${data['stoppedBy']} が送信を停止');
      }
      if (data['near'] == true) notice = '残量少・別の連絡手段へ';
      ready = true;
      _attempt = 0;
      status = '全体';
      _poll = Timer(const Duration(seconds: 1), () => _refresh(link));
      _update();
    } catch (e) {
      _fail(link, e);
    }
  }

  void down(int pointer) {
    if (_pointer != null || !ready || !foreground || people.isEmpty) return;
    _pointer = pointer;
    sending = true;
    notice = null;
    seconds = 0;
    _gate(true);
    vibrate();
    _tick = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (seconds < 60 && timer.tick >= 60) vibrate();
      seconds = timer.tick;
      if (seconds >= 120) _stop('120秒で停止・離して再押下');
      _update();
    });
    _update();
  }

  void up(int pointer) {
    if (_pointer != pointer) return;
    _pointer = null;
    _stop(null);
  }

  void _stop(String? reason) {
    if (!sending) return;
    sending = false;
    _tick?.cancel();
    notice = reason;
    _gate(false);
    _update();
  }

  void _gate(bool enabled) {
    final link = _link!;
    // Issue native mute immediately, never queue it behind an HTTP request.
    _guard(link, link.microphone(enabled));
    _guard(link, link.command({'op': 'press', 'seq': ++_seq, 'down': enabled}));
  }

  void stopOther(Speaker p) {
    if (!ready || p.talk == null) return;
    final link = _link!;
    _guard(link, link.command({'op': 'stop', 'target': p.key, 'talk': p.talk}));
  }

  Future<void> _guard(VoiceLink link, Future<void> action) async {
    try {
      await action;
    } catch (e) {
      _fail(link, e);
    }
  }

  void visible(bool active) {
    foreground = active;
    if (!active) {
      _pointer = null;
      _stop('送信停止・再押下が必要です');
    }
  }

  void _fail(VoiceLink link, [Object? error]) {
    if (link != _link) return;
    leave(error is VoiceError ? error.message : '切断・再参加');
    if ((error is VoiceError && !error.retry) ||
        !foreground ||
        _disposed ||
        _attempt >= 3) {
      return;
    }
    _attempt++;
    status = '再接続待ち';
    if (error is VoiceError) notice = error.message;
    _retry = Timer(Duration(seconds: 5 * _attempt), () {
      _retry = null;
      if (foreground) {
        join();
      } else {
        status = '切断・再参加';
        _update();
      }
    });
    _update();
  }

  void leave([String label = '通話に参加']) {
    final link = _link;
    _link = null;
    _retry?.cancel();
    _retry = null;
    _poll?.cancel();
    _tick?.cancel();
    _pointer = null;
    ready = sending = false;
    status = label;
    people = const [];
    notice = null;
    if (link != null) {
      _closing = link.close().catchError((Object _) {});
    }
    _update();
  }

  @override
  void dispose() {
    _disposed = true;
    leave();
    super.dispose();
  }
}
