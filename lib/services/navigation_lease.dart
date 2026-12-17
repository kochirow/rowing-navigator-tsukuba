import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Owned by navigation, never by an individual stream subscription.
class NavigationLease {
  static const _channel = MethodChannel('rowing/navigation');
  static const _enabled =
      bool.fromEnvironment('NAVIGATION_INDEPENDENT_FGS', defaultValue: true);
  bool get android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool _independent = false;
  bool get independent => _independent;
  Map<String, dynamic> _native = {};
  bool _ready = false;
  int _events = 0,
      _subscriptions = 0,
      _pollSkipped = 0,
      _pollAccepted = 0,
      _streamAccepted = 0;
  Duration _maxGap = Duration.zero;
  String? _lastStatus;
  final _lastPollLog = <String, Duration>{};

  String get _mode => !android
      ? defaultTargetPlatform.name
      : independent
          ? 'independent'
          : 'plugin';
  void recordAccepted(bool poll) {
    final at = clock.elapsed;
    if (at - accepted > _maxGap) _maxGap = at - accepted;
    accepted = at;
    if (poll) {
      _pollAccepted++;
    } else {
      _streamAccepted++;
    }
  }

  Map<String, dynamic> get summary => {
        'gpsMode': _mode,
        if (android && _native.isNotEmpty) 'gpsNative': _native,
        'subscriptions': _subscriptions,
        'streamAccepted': _streamAccepted,
        'pollAccepted': _pollAccepted,
        'pollSkipped': _pollSkipped,
        'maxFixGapMs': (_maxGap > clock.elapsed - accepted
                ? _maxGap
                : clock.elapsed - accepted)
            .inMilliseconds,
        'streamAgeMs': received == null
            ? null
            : (clock.elapsed - received!).inMilliseconds,
      };

  void pollLog(String type, Map<String, dynamic> details) {
    if (type == 'gps_position_poll_skipped') _pollSkipped++;
    final last = _lastPollLog[type];
    if (last != null && clock.elapsed - last < const Duration(minutes: 1)) {
      return;
    }
    _lastPollLog[type] = clock.elapsed;
    log(type, details);
  }

  final unavailable = ValueNotifier(false);
  final clock = Stopwatch();
  Timer? _heartbeat;
  String? _id;
  Duration? _verified;
  Duration accepted = Duration.zero;
  Duration? received;
  bool lastAshore = false;
  bool _allowed = true;
  bool _starting = false;
  final void Function(String, Map<String, dynamic>) _write;
  NavigationLease(this._write);
  void log(String type, Map<String, dynamic> details) {
    if (type == 'navigation_lease' &&
        details['action'] != 'end' &&
        _events++ >= 40) {
      return;
    }
    try {
      _write(type, details);
    } catch (_) {
      // Losing a log entry must not interrupt navigation or lease expiry.
    }
  }

  bool get visible =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  bool get canReconnect {
    if (!android) return true;
    if (!_ready) return false;
    final state = WidgetsBinding.instance.lifecycleState;
    return _id != null &&
        _allowed &&
        (visible ||
            ((state == AppLifecycleState.paused ||
                    state == AppLifecycleState.hidden) &&
                independent &&
                _verified != null &&
                clock.elapsed - _verified! < const Duration(seconds: 25)));
  }

  Future<bool> verify() async {
    if (!android) return true;
    final id = _id;
    await _inspect('verify');
    return id != null && id == _id && canReconnect;
  }

