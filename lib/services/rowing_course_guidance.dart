import 'dart:math' as math;

import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../config/navigator_config.dart';
import '../config/risk_evaluator_config.dart';
import '../config/rowing_course_config.dart';
import '../models/boat_model.dart';
import '../models/channel_lane.dart';
import '../utils/geo_math.dart';
import '../utils/heading.dart';
import '../utils/relative_direction.dart';
import '../utils/winding_algorithm.dart';
import 'channel_centerline.dart';
import 'channel_lane_resolver.dart';
import 'ship_domain_service.dart';

/// 針路良好、針路注意、進路修正。目標方位との角度とレーン内の位置から決める。
enum CourseStatus { onCourse, caution, correct }

/// 漕手の画面に重ねる航路の目安。衝突判定と警告は既存の経路で継続する。
class RowingCourseGuidance {
  /// 現在の対地進路から目標までの角度。右舷が正（艇首を下に描くと左下）。
  final double correctionDegrees;
  final CourseStatus status;
  final LatLng target;

  /// 描画に使う、現在のレーンと同じ水域の往復境界。
  final ChannelCenterline divider;

  final ChannelLane lane;

  /// 同じ中心線に沿って逆向きに進むレーンが1本のときに表示する。
  final ChannelLane? oppositeLane;

  String? get laneLabel => _legLabel(lane.displayLeg);
  String? get oppositeLaneLabel => _legLabel(oppositeLane?.displayLeg);

  static String? _legLabel(String? leg) => switch (leg) {
        'outbound' => '往路',
        'return' => '復路',
        _ => null,
      };

  /// 艇尾側から艇首側へ並べたレーン中央の線。
  final List<LatLng> route;

  /// 端部での一瞬の再点灯を防ぐため、再開時だけ最短区間の先にもう1断面を求める。
  final bool hasRestartRoom;

  /// 一人称の表示用に、同じレーンの連続する範囲まで [route] を延ばす。
  /// 測位ごとに初回の描画でだけ計算し、画角や倍率の変更時には再利用する。
  late final List<LatLng> visibleRoute = _buildVisibleRoute();
  final List<LatLng> Function() _buildVisibleRoute;

  RowingCourseGuidance._(
      this.correctionDegrees,
      this.status,
      this.target,
      this.divider,
      this.lane,
      this.oppositeLane,
      this.route,
      this.hasRestartRoom,
      this._buildVisibleRoute);

  /// 横断中の背景表示にも矢印と同じ測位条件を使う。
  static bool canUseFix(Boat boat, DateTime now) {
    final accuracy = boat.accuracy;
    final age = now.difference(boat.timestamp);
    return !age.isNegative &&
        age < gnssHeadingFreshnessWindow &&
        ShipDomainService.headingIsReliable(boat) &&
        boat.speed <= maxAcceptedGpsSpeedMetersPerSecond &&
        boat.heading >= 0 &&
        boat.heading < 360 &&
        boat.lat.abs() <= 90 &&
        boat.lng.abs() <= 180 &&
        accuracy != null &&
        accuracy > 0 &&
        accuracy <= degradedGpsAccuracyThresholdMeters;
  }

