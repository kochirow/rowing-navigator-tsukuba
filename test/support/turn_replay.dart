import 'dart:math' as math;

import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:rowing_navigator/features/home_map/first_person_navigation.dart';
import 'package:rowing_navigator/models/boat_model.dart';
import 'package:rowing_navigator/services/channel_lane_resolver.dart';
import 'package:rowing_navigator/services/conservative_position_estimator.dart';
import 'package:rowing_navigator/services/gnss_motion_validity.dart';
import 'package:rowing_navigator/services/preset_obstacle_service.dart';
import 'package:rowing_navigator/types/boat_type.dart';
import 'package:rowing_navigator/utils/geo_math.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<({ChannelLaneResolver lanes, List<List<LatLng>> excluded})>
    turnProfile() async {
  SharedPreferences.setMockInitialValues({});
  final service = PresetObstacleService(
      includeTestZones: false,
      useLocalDangerZoneSettings: false,
      useLocalFixedObstacleCalibrations: false);
  final obstacles = await service.loadPresets();
  return (
    lanes: ChannelLaneResolver(await service.loadChannelLanes(),
        centerlines: await service.loadChannelCenterlines()),
    excluded: courseExclusions([
      for (final a in await service.loadMooringAreas()) a.points,
      for (final a in await service.loadHarborAreas()) a.points,
      for (final a in await service.loadTurningAreas()) a.points,
      for (final a in await service.loadAshoreAreas()) a.points,
    ], obstacles),
  );
}

/// 模擬艇の半円軌道。中心・進入方位・半径と前後の直線長を指定する。
/// 経緯度は試験入力に限り、本体は全地点で同じレーン判定を使う。
class TurnTrack {
  const TurnTrack(
      this.name, this.center, this.bearing, this.radius, this.startLeg,
      {this.before = 48, this.after = 48});
  final String name;
  final LatLng center;
  final double bearing, radius, before, after;
  final String startLeg;
  String get endLeg => startLeg == '往路' ? '復路' : '往路';

  Iterable<({Boat boat, bool live})> replay(
      double speed, double accuracy) sync* {
    final filter = ConservativePositionEstimator();
    final arc = math.pi * radius;
    for (var t = 0; t * speed <= before + arc + after; t++) {
      final s = t * speed - before;
      final angle = (s / radius).clamp(0.0, math.pi);
      final along = s < 0
          ? s
          : s > arc
              ? arc - s
              : radius * math.sin(angle);
      final cross = radius * math.cos(angle);
      final p = computeOffset(
          computeOffset(center, along, bearing), cross, bearing + 90);
      final elapsed = Duration(seconds: t);
      final now = DateTime.utc(2026, 12, 25).add(elapsed);
      final update = filter.update(
          fix: ConservativeFix(
        position: p,
        timestamp: now,
        elapsed: elapsed,
        accuracyMeters: accuracy,
        speedMetersPerSecond: speed,
        headingDegrees: (bearing - angle * 180 / math.pi) % 360,
      ));
      final fix = update.output!;
      yield (
        boat: Boat(
            boatId: 'self',
            boatType: BoatType.r_1x,
            lat: fix.representativePoint.latitude,
            lng: fix.representativePoint.longitude,
            timestamp: fix.timestamp,
            speed: fix.speedMetersPerSecond,
            accuracy: accuracy,
            heading: fix.headingDegrees),
        live: update.accepted &&
            fix.headingReliable &&
            fix.headingSource != GnssMotionSource.held,
      );
    }
  }
}

const turnTracks = [
  TurnTrack('学園大橋奥', LatLng(36.0873703, 140.180204), 332.3, 7, '往路',
      before: 90, after: 320),
  TurnTrack('匂橋直下', LatLng(36.076522, 140.198550), 86.1, 12, '復路'),
  TurnTrack('匂橋橋脚への進入', LatLng(36.0765142, 140.198573), 86.1, 14, '復路'),
  TurnTrack('河口から復路', LatLng(36.07554585, 140.21556579), 271.1, 23, '往路'),
  TurnTrack('河口から往路', LatLng(36.07554585, 140.21556579), 91.1, 23, '復路'),
  TurnTrack('上流から往路', LatLng(36.08345, 140.18284), 150, 10, '復路'),
  TurnTrack('匂橋上流から復路', LatLng(36.076465, 140.197875), 266.1, 12, '往路'),
];
