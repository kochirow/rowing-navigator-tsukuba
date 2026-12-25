import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/config/risk_evaluator_config.dart';
import 'package:rowing_navigator/features/home_map/first_person_navigation.dart';
import 'package:rowing_navigator/models/boat_model.dart';
import 'package:rowing_navigator/models/channel_lane.dart';
import 'package:rowing_navigator/services/channel_lane_resolver.dart';
import 'package:rowing_navigator/services/preset_obstacle_service.dart';
import 'package:rowing_navigator/services/rowing_course_guidance.dart';
import 'package:rowing_navigator/types/boat_type.dart';
import 'package:rowing_navigator/utils/winding_algorithm.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('桜川上流・河口・霞ヶ浦の往復で、除外区域を避けて同じレーンの先に案内する', () async {
    SharedPreferences.setMockInitialValues({});
    final service = PresetObstacleService(
      includeTestZones: false,
      useLocalDangerZoneSettings: false,
      useLocalFixedObstacleCalibrations: false,
    );
    final lines = await service.loadChannelCenterlines();
    final lanes = await service.loadChannelLanes();
    final resolver = ChannelLaneResolver(lanes, centerlines: lines);
    expect(service.isChannelCenterlineDerivedFromShores, isFalse);
    final excluded = courseExclusions([
      for (final area in await service.loadMooringAreas()) area.points,
      for (final area in await service.loadHarborAreas()) area.points,
      for (final area in await service.loadTurningAreas()) area.points,
      for (final area in await service.loadAshoreAreas()) area.points,
    ], await service.loadPresets());

    // 同梱データで各レーンのほぼ中央に置く仮想艇。
    // 河口の往路は中心線の頂点順と逆向き、霞ヶ浦の往路は横断距離が負。
    const samples = {
      'lane_sakuragawa_upstream_outbound': (36.0795164, 140.1874838, 290.0),
      'lane_sakuragawa_upstream_return': (36.0792472, 140.1873624, 110.0),
      'lane_sakuragawa_estuary_outbound': (36.0757915, 140.2169791, 271.1),
      'lane_sakuragawa_estuary_return': (36.0752402, 140.2169663, 91.1),
      // この先でレーンが広がり、中央が中心線から80mを超える。
      'lane_kasumikagaura_outbound': (36.0824189, 140.2207124, 77.1),
      'lane_kasumikagaura_return': (36.0811463, 140.2207307, 257.1),
    };
    final now = DateTime.utc(2026, 12, 23);
    final boats = <Boat>[];
    RowingCourseGuidance? resolve(Boat boat) => RowingCourseGuidance.resolve(
          boat: boat,
          laneResolver: resolver,
          now: now,
          available: true,
          excludedAreas: excluded,
        );

    for (final entry in samples.entries) {
      final (lat, lng, heading) = entry.value;
      final boat = Boat(
        boatId: 'profile',
        boatType: BoatType.r_1x,
        lat: lat,
        lng: lng,
        heading: heading,
        speed: 4,
        accuracy: 3,
        timestamp: now,
      );
      final lane = lanes.singleWhere((e) => e.id == entry.key);
      final line = lines[lane.centerlineId]!;
      final sign = lane.direction == LaneDirection.along ? 1 : -1;
      boats.add(boat);
      final result = resolve(boat);
      expect(result, isNotNull, reason: lane.id);
      if (lane.id == 'lane_kasumikagaura_outbound') {
        expect(result!.correctionDegrees, closeTo(-10.8, .1));
        expect(result.status, CourseStatus.caution);
      } else {
        expect(result!.correctionDegrees.abs(), lessThan(10), reason: lane.id);
        expect(result.status, CourseStatus.onCourse, reason: lane.id);
      }
      final forward = line.project(result.target).alongMeters -
          line.project(LatLng(lat, lng)).alongMeters;
      expect(forward * sign, isPositive, reason: lane.id);
      expect(result.route, contains(result.target), reason: lane.id);
      expect(result.visibleRoute, containsAllInOrder(result.route),
          reason: lane.id);
      for (final point in result.visibleRoute) {
        expect(resolver.resolveLane(point), same(lane), reason: lane.id);
        expect(line.project(point).crossMeters.abs(),
            lessThanOrEqualTo(maxChannelProjectionOffsetMeters),
            reason: lane.id);
        expect(excluded.any((area) => isPointInPolygon(point, area)), isFalse,
            reason: lane.id);
      }
    }
    expect(service.lastProfileIntegrity?.isFullyVerified, isTrue);
    if (const bool.fromEnvironment('BENCHMARK_ROWING_COURSE')) {
      _benchmark(boats, resolve);
    }
  });
}

// flutter test --no-pub --dart-define=BENCHMARK_ROWING_COURSE=true test/services/rowing_course_profile_test.dart
// 同じ6艇を順に繰り返す。測定範囲は1回の進路計算。データ読込と描画は別。
void _benchmark(
    List<Boat> boats, RowingCourseGuidance? Function(Boat) resolve) {
  const warmup = 50;
  const rounds = 300;
  final clock = Stopwatch();
  final ticks = <int>[];
  var routePoints = 0;
  for (var round = -warmup; round < rounds; round++) {
    for (final boat in boats) {
      clock
        ..reset()
        ..start();
      final result = resolve(boat);
      clock.stop();
      if (round >= 0) {
        ticks.add(clock.elapsedTicks);
        routePoints += result!.route.length;
      }
    }
  }
  ticks.sort();
  final middle = ticks.length ~/ 2;
  final median = (ticks[middle - 1] + ticks[middle]) / 2;
  final p95 = ticks[(ticks.length * 0.95).ceil() - 1];
  String us(num value) => (value * 1e6 / clock.frequency).toStringAsFixed(1);
  debugPrint('rowing_course warmup=${warmup * boats.length} n=${ticks.length} '
      'median=${us(median)}us p95=${us(p95)}us max=${us(ticks.last)}us '
      'routePoints=$routePoints');
}
