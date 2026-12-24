import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/config/navigator_config.dart';
import 'package:rowing_navigator/models/boat_model.dart';
import 'package:rowing_navigator/models/channel_lane.dart';
import 'package:rowing_navigator/services/channel_centerline.dart';
import 'package:rowing_navigator/services/channel_lane_resolver.dart';
import 'package:rowing_navigator/services/rowing_course_guidance.dart';
import 'package:rowing_navigator/types/boat_type.dart';
import 'package:rowing_navigator/utils/geo_math.dart';
import 'package:rowing_navigator/utils/heading.dart';

final _now = DateTime.utc(2026, 12, 23);
const _origin = LatLng(36, 140);
final _line = ChannelCenterline.fromPolyline([
  _origin,
  computeOffset(_origin, 300, 0),
])!;

LatLng _at(double along, double cross) =>
    _line.toLatLng(alongMeters: along, crossMeters: cross);

List<LatLng> _box(double from, double to, double west, double east) =>
    [_at(from, west), _at(from, east), _at(to, east), _at(to, west)];

ChannelLane _lane(List<LatLng> points, {bool along = true}) => ChannelLane(
      id: along ? 'north' : 'south',
      name: 'test',
      direction: along ? LaneDirection.along : LaneDirection.against,
      centerlineId: 'axis',
      points: points,
    );

ChannelLaneResolver _resolver(List<ChannelLane> lanes) =>
    ChannelLaneResolver(lanes, centerlines: {'axis': _line});

final _north = _lane(_box(0, 300, 0, 20));
final _both = _resolver([_north, _lane(_box(0, 300, -20, 0), along: false)]);

Boat _boat(LatLng point,
        {double heading = 0,
        double speed = 4,
        double? accuracy = 3,
        DateTime? timestamp}) =>
    Boat(
        boatId: 'test',
        boatType: BoatType.r_1x,
        lat: point.latitude,
        lng: point.longitude,
        heading: heading,
        speed: speed,
        accuracy: accuracy,
        timestamp: timestamp ?? _now);

