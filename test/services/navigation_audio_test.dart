import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/models/alert_candidate.dart';
import 'package:rowing_navigator/models/safety_snapshot.dart';
import 'package:rowing_navigator/services/navigation_audio.dart';

void main() {
  final origin = DateTime.utc(2026);
  DateTime at(int ms) => origin.add(Duration(milliseconds: ms));
  AlertCandidate candidate(String category,
          {String id = 'a',
          String episode = 'risk',
          bool single = false,
          int? deadline = 9000,
          double distance = 0,
          bool overlap = false,
          String? parent}) =>
      AlertCandidate.stable(
          detectorId: 'collision',
          category: category,
          targetId: id,
          evaluatedAt: origin,
          observationId: 'o',
          audioAsset: '$category.mp3',
          audioEventId: episode,
          actionDeadline:
              deadline == null ? null : Duration(milliseconds: deadline),
          distanceMeters: distance,
          currentOverlap: overlap,
          reasonCodes: [if (parent != null) 'PARENT:$parent'],
          behavior: single
              ? AlertBehavior.singleAction
              : AlertBehavior.continuousAction);
  late NavigationAudio audio;
  setUp(() {
    audio = NavigationAudio();
  });
  tearDown(() => audio.cancel());
  AudioDirective? step(AlertCandidate c, int ms,
      {bool start = true,
      bool fresh = true,
      bool muted = false,
      double stop = 6.95}) {
    final now = at(ms);
    audio.prepare([c], fresh ? now : null);
    final eligible =
        audio.eligible(c, now, fresh: fresh, present: true, muted: muted);
    final d = audio.select(eligible ? c : null, now,
        session: 's', stoppingSeconds: stop, muted: muted);
    if (d != null && start) {
      audio.started(d.eventId, now);
      audio.started(d.eventId, now);
      audio.finished(d.eventId);
    }
    return d;
  }

  test(
      'T07 T11 T12 delayed, failed and superseded acknowledgements never spend a pass',
      () {
    final bridge = candidate('bridge');
    final pier = candidate('bridgePier', parent: 'a');
    final missed = step(pier, 0, start: false)!;
    audio.failed(missed.eventId);
    final first = step(bridge, 500)!;
    audio.started(missed.eventId, at(650));
    expect(step(bridge, 2499), isNull);
    expect(step(bridge, 2500)!.eventId, isNot(first.eventId));
    expect(step(bridge, 4500), isNotNull);
    expect(step(bridge, 9000), isNull);
    expect(step(candidate('bridge', id: 'b'), 9100), isNotNull);
    step(candidate('bridgePier', parent: 'b'), 9200);
    expect(step(candidate('bridge', id: 'b'), 13000), isNull);
    expect(step(candidate('bridgePier', id: 'other', parent: 'b'), 13500),
        isNotNull);
  });
  test('T08 crossing and nearby return require multiple distinct observations',
      () {
    final pass = BridgePass();
    const rect = [
      LatLng(-0.00002, -0.001),
      LatLng(-0.00002, 0.001),
      LatLng(0.00002, 0.001),
      LatLng(0.00002, -0.001)
    ];
    bool observe(double y) => pass.observe(LatLng(y / 111320, 0), rect, 3);
    for (final v in [15.0, -9.0, 2.0, -4.0]) {
      expect(observe(v), isFalse);
    }
    expect(pass.closed, isFalse);
    expect(observe(-10), isFalse);
    expect(pass.closed, isTrue);
    expect(observe(-17), isFalse);
    expect(observe(-11), isFalse);
    expect(observe(-8), isTrue);
    expect(pass.observe(const LatLng(0, 0), [], 3), isFalse);
  });
  test('bridge passage and return tolerate any first vertex and winding', () {
    const points = [
      LatLng(-0.00002, -0.001),
      LatLng(-0.00002, 0.001),
      LatLng(0.00002, 0.001),
      LatLng(0.00002, -0.001)
    ];
    for (var i = 0; i < points.length; i++) {
      final ring = [...points.skip(i), ...points.take(i)];
      for (final shape in [
        ring,
        ring.reversed.toList(),
        [...ring, ring.first]
      ]) {
        final pass = BridgePass();
        bool sample(double m) => pass.observe(LatLng(m / 111320, 0), shape, 3);
        sample(15);
        sample(-5);
        expect(pass.closed, isFalse);
        sample(-9);
        expect(pass.closed, isTrue);
        sample(-17);
        expect(sample(-11), isFalse);
        expect(sample(-8), isTrue);
      }
    }
  });
  for (final limit in [6950, 6600, 6680, 8150]) {
    test('T09 pier deadline $limit boundary', () {
      final first = step(candidate('bridgePier', deadline: limit + 1), 0,
          stop: limit / 1000);
      expect(first!.mode, AudioDirectiveMode.playOnce);
      final urgent = step(candidate('bridgePier', deadline: limit), 100,
          stop: limit / 1000);
      expect(urgent!.mode, AudioDirectiveMode.loop);
      expect(step(candidate('bridgePier', deadline: null), 200)!.mode,
          AudioDirectiveMode.loop);
      expect(step(candidate('bridgePier', overlap: true), 300)!.mode,
          AudioDirectiveMode.loop);
    });
  }
  for (final delta in [0.39, 0.4, 0.41]) {
    test('T10 signed pier motion $delta', () {
      final first = step(candidate('bridgePier'), 0)!;
      final due = step(candidate('bridgePier', distance: delta * 3), 3000);
      if (delta > 0.4) {
        expect(due, isNull);
        expect(step(candidate('bridgePier', distance: 0), 3300), isNotNull);
      } else {
        expect(due?.eventId, allOf(isNotNull, isNot(first.eventId)));
      }
    });
  }
  test('T13 suppression requires a started continuous episode', () {
    final shore = candidate('shore');
    final first = step(shore, 0)!;
    expect(step(shore, 1499)?.eventId, first.eventId);
    expect(step(shore, 1500)?.eventId, isNot(first.eventId));
    expect(step(candidate('shore', single: true), 1600), isNull);
    expect(step(candidate('shore', single: true, episode: 'other'), 1700),
        isNotNull);
    final failed = step(candidate('shore', id: 'x'), 2000, start: false)!;
    audio.failed(failed.eventId);
    expect(step(candidate('shore', id: 'x', single: true), 2200), isNotNull);
  });
  test('T14 T15 curve retained through competition and timed from success', () {
    final curve = candidate('curve', single: true);
    final missed = step(curve, 0, start: false)!;
    step(candidate('shore'), 100);
    audio.started(missed.eventId, at(150));
    expect(step(curve, 19000, fresh: false), isNull);
    expect(step(curve, 20000), isNotNull);
    expect(step(curve, 34999), isNull);
    expect(step(curve, 35000), isNotNull);
    expect(step(curve, 55000), isNull);
    final muted = candidate('curve', single: true, episode: 'new');
    expect(step(muted, 56000, muted: true), isNull);
    expect(step(muted, 57000), isNull);
  });
  AudioDirective? gps(int ms,
      {bool usable = false,
      bool quiet = false,
      bool muted = false,
      int? age,
      bool started = true}) {
    final d = audio.select(null, at(ms),
        session: 's',
        stoppingSeconds: null,
        gpsUsable: usable,
        gpsAge: Duration(milliseconds: age ?? ms),
        quiet: quiet,
        muted: muted);
    if (started) {
      audio.started(d?.eventId, at(ms));
      audio.finished(d?.eventId);
    }
    return d;
  }

  test('T03 T17 T19 no fresh fix, poll accepted, no catch-up', () {
    expect(gps(14999), isNull);
    expect(gps(15000)!.alertId, 'gps_lost');
    expect(gps(30000, age: 400), isNull);
    expect(gps(74999), isNull);
    expect(gps(75000)!.alertId, 'gps_lost');
    expect(gps(4900000)!.alertId, 'gps_lost');
    expect(gps(4900200), isNull);
    expect(gps(4900300, usable: true)!.alertId, 'gps_restored');
    expect(gps(4900400, usable: true), isNull);
  });
  test('a second fix preserves pending GPS recovery but a hazard cancels it',
      () {
    gps(15000);
    final pending = gps(20000, usable: true, started: false)!;
    expect(gps(20050, usable: true, started: false)?.eventId, pending.eventId);
    audio.started(pending.eventId, at(20100));
    audio.finished(pending.eventId);
    expect(gps(20200, usable: true), isNull);
    gps(40000);
    gps(45000, usable: true, started: false);
    step(candidate('shore'), 45050);
    expect(gps(45100, usable: true), isNull);
  });
  test('T20 no recovery after quiet, mute, interruption or missed loss', () {
    expect(gps(16000, quiet: true), isNull);
    expect(gps(20000, muted: true), isNull);
    final id = gps(30000, started: false)!.eventId;
    expect(gps(30100, usable: true), isNull);
    audio.started(id, at(30200));
    expect(gps(31000, usable: true), isNull);
    expect(gps(45000, age: 14999), isNull);
    expect(gps(45001, age: 15000), isNotNull);
    expect(step(candidate('shore'), 48000)!.asset, 'shore.mp3');
    expect(gps(48200, usable: true), isNull);
  });
  testWidgets(
      'T13 T16 cadence requires a recent assessment and never catches up',
      (tester) async {
    var now = 0;
    final starts = <int>[];
    audio.clock = () => at(now);
    audio.present = (d) {
      starts.add(now);
      audio.started(d.eventId, at(now));
      audio.finished(d.eventId);
    };
    final shore = candidate('shore');
    step(shore, 0);
    now = 1000;
    await tester.pump(const Duration(seconds: 1));
    step(shore, now);
    now = 1499;
    await tester.pump(const Duration(milliseconds: 499));
    expect(starts, isEmpty);
    now = 1500;
    await tester.pump(const Duration(milliseconds: 1));
    expect(starts, [1500]);
    now = 3000;
    await tester.pump(const Duration(milliseconds: 1500));
    expect(starts, [1500]);
    audio.cancel();
  });
}
