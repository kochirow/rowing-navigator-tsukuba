import 'dart:io';
import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/features/home_map/course_tracker.dart';
import 'package:rowing_navigator/features/home_map/river_3d/camera.dart';
import 'package:rowing_navigator/features/home_map/river_3d/landscape.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_lanes.dart';
import 'package:rowing_navigator/models/boat_model.dart';
import 'package:rowing_navigator/services/collision_risk_evaluator_service.dart';
import 'package:rowing_navigator/services/reverse_guidance_debouncer.dart';
import 'package:rowing_navigator/utils/geo_math.dart';

import 'support/turn_replay.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('実レーンを横断して反転する全行程で逆走表示と矢印が競合せず、行先が1度だけ切り替わる', () async {
    final p = await turnProfile();
    final terrain = RiverLandscape.decode(
        File('assets/data/river_landscape.json').readAsStringSync());
    final base = CollisionRiskEvaluatorService();
    for (final track in turnTracks) {
      for (final speed in [1.0, 2.0, 3.0]) {
        for (final accuracy in [2.0, 5.0]) {
          final tracker = CourseTracker();
          final debounce = ReverseGuidanceDebouncer();
          final legs = <String>[];
          var neutral = 0;
          var blocked = false;
          var leftStart = false;
          var confirmed = false;
          for (final sample in track.replay(speed, accuracy)) {
            final boat = sample.boat;
            final position = LatLng(boat.lat, boat.lng);
            final result =
                base.evaluateReverseGuidance(boat, null, laneResolver: p.lanes);
            final frame = tracker.update(
                boat: boat,
                resolver: p.lanes,
                now: boat.timestamp,
                excluded: p.excluded,
                terrain: terrain);
            final course = frame.guidance;
            final why =
                '${track.name} $speed m/s ±$accuracy m ${boat.timestamp}';
            expect(
                debounce.update(
                    isReverse: result == ReverseGuidanceOutcome.reverse,
                    at: boat.timestamp),
                isFalse,
                reason: why);
            if (result == ReverseGuidanceOutcome.reverse) {
              expect(course, isNull, reason: why);
              expect(frame.neutral, isFalse, reason: why);
            }
            if (frame.neutral) neutral++;
            if (!frame.neutral && course == null) blocked = true;
            if (course == null) {
              if (legs.length == 1) leftStart = true;
              confirmed = false;
              continue;
            }
            if (leftStart && track.name == '学園大橋奥') {
              expect(course.laneLabel, track.endLeg, reason: why);
            }
            confirmed = true;
            expect(sample.live, isTrue, reason: why);
            expect(result, ReverseGuidanceOutcome.compliant, reason: why);
            expect(terrain.crossesLand(position, course.target), isFalse,
                reason: why);
            expect(p.lanes.resolveLane(course.target)?.id, course.lane.id,
                reason: why);
            if (legs.isEmpty || legs.last != course.laneLabel) {
              legs.add(course.laneLabel!);
              final camera = RiverCamera(
                  origin: position,
                  heading: boat.heading,
                  size: const Size(844, 390),
                  target: course.target);
              final lanes = RiverLane.visible(camera, course);
              expect(lanes.first.title, legs.last);
              expect(lanes.first.direction.dy, greaterThan(0));
              expect(camera.arrow(course.target)?.tip.dy,
                  greaterThan(camera.center.dy));
            }
          }
          expect(legs, [track.startLeg, track.endLeg], reason: track.name);
          expect(confirmed, isTrue, reason: track.name);
          expect(neutral, greaterThan(0), reason: track.name);
          if (track.name.startsWith('匂橋')) {
            expect(blocked, track.name == '匂橋橋脚への進入', reason: track.name);
          }
        }
      }
    }
  });

  test('レーンを越えて元の方位を維持すると、逆走確定前から矢印を止め、6秒の確定を妨げない', () async {
    final p = await turnProfile();
    final base = CollisionRiskEvaluatorService();
    for (final track in turnTracks) {
      final tracker = CourseTracker();
      final debounce = ReverseGuidanceDebouncer();
      final samples = track.replay(2, 2).toList();
      final start = samples.first.boat;
      final end = samples.last.boat;
      final origin = LatLng(end.lat, end.lng);
      final first = tracker.update(
          boat: start,
          resolver: p.lanes,
          now: start.timestamp,
          excluded: p.excluded,
          terrain: null);
      expect(first.guidance?.laneLabel, track.startLeg);
      for (var t = 0; t <= 8; t++) {
        final pos = computeOffset(origin, 2.0 * t, start.heading);
        final now = end.timestamp.add(Duration(seconds: t));
        final wrong = Boat(
            boatId: end.boatId,
            boatType: end.boatType,
            lat: pos.latitude,
            lng: pos.longitude,
            speed: 2,
            heading: start.heading,
            accuracy: 2,
            timestamp: now);
        final result =
            base.evaluateReverseGuidance(wrong, null, laneResolver: p.lanes);
        final frame = tracker.update(
            boat: wrong,
            resolver: p.lanes,
            now: now,
            excluded: p.excluded,
            terrain: null);
        expect(result, ReverseGuidanceOutcome.reverse, reason: track.name);
        expect(frame.guidance, isNull);
        expect(frame.neutral, isFalse);
        expect(
            debounce.update(
                isReverse: result == ReverseGuidanceOutcome.reverse, at: now),
            t >= 6);
      }
    }
  });
}