  /// [available] は測位・方位の信頼性、ほかの警告、区域読込の状態を反映する。
  /// [excludedAreas] は港・転回区域や障害物など、案内線を通せない範囲。
  static RowingCourseGuidance? resolve({
    required Boat? boat,
    required ChannelLaneResolver? laneResolver,
    required DateTime now,
    required bool available,
    required Iterable<List<LatLng>> excludedAreas,
  }) {
    if (!available ||
        boat == null ||
        laneResolver == null ||
        !laneResolver.hasLinkedCenterlines) {
      return null;
    }
    if (!canUseFix(boat, now)) return null;
    final accuracy = boat.accuracy!;

    final position = LatLng(boat.lat, boat.lng);
    final lane = laneResolver.resolveLane(position);
    final line = laneResolver.centerlineFor(position);
    if (lane == null || line == null) return null;
    final frame = line.project(position);
    if (!frame.isInsideCoverage ||
        !frame.crossMeters.isFinite ||
        frame.crossMeters.abs() > maxChannelProjectionOffsetMeters) {
      return null;
    }

    final sign = lane.direction == LaneDirection.along ? 1 : -1;
    // 頂点上でも基盤の逆走判定と同じ線分を選ぶ。
    final laneBearing =
        line.tangentBearingAt(frame.alongMeters) + (sign < 0 ? 180 : 0);
    final departure = relativeBearingDegrees(boat.heading, laneBearing).abs();
    // against では中心線の頂点順を逆にたどる。横断中・逆走中は復帰先を決めない。
    if (math.cos(degreesToRadians(departure)) < minimumChannelAlongSpeedRatio) {
      return null;
    }
    final excluded = excludedAreas.toList(growable: false);
    if (excluded.any((area) => isPointInPolygon(position, area))) return null;
    final here = _section(line, lane, frame.alongMeters);
    if (here == null || accuracy >= here.halfWidth) return null;

    List<_Section> sample(int direction, int count, {int skip = 0}) {
      final sections = <_Section>[];
      for (var i = skip + 1; i <= skip + count; i++) {
        final along = frame.alongMeters + direction * i * courseSampleMeters;
        final next = _section(line, lane, along);
        if (next == null || accuracy >= next.halfWidth) break;
        sections.add(next);
      }
      return sections;
    }

    final ahead = sample(sign, courseForwardSamples);
    if (ahead.length < courseMinimumSamples) return null;
    final behind = sample(-sign, courseRearSamples);
    final boundaries = [
      for (final lane in laneResolver.lanes) lane.points,
      ...excluded,
    ];
    // 現在位置・各候補点・目標への直線はすべてこの矩形に収まる。
    final edges = _nearbyEdges([
      position,
      here.center,
      for (final section in ahead) section.center,
      for (final section in behind) section.center,
    ], boundaries);
    if (_blocked(position, here.center, edges)) return null;
    // レーンの重複・凹部や除外区域に触れた時点で、その先の点も切る。
    void clip(List<_Section> sections) {
      var previous = here.center;
      for (var i = 0; i < sections.length; i++) {
        final next = sections[i].center;
        if (_blocked(previous, next, edges)) {
          sections.length = i;
          break;
        }
        previous = next;
      }
    }

    clip(ahead);
    // 湖の広いレーンで真横に向き過ぎないよう、横ずれ以上の距離を先読みする。
    final lateral = (frame.crossMeters - here.cross).abs();
    final minimum =
        math.max(courseMinimumSamples, (lateral / courseSampleMeters).ceil());
    if (ahead.length < minimum) return null;
    final travel = boat.speed * courseLookaheadSeconds;
    final steps =
        (travel / courseSampleMeters).round().clamp(minimum, ahead.length);
    final goal = ahead[steps - 1];
    // カーブを直線で横切る目標や、画面上で後ろへ戻す目標は隠す。
    final correction =
        relativeBearingDegrees(boat.heading, getHeading(position, goal.center));
    if (!correction.isFinite ||
        correction.abs() >= 90 ||
        _blocked(position, goal.center, edges)) {
      return null;
    }

    // 現在の進路を維持したときの到達点を投影する。カーブでも直進の影響を拾う。
    final forecast =
        line.project(computeOffset(position, travel, boat.heading));
    final forward = sign * (forecast.alongMeters - frame.alongMeters);
    final index = (forward / courseSampleMeters).round().clamp(1, ahead.length);
    final angle = correction.abs();
    final deviating = angle >= courseCautionHeadingDegrees ||
        !forecast.isInsideCoverage ||
        forward <= 0 ||
        ahead[index - 1].outsideBand(forecast.crossMeters, accuracy);
    final needsCorrection = angle >= courseSevereHeadingDegrees ||
        here.outsideBand(frame.crossMeters, accuracy) ||
        _approachingBoundary(position, boat, lane);
    final status = needsCorrection
        ? CourseStatus.correct
        : deviating
            ? CourseStatus.caution
            : CourseStatus.onCourse;
    clip(behind);
    final oppositeLane = laneResolver.lanes
        .where((other) =>
            other.centerlineId == lane.centerlineId &&
            other.direction != lane.direction)
        .singleOrNull;
    final route = List<LatLng>.unmodifiable([
      for (final p in behind.reversed) p.center,
      here.center,
      for (final p in ahead) p.center
    ]);

    List<LatLng> extend() {
      if (behind.length < courseRearSamples &&
          ahead.length < courseForwardSamples) {
        return route;
      }
      // 自レーンに関係する辺を一度だけ抜き、12断面ずつ候補をさらに絞る。
      final candidates = _nearbyEdges(lane.points, boundaries);
      List<LatLng> trace(int direction, int skip, LatLng previous) {
        final points = <LatLng>[];
        while (true) {
          final batch = sample(direction, courseForwardSamples, skip: skip);
          if (batch.isEmpty) break;
          final touches =
              _withinBounds([previous, for (final s in batch) s.center]);
          final local = [
            for (final edge in candidates)
              if (touches(edge.$1, edge.$2)) edge
          ];
          for (final section in batch) {
            if (_blocked(previous, section.center, local)) return points;
            previous = section.center;
            points.add(previous);
          }
          if (batch.length < courseForwardSamples) break;
          skip += batch.length;
        }
        return points;
      }

      // 近距離の判定で切れた側では、障害物の先から描画を再開しない。
      return List<LatLng>.unmodifiable([
        if (behind.length == courseRearSamples)
          ...trace(-sign, behind.length, route.first).reversed,
        ...route,
        if (ahead.length == courseForwardSamples)
          ...trace(sign, ahead.length, route.last),
      ]);
    }

    return RowingCourseGuidance._(correction, status, goal.center, line, lane,
        oppositeLane, route, ahead.length > courseMinimumSamples, extend);
  }
}

