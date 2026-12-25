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

  /// A phone call or Siri holds the audio.
  bool _interrupted = false;

  /// iOS may refuse the microphone for a moment after an interruption.
  bool _recovering = false;

  /// Navigating or watching. The call follows it.
  bool _active = false;
  bool _wanted = false;

  /// Shown to the others before the name, such as 4+.
  String boat = '';
  bool foreground = true;
  bool sending = false;
  int seconds = 0;
  String status = '通話に参加';
  String? notice;
  List<Speaker> people = const [];
  Future<void>? _closing;

  bool get joined => _link != null || _retry != null;
  bool get ready => _link != null && _opened && _online && !_interrupted;
  void _update() {
    if (!_disposed) notifyListeners();
  }

  Future<void> join() async {
    if (joined || _disposed || !foreground) return;
    _attempt = 0;
    notice = null;
    await _start();
  }

  /// Joins when navigation or watching starts and leaves when it ends. Someone
  /// who left by hand stays out until the next start.
  void follow({required bool active, required String boat}) {
    if (boat != this.boat) {
      this.boat = boat;
      if (_opened) _command({'op': 'boat', 'boat': boat});
    }
    if (active == _active) return;
    _active = active;
    if (!active) {
      _wanted = false;
      leave();
    } else if (foreground) {
      unawaited(join());
    } else {
      _wanted = true;
    }
  }

  void interrupted() {
    if (!joined) return;
    _interrupted = true;
    _pointer = null;
    _stop(null);
    status = notice = '着信などで中断中';
    _update();
  }

  /// Listening returns by itself. Sending needs a new press.
  void interruptionEnded() {
    // While locked, iOS may refuse a new microphone. WebRTC resumes the old
    // audio by itself, and [visible] rebuilds it later.
    if (!_interrupted || !foreground) return;
    _interrupted = false;
    if (!joined) return;
    _release();
    _attempt = 0;
    _recovering = true;
    _retryLater('音声をつなぎ直します');
  }

  Future<void> _start() async {
    _retry = null;
    _opened = false;
    _online = true;
    status = _attempt == 0 ? '接続中' : '再接続中';
    late final VoiceLink link;
    final joinedAs = boat;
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
      _recovering = false;
      _attempt = 0;
      status = _online ? '全体' : '再接続中';
      if (_online) notice = null;
      if (boat != joinedAs) _command({'op': 'boat', 'boat': boat});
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
          name: [p['boat'], p['name']]
              .where((s) => s != null && s != '')
              .join(' '),
          talk: p['talk'] as int?
        )
    ];
    if (sending && people.isEmpty) _stop('相手が退出しました');
    if (sending && data['seq'] == _seq && data['stoppedBy'] != null) {
      _stop('${data['stoppedBy']} が送信を停止');
    }
    if (data['near'] == true) notice = '今月の通話は残りわずか';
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
      return;
    }
    interruptionEnded();
    if (_wanted) {
      _wanted = false;
      unawaited(join());
    }
  }

  void _fail(VoiceLink link, Object error) {
    if (link != _link) return;
    final known = error is VoiceError ? error : null;
    final held =
        (_interrupted || _recovering) && known?.status == null && _attempt < 8;
    if (_disposed || (known != null && !known.retry && !held)) {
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
    _interrupted = _recovering = false;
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
