import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/config/boat_config.dart';
import 'package:rowing_navigator/features/home_map/prediction_shapes.dart';
import 'package:rowing_navigator/features/home_map/river_3d/camera.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_lanes.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_path.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_traffic.dart';
import 'package:rowing_navigator/services/rowing_course_guidance.dart';
import 'package:rowing_navigator/features/home_map/river_3d/scull_marker.dart';
import 'package:rowing_navigator/models/boat_model.dart';
import 'package:rowing_navigator/models/message_model.dart';
import 'package:rowing_navigator/models/remote_boat_message.dart';
import 'package:rowing_navigator/services/channel_lane_resolver.dart';
import 'package:rowing_navigator/services/collision_risk_evaluator_service.dart';
import 'package:rowing_navigator/services/preset_obstacle_service.dart';
import 'package:rowing_navigator/services/ship_domain_service.dart';
import 'package:rowing_navigator/types/boat_type.dart';
import 'package:rowing_navigator/utils/geo_math.dart'
    show computeOffset, distanceMeters;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.utc(2026, 12, 23);
  const home = LatLng(36.078895313795236, 140.18970910169915);
  const opposite = LatLng(36.078720672784044, 140.1896208477836);
  const course = 292.2168465070967;
  final camera =
      RiverCamera(origin: home, heading: course, size: const Size(844, 390));
  final self = Boat(
      boatId: 'self',
      boatType: BoatType.r_1x,
      lat: home.latitude,
      lng: home.longitude,
      heading: course,
      speed: 4,
      accuracy: 2,
      timestamp: now);

  Boat contact(String id,
          {BoatType type = BoatType.r_4p,
          double heading = course - 180,
          double speed = 4.4,
          DateTime? serverUpdatedAt,
          LatLng at = opposite}) =>
      Boat(
          boatId: id,
          displayName: '筑波',
          boatType: type,
          lat: at.latitude,
          lng: at.longitude,
          heading: heading,
          speed: speed,
          serverUpdatedAt: serverUpdatedAt,
          timestamp: now);

  test('真横21mの復路4+は艇首が消失点に向かい、手前の艇尾側が大きく映る', () async {
    SharedPreferences.setMockInitialValues({});
    final service = PresetObstacleService(
        includeTestZones: false,
        useLocalDangerZoneSettings: false,
        useLocalFixedObstacleCalibrations: false);
    final resolver = ChannelLaneResolver(await service.loadChannelLanes(),
        centerlines: await service.loadChannelCenterlines());
    expect(resolver.resolveLane(home)!.direction,
        isNot(resolver.resolveLane(opposite)!.direction));
    final msg = Message(
        boatId: 'four',
        displayName: '筑波',
        boatType: BoatType.r_4p,
        sessionId: 'demo4',
        sequence: 1,
        lat: opposite.latitude,
        lng: opposite.longitude,
        heading: course - 180,
        speed: 4.4,
        timestamp: now,
        accuracy: 2);
    final expanded = Message.expandCompactRtdbJson(
        boatId: msg.boatId,
        compact:
            msg.toCompactRtdbJson(serverUpdatedAt: now.millisecondsSinceEpoch),
        profile: msg.toRtdbProfileJson(updatedAt: 1));
    final parsed =
        RemoteBoatMessage.tryParse(expanded, estimatedServerNow: now);
    expect(parsed.isValid, isTrue);
    final other = Boat.fromMessage(Message.fromRtdbJson(
        Map<String, dynamic>.from(parsed.message!.toJson())));
    final target = RiverContact.visible(camera, self, [other]).single;
    expect(target.boat.label, '4+ 筑波');
    expect(target.meters, closeTo(21, .05));
    final current = target.center!;
    expect(current.dx, greaterThan(camera.center.dx));
    expect(current.dy, closeTo(camera.center.dy, .1));
    expect(target.detailed, isTrue);
    final stern = target.project(0, -6.7, 0);
    expect(target.bow.dy, lessThan(current.dy));
    expect(target.bow.dx, lessThan(current.dx));
    expect(stern.dx, greaterThan(current.dx));
    expect(stern.dy, greaterThan(current.dy));
    expect((stern - current).distance,
        greaterThan((target.bow - current).distance));
    final axis = target.bow - stern;
    final horizonX =
        stern.dx + (camera.horizonY - stern.dy) * axis.dx / axis.dy;
    expect(horizonX, closeTo(camera.center.dx, .01));
    double span(double forward) =>
        (target.project(3, forward, 0) - target.project(-3, forward, 0))
            .distance;
    expect(span(-4.25), greaterThan(span(4.25)));
    final arrival = target.arrival!;
    expect(distanceMeters(opposite, arrival.center), closeTo(57.2, .01));
    final end = camera.project(arrival.center)!;
    expect(end.dy, lessThan(target.bow.dy));
    expect(end.dx, lessThan(target.bow.dx));
    final offsetFromAxis =
        ((end - stern).dx * axis.dy - (end - stern).dy * axis.dx) /
            axis.distance;
    expect(offsetFromAxis, closeTo(0, .01));
  });
  test('全艇種で到達域の先端と両側の破線が自艇の設定時間・掃引外形に一致する', () {
    final eval = CollisionRiskEvaluatorService();
    for (final type in BoatType.values) {
      for (final seconds in [9.0, 13.0, 25.0]) {
        final boat =
            contact('peer', type: type, heading: course - 165, speed: 4);
        final arrival = RiverContact.visible(camera, self, [boat],
                warningTimeSeconds: seconds)
            .single
            .arrival!;
        final shapes = buildPredictionShapes(
            boats: [boat],
            myBoatId: boat.boatId,
            evalService: eval,
            warningTimeSeconds: seconds,
            night: true);
        final sweep = shapes.polylines
            .singleWhere(
                (line) => line.polylineId.value == 'sweep_outline_peer')
            .points;
        expect(distanceMeters(opposite, arrival.center),
            closeTo(4 * seconds, .01));
        expect(arrival.scope, hasLength(6));
        expect(arrival.rails, hasLength(2));
        expect(arrival.rails.map((r) => r.$2),
            [arrival.scope[2], arrival.scope[4]]);
        for (final corner in [
          arrival.scope[0],
          arrival.scope[1],
          arrival.scope[5],
          for (final rail in arrival.rails) rail.$1
        ]) {
          expect(sweep.any((p) => distanceMeters(corner, p) < .01), isTrue,
              reason: '$type $seconds 秒 $corner');
        }
      }
    }
  });
  test('艇速0.5m/s未満・無効な速さ・針路不明は現在の六角形だけを描く', () {
    expect(
        RiverContact.visible(camera, self, [contact('peer', speed: .5)])
            .single
            .arrival,
        isNotNull);
    for (final boat in [
      for (final speed in [.499, 0.0, -1.0, double.nan, double.infinity])
        contact('peer', speed: speed),
      contact('peer', heading: double.nan),
      contact('peer', heading: -1)
    ]) {
      final c = RiverContact.visible(camera, self, [boat]).single;
      expect(c.arrival, isNull);
      expect(c.scope, hasLength(6));
    }
  });
  test('画面の横とカメラの背後から進入する他艇は予測だけが見える', () {
    for (final direction in [course - 90, course]) {
      final peer = contact('incoming',
          at: computeOffset(home, 56, direction), heading: direction - 180);
      final c = RiverContact.visible(camera, self, [peer]).single;
      expect(c.center, isNull);
      expect(c.scope, isEmpty);
      expect(c.detailed, isFalse);
      expect(c.arrival!.intersects(camera), isTrue);
      expect(
          (Offset.zero & camera.size)
              .contains(camera.project(c.arrival!.center)!),
          isTrue);
    }
    final right = computeOffset(home, 56, course - 90);
    expect(
        RiverContact.visible(camera, self, [
          contact('away', at: right, heading: course - 90),
          contact('slow', at: right, heading: course - 270, speed: .3),
          contact('stale',
              at: right,
              heading: course - 270,
              serverUpdatedAt: now.subtract(const Duration(seconds: 7))),
        ]),
        isEmpty);
  });
  test('画面を横切る予測は両端の六角形が画面外でも両側破線が残る', () {
    final boat = contact('crossing',
        at: computeOffset(home, 85, course - 90),
        heading: course - 270,
        speed: 7);
    final c = RiverContact.visible(camera, self, [boat], warningTimeSeconds: 25)
        .single;
    expect(c.center, isNull);
    final a = c.arrival!;
    expect(a.scope.every((point) => camera.project(point)!.dx < 0), isTrue);
    for (final (from, to) in a.rails) {
      final bounds = riverPath(camera, [from, to], clipMargin: 0).getBounds();
      expect(bounds.left, closeTo(0, .01));
      expect(bounds.right, closeTo(camera.size.width, .01));
    }
  });
  test('到達六角形の長い辺は中央だけを6px空け、短辺と画面端で切れる辺を保持する', () {
    List<double> segments(double width) =>
        riverPath(camera, [home, computeOffset(home, width, course - 90)],
                gapAtMidpoint: true)
            .computeMetrics()
            .map((path) => path.length)
            .toList();
    final long = segments(4);
    expect(long, hasLength(2));
    expect(long.first, closeTo(long.last, .01));
    final total =
        (camera.project(computeOffset(home, 4, course - 90))! - camera.center)
            .distance;
    expect(total - long.first - long.last, closeTo(6, .01));
    expect(segments(.8), hasLength(1));
    expect(segments(50), hasLength(1));
  });
  test('サーバーの受信時刻から6秒で到達域を消し、30秒超で最終位置も消す', () {
    final update = now.subtract(const Duration(seconds: 2));
    final peer = contact('peer', serverUpdatedAt: update);
    List<RiverContact> at(int ms) => RiverContact.visible(camera, self, [peer],
        now: update.add(Duration(milliseconds: ms)));
    expect(at(5999).single.arrival, isNotNull);
    expect(at(6000).single.arrival, isNull);
    expect(at(30000).single.scope, hasLength(6));
    expect(at(30001), isEmpty);
  });
  test('到達位置がカメラ背後でも破線は画面下端まで続き、到達域は反転しない', () {
    final c = RiverContact.visible(camera, self, [
      contact('peer', heading: course, at: computeOffset(home, 6, course - 90))
    ]).single;
    final arrival = c.arrival!;
    expect(arrival.scope.every((p) => camera.project(p) == null), isTrue);
    for (final (start, stop) in arrival.rails) {
      final clipped = riverPath(camera, [start, stop]).getBounds();
      expect(clipped.top, closeTo(camera.project(start)!.dy, .01));
      expect(clipped.bottom, greaterThanOrEqualTo(camera.size.height));
      expect(clipped.bottom, lessThanOrEqualTo(camera.size.height + 10));
    }
    final recorder = PictureRecorder();
    expect(arrival.paint(Canvas(recorder), camera), isNull);
    recorder.endRecording().dispose();
  });
  test('1×と4+の艇首・艇尾と左右の端が六角形の全頂点に一致する', () {
    final service = ShipDomainService();
    for (final type in [BoatType.r_1x, BoatType.r_4p]) {
      final dimensions =
          boatConfigs.byBoatType(type).shipDomainParams.shipBodyParam;
      final h = dimensions.h / 2, w = dimensions.w / 2, s = dimensions.s / 2;
      for (final heading in [
        course,
        course - 180,
        course - 107,
        (course + 43) % 360
      ]) {
        final boat = contact('peer', type: type, heading: heading);
        final target = RiverContact.visible(camera, self, [boat]).single;
        final scope = service
            .getShipDomains(boat, headingReliable: true)
            .shipBodyDomain
            .points;
        // 六角形は艇首から右舷回り。漕手の右手は左舷側にある。
        final points = [
          target.bow,
          target.project(-w, s, 0),
          target.project(-w, -s, 0),
          target.project(0, -h, 0),
          target.project(w, -s, 0),
          target.project(w, s, 0),
        ];
        for (var i = 0; i < points.length; i++) {
          expect(
              (points[i] - camera.project(scope[i])!).distance, lessThan(.02),
              reason: '$type, $heading°, 頂点 ${i + 1}');
        }
      }
    }
  });
  test('同じオールの先端と高さを、艇間距離と先読み距離に合わせて透視投影する', () {
    double span(RiverCamera eye, LatLng fix) {
      final boat = contact('peer', at: fix);
      final target = RiverContact.visible(eye, self, [boat]).single;
      const height = .45;
      for (final sign in [-1.0, 1.0]) {
        final position = computeOffset(
            computeOffset(fix, 2, boat.heading), 3, boat.heading - sign * 90);
        final tip = target.project(3 * sign, 2, height);
        expect((tip - eye.project(position, height)!).distance, lessThan(.02));
        expect(tip.dy, lessThan(target.project(3 * sign, 2, 0).dy));
      }
      return (target.project(3, 2, height) - target.project(-3, 2, height))
          .distance;
    }

    RiverCamera zoom(double lookahead) => RiverCamera(
        origin: home,
        heading: course,
        size: camera.size,
        target: computeOffset(home, lookahead, course));
    final far = computeOffset(opposite, 65, course - 180);
    final nearWidth = span(camera, opposite);
    expect(span(camera, far), lessThan(nearWidth / 2));
    expect(span(zoom(12), opposite), greaterThan(nearWidth));
    expect(span(zoom(35), opposite), lessThan(nearWidth));
  });
  test('桜川の往復レーンで自艇側の印が下を向き、他艇と重なる標識は隠す', () async {
    SharedPreferences.setMockInitialValues({});
    final service = PresetObstacleService(
        includeTestZones: false,
        useLocalDangerZoneSettings: false,
        useLocalFixedObstacleCalibrations: false);
    final resolver = ChannelLaneResolver(await service.loadChannelLanes(),
        centerlines: await service.loadChannelCenterlines());
    for (final returning in [false, true]) {
      final pos = returning ? opposite : home;
      final vessel = Boat(
          boatId: 'own',
          boatType: returning ? BoatType.r_4p : BoatType.r_1x,
          lat: pos.latitude,
          lng: pos.longitude,
          heading: returning ? course - 180 : course,
          speed: 4,
          timestamp: now,
          accuracy: 2);
      final guidance = RowingCourseGuidance.resolve(
          boat: vessel,
          laneResolver: resolver,
          now: now,
          available: true,
          excludedAreas: const [])!;
      final eye = RiverCamera(
          origin: pos, heading: vessel.heading, size: const Size(844, 390));
      final lanes = RiverLane.visible(eye, guidance);
      expect(
          lanes.map((l) => l.title), returning ? ['復路', '往路'] : ['往路', '復路']);
      expect(lanes.first.direction.dy, greaterThan(.99));
      expect(lanes.last.direction.dy, lessThan(-.99));
      const area = Rect.fromLTRB(280, 218, 786, 300);
      final own = lanes.first.labelBox(area, [])!;
      final other = lanes.last.labelBox(area, [own])!;
      expect(own.right, lessThan(other.left));
      expect(lanes.first.labelBox(area, [area]), isNull);
    }
  });
  test('同じ表示名の他艇を残し、自艇・画角外・非数値の測位を除く', () {
    final visible = RiverContact.visible(camera, self, [
      contact('a'),
      contact('b', type: BoatType.r_2x),
      self,
      contact('self'),
      contact('bad', at: const LatLng(double.nan, 140)),
      contact('far', at: const LatLng(36.08, 139.9))
    ]);
    expect(visible.map((c) => c.boat.boatId), unorderedEquals(['a', 'b']));
    expect(RiverContact.visible(camera, self, []), isEmpty);
  });
  test('全8艇種の針路を漕手視点へ変換し、無効な針路では艇体の表示を保留する', () {
    for (final type in BoatType.values) {
      RiverContact target(double heading) => RiverContact.visible(
          camera, self, [contact('a', type: type, heading: heading)]).single;
      expect(target(course).bow.dy, greaterThan(camera.center.dy));
      expect(target((course + 90) % 360).bow.dx,
          lessThan(target(course).center!.dx));
      expect(
          target(course - 90).bow.dx, greaterThan(target(course).center!.dx));
      expect(target(double.nan).detailed, isFalse);
    }
  });
  test('1×と4+は別の透過画像。4+の左右にブレードが2枚ずつある', () async {
    final one = await ScullMarker.load();
    final four = (await ScullMarker.load(BoatType.r_4p))!;
    expect(four, same(ScullMarker.cachedFor(BoatType.r_4p)));
    expect(four, isNot(same(one)));
    expect(await ScullMarker.load(BoatType.r_4x), isNull);
    final data = (await four.toByteData())!;
    int blades(int x) {
      var count = 0;
      bool lit = false;
      for (int y = 0; y < four.height; y++) {
        final filled = data.getUint8(4 * (y * four.width + x) + 3) > 128;
        if (filled && !lit) count++;
        lit = filled;
      }
      return count;
    }

    expect(blades(100), 2);
    expect(blades(400), 2);
  });
}