RowingCourseGuidance? _resolve(
  Boat boat, {
  ChannelLaneResolver? lanes,
  bool available = true,
  List<List<LatLng>> excludedAreas = const [],
}) =>
    RowingCourseGuidance.resolve(
        boat: boat,
        laneResolver: lanes ?? _both,
        now: _now,
        available: available,
        excludedAreas: excludedAreas);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('一人称の表示線は往復とも艇尾から艇首の順に伸び、近距離の目標を保つ', () {
    for (final sign in [1.0, -1.0]) {
      final result =
          _resolve(_boat(_at(121, 10 * sign), heading: sign > 0 ? 0 : 180))!;
      final route = result.route;
      final full = result.visibleRoute;
      expect(result.visibleRoute, same(full));
      expect(() => full.clear(), throwsUnsupportedError);
      expect(full.length, greaterThan(route.length));
      final start = full.indexOf(route.first);
      expect(start, isPositive);
      expect(full.sublist(start, start + route.length), route);
      expect(_line.project(result.target).alongMeters,
          closeTo(121 + 24 * sign, .01));
      expect(_line.project(route.first).alongMeters,
          closeTo(121 - 42 * sign, .01));
      expect(
          _line.project(route.last).alongMeters, closeTo(121 + 72 * sign, .01));
      final frames = full.map(_line.project).toList();
      expect(frames.first.alongMeters, closeTo(sign > 0 ? 1 : 295, .01));
      expect(frames.last.alongMeters, closeTo(sign > 0 ? 295 : 1, .01));
      for (var i = 1; i < frames.length; i++) {
        expect(frames[i].crossMeters, closeTo(sign * 10, .01));
        expect(frames[i].alongMeters - frames[i - 1].alongMeters,
            closeTo(sign * 6, .01));
      }
    }
  });

  test('遠方で標本の間や追加区間のつなぎ目を塞ぐ細い障害物・別レーンで止まる', () {
    final boat = _boat(_at(121, 10));
    final near = _box(74, 75, 3, 14);
    final far = _box(267, 268, 3, 14);
    for (final result in [
      _resolve(boat, excludedAreas: [near, far])!,
      _resolve(boat, lanes: _resolver([_north, _lane(near), _lane(far)]))!,
    ]) {
      final full = result.visibleRoute;
      expect(_line.project(full.first).alongMeters, closeTo(79, .01));
      expect(_line.project(full.last).alongMeters, closeTo(265, .01));
      expect(result.route, _resolve(boat)!.route);
    }
  });

  test('手前で切れた側の表示線を再開せず、反対側は測位精度で止まる', () {
    final lanes = _resolver([
      _lane([
        _at(0, 0),
        _at(0, 20),
        _at(210, 20),
        _at(240, 4),
        _at(300, 4),
        _at(300, 0),
      ])
    ]);
    final boat = _boat(_at(121, 10), accuracy: 3);
    final result =
        _resolve(boat, lanes: lanes, excludedAreas: [_box(109.5, 110, 5, 15)])!;
    final full = result.visibleRoute;
    expect(full.first, result.route.first);
    expect(_line.project(full.first).alongMeters, closeTo(115, .01));
    expect(_line.project(full.last).alongMeters, closeTo(235, .01));
    final clipped = _resolve(boat, excludedAreas: [
      _box(109.5, 110, 5, 15),
      _box(163.5, 164, 5, 15),
    ])!;
    expect(clipped.visibleRoute, clipped.route);
  });

  test('往復それぞれのレーン中央を通り、艇尾側から艇首側に経路を描く', () {
    for (final side in [1.0, -1.0]) {
      final position = _at(120, side * 10);
      final result = _resolve(_boat(position, heading: side > 0 ? 0 : 180))!;
      expect(result.status, CourseStatus.onCourse);
      expect(result.correctionDegrees, closeTo(0, 0.01));
      expect(result.route, contains(result.target));
      expect(distanceMeters(position, result.route.last),
          greaterThanOrEqualTo(60));
      expect((_line.project(result.route.first).alongMeters - 120) * side,
          isNegative);
      expect((_line.project(result.target).alongMeters - 120) * side,
          closeTo(24, 0.1));
      for (final point in result.route) {
        expect(_line.project(point).crossMeters, closeTo(side * 10, 0.01));
      }
    }
  });

  test('往復表示は登録された leg に従い、河口では中心線を逆にたどる艇が往路になる', () {
    ChannelLane registered(ChannelLane lane, Object? leg) =>
        ChannelLane.fromJson({
          'id': lane.id,
          'kind': 'lane',
          'name': '桜川河口',
          'direction': lane.direction.name,
          'centerlineId': lane.centerlineId,
          'leg': leg,
          'points': [
            for (final p in lane.points) {'lat': p.latitude, 'lng': p.longitude}
          ],
        });

    final north = registered(_north, 'return');
    final south = registered(_both.lanes.last, 'outbound');
    final boat = _boat(_at(120, -10), heading: 180);
    final result = _resolve(boat, lanes: _resolver([north, south]))!;
    expect(result.lane, same(south));
    expect(result.laneLabel, '往路');
    expect(result.oppositeLane, same(north));
    expect(result.oppositeLaneLabel, '復路');
    final unknown = _resolve(boat,
        lanes: _resolver([
          _north,
          registered(south, 99),
        ]))!;
    expect(unknown.laneLabel, isNull);
    expect(unknown.oppositeLaneLabel, isNull);
    expect(unknown.route, result.route);
    expect(unknown.status, result.status);
  });

  test('同じ中心線の逆向きレーンが1本のときだけ対向レーンを示す', () {
    final boat = _boat(_at(120, 10));
    final south = _both.lanes.last;
    final second = ChannelLane(
      id: 'second',
      name: '別レーン',
      direction: LaneDirection.against,
      centerlineId: 'axis',
      points: _box(0, 300, -40, -20),
    );
    final elsewhere = ChannelLane(
      id: 'elsewhere',
      name: '別水域',
      direction: LaneDirection.against,
      centerlineId: 'another',
      points: _box(0, 300, -60, -40),
    );
    RowingCourseGuidance guidance(List<ChannelLane> lanes) => _resolve(boat,
        lanes: ChannelLaneResolver([_north, elsewhere, ...lanes],
            centerlines: {'axis': _line, 'another': _line}))!;
    expect(guidance([]).oppositeLane, isNull);
    expect(guidance([south]).oppositeLane, same(south));
    expect(guidance([south, second]).oppositeLane, isNull);
  });

  test('右舷へ戻す指示は正、左舷は負。北をまたぐ差は短い側を採用', () {
    final starboard = _resolve(_boat(_at(120, 3)))!;
    final port = _resolve(_boat(_at(120, 17)))!;
    expect(starboard.correctionDegrees, isPositive);
    expect(port.correctionDegrees, isNegative);
    expect(starboard.status, CourseStatus.correct);
    expect(port.status, CourseStatus.correct);
    expect(_resolve(_boat(_at(120, -3), heading: 180))!.correctionDegrees,
        isPositive);
    expect(_resolve(_boat(_at(120, 10), heading: 359))!.correctionDegrees,
        closeTo(1, 0.01));
    final drifting = _resolve(_boat(_at(120, 10), heading: 19))!;
    expect(drifting.status, CourseStatus.caution);
    expect(drifting.correctionDegrees, closeTo(-19, 0.01));
  });

  test('境界まで約7秒なら左右とも補正角20度から赤に変わる', () {
    final center = _at(120, 10);
    final bearing = getHeading(center, _resolve(_boat(center))!.target);
    for (final side in [-1.0, 1.0]) {
      for (final angle in [19.9, 20.0, 20.1]) {
        final heading = (bearing - side * angle) % 360;
        final result = _resolve(_boat(center, heading: heading))!;
        expect(result.status,
            angle < 20 ? CourseStatus.caution : CourseStatus.correct,
            reason: '補正角 ${result.correctionDegrees}°');
      }
    }
  });

  test('補正角30度では10秒先のレーン境界を越える速度から赤にする', () {
    final center = _at(120, 10);
    // 横距離10m、横速度は艇速の半分。境界は最後の頂点と最初の頂点を結ぶ辺。
    for (final speed in [1.99, 2.01]) {
      final result = _resolve(_boat(center, heading: 330, speed: speed))!;
      expect(result.status,
          speed < 2 ? CourseStatus.caution : CourseStatus.correct);
    }
  });

  test('補正角がほぼ0度でも直進して4秒以内にレーン端へ届く場合は赤', () {
    final point = _at(285, 10);
    expect(_resolve(_boat(point, speed: 3.7))!.status,
        isNot(CourseStatus.correct));
    expect(_resolve(_boat(point, speed: 3.8))!.status, CourseStatus.correct);
  });

  test('10秒後に自レーン内へ戻っていても途中で通る凹部を拾う', () {
    final lane = _lane([
      _at(0, 0),
      _at(0, 50),
      _at(129, 50),
      _at(129, 29),
      _at(130, 29),
      _at(130, 50),
      _at(300, 50),
      _at(300, 0),
    ]);
    final boat = _boat(_at(120, 25), heading: 30);
    final straight = _resolver([_lane(_box(0, 300, 0, 50))]);
    expect(_resolve(boat, lanes: straight)!.status, CourseStatus.onCourse);
    expect(
        _resolve(boat, lanes: _resolver([lane]))!.status, CourseStatus.correct);
  });

  test('停止、逆走、横断、古い測位、測位精度不足、警告中は方向を示さない', () {
    final here = _at(130, 10);
    expect(_resolve(_boat(here), available: false), isNull);
    for (final boat in [
      _boat(here, speed: 0.1),
      _boat(here, speed: double.infinity),
      _boat(here, heading: 90),
      _boat(here, heading: 180),
      _boat(here, heading: double.nan),
      _boat(here, heading: -1),
      _boat(here, accuracy: 12),
      _boat(here, accuracy: null),
      _boat(here, timestamp: _now.subtract(gnssHeadingFreshnessWindow)),
      _boat(here, timestamp: _now.add(const Duration(seconds: 1))),
      _boat(_at(130, 24)),
      _boat(_at(296, 10)),
    ]) {
      expect(_resolve(boat), isNull);
    }
  });

  test('重複レーン、参照切れ、港内は案内を保留。標本点間の細い境界も飛び越さない', () {
    final boat = _boat(_at(120, 10));
    expect(_resolve(boat, lanes: ChannelLaneResolver([_north])), isNull);
    expect(
        _resolve(boat,
            lanes: _resolver(
                [_north, _lane(_box(110, 150, 5, 15), along: false)])),
        isNull);
    expect(_resolve(boat, excludedAreas: [_box(119, 121, 5, 15)]), isNull);
    final barrier = _box(127, 128, 0, 20);
    expect(_resolve(boat, excludedAreas: [barrier]), isNull);
    expect(
        _resolve(boat,
            lanes: _resolver([_north, _lane(barrier, along: false)])),
        isNull);
    final cropped = _resolve(boat, excludedAreas: [_box(155, 156, 0, 20)])!;
    expect(_line.project(cropped.route.last).alongMeters, lessThan(155));
  });

  test('経路線が通っても、自艇から目標までに障害物があれば短絡を避ける', () {
    final boat = _boat(_at(120, 17));
    expect(_resolve(boat, excludedAreas: [_box(123, 124, 12, 18)]), isNull);
  });

  test('湖の広い区間では横ずれ以上の距離を先読みし、投影範囲外への案内を止める', () {
    final wide = _resolver([_lane(_box(0, 300, 0, 140))]);
    final boat = _boat(_at(120, 10));
    final result = _resolve(boat, lanes: wide)!;
    expect(result.status, CourseStatus.correct);
    expect(_line.project(result.target).alongMeters, greaterThan(179.9));
    expect(result.correctionDegrees, inInclusiveRange(39, 45.1));
    expect(_resolve(_boat(_at(270, 10)), lanes: wide), isNull);
    final beyond = _resolver([_lane(_box(0, 300, 0, 180))]);
    expect(_resolve(boat, lanes: beyond), isNull);
  });

  test('中央帯内でも左右とも目標への補正角が45度に達した時点で赤にする', () {
    final lanes = _resolver([_lane(_box(0, 300, 0, 140))]);
    final center = _at(120, 70);
    final target = _resolve(_boat(center), lanes: lanes)!.target;
    final bearing = getHeading(center, target);
    for (final side in [-1.0, 1.0]) {
      for (final degrees in [44.9, 45.0, 45.1]) {
        final correction = side * degrees;
        final result = _resolve(
            _boat(center, heading: (bearing - correction) % 360),
            lanes: lanes)!;
        expect(result.correctionDegrees, closeTo(correction, 1e-10));
        if (degrees == 45) expect(result.correctionDegrees, correction);
        expect(result.status,
            degrees < 45 ? CourseStatus.onCourse : CourseStatus.correct,
            reason: '補正角 $correction°');
      }
    }
  });

  test('レーン方位と目標方位が違うときは目標への補正角で色を決める', () {
    final lanes = _resolver([_lane(_box(0, 300, 0, 110))]);
    // 中央から20mの位置では、24m先の目標方位とレーン方位が約40度ずれる。
    for (final side in [-1.0, 1.0]) {
      final position = _at(120, 55 + side * 20);
      final away =
          _resolve(_boat(position, heading: (side * 10) % 360), lanes: lanes)!;
      expect(away.correctionDegrees, closeTo(-side * 49.8, .1));
      expect(away.status, CourseStatus.correct);

      final toward =
          _resolve(_boat(position, heading: (-side * 55) % 360), lanes: lanes)!;
      expect(toward.correctionDegrees, closeTo(side * 15.2, .1));
      expect(toward.status, CourseStatus.onCourse);
    }
  });

  test('幅広いレーンの往復で補正角が60度に達したら赤で示す', () {
    final lanes = _resolver([
      _lane(_box(0, 300, 0, 140)),
      _lane(_box(0, 300, -140, 0), along: false),
    ]);
    // 6秒間の横移動は約21m。中央から35mの帯内でも60度の針路差を拾う。
    for (final side in [1.0, -1.0]) {
      final boat = _boat(_at(120, side * 70), heading: side > 0 ? 60 : 120);
      final result = _resolve(boat, lanes: lanes)!;
      expect(result.correctionDegrees, closeTo(-60 * side, 0.01));
      expect(result.status, CourseStatus.correct);
    }
  });

  test('曲がりで5秒後に境界に達し補正角が約27度なら赤にする', () {
    final lanes = _resolver([
      _lane([
        _at(0, 0),
        _at(0, 20),
        _at(120, 20),
        _at(144, 32),
        _at(300, 32),
        _at(300, 12),
        _at(144, 12),
        _at(120, 0)
      ])
    ]);
    final result = _resolve(_boat(_at(120, 10)), lanes: lanes)!;
    expect(result.status, CourseStatus.correct);
    expect(result.correctionDegrees, closeTo(26.565, 0.1));
  });
}
