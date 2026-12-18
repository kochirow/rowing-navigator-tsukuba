import 'dart:async';
import 'dart:math' as math;
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../config/alert_presentation_config.dart';
import '../models/alert_candidate.dart';
import '../models/safety_snapshot.dart';
import '../models/static_obstacle_model.dart';
import '../utils/geo_proximity.dart';

/// Relative to the long axis of the calibrated bridge rectangle.
/// Two observations are needed both for crossing and for a return leg.
class BridgePass {
  int starts = 0;
  DateTime? last;
  bool closed = false;
  double? _initial, _previous, _furthest, _nearest;
  int _opposite = 0, _returning = 0, _away = 0;
  bool _crossed = false;

  bool observe(LatLng p, List<LatLng> polygon, double speed) {
    if (polygon.length < 3) return false;
    final distance = minDistanceToPolygonMeters(p, polygon);
    if (!distance.isFinite) return false;
    _nearest = math.min(_nearest ?? distance, distance);
    final away = distance > 30 && distance > _nearest! + 12;
    _away = away ? _away + 1 : 0;
    if (_away >= 4) return true;
    // Map editors can rotate/reverse the ring or duplicate the closing point.
    final n = polygon.length - (polygon.first == polygon.last ? 1 : 0);
    if (n < 3) return false;
    final lat = polygon.take(n).fold<double>(0, (s, q) => s + q.latitude) / n;
    final lng = polygon.take(n).fold<double>(0, (s, q) => s + q.longitude) / n;
    final scale = 111320 * math.cos(lat * math.pi / 180);
    double x = 0, y = 0, longestSquared = 0;
    for (var i = 0; i < n; i++) {
      final a = polygon[i], b = polygon[(i + 1) % n];
      final dx = (b.longitude - a.longitude) * scale;
      final dy = (b.latitude - a.latitude) * 111320;
      final squared = dx * dx + dy * dy;
      if (squared > longestSquared) {
        longestSquared = squared;
        // Keep the sign stable even if opposite long edges tie.
        final sign = dx < 0 || (dx == 0 && dy < 0) ? -1 : 1;
        x = dx * sign;
        y = dy * sign;
      }
    }
    final length = math.sqrt(longestSquared);
    if (length < 2 || !length.isFinite) return false;
    final side =
        (x * (p.latitude - lat) * 111320 - y * (p.longitude - lng) * scale) /
            length;
    if (!side.isFinite) return false;
    if (side.abs() > 2) _initial ??= side.sign;
    if (_initial == null) return false;
    final along = side * _initial!;
    _opposite = along < -3 ? _opposite + 1 : 0;
    if (_opposite >= 2) {
      _crossed = true;
      closed = true;
    }
    if (_crossed) {
      _furthest = math.min(_furthest ?? 0, along);
      final returning = _furthest! < -12 &&
          along < 0 &&
          along - _furthest! >= 5 &&
          along > (_previous ?? along) &&
          speed >= 1.66;
      _returning = returning ? _returning + 1 : 0;
    }
    _previous = along;
    return _returning >= 2;
  }
}

class _Episode {
  DateTime? last;
  int count = 0;
  bool continuous = false;
  bool departing = false;
  DateTime? sample;
  double? distance;
}

/// State belongs to a single SafetyOrchestrator. Selection never spends a
/// repeat. Only the player's matching resume acknowledgement calls started.
class NavigationAudio {
  AlertPresentationConfig config = defaultAlertPresentationConfig;
  Timer? _timer;
  DateTime? _evaluated;
  AudioDirective? Function(DateTime)? _repeat;
  void Function(AudioDirective)? present;
  DateTime Function()? clock;

  void cancel() {
    _timer?.cancel();
    _repeat = null;
    _clear();
  }

  void _arm() {
    _timer?.cancel();
    final deadline = _due;
    final time = clock;
    if (deadline == null ||
        time == null ||
        present == null ||
        _repeat == null) {
      return;
    }
    final delay = deadline.difference(time());
    _timer = Timer(delay.isNegative ? Duration.zero : delay, () {
      final now = time();
      if (_evaluated == null ||
          now.difference(_evaluated!) > const Duration(milliseconds: 1250)) {
        return;
      }
      if (_playing(now)) {
        _due = now.add(const Duration(milliseconds: 100));
        _arm();
        return;
      }
      final evaluation = _evaluated;
      final next = _repeat?.call(now);
      _evaluated = evaluation; // A timer is not new position evidence.
      if (next != null) present?.call(next);
    });
  }

