import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/features/home_map/river_3d/camera.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_lanes.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_traffic.dart';
import 'package:rowing_navigator/services/rowing_course_guidance.dart';
import 'package:rowing_navigator/features/home_map/river_3d/scull_marker.dart';
import 'package:rowing_navigator/models/boat_model.dart';
import 'package:rowing_navigator/models/message_model.dart';
import 'package:rowing_navigator/models/remote_boat_message.dart';
import 'package:rowing_navigator/services/channel_lane_resolver.dart';
import 'package:rowing_navigator/services/preset_obstacle_service.dart';
import 'package:rowing_navigator/types/boat_type.dart';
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
          LatLng at = opposite}) =>
      Boat(
          boatId: id,
          displayName: '筑波',
          boatType: type,
          lat: at.latitude,
          lng: at.longitude,
          heading: heading,
          speed: 4.4,
          timestamp: now);

  test('土浦橋の往路1×と復路4+の共有データを実艇種・逆向き・距離付きで投影する', () async {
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
    expect(target.center.dx, greaterThan(camera.center.dx));
    expect(target.center.dy, closeTo(camera.center.dy, .1));
    expect(target.bow.dy, lessThan(target.center.dy));
    expect(target.bow.dx, closeTo(target.center.dx, .01));
    expect(target.detailed, isTrue);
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
  test('全8艇種の針路を漕手視点へ変換し、針路が無効なら点にする', () {
    for (final type in BoatType.values) {
      RiverContact target(double heading) => RiverContact.visible(
          camera, self, [contact('a', type: type, heading: heading)]).single;
      expect(target(course).bow.dy, greaterThan(camera.center.dy));
      expect(target((course + 90) % 360).bow.dx,
          lessThan(target(course).center.dx));
      expect(target(course - 90).bow.dx, greaterThan(target(course).center.dx));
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
