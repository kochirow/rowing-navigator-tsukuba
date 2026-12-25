import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/config/risk_evaluator_config.dart';
import 'package:rowing_navigator/features/home_map/prediction_shapes.dart';
import 'package:rowing_navigator/features/home_map/river_3d/camera.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_traffic.dart';
import 'package:rowing_navigator/features/home_map/river_3d/shell.dart';
import 'package:rowing_navigator/models/boat_model.dart';
import 'package:rowing_navigator/services/collision_risk_evaluator_service.dart';
import 'package:rowing_navigator/services/rowing_course_guidance.dart';
import 'package:rowing_navigator/theme/boat_palette.dart';
import 'package:rowing_navigator/theme/nav_palette.dart';
import 'package:rowing_navigator/types/boat_type.dart';
import 'package:rowing_navigator/utils/geo_math.dart';
import 'package:rowing_navigator/utils/heading.dart';
import 'package:rowing_navigator/utils/relative_direction.dart';

import 'support/river_pass_fixture.dart';

LatLng _position(Boat boat) => LatLng(boat.lat, boat.lng);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RiverPassFixture pass;
  setUpAll(() async => pass = await RiverPassFixture.load());

  test('銭亀橋下流の1×は8.33秒で注意、8.37秒で進路修正に変わる', () {
    // capture_bow_drift_test の30 fps映像。青い点線と矢印の実角が17.5度をまたぐ2点。
    for (final (lat, lng, heading, angle, status) in const [
      (
        36.076717299282045,
        140.19507782706268,
        269.923806,
        17.381,
        CourseStatus.caution
      ),
      (
        36.07671729706208,
        140.19507634511723,
        269.863806,
        17.503,
        CourseStatus.correct
      ),
    ]) {
      final boat = Boat(
          boatId: 'self',
          boatType: BoatType.r_1x,
          lat: lat,
          lng: lng,
          heading: heading,
          speed: 4,
          accuracy: 2,
          timestamp: DateTime.utc(2026, 12, 23));
      final guidance = pass.atFix(boat)!.guidance;
      expect(guidance.correctionDegrees, closeTo(angle, .001));
      expect(guidance.status, status);
    }
  });

  test('桜川の岸間59.2m・艇間21mと両艇の横方向1mが全倍率で同じ縮尺になる', () {
    final frame = pass.frame(aft: 0);
    for (final size in const [Size(844, 390), Size(390, 844), Size(320, 568)]) {
      for (final zoom in [
        RiverCamera.minZoom,
        1.0,
        1.35,
        2.0,
        2.75,
        RiverCamera.maxZoom
      ]) {
        final camera = RiverCamera(
            origin: _position(frame.boat),
            heading: frame.boat.heading,
            size: size,
            target: frame.guidance.target,
            zoom: zoom);
        final crossings = <double>[];
        for (final area in frame.obstacles) {
          final shore = area.shoreline;
          if (shore == null) continue;
          final a = camera.relative(shore.$1), b = camera.relative(shore.$2);
          if ((a.dy > 0) == (b.dy > 0)) continue;
          crossings.add(a.dx - a.dy * (b.dx - a.dx) / (b.dy - a.dy));
        }
        final left =
            crossings.where((x) => x < 0).reduce((a, b) => a > b ? a : b);
        final right =
            crossings.where((x) => x > 0).reduce((a, b) => a < b ? a : b);
        expect(right - left, closeTo(59.21, .05));
        // 国土地理院の水域外周と同じ直交断面。出典と座標は運用資料に記載。
        const north = LatLng(36.0771517220, 140.1938080177);
        const south = LatLng(36.0766443717, 140.1935727038);
        expect(distanceMeters(north, south), closeTo(60.32, .03));
        expect((camera.relative(north).dx - left).abs(), lessThan(.05));
        expect((camera.relative(south).dx - right).abs(), lessThan(1.15));
        final pxPerMeter =
            (camera.local(right, 0, 0) - camera.local(left, 0, 0)).distance /
                (right - left);
        final self = RiverShellProjection(frame.boat.boatType, camera);
        final contacts = RiverContact.visible(camera, frame.boat, frame.others);
        final viewport = Offset.zero & size;
        final projected = camera.project(_position(frame.others.single))!;
        expect((projected - camera.center).distance / pxPerMeter,
            closeTo(21, .01));
        expect((self.project(1, 0, 0) - self.project(0, 0, 0)).distance,
            closeTo(pxPerMeter, .001));
        if (zoom > 1.35 && !viewport.inflate(8).contains(projected)) {
          // 船体が画角の外に出ても予測範囲が入る場合は予測線だけが残る。
          expect(contacts.every((p) => p.center == null && p.scope.isEmpty),
              isTrue);
          continue;
        }
        final peer = contacts.single;
        expect((peer.center! - projected).distance, lessThan(.001));
        expect((peer.project(1, 0, 0) - peer.project(0, 0, 0)).distance,
            closeTo(pxPerMeter, .001));
        if (zoom <= 1.35) {
          expect(peer.scope.length, 6);
          expect(peer.scope.every(viewport.contains), isTrue,
              reason: '$size × $zoom');
        }
      }
    }
  });

  test('すれ違い前後の各測位区間で、移動速度と方位が両艇の受信値に一致する', () {
    for (final returning in [false, true]) {
      var previous = pass.frame(aft: -8, returning: returning);
      expect(previous.now, DateTime.utc(2026, 12, 23));
      final speed = returning ? 4.4 : 4.0;
      expect(previous.boat.speed, speed);
      for (var aft = -7; aft <= 18; aft++) {
        final current = pass.frame(aft: aft, returning: returning);
        final seconds =
            current.now.difference(previous.now).inMilliseconds / 1000;
        final from = _position(previous.boat), to = _position(current.boat);
        expect(current.boat.speed, speed);
        expect(distanceMeters(from, to) / seconds, closeTo(speed, .001));
        expect(
            relativeBearingDegrees(current.boat.heading, getHeading(from, to)),
            closeTo(0, .001));
        previous = current;
      }
    }
  });

  test('銭亀橋下流の27時点で自艇を入れ替えると、同時刻の相手の位置とレーンが一致する', () {
    DateTime? previous;
    for (var aft = -8; aft <= 18; aft++) {
      final out = pass.frame(aft: aft);
      final back = pass.frame(aft: aft, returning: true);
      expect(back.now, out.now);
      if (previous != null) expect(out.now.isAfter(previous), isTrue);
      previous = out.now;
      expect(out.boat.label, '1x 桜川');
      expect(back.boat.label, '4+ 筑波');
      expect(out.guidance.laneLabel, '往路');
      expect(back.guidance.laneLabel, '復路');
      for (final (self, peer) in [(out, back), (back, out)]) {
        final contact = self.others.single;
        expect(contact.boatId, isNot(self.boat.boatId));
        expect(contact.boatId, peer.boat.boatId);
        expect(_position(contact), _position(peer.boat));
        expect(contact.heading, peer.boat.heading);
        expect(contact.serverUpdatedAt!.toUtc(), self.now);
        expect(self.guidance.status, CourseStatus.onCourse,
            reason: 'aft=$aft ${self.boat.label}');
        expect(self.guidance.oppositeLane, same(peer.guidance.lane));
        expect(self.guidance.oppositeLaneLabel, peer.guidance.laneLabel);
      }
      final axis = out.guidance.divider;
      final a = axis.project(_position(out.boat));
      final b = axis.project(_position(back.boat));
      expect(a.alongMeters - b.alongMeters, closeTo(aft, .05));
      expect(a.crossMeters * b.crossMeters, isNegative);
      if (aft == 0) {
        expect(
            distanceMeters(_position(out.boat),
                const LatLng(36.07698413787287, 140.1937302905954)),
            lessThan(.001));
        expect(
            distanceMeters(_position(back.boat),
                const LatLng(36.07680749445402, 140.19364836167)),
            lessThan(.001));
        expect(distanceMeters(_position(out.boat), _position(back.boat)),
            closeTo(21, .05));
      }
    }
  });

  test('両視点で地図の船体六角形、掃引の破線、停止位置の実線を生成する', () {
    for (final returning in [false, true]) {
      final frame = pass.frame(aft: 8, returning: returning);
      final boats = [frame.boat, ...frame.others];
      final shapes = buildPredictionShapes(
          boats: boats,
          myBoatId: frame.boat.boatId,
          evalService: CollisionRiskEvaluatorService(),
          warningTimeSeconds: defaultWarningTimeSeconds,
          night: true);
      expect(shapes.polygons, hasLength(2));
      expect(shapes.polylines, hasLength(4));
      for (final boat in boats) {
        final id = boat.boatId;
        final own = id == frame.boat.boatId;
        final color = own ? NavPalette.selfPrediction : BoatPalette.otherBoat;
        final body = shapes.polygons
            .singleWhere((p) => p.polygonId.value == 'ship_body_$id');
        expect(body.strokeColor, color.withValues(alpha: .5));
        expect(body.points, hasLength(6));
        expect(distanceMeters(body.points.first, body.points[3]),
            closeTo(boat.boatType == BoatType.r_1x ? 8.2 : 13.4, .01));
        final sweep = shapes.polylines
            .singleWhere((p) => p.polylineId.value == 'sweep_outline_$id');
        expect(sweep.patterns, isNotEmpty);
        expect(sweep.color, color.withValues(alpha: own ? .55 : .45));
        final stop = shapes.polylines
            .singleWhere((p) => p.polylineId.value == 'stop_line_$id');
        expect(stop.patterns, isEmpty);
        expect(stop.color, color.withValues(alpha: own ? .85 : .6));
        expect(stop.points, hasLength(7));
        expect(stop.points.first, stop.points.last);
      }
    }
  });

  test('針路を左右に60度変えた艇だけに逆向きの進路修正を示す', () {
    for (final returning in [false, true]) {
      final normal = pass.frame(aft: 8, returning: returning);
      for (final offset in [-60.0, 60.0]) {
        final turn =
            pass.frame(aft: 8, returning: returning, headingOffset: offset);
        expect(turn.others.single, same(normal.others.single));
        expect(relativeBearingDegrees(normal.boat.heading, turn.boat.heading),
            closeTo(offset, .001));
        expect(turn.guidance.status, CourseStatus.correct);
        expect(turn.guidance.correctionDegrees.sign, -offset.sign);
        expect(turn.guidance.correctionDegrees.abs(), greaterThan(45));
      }
    }
  });
}