  final _passes = <String, BridgePass>{};
  final _episodes = <String, _Episode>{};
  final _shapes = <String, List<LatLng>>{};
  List<StaticObstacle>? _map;
  DateTime? _lastPosition;
  final _held = <String>{};
  final _moving = <String, bool>{};
  int _serial = 0;
  String? _currentKey;
  AudioDirective? _current;
  void Function(DateTime)? _commit;
  DateTime? _playingSince;
  Duration? _period;
  DateTime? _due;
  void Function(String, Map<String, dynamic>)? log;
  void _record(String name, Map<String, dynamic> details) {
    try {
      log?.call(name, details);
    } catch (_) {
      // The player must still receive the winning request if the log is full.
    }
  }

  AudioDirective? get current => _current;
  DateTime? get due => _due;

  void updateMap(List<StaticObstacle> obstacles) {
    if (identical(_map, obstacles)) return;
    _map = obstacles;
    _shapes.clear();
    for (final o in obstacles) {
      if (o.kind == StaticObstacleKind.bridge && o.isWarningEnabled) {
        _shapes.putIfAbsent(o.alertAggregationKey, () => o.points);
      }
    }
  }

  void observe(LatLng? point, DateTime? fix, double speed) {
    if (point == null || fix == null || fix == _lastPosition) return;
    _lastPosition = fix;
    _passes.removeWhere((id, pass) {
      final shape = _shapes[id];
      return shape != null && pass.observe(point, shape, speed);
    });
  }

  String? _reason(AlertCandidate c, String key) => c.reasonCodes
      .where((v) => v.startsWith(key))
      .firstOrNull
      ?.substring(key.length);
  String _identity(AlertCandidate c) =>
      c.category == 'bridgePier' ? _reason(c, 'PIER:') ?? c.alertId : c.alertId;
  String _key(AlertCandidate c) => '${_identity(c)}/${c.audioEventId}';
  _Episode _episode(AlertCandidate c) =>
      _episodes.putIfAbsent(_key(c), _Episode.new);
  BridgePass _pass(String id) => _passes.putIfAbsent(id, BridgePass.new);
  bool _playing(DateTime now) =>
      _playingSince != null &&
      now.difference(_playingSince!) < const Duration(seconds: 4);

  void prepare(Iterable<AlertCandidate> candidates, DateTime? fix,
      {Map<String, double?> pierDistances = const {}}) {
    final ids = <String>{};
    for (final c in candidates) {
      if (c.audioAsset == null) continue;
      final key = _key(c);
      ids.add(key);
      if (c.category != 'bridgePier') continue;
      final e = _episode(c);
      final d = pierDistances.containsKey(c.alertId)
          ? pierDistances[c.alertId]
          : c.distanceMeters;
      if (fix == null || d == null || !d.isFinite) {
        e.departing = false;
        e.sample = null;
        continue;
      }
      if (fix == e.sample) continue;
      final seconds = e.sample == null
          ? 0.0
          : fix.difference(e.sample!).inMicroseconds / 1e6;
      final change = d - (e.distance ?? d);
      e.departing =
          seconds > 0 && seconds <= 3 && change / seconds > 0.4 + 1e-9;
      if (_moving[key] == true && change < 0) {
        e.last = null;
      }
      if (e.departing || change < 0) _moving[key] = e.departing;
      e.sample = fix;
      e.distance = d;
    }
    if (_episodes.length > 256) {
      _episodes.removeWhere((k, _) => !ids.contains(k));
      _held.retainAll(ids);
      _moving.removeWhere((k, _) => !ids.contains(k));
    }
  }

  bool waitingBridge(AlertCandidate c, DateTime at) {
    if (c.category != 'bridge' ||
        _held.contains(_key(c)) ||
        (c.actionDeadline == null && !c.currentOverlap)) {
      return false;
    }
    final pass = _passes[c.targetId ?? c.alertId];
    return pass != null &&
        !pass.closed &&
        pass.starts < 3 &&
        pass.last != null &&
        at.difference(pass.last!) < const Duration(seconds: 2);
  }