  Future<void> begin(String id, VoidCallback resume) async {
    _heartbeat?.cancel();
    _id = id;
    _verified = received = null;
    _events =
        _subscriptions = _pollSkipped = _pollAccepted = _streamAccepted = 0;
    _lastPollLog.clear();
    _lastStatus = null;
    _maxGap = accepted = Duration.zero;
    _native = {};
    lastAshore = _independent = _ready = unavailable.value = false;
    _allowed = true;
    clock
      ..reset()
      ..start();
    if (!android) {
      log('navigation_lease', {'action': 'begin', ...summary});
      return;
    }
    unawaited(_read('begin', id).then((data) {
      if (id == _id) {
        log('navigation_lease', {'action': 'begin', 'session': id, ...data});
      }
    }));
    String? reason;
    if (!_enabled || !visible) {
      reason = _enabled ? 'not_visible' : 'disabled';
    } else {
      // Bound the entire handshake, including missing native replies.
      final until = clock.elapsed + const Duration(milliseconds: 1200);
      var action = 'start';
      for (var attempt = 0; attempt < 15 && id == _id; attempt++) {
        final left = until - clock.elapsed;
        if (left <= Duration.zero) {
          reason = 'timeout';
          break;
        }
        final data = await _read(action, id, limit: left);
        if (id != _id) return;
        if (data['failure'] != null || data['unknown'] != null) {
          reason = (data['failure'] ?? data['unknown']).toString();
          break;
        }
        if (_confirmed(data)) {
          _independent = true;
          _verified = clock.elapsed;
          break;
        }
        if (data['permission'] == false || data['enabled'] == false) {
          reason = 'location_unavailable';
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 80));
        action = 'snapshot';
      }
      if (!independent) reason ??= 'timeout';
    }
    if (id != _id) return;
    bool? released;
    if (!independent && reason != 'not_visible' && reason != 'disabled') {
      // Invalidate queued Android starts before enabling plugin ownership.
      final response =
          await _read('fallback', id, limit: const Duration(milliseconds: 500));
      if (id != _id) return;
      released = response['unknown'] == null;
    }
    unavailable.value = !independent;
    _ready = true;
    log('navigation_lease', {
      'action': 'selected',
      ..._details,
      'mode': _mode,
      if (reason != null) 'reason': reason,
      if (released != null) 'releaseAcknowledged': released
    });
    _heartbeat = Timer.periodic(const Duration(seconds: 15), (_) async {
      await _inspect(independent ? 'renew' : 'snapshot');
      if (id != _id) return;
      if (independent && visible && _allowed && unavailable.value) {
        await _start(id);
      }
      if (id == _id && canReconnect) resume();
    });
  }

  bool _confirmed(Map<String, dynamic> data) =>
      data['foreground'] == true &&
      data['held'] == true &&
      data['permission'] == true &&
      data['enabled'] == true;

  Future<Map<String, dynamic>> _read(String action, String id,
      {Duration limit = const Duration(seconds: 2)}) async {
    try {
      return await _channel
              .invokeMapMethod<String, dynamic>(action, id)
              .timeout(limit) ??
          {};
    } catch (e) {
      return {
        'unknown': e is PlatformException
            ? (e.code == 'navigation' ? e.message ?? e.code : e.code)
            : e.runtimeType.toString()
      };
    }
  }

  Future<void> _start(String id) async {
    if (_starting || !visible || id != _id) return;
    _starting = true;
    try {
      await _inspect('start');
      for (var n = 0; n < 5 && id == _id && unavailable.value; n++) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (id == _id) await _inspect('snapshot');
      }
    } finally {
      if (id == _id) _starting = false;
    }
  }

  void recovery(String reason, int generation) {
    if (_id == null) return;
    if (reason == 'subscribe') _subscriptions++;
    if (!android) return;
    log('navigation_lease',
        {'action': reason, 'subscription': generation, ..._details});
    unawaited(_inspect('snapshot'));
  }

  Map<String, dynamic> get _details => {
        'session': _id,
        'independent': independent,
        'lifecycle': WidgetsBinding.instance.lifecycleState?.name,
        'acceptedAgeMs': (clock.elapsed - accepted).inMilliseconds,
        if (received != null)
          'streamAgeMs': (clock.elapsed - received!).inMilliseconds,
      };

  Future<void> lifecycle(VoidCallback resume) async {
    final id = _id;
    if (!android || id == null || !_ready) return;
    await _inspect('snapshot');
    if (independent && unavailable.value && visible && _allowed) {
      await _start(id);
    }
    if (id == _id && canReconnect) resume();
  }

  Future<void> _inspect(String action) async {
    final id = _id;
    if (id == null) return;
    final data = await _read(action, id);
    if (id != _id) return;
    _allowed = data['enabled'] != false && data['permission'] != false;
    if (independent) {
      final ok = _confirmed(data);
      _verified = ok ? clock.elapsed : null;
      unavailable.value = !ok;
    } else {
      // Plugin ownership is not visible through the independent service.
      data['foreground'] = data['pluginForeground'];
      data.remove('held');
      if (data['foreground'] == true) {
        unavailable.value = false;
      }
      if (data['foreground'] == false &&
          _subscriptions > 0 &&
          action != 'verify') {
        unavailable.value = true;
      }
    }
    _native = {
      for (final key in [
        'elapsedRealtime',
        'uptime',
        'foreground',
        'held',
        'expired',
        'permission',
        'enabled',
        'unknown'
      ])
        if (data.containsKey(key)) key: data[key]
    };
    final status = [
      data['foreground'],
      data['held'],
      data['permission'],
      data['enabled'],
      data['expired'],
      data['unknown']
    ].join('/');
    if (status != _lastStatus) {
      _lastStatus = status;
      log('navigation_lease', {'action': action, ..._details, ...data});
    }
  }

  void end() {
    final id = _id;
    if (id == null) return;
    _heartbeat?.cancel();
    clock.stop();
    _starting = false;
    _id = null;
    _ready = false;
    log('navigation_lease', {'action': 'end', 'session': id, ...summary});
    if (!android) return;
    unawaited(
        _channel.invokeMethod<void>('stop', id).catchError((Object _) {}));
  }
}
