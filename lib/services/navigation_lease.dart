import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Owned by navigation, never by an individual stream subscription.
class NavigationLease {
  static const _channel = MethodChannel('rowing/navigation');
  static const _trial = bool.fromEnvironment('NAVIGATION_INDEPENDENT_FGS');
  bool get android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool get independent => android && _trial;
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

  void begin(String id, VoidCallback resume) {
    _id = id;
    _verified = received = null;
    accepted = Duration.zero;
    lastAshore = false;
    _allowed = true;
    clock
      ..reset()
      ..start();
    if (!android) return;
    unavailable.value = independent;
    unawaited(_inspect('begin'));
    if (independent && visible) unawaited(_start(id));
    _heartbeat?.cancel();
    _heartbeat = Timer.periodic(const Duration(seconds: 15), (_) async {
      await _inspect('renew');
      if (id != _id) return;
      if (independent && visible && _allowed && unavailable.value) {
        await _start(id);
      }
      if (id == _id && canReconnect) resume();
    });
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
    if (!android || _id == null) return;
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
    if (!android || id == null) return;
    await _inspect('snapshot');
    if (independent && unavailable.value && visible && _allowed) {
      await _start(id);
    }
    if (id == _id && canReconnect) resume();
  }

  Future<void> _inspect(String action) async {
    final id = _id;
    if (id == null) return;
    Map<String, dynamic> data;
    try {
      data = await _channel
              .invokeMapMethod<String, dynamic>(action, id)
              .timeout(const Duration(seconds: 2)) ??
          {};
    } catch (e) {
      data = {
        'unknown': e is PlatformException ? e.message : e.runtimeType.toString()
      };
    }
    if (id != _id) return;
    _allowed = data['enabled'] != false && data['permission'] != false;
    if (independent) {
      final ok = data['foreground'] == true && data['held'] == true;
      _verified = ok ? clock.elapsed : null;
      unavailable.value = !ok;
    } else {
      // Plugin ownership is not visible through the independent service.
      data['foreground'] = data['pluginForeground'];
      data.remove('held');
    }
    log('navigation_lease', {'action': action, ..._details, ...data});
  }

  void end() {
    final id = _id;
    if (id == null) return;
    _heartbeat?.cancel();
    clock.stop();
    _starting = false;
    _id = null;
    if (!android) return;
    log('navigation_lease', {'action': 'end', 'session': id});
    unawaited(
        _channel.invokeMethod<void>('stop', id).catchError((Object _) {}));
  }
}