  bool eligible(AlertCandidate c, DateTime now,
      {required bool fresh, required bool present, required bool muted}) {
    final k = _key(c);
    final e = _episode(c);
    final active = _currentKey == k && _playing(now);
    if (muted &&
        (c.behavior != AlertBehavior.continuousAction ||
            c.category == 'bridge')) {
      _held.add(k);
    }
    if (_held.contains(k) &&
        (c.behavior != AlertBehavior.continuousAction ||
            c.category == 'bridge')) {
      return false;
    }
    if (c.category == 'curve' || c.category == 'bridge') {
      if (!fresh || !present) return false;
      if (c.category == 'bridge' &&
          c.actionDeadline == null &&
          !c.currentOverlap) {
        return false;
      }
      if (c.category == 'curve') {
        return active ||
            (e.count < config.curveMaxStarts &&
                (e.last == null ||
                    now.difference(e.last!) >= config.curveRepeatInterval));
      }
      final pass = _pass(c.targetId ?? c.alertId);
      return !pass.closed &&
          (active ||
              (pass.starts < 3 &&
                  (pass.last == null ||
                      now.difference(pass.last!) >=
                          const Duration(seconds: 2))));
    }
    if (c.behavior != AlertBehavior.continuousAction) {
      return active || (!e.continuous && e.count == 0);
    }
    return true;
  }

  // A repeated bridge message may not delay the first matching pier.
  // Do not close the pass here: selection may fail before playback.
  void prioritizePier(List<AlertCandidate> candidates) {
    final parents = <String>{
      for (final c in candidates)
        if (c.category == 'bridgePier' && !_episode(c).continuous)
          if (_reason(c, 'PARENT:') case final String parent) parent
    };
    if (parents.isEmpty) return;
    candidates.removeWhere((c) =>
        c.category == 'bridge' &&
        parents.contains(c.targetId) &&
        (_passes[c.targetId]?.starts ?? 0) > 0);
  }

  String? _decision;
  void decision(Iterable<AlertCandidate> all, AlertCandidate? winner) {
    if (log == null) return;
    final omitted = [
      for (final c in all)
        if (c.alertId != winner?.alertId) c.alertId
    ];
    final key = '${winner?.alertId}/$omitted';
    if (_decision == key) return;
    _decision = key;
    if (omitted.isNotEmpty) {
      _record('navigation_audio', {
        'decision': 'omitted',
        'targets': omitted,
        'winner': winner?.alertId,
        'reason':
            winner == null ? 'interval_or_limit' : 'competition_or_interval'
      });
    }
  }

  bool _lost = false;
  DateTime? _lossStart;
  int _outage = 0;

