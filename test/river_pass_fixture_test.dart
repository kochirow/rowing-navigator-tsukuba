import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/config/risk_evaluator_config.dart';
import 'package:rowing_navigator/features/home_map/prediction_shapes.dart';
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

  test('土浦橋の27地点で自艇を入れ替えると、同時刻の相手の位置とレーンが一致する', () {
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
                const LatLng(36.078895313795236, 140.18970910169915)),
            lessThan(.001));
        expect(
            distanceMeters(_position(back.boat),
                const LatLng(36.078720672784044, 140.1896208477836)),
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
