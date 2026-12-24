import 'dart:async';

import 'package:flutter/foundation.dart';

typedef Json = Map<String, dynamic>;
typedef Speaker = ({String key, String name, int? talk});

class VoiceError implements Exception {
  const VoiceError(this.message, {this.retry = false, this.status});
  final bool retry;
  final int? status;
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

typedef VoiceEvents = ({
  void Function(Json) room,
  void Function(bool) online,
  void Function(Object) failed,
});

/// One SFU session with its control channel.
abstract interface class VoiceLink {
  String? get key;
  Future<void> open({String? replaces});
  Future<void> command(Json data);

  /// Stops signaling but keeps the native connection until [close].
  void detach();
  Future<void> close();
}

/// Microphone and audio session. Outlives links, because iOS may refuse to
/// start a microphone again while the screen is locked.
abstract interface class VoiceAudio {
  Future<void> microphone(bool enabled);

  /// Silences the microphone now, then releases audio once [links] are closed.
  Future<void> close(Future<void> links);
}

/// One instance per map. A new link cannot inherit a held pointer.
class VoiceSession extends ChangeNotifier {
  VoiceSession(this.create, this.audio, this.vibrate);
  final VoiceLink Function(VoiceEvents) create;
  final VoiceAudio audio;
  final VoidCallback vibrate;

  // Keeps trying for as long as the user stays in the call.
  static const _delays = [0, 1, 2, 5, 10, 20, 30];

  VoiceLink? _link;

  /// A lost link kept open until its replacement works, so audio never stops.
  VoiceLink? _old;
  Timer? _tick, _retry;
  int? _pointer;
  int _seq = 0;
  int _attempt = 0;
  int _audioUse = 0;
  bool _disposed = false;
  bool _opened = false;
  bool _online = true;
  bool foreground = true;
  bool sending = false;
  int seconds = 0;
  String status = '通話に参加';
  String? notice;
  List<Speaker> people = const [];
  Future<void>? _closing;

  bool get joined => _link != null || _retry != null;
  bool get ready => _link != null && _opened && _online;
  void _update() {
    if (!_disposed) notifyListeners();
  }

  Future<void> join() async {
    if (joined || _disposed || !foreground) return;
    _attempt = 0;
    notice = null;
    await _start();
  }

  Future<void> _start() async {
    _retry = null;
    _opened = false;
    _online = true;
    status = _attempt == 0 ? '接続中' : '再接続中';
    late final VoiceLink link;
    bool current() => link == _link;
    link = create((
      room: (data) => current() ? _room(data) : null,
      online: (value) => current() ? _setOnline(value) : null,
      failed: (error) => _fail(link, error),
    ));
    _link = link;
    _update();
    try {
      await _closing;
      if (!current()) return;
      await link.open(replaces: _old?.key).timeout(const Duration(seconds: 40));
      if (!current()) return;
      unawaited(_quiet(_old?.close()));
      _old = null;
      _opened = true;
      _attempt = 0;
      status = _online ? '全体' : '再接続中';
      if (_online) notice = null;
      _update();
    } catch (e) {
      _fail(link, e);
    }
  }

  void _room(Json data) {
    people = [
      for (final p in data['people'] as List)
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
    _update();
  }

  // Listening continues while signaling or media recovers. Sending does not:
  // a stop order could not reach this phone.
  void _setOnline(bool value) {
    if (_online == value) return;
    _online = value;
    if (!_opened) return;
    if (value) {
      status = '全体';
      notice = null;
      // The release may have been lost with the old connection.
      _command({'op': 'press', 'seq': ++_seq, 'down': false});
    } else {
      status = '再接続中';
      _stop('送信停止・再押下が必要です');
    }
    _update();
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
    // Issue native mute immediately, never queue it behind the network.
    final use = _audioUse;
    audio.microphone(enabled).catchError((Object _) {
      if (use == _audioUse) _cutMicrophone();
    });
    _command({'op': 'press', 'seq': ++_seq, 'down': enabled});
  }

  // The microphone may still be live. Never keep it for a fast recovery:
  // leaving also makes the server close this phone's audio, which works even
  // if the native side no longer responds.
  void _cutMicrophone() {
    _release();
    _retryLater('マイクを準備し直します');
  }

  void stopOther(Speaker p) {
    if (!ready || p.talk == null) return;
    _command({'op': 'stop', 'target': p.key, 'talk': p.talk});
  }

  // The link itself reports a lost connection. A refused command is harmless.
  void _command(Json data) => unawaited(_quiet(_link?.command(data)));

  static Future<void> _quiet(Future<void>? action) async {
    try {
      await action;
    } catch (_) {
      // Reported through VoiceEvents, or already closing.
    }
  }

  void visible(bool active) {
    foreground = active;
    if (!active) {
      _pointer = null;
      _stop('送信停止・再押下が必要です');
    }
  }

  void _fail(VoiceLink link, Object error) {
    if (link != _link) return;
    final known = error is VoiceError ? error : null;
    if (_disposed || (known != null && !known.retry)) {
      return leave(known?.message ?? '切断・再参加');
    }
    _pointer = null;
    _stop(null);
    _link = null;
    link.detach();
    if (_opened) {
      unawaited(_quiet(_old?.close()));
      _old = link;
    } else {
      unawaited(_quiet(link.close()));
    }
    _opened = false;
    _retryLater(known?.message ?? '切断・再接続します');
  }

  void _retryLater(String reason) {
    people = const [];
    status = '再接続待ち';
    notice = reason;
    final delay = _delays[_attempt.clamp(0, _delays.length - 1)];
    _attempt++;
    _retry = Timer(Duration(seconds: delay), _start);
    _update();
  }

  void leave([String label = '通話に参加']) {
    _release();
    status = label;
    people = const [];
    notice = null;
    _update();
  }

  /// Closes every link and the microphone. A later join opens fresh ones.
  void _release() {
    final links = [_link, _old].nonNulls.toList();
    final active = joined;
    _link = _old = null;
    _retry?.cancel();
    _retry = null;
    _tick?.cancel();
    _pointer = null;
    _opened = sending = false;
    if (active) {
      _audioUse++;
      final previous = _closing;
      _closing = _quiet(audio.close(Future.wait([
        if (previous != null) previous,
        for (final link in links) _quiet(link.close()),
      ])));
    }
  }

  @override
  void dispose() {
    _disposed = true;
    leave();
    super.dispose();
  }
}