  AudioDirective? select(AlertCandidate? c, DateTime now,
      {required double? stoppingSeconds,
      required String session,
      Duration? gpsAge,
      bool gpsUsable = true,
      bool quiet = false,
      bool muted = false}) {
    _timer?.cancel();
    _repeat = null;
    _due = null;
    _evaluated = now;
    final recovered = gpsUsable && _lost && _lossStart != null;
    if (gpsUsable) {
      _lost = false;
      _lossStart = null;
    } else if (!_lost) {
      _outage++;
      _lost = true;
    }
    if (c == null) {
      if (quiet || muted || gpsAge == null) return _clear();
      final dueLoss = !gpsUsable &&
          gpsAge >= const Duration(seconds: 15) &&
          (_lossStart == null ||
              now.difference(_lossStart!) >= const Duration(minutes: 1));
      if (!dueLoss && !recovered) {
        // The next fix can arrive before the player acknowledges resume.
        // Preserve this request only while the same recovery is uncontested.
        if (gpsUsable &&
            _current?.alertId == 'gps_restored' &&
            _commit != null) {
          return _current;
        }
        if (_playing(now) &&
            ((_current?.alertId == 'gps_lost' &&
                    !gpsUsable &&
                    gpsAge >= const Duration(seconds: 15)) ||
                (_current?.alertId == 'gps_restored' && gpsUsable))) {
          return _current;
        }
        return _clear();
      }
      final id = recovered ? 'gps_restored' : 'gps_lost';
      return _request(
          '$session/$id/$_outage/$_lossStart', id, 'audio/$id.mp3', false, null,
          (at) {
        if (!recovered) _lossStart = at;
      }, {
        'ageMs': gpsAge.inMilliseconds,
        'outage': _outage,
        'usable': gpsUsable
      });
    }
    if (muted) return _clear();
    final k = _key(c);
    final e = _episode(c);
    final continuous = c.behavior == AlertBehavior.continuousAction;
    final bridge = c.category == 'bridge';
    final pier = c.category == 'bridgePier';
    final parent = _reason(c, 'PARENT:');
    final pass = bridge
        ? _pass(c.targetId ?? c.alertId)
        : parent == null
            ? null
            : _pass(parent);
    final deadline = c.actionDeadline;
    final urgent = pier &&
        (c.currentOverlap ||
            stoppingSeconds == null ||
            deadline == null ||
            deadline.inMicroseconds <= stoppingSeconds * 1e6);
    final period = bridge
        ? const Duration(seconds: 2)
        : continuous && c.category == 'shore'
            ? const Duration(milliseconds: 1500)
            : continuous && pier && !urgent
                ? const Duration(seconds: 3)
                : null;
    final loop = continuous && period == null;
    final last = bridge
        ? pass!.last
        : continuous && !e.continuous
            ? null
            : e.last;
    if (continuous && pier && !urgent && e.continuous && e.departing) {
      if (_currentKey == k &&
          _playing(now) &&
          _current?.mode == AudioDirectiveMode.playOnce) {
        return _current;
      }
      return _clear();
    }
    if (period != null && (!bridge || pass!.starts < 3)) {
      _repeat = (time) {
        if (bridge && (pass!.starts >= 3 || pass.closed)) return null;
        return select(c, time,
            stoppingSeconds: stoppingSeconds,
            session: session,
            muted: muted,
            gpsAge: gpsAge,
            gpsUsable: gpsUsable,
            quiet: quiet);
      };
      if (last != null && last.add(period).isAfter(now)) {
        _due = last.add(period);
        _arm();
      }
    }
    if (_currentKey == k &&
        _playing(now) &&
        _current?.mode == AudioDirectiveMode.playOnce) {
      return _current;
    }
    if (period != null && last != null && now.isBefore(last.add(period))) {
      _due = last.add(period);
      if (_currentKey == k && _current?.mode == AudioDirectiveMode.playOnce) {
        return _current;
      }
      return _clear(keepDue: true);
    }
    if (!loop && period == null && e.count > 0 && c.category != 'curve') {
      return _clear();
    }
    if (_currentKey == k && _commit == null && !loop) _currentKey = null;
    return _request(k, c.alertId, c.audioAsset!, loop, period, (at) {
      e.last = at;
      e.count++;
      e.continuous |= continuous;
      if (bridge) {
        pass!.starts++;
        pass.last = at;
      }
      if (pier && pass != null) pass.closed = true;
    }, {
      'episode': k,
      'parent': parent,
      'target': c.targetId,
      'deadlineMs': deadline?.inMilliseconds,
      'urgent': urgent,
      'departing': e.departing,
      'attemptNumber': (bridge ? pass!.starts : e.count) + 1
    });
  }

  AudioDirective? _clear({bool keepDue = false}) {
    if (_commit != null) {
      _record('navigation_audio',
          {'event': _current?.eventId, 'decision': 'cancelled'});
    }

    _currentKey = null;
    _current = null;
    _commit = null;
    _playingSince = null;
    if (!keepDue) _due = null;
    return null;
  }

  AudioDirective _request(
      String key,
      String id,
      String asset,
      bool loop,
      Duration? period,
      void Function(DateTime) commit,
      Map<String, dynamic> info) {
    final mode = loop ? AudioDirectiveMode.loop : AudioDirectiveMode.playOnce;
    if (_currentKey == key &&
        _current?.mode == mode &&
        _current?.asset == asset) {
      return _current!;
    }
    if (_commit != null) {
      _record('navigation_audio',
          {'event': _current?.eventId, 'decision': 'preempted', 'winner': id});
    }
    _currentKey = key;
    _period = period;
    _commit = commit;
    _playingSince = null;
    final event = '$key/${++_serial}';
    _record('navigation_audio',
        {'event': event, 'decision': 'selected', 'alert': id, ...info});
    return _current =
        AudioDirective(alertId: id, asset: asset, mode: mode, eventId: event);
  }

  void started(String? id, DateTime at) {
    if (id == null || id != _current?.eventId || _commit == null) return;
    _commit!(at);
    _commit = null;
    if (_current!.mode == AudioDirectiveMode.playOnce) _playingSince = at;
    _due = _period == null ? null : at.add(_period!);
    _arm();
    _record('navigation_audio', {
      'event': id,
      'decision': 'started',
      'intervalMs': _period?.inMilliseconds
    });
  }

  void finished(String? id) {
    if (id != null && id == _current?.eventId) {
      _playingSince = null;
      _record('navigation_audio', {'event': id, 'decision': 'completed'});
    }
  }

  void failed(String? id) {
    if (id != null && id == _current?.eventId && _commit != null) {
      _record('navigation_audio', {'event': id, 'decision': 'failed'});
      _commit = null;
      _clear();
    }
  }
}