class _Section {
  final LatLng center;
  final double cross;
  final double halfWidth;

  const _Section(this.center, this.cross, this.halfWidth);

  bool outsideBand(double value, double accuracy) =>
      (value - cross).abs() >
      math.max(2 * halfWidth * courseHalfBandFraction, accuracy);
}

/// 航路中心線は往復の境界。法線と片側レーンの両端の交点から、その中点を採る。
/// 断面が複数に分かれる場所では対象の区間を推測せず、案内を切る。
_Section? _section(ChannelCenterline line, ChannelLane lane, double along) {
  if (along < 0 || along > line.lengthMeters) return null;
  final base = line.pointAt(along);
  final right = line.toLatLng(alongMeters: along, crossMeters: 1);
  final hits = <double>[];
  var a = lane.points.last;
  for (final b in lane.points) {
    if ((isLeft(base, right, a) > 0) != (isLeft(base, right, b) > 0)) {
      // 辺ABまでの符号付き面積は法線上で線形。1m分の差で割ると交点の横距離になる。
      final zero = isLeft(a, b, base);
      final cross = zero / (zero - isLeft(a, b, right));
      if (!cross.isFinite || hits.length == 2) return null;
      hits.add(cross);
    }
    a = b;
  }
  if (hits.length != 2 || hits.first == hits.last) return null;
  final mid = (hits.first + hits.last) / 2;
  if (mid.abs() > maxChannelProjectionOffsetMeters) return null;
  return _Section(line.toLatLng(alongMeters: along, crossMeters: mid), mid,
      (hits.first - hits.last).abs() / 2);
}

typedef _Edge = (LatLng, LatLng);

/// 現在の対地進路上で、自レーンの境界に初めて届く時刻が閾値以内かを判定する。
/// 線分全体を調べるため、途中でレーンを出て再び入る曲がりでも検出できる。
bool _approachingBoundary(LatLng position, Boat boat, ChannelLane lane) {
  final end = computeOffset(
      position, boat.speed * courseImmediateBoundarySeconds, boat.heading);
  final edges = _nearbyEdges([position, end], [lane.points]);
  return _blocked(position, end, edges);
}

bool Function(LatLng, LatLng) _withinBounds(List<LatLng> points) {
  var north = points.first.latitude, south = north;
  var east = points.first.longitude, west = east;
  for (final p in points) {
    north = math.max(north, p.latitude);
    south = math.min(south, p.latitude);
    east = math.max(east, p.longitude);
    west = math.min(west, p.longitude);
  }
  return (c, d) => _overlaps(c, d, north, south, east, west);
}

/// 標本列の外接矩形を横切り得る境界の辺を残す。
List<_Edge> _nearbyEdges(List<LatLng> points, List<List<LatLng>> polygons) {
  final touches = _withinBounds(points);
  final edges = <_Edge>[];
  for (final polygon in polygons) {
    if (polygon.isEmpty) continue;
    var c = polygon.last;
    for (final d in polygon) {
      if (touches(c, d)) edges.add((c, d));
      c = d;
    }
  }
  return edges;
}

bool _overlaps(LatLng c, LatLng d, double north, double south, double east,
        double west) =>
    (c.latitude <= north || d.latitude <= north) &&
    (c.latitude >= south || d.latitude >= south) &&
    (c.longitude <= east || d.longitude <= east) &&
    (c.longitude >= west || d.longitude >= west);

bool _blocked(LatLng a, LatLng b, List<_Edge> edges) {
  final north = math.max(a.latitude, b.latitude);
  final south = math.min(a.latitude, b.latitude);
  final east = math.max(a.longitude, b.longitude);
  final west = math.min(a.longitude, b.longitude);
  for (final (c, d) in edges) {
    if (_overlaps(c, d, north, south, east, west) &&
        isLeft(a, b, c) * isLeft(a, b, d) <= 0 &&
        isLeft(c, d, a) * isLeft(c, d, b) <= 0) {
      return true;
    }
  }
  return false;
}
